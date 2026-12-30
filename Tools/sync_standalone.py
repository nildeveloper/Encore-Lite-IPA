"""Copy or verify the unmodified, file-only upstream fragments used by the mobile exporter."""
import argparse
from hashlib import sha256
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / 'Native/Official'


def sources(repo, revision):
    def content(path):
        return subprocess.check_output(['git', '-C', repo, 'show', revision + ':' + path])

    for name in ['System.h', 'ios15/system.h', 'ios16/system.h', 'ios17/system.h']:
        yield name, content('tweak/' + name)
    yield 'SystemVersion.h', content('shims/common/SystemVersion.h')
    source = content('tweak/patcher/main.mm').decode()
    sections = [
        ('static NSArray<NSString *> *filesBelow(', 'static NSString *sha256('),
        ('static NSArray<NSString *> *widgetExtensions(', 'struct Signing {'),
        ('static void lowerMinimum(', '// `copy`: a decrypted copy'),
    ]
    lines = ['// From Encore-Lite/tweak/patcher/main.mm. See Tools/sync_standalone.py.']
    for first, last in sections:
        start = source.index(first)
        lines.append(source[start:source.index(last, start)].rstrip())
    yield 'Bundle.inc', ('\n\n'.join(lines) + '\n').encode()


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument('--repo', type=Path, default=ROOT.parent / 'Encore-Lite')
    args.add_argument('--write', action='store_true', help='Update vendored files after reviewing the upstream diff')
    opts = args.parse_args()
    upstream = json.loads((ROOT / 'Native/Upstream.json').read_text())
    for name, digest in upstream['upstream_core_sha256'].items():
        path = upstream['core_source'] + '/' + name
        data = subprocess.check_output(['git', '-C', opts.repo, 'show', upstream['revision'] + ':' + path])
        if sha256(data).hexdigest() != digest:
            raise SystemExit('Check upstream core manifest for ' + name)
    for name, data in sources(opts.repo, upstream['revision']):
        if sha256(data).hexdigest() != upstream['official_sha256'][name]:
            raise SystemExit('Check upstream manifest for ' + name)
        path = DEST / name
        if opts.write:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        elif not path.is_file() or data != path.read_bytes():
            raise SystemExit('Review upstream changes in ' + name)
        print(('Updated' if opts.write else 'Match'), name)


if __name__ == '__main__':
    main()
