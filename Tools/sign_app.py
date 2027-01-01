"""Set the app's document handoff identity on ad hoc distributions only."""
from pathlib import Path
import plistlib
import subprocess
import sys
from tempfile import TemporaryDirectory


def sign(app):
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    team = 'TROLLTROLL'
    # Bind the picker to this bundle instead of leaving a wildcard App ID.
    identity = {'application-identifier': team + '.' + info['CFBundleIdentifier'],
                'com.apple.developer.team-identifier': team}
    with TemporaryDirectory() as temp:
        entitlements = Path(temp) / 'EncoreIPA.entitlements'
        entitlements.write_bytes(plistlib.dumps(identity))
        subprocess.run(['codesign', '--force', '--sign', '-', '--timestamp=none',
                        '--entitlements', entitlements, '--generate-entitlement-der', app], check=True)


if __name__ == '__main__':
    sign(Path(sys.argv[1]))
