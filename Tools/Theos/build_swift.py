"""Build the arm64 Swift objects for Theos and release packages."""
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BUILD = Path(os.environ.get('ENCORE_SWIFT_BUILD', ROOT / '.build/theos'))
SDK = Path(os.environ['SDKROOT']).resolve()
FRAMEWORKS = SDK / 'System/Library/Frameworks'
ZIP_HASH = '58a35dfaad20963463f3deb412dc84c4fb430856d03ba69f0e23b784d489c070'


def prepare_uikit():
    # The standalone private stub in this Theos SDK predates the public UIKit stub.
    # Let ld resolve UIKit's re-exports from the matching embedded document.
    stub = BUILD / 'Frameworks/UIKitCore.framework/UIKitCore.tbd'
    stub.parent.mkdir(parents=True, exist_ok=True)
    stub.unlink(missing_ok=True)
    delimiter = '--- !tapi-tbd'
    for doc in (FRAMEWORKS / 'UIKit.framework/UIKit.tbd').read_text().split(delimiter)[1:]:
        if re.search(r'^install-name:.*?/UIKitCore\.framework/UIKitCore[\'"]?\s*$', doc, re.M):
            stub.write_text(delimiter + doc.rstrip().removesuffix('...') + '\n...\n')
            break


def swift_flags():
    compiler = subprocess.check_output(['swiftc', '--version'], text=True)
    print(compiler.splitlines()[0], flush=True)
    if 'Swift version 5.8' not in compiler:
        return []
    prepare_uikit()
    files = []
    for framework in ('UIKit', 'SwiftUI'):
        module = FRAMEWORKS / f'{framework}.framework/Modules/{framework}.swiftmodule'
        source = module / 'arm64-apple-ios.swiftinterface'
        copy = BUILD / f'{framework}.swiftinterface'
        text = source.read_text()
        if framework == 'UIKit':
            # Swift 5.8 requires explicit returns in this conditional expression.
            text = text.replace('{ .automatic } else { .large }',
                                '{ return .automatic } else { return .large }')
        else:
            # Avoid a Swift 5.8 SIL crash on attributes applying only to other OSes.
            text = re.sub(r'@_backDeploy\(before: macOS [^)]*\)',
                          lambda m: m[0] if 'iOS' in m[0] else '', text)
        copy.write_text(text)
        files.append({'type': 'file', 'name': str(source), 'external-contents': str(copy)})
    overlay = BUILD / 'ios.json'
    overlay.write_text(json.dumps({'version': 0, 'roots': files}))
    return ['-vfsoverlay', overlay]


def zip_sources(folder=BUILD / 'ZIPFoundation'):
    archive = HERE / 'ZIPFoundation-0.9.19.zip'
    if sha256(archive.read_bytes()).hexdigest() != ZIP_HASH:
        raise SystemExit('ZIPFoundation source archive checksum mismatch')
    folder.mkdir(exist_ok=True)
    with ZipFile(archive) as z:
        return [Path(z.extract(name, folder)) for name in z.namelist() if name.endswith('.swift')]


def main():
    tmp = BUILD / 'temp'
    tmp.mkdir(parents=True, exist_ok=True)
    os.environ['TMPDIR'] = str(tmp)
    common = ['swiftc', '-target', 'arm64-apple-ios' + os.environ['ENCORE_MIN_IOS'], '-sdk', SDK, *swift_flags(),
              '-module-cache-path', BUILD / 'clang', '-parse-as-library', '-swift-version', '5',
              '-O', '-whole-module-optimization', '-emit-object']
    subprocess.run([*common, '-module-name', 'ZIPFoundation', '-emit-module',
                    '-emit-module-path', BUILD / 'ZIPFoundation.swiftmodule',
                    *zip_sources(), '-o', BUILD / 'ZIPFoundation.o'], check=True)
    subprocess.run([*common, '-module-name', 'EncoreIPA', '-I', BUILD,
                    '-import-objc-header', ROOT / 'Native/ELBridge.h',
                    *sorted((ROOT / 'App').glob('*.swift')), HERE / 'ViewBuilder.swift',
                    '-o', BUILD / 'EncoreIPA.o'], check=True)


if __name__ == '__main__':
    main()
