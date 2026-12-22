#!/usr/bin/env python3
"""Package an app with owner-writable files so installers can re-sign it."""
import argparse
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile


def package(app: Path, output: Path) -> None:
    app = app.resolve()
    output = output.resolve()
    if not app.is_dir() or app.suffix != '.app':
        raise ValueError(f'Expected an application bundle: {app}')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='glassstore-package-', dir=output.parent) as temporary:
        stage = Path(temporary)
        staged_app = stage / 'Payload' / app.name
        shutil.copytree(app, staged_app, symlinks=True)
        # SwiftPM binary frameworks may arrive as 0555/0444. Re-signers open
        # their executables for writing after extraction. Preserve execute bits
        # and symlinks, adding read/write access only for the file's owner.
        for root, directories, files in os.walk(staged_app, followlinks=False):
            for path in [Path(root), *(Path(root) / name for name in files + directories)]:
                if path.is_symlink():
                    continue
                mode = stat.S_IMODE(path.stat().st_mode) | stat.S_IRUSR | stat.S_IWUSR
                if path.is_dir():
                    mode |= stat.S_IXUSR
                path.chmod(mode)
        archive = stage / 'app.ipa'
        subprocess.run(['/usr/bin/zip', '-qry', str(archive), 'Payload'], cwd=stage, check=True)
        os.replace(archive, output)
    print(output)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    package(args.app, args.output)
