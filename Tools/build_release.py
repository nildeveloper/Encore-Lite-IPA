"""Build the release IPA with the iOS SDK, without Theos or a signing certificate."""
import argparse
import json
from hashlib import sha256
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from prepare_assets import GROUPS
from sign_app import sign

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / 'Tools/Theos/Resources'
DIST = ROOT / 'dist'


def release_name(version, tag, legacy):
    # A pre-release suffix permits test releases without changing the app version.
    if tag and not re.fullmatch(r'v?' + re.escape(version) + r'(?:-[A-Za-z0-9][A-Za-z0-9.-]*)?', tag):
        raise SystemExit(f'Release tag {tag!r} does not match the app version {version}')
    suffix = '-iOS15' if legacy else ''
    return f'Encore-Lite-IPA-{version}{suffix}.ipa'


def build(work, sdk, name, minimum):
    env = dict(os.environ, SDKROOT=str(sdk), ENCORE_MIN_IOS=minimum, ENCORE_SWIFT_BUILD=str(work),
               TMPDIR=str(work), CLANG_MODULE_CACHE_PATH=str(work / 'clang'))

    def run(*cmd, cwd=ROOT):
        subprocess.run(cmd, cwd=cwd, env=env, check=True)

    run(sys.executable, '-B', 'Tools/Theos/build_swift.py')
    target = 'arm64-apple-ios' + minimum
    objects = [work / 'EncoreIPA.o', work / 'ZIPFoundation.o']
    sources = sorted((ROOT / 'Native').rglob('*'))
    for source in sources:
        if source.suffix not in {'.cpp', '.mm'}:
            continue
        obj = work / (source.name + '.o')
        run('xcrun', 'clang++', '-isysroot', sdk, '-target', target, '-std=c++17', '-fobjc-arc',
            '-O2', '-DNDEBUG', '-c', source, '-o', obj)
        objects.append(obj)

    app = work / 'Payload/EncoreIPA.app'
    app.mkdir(parents=True)
    frameworks = ['Foundation', 'UIKit', 'SwiftUI', 'UniformTypeIdentifiers', 'CryptoKit']
    flags = [v for f in frameworks for v in ('-framework', f)]
    if (work / 'Frameworks').is_dir():
        flags += ['-F', work / 'Frameworks']
    run('xcrun', 'swiftc', '-sdk', sdk, '-target', target, '-O', '-L', sdk / 'usr/lib/swift',
        *objects, *flags, '-lc++', '-lz', '-lcompression', '-Xlinker', '-dead_strip',
        '-Xlinker', '-rpath', '-Xlinker', '/usr/lib/swift', '-o', app / 'EncoreIPA')
    run('xcrun', 'strip', '-x', app / 'EncoreIPA')
    for path in [RES / 'Info.plist', RES / 'PrivacyInfo.xcprivacy', RES / 'ZIPFoundation-LICENSE.txt',
                 *RES.glob('*.png'), ROOT / 'Resources/Components.json', ROOT / 'Resources/Components.xz']:
        shutil.copyfile(path, app / path.name)
    if minimum == '15.0':
        for license_name in ('libavif.txt', 'dav1d.txt'):
            shutil.copyfile(ROOT / 'docs/licenses' / license_name, app / license_name)
    run('plutil', '-replace', 'MinimumOSVersion', '-string', minimum, app / 'Info.plist')
    run('plutil', '-convert', 'binary1', app / 'Info.plist')
    sign(app)
    run('zip', '-q', '-r', '-X', name, 'Payload', cwd=work)
    run(sys.executable, '-B', 'Tests/check_ipa.py', work / name)

    checksum = name + '.sha256'
    digest = sha256((work / name).read_bytes()).hexdigest()
    (work / checksum).write_text(f'{digest}  {name}\n')
    DIST.mkdir(exist_ok=True)
    for file in (name, checksum):
        (work / file).replace(DIST / file)
        print(DIST / file)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sdk', type=Path, help='Override the active Xcode iPhoneOS SDK for a local build')
    parser.add_argument('--tag', default='', help='Validate a published GitHub Release tag')
    parser.add_argument('--variant', choices=GROUPS, default='standard')
    args = parser.parse_args()
    manifest = json.loads((ROOT / 'Resources/Components.json').read_bytes())
    if tuple(manifest['component_keys']) != GROUPS[args.variant]:
        parser.error(f'Run prepare_assets.py --variant {args.variant} first')
    legacy = args.variant == 'ios15'
    info = plistlib.loads((RES / 'Info.plist').read_bytes())
    name = release_name(info['CFBundleShortVersionString'], args.tag, legacy)
    sdk = args.sdk or Path(subprocess.check_output(['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True).strip())
    if not (sdk / 'System/Library/Frameworks/UIKit.framework').is_dir():
        parser.error('An iPhoneOS SDK is required')
    (ROOT / '.build').mkdir(exist_ok=True)
    with TemporaryDirectory(dir=ROOT / '.build', prefix='release-') as work:
        build(Path(work), sdk.resolve(), name, '15.0' if legacy else info['MinimumOSVersion'])


if __name__ == '__main__':
    main()
