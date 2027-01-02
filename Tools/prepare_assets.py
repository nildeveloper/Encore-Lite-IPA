"""Package the pinned upstream libraries for one deployment target."""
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
UPSTREAM = json.loads((ROOT / 'Native/Upstream.json').read_text())
RELEASE = UPSTREAM['release']
DEFAULT = ROOT.parent / f'Encore-Lite/encore-lite-{RELEASE}-official.deb'
DEB_SHA256 = UPSTREAM['deb_sha256']
GROUPS = {'standard': ('16', '17.0', '17.1', '17.2', '17.3'), 'ios15': ('15',)}
COMMON = ('EncoreApps16.dylib', 'libswift_errno.dylib', 'libswift_signal.dylib', 'libswift_stdio.dylib')
LEGACY = ('libswiftObservation.dylib', 'libswiftSynchronization.dylib', 'ImagePlayground', 'ContactProvider')


def write_components(path, items, variant):
    # Encore-Lite 0.7.1 grows the adjacent iOS 17 libraries to about 9 MiB.
    # A 16 MiB dictionary keeps the standard package within its 6 MiB budget; iOS 15 stays at 8 MiB.
    dictionary = (16 if variant == 'standard' else 8) << 20
    raw = io.BytesIO()
    with ZipFile(raw, 'w') as archive:
        for name in sorted(items, key=lambda n: (n.rsplit('/', 1)[-1], n)):
            entry = ZipInfo(name)
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, items[name], compress_type=ZIP_STORED)
    if not 0 < raw.tell() <= 64 << 20:
        raise ValueError(f'{path.name}: component ZIP size outside the supported range')
    filters = [{'id': lzma.FILTER_LZMA2, 'preset': 6, 'dict_size': dictionary}]
    payload = lzma.compress(raw.getvalue(), format=lzma.FORMAT_XZ, check=lzma.CHECK_CRC32, filters=filters)
    path.write_bytes(payload)
    return sha256(payload).hexdigest(), raw.tell()


def components(deb, keys):
    if sha256(deb.read_bytes()).hexdigest() != DEB_SHA256:
        raise ValueError(f'Expected the official {RELEASE} iphoneos-arm64 package')
    data = subprocess.check_output(['ar', '-p', str(deb), 'data.tar.xz'])
    # Only export-capable hosts. Read the larger multi-OS archive once in file order.
    wanted = {'./var/jb/Library/MobileSubstrate/DynamicLibraries/EncoreUIKit16.dylib':
              '16/libraries/EncoreUIKit16.dylib'} if '16' in keys else {}
    for key in keys:
        suffix = '' if key == '16' else key + '/'
        for item in COMMON + (LEGACY if key in ('15', '16') else ()):
            wanted[f'./var/jb/usr/lib/encore-lite/{suffix}{item}'] = f'{key}/libraries/{item}'
        for item in ('catalog.tsv', 'forced.txt', 'split-overlays.txt'):
            wanted[f'./var/jb/usr/share/encore-lite/{suffix}{item}'] = f'{key}/config/{item}'
    result = {}
    with tarfile.open(fileobj=io.BytesIO(data), mode='r|xz') as archive:
        for member in archive:
            if member.name in wanted and member.isfile():
                result[wanted.pop(member.name)] = archive.extractfile(member).read()
    if wanted:
        raise ValueError(f'Missing Encore-Lite components: {sorted(wanted.values())}')
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--deb', type=Path, default=DEFAULT)
    parser.add_argument('--variant', choices=GROUPS, default='standard')
    args = parser.parse_args()
    resources = ROOT / 'Resources'
    if not args.deb.is_file():
        parser.error(f'请用 --deb 指定 Encore-Lite {RELEASE} iphoneos-arm64 软件包')
    keys = GROUPS[args.variant]
    items = components(args.deb.resolve(), keys)
    resources.mkdir(exist_ok=True)
    with TemporaryDirectory(dir=ROOT) as temp:
        work = Path(temp)
        digest, size = write_components(work / 'Components.xz', items, args.variant)
        manifest = dict(package_version=RELEASE, component_keys=keys, components_hash=digest, archive_size=size)
        (work / 'Components.json').write_text(json.dumps(manifest, indent=2) + '\n')
        for name in ('Components.xz', 'Components.json'):
            (work / name).replace(resources / name)
    print('Components:', ', '.join(keys), 'files:', len(items))


if __name__ == '__main__':
    main()
