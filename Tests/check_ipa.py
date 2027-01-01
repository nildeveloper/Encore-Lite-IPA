"""Check the locally built Theos IPA and its ad hoc signature on macOS."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / 'Tools/Theos/Resources'


def check(ipa):
    (ROOT / '.build').mkdir(exist_ok=True)
    with TemporaryDirectory(dir=ROOT / '.build') as tmp:
        app = Path(tmp) / 'Payload/EncoreIPA.app'
        exe = app / 'EncoreIPA'
        resources = [p for p in RESOURCES.iterdir() if p.is_file() and not p.name.startswith('.')]
        keys = json.loads((ROOT / 'Resources/Components.json').read_bytes())['component_keys']
        assert keys in (['15'], ['16', '17.0', '17.1', '17.2', '17.3'])
        minimum = '15.0' if keys == ['15'] else '16.0'
        if keys == ['15']:
            resources.extend(ROOT / 'docs/licenses' / name for name in ('libavif.txt', 'dav1d.txt'))
        resources.extend(ROOT / 'Resources' / name for name in ('Components.xz', 'Components.json'))
        expected = {'EncoreIPA', '_CodeSignature/CodeResources', *(p.name for p in resources)}
        with ZipFile(ipa) as z:
            assert z.testzip() is None, 'IPA CRC failure'
            files = [info.filename for info in z.infolist() if not info.is_dir()]
            assert sorted(files) == sorted('Payload/EncoreIPA.app/' + name for name in expected)
        subprocess.run(['unzip', '-q', ipa, '-d', tmp], check=True)
        for source in resources:
            bundled = (app / source.name).read_bytes()
            if source.name == 'Info.plist':
                info = plistlib.loads(bundled)
                assert info == dict(plistlib.loads(source.read_bytes()), MinimumOSVersion=minimum)
                assert info['CFBundleShortVersionString'] == '0.1.3'
                assert info['CFBundleVersion'] == '6'
                assert f"Version: {info['CFBundleShortVersionString']}" in (ROOT / 'control').read_text().splitlines()
            else:
                assert bundled == source.read_bytes(), source.name
        manifest = json.loads((app / 'Components.json').read_bytes())
        assert set(manifest) == {'package_version', 'component_keys', 'components_hash', 'archive_size'}
        assert manifest['package_version'] == json.loads((ROOT / 'Native/Upstream.json').read_bytes())['release']
        assert manifest['component_keys'] == keys
        assert os.access(exe, os.X_OK)
        assert subprocess.check_output(['lipo', '-archs', exe], text=True).strip() == 'arm64'
        load = subprocess.check_output(['otool', '-l', exe], text=True).split()
        assert load[load.index('platform') + 1] in ('2', 'IOS', 'iOS')
        assert load[load.index('minos') + 1] == minimum
        libs = subprocess.check_output(['otool', '-L', exe], text=True).splitlines()[1:]
        for line in libs:
            assert line.strip().startswith(('/System/Library/Frameworks/', '/usr/lib/')), line
        subprocess.run(['codesign', '--verify', '--strict', app], check=True)
        identity = plistlib.loads(subprocess.check_output(['codesign', '-d', '--entitlements', '-', '--xml', app]))
        assert identity == {'application-identifier': 'TROLLTROLL.' + info['CFBundleIdentifier'],
                            'com.apple.developer.team-identifier': 'TROLLTROLL'}
    print(f'{ipa.name} checked: arm64 iOS {minimum}, {len(libs)} system libraries, resources and signature OK')


if __name__ == '__main__':
    check(Path(sys.argv[1]).resolve())
