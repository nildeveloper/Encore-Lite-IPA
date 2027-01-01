"""Run the native and Swift export fixtures on macOS without an iOS SDK or a phone."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)


def check(work):
    os.environ['SDKROOT'] = subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
    os.environ['TMPDIR'] = str(work)
    os.environ['CLANG_MODULE_CACHE_PATH'] = str(work / 'modules')
    sys.path.insert(0, str(ROOT / 'Tools/Theos'))
    from build_swift import zip_sources

    cpp = ['xcrun', 'clang++', '-std=c++17']
    objects = []
    core = sorted(p for p in (ROOT / 'Native/Core').glob('*.cpp') if p.name != 'exports.cpp')
    for source in [*core, ROOT / 'Tests/device_cache.cpp', ROOT / 'Native/Image.cpp',
                   ROOT / 'Native/Target.mm', ROOT / 'Native/ELBridge.mm']:
        obj = work / (source.name + '.o')
        run(*cpp, '-fobjc-arc', '-c', source, '-o', obj)
        objects.append(obj)
    run(*cpp, 'Tests/swift_lookups.cpp', work / 'rewrite.cpp.o', work / 'fixups.cpp.o',
        work / 'processor.cpp.o', '-o', work / 'lookups')
    run(work / 'lookups')

    swift = ['xcrun', 'swiftc', '-parse-as-library', '-whole-module-optimization', '-emit-object']
    run(*swift, '-suppress-warnings', '-module-name', 'ZIPFoundation', '-emit-module',
        '-emit-module-path', work / 'ZIPFoundation.swiftmodule', *zip_sources(work / 'zip'), '-o', work / 'zip.o')
    run(*swift, '-I', work, '-import-objc-header', 'Native/ELBridge.h', 'App/ArchiveIO.swift',
        'App/IPAJob.swift', 'Tests/targets.swift', '-o', work / 'targets.o')
    run('xcrun', 'swiftc', *objects, work / 'zip.o', work / 'targets.o',
        '-lz', '-lcompression', '-lc++', '-framework', 'Foundation', '-framework', 'UniformTypeIdentifiers',
        '-o', work / 'targets')
    for name in ['Components.xz', 'Components.json']:
        shutil.copyfile(ROOT / 'Resources' / name, work / name)
    run(work / 'targets', work)


if __name__ == '__main__':
    (ROOT / '.build').mkdir(exist_ok=True)
    with TemporaryDirectory(dir=ROOT / '.build') as tmp:
        check(Path(tmp))
