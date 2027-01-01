"""Check project wiring and packaged data, without downloading packages or building."""
from hashlib import sha256
import io
import json
import lzma
from pathlib import Path
import plistlib
import subprocess
import xml.etree.ElementTree as ET
from zipfile import ZipFile, ZIP_STORED

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / 'EncoreIPA.xcodeproj'
UPSTREAM = json.loads((ROOT / 'Native/Upstream.json').read_text())
MANIFEST = json.loads((ROOT / 'Resources/Components.json').read_text())
RELEASE_INFO = plistlib.loads((ROOT / 'Tools/Theos/Resources/Info.plist').read_bytes())


def document_types():
    xcode = plistlib.loads((ROOT / 'App/Info.plist').read_bytes())
    release = RELEASE_INFO
    for key in ('LSSupportsOpeningDocumentsInPlace', 'CFBundleDocumentTypes', 'UTImportedTypeDeclarations'):
        assert xcode[key] == release[key], key
    assert release['LSSupportsOpeningDocumentsInPlace'] is True
    viewer, = release['CFBundleDocumentTypes']
    definition, = release['UTImportedTypeDeclarations']
    assert viewer['CFBundleTypeRole'] == 'Viewer' and viewer['LSHandlerRank'] == 'Alternate'
    assert viewer['LSItemContentTypes'] == [definition['UTTypeIdentifier']] == ['com.apple.itunes.ipa']
    assert 'public.data' in definition['UTTypeConformsTo']
    assert definition['UTTypeTagSpecification']['public.filename-extension'] == ['ipa']
    print('IPA document registration matches the Xcode and packaged app configurations')


def project():
    pbx = json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', PROJECT / 'project.pbxproj']))
    objs = pbx['objects']
    root = objs[pbx['rootObject']]
    for config in objs[root['buildConfigurationList']]['buildConfigurations']:
        assert objs[config]['buildSettings']['IPHONEOS_DEPLOYMENT_TARGET'] == '16.0'
    target_id, = root['targets']
    scheme = ET.parse(PROJECT / 'xcshareddata/xcschemes/EncoreIPA.xcscheme')
    assert {entry.get('BlueprintIdentifier') for entry in scheme.iter('BuildableReference')} == {target_id}
    target = objs[target_id]
    paths = {}
    for phase_id in target['buildPhases']:
        phase = objs[phase_id]
        paths[phase['isa']] = [objs[objs[f]['fileRef']]['path'] for f in phase['files'] if 'fileRef' in objs[f]]
    source = paths['PBXSourcesBuildPhase']
    expected = {str(p.relative_to(ROOT)) for folder in ('App', 'Native') for p in (ROOT / folder).rglob('*')
                if p.suffix in ('.swift', '.cpp', '.mm')}
    assert len(set(source)) == len(source) and set(source) == expected
    resources = paths['PBXResourcesBuildPhase']
    assert sorted(resources) == ['Resources/Components.json', 'Resources/Components.xz',
                                 'Tools/Theos/Resources/PrivacyInfo.xcprivacy',
                                 'Tools/Theos/Resources/ZIPFoundation-LICENSE.txt']
    for item in objs.values():
        if item['isa'] == 'PBXFileReference' and item['sourceTree'] != 'BUILT_PRODUCTS_DIR':
            path = (ROOT / item['path']).resolve()
            assert path.is_relative_to(ROOT) and path.is_file()
    version = RELEASE_INFO['CFBundleShortVersionString']
    build = RELEASE_INFO['CFBundleVersion']
    assert f'Version: {version}' in (ROOT / 'control').read_text().splitlines()
    assert build.isdecimal() and int(build) > 0
    for value in objs[target['buildConfigurationList']]['buildConfigurations']:
        options = objs[value]['buildSettings']
        assert options['MARKETING_VERSION'] == version
        assert options['CURRENT_PROJECT_VERSION'] == build
        assert options['INFOPLIST_FILE'] == 'App/Info.plist'
        assert options['SWIFT_OBJC_BRIDGING_HEADER'] == 'Native/ELBridge.h'
        assert {'-lz', '-lcompression'} <= set(options['OTHER_LDFLAGS'].split())
    for item in objs.values():
        if item.get('path', '').endswith('.mm'):
            assert item['lastKnownFileType'] == 'sourcecode.cpp.objcpp'
    for path, digest in UPSTREAM['official_sha256'].items():
        assert sha256((ROOT / 'Native/Official' / path).read_bytes()).hexdigest() == digest, path
    package, = root['packageReferences']
    assert objs[package]['requirement']['version'] == '0.9.19'
    print('Xcode project and shared scheme:', len(source), 'sources and', len(resources), 'resources')


def assets():
    assert set(MANIFEST) == {"package_version", "component_keys", "components_hash", "archive_size"}
    assert MANIFEST['package_version'] == UPSTREAM['release']
    deb = f"dev.px86.encore-lite_{UPSTREAM['release']}_iphoneos-arm64.deb"
    assert deb in (ROOT / '.github/workflows/release.yml').read_text()
    payload = (ROOT / 'Resources/Components.xz').read_bytes()
    assert sha256(payload).hexdigest() == MANIFEST['components_hash']
    limit = 5 if MANIFEST['component_keys'] == ['15'] else 6
    assert len(payload) <= limit << 20, 'Check XZ dictionary size and component ordering'
    raw = lzma.decompress(payload, format=lzma.FORMAT_XZ)
    assert len(raw) == MANIFEST['archive_size'] <= 64 << 20
    with ZipFile(io.BytesIO(raw)) as z:
        assert all(entry.compress_type == ZIP_STORED for entry in z.infolist())
        assert z.testzip() is None
        keys = MANIFEST['component_keys']
        assert keys in (['15'], ['16', '17.0', '17.1', '17.2', '17.3'])
        expected = set()
        for key in keys:
            libs = ['EncoreApps16.dylib', 'libswift_errno.dylib', 'libswift_signal.dylib', 'libswift_stdio.dylib']
            if key == '16':
                libs.append('EncoreUIKit16.dylib')
            if key in ('15', '16'):
                libs.extend(['libswiftObservation.dylib', 'libswiftSynchronization.dylib',
                             'ContactProvider', 'ImagePlayground'])
            for name in libs:
                entry = f'{key}/libraries/{name}'
                assert z.read(entry)[:8] == bytes.fromhex('cffaedfe0c000001'), entry
                expected.add(entry)
            for name in ['catalog.tsv', 'forced.txt', 'split-overlays.txt']:
                entry = f'{key}/config/{name}'
                # The official iOS 15 and 17 catalogs are intentionally empty.
                assert bool(z.read(entry).strip()) == (name != 'catalog.tsv' or key == '16'), entry
                expected.add(entry)
        assert len(z.namelist()) == len(expected) and set(z.namelist()) == expected
        assert len({sha256(z.read(f'{k}/libraries/EncoreApps16.dylib')).digest() for k in keys}) == len(keys)
    print('Verified component sets:', ', '.join(keys), 'files:', len(expected))


if __name__ == '__main__':
    document_types()
    project()
    assets()
