"""Package the five official 0.5.5 component sets."""
import argparse
from hashlib import sha256
import io
import json
import lzma
from pathlib import Path
import subprocess
import tarfile
from tempfile import TemporaryDirectory
from zipfile import ZipFile, ZipInfo, ZIP_STORED

ROOT = Path(__file__).resolve().parents[1]
DEFAULT = ROOT.parent / 'Encore-Lite/encore-lite-0.5.5-official.deb'
DEB_SHA256 = '89ef592e4176979114420b891755d995b30e26f3e229f269b900f67b769a2555'
KEYS = ('16', '17.0', '17.1', '17.2', '17.3')
COMMON = ('EncoreApps16.dylib', 'libswift_errno.dylib', 'libswift_signal.dylib', 'libswift_stdio.dylib')
LEGACY = ('libswiftObservation.dylib', 'libswiftSynchronization.dylib', 'ImagePlayground', 'ContactProvider')


def write_components(path, items):
    # Keep similar binaries adjacent so a single 8 MiB XZ dictionary can reuse them.
    raw = io.BytesIO()
    with ZipFile(raw, 'w') as archive:
        for name in sorted(items, key=lambda n: (n.rsplit('/', 1)[-1], n)):
            entry = ZipInfo(name)
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, items[name], compress_type=ZIP_STORED)
    payload = lzma.compress(raw.getvalue(), format=lzma.FORMAT_XZ, check=lzma.CHECK_CRC32, preset=6)
    path.write_bytes(payload)
    return sha256(payload).hexdigest(), raw.tell()


def components(deb):
    if sha256(deb.read_bytes()).hexdigest() != DEB_SHA256:
        raise ValueError('Expected the official 0.5.5 iphoneos-arm64 package')
    data = subprocess.check_output(['ar', '-p', str(deb), 'data.tar.xz'])
    result = {}
    with tarfile.open(fileobj=io.BytesIO(data), mode='r:xz') as archive:
        for key in KEYS:
            suffix = '' if key == '16' else key + '/'
            for item in COMMON + (LEGACY if key == '16' else ()):
                result[f'{key}/libraries/{item}'] = archive.extractfile(
                    f'./var/jb/usr/lib/encore-lite/{suffix}{item}').read()
            for item in ('catalog.tsv', 'forced.txt', 'split-overlays.txt'):
                result[f'{key}/config/{item}'] = archive.extractfile(
                    f'./var/jb/usr/share/encore-lite/{suffix}{item}').read()
        result['16/libraries/EncoreUIKit16.dylib'] = archive.extractfile(
            './var/jb/Library/MobileSubstrate/DynamicLibraries/EncoreUIKit16.dylib').read()
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--deb', type=Path, default=DEFAULT)
    args = parser.parse_args()
    resources = ROOT / 'Resources'
    if not args.deb.is_file():
        parser.error('请用 --deb 指定 Encore-Lite 0.5.5 iphoneos-arm64 软件包')
    items = components(args.deb.resolve())
    resources.mkdir(exist_ok=True)
    with TemporaryDirectory(dir=ROOT) as temp:
        work = Path(temp)
        digest, size = write_components(work / 'Components.xz', items)
        manifest = dict(package_version='0.5.5', component_keys=KEYS,
                        components_hash=digest, archive_size=size)
        (work / 'Components.json').write_text(json.dumps(manifest, indent=2) + '\n')
        for name in ('Components.xz', 'Components.json'):
            (work / name).replace(resources / name)
    print('Components:', ', '.join(KEYS), 'files:', len(items))


if __name__ == '__main__':
    main()
