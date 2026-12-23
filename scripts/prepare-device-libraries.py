#!/usr/bin/env python3
"""Fetch the pinned idevice SDK used for on-device installation."""
from __future__ import annotations
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import zipfile

VERSION = '0.1.68'
CHECKSUM = '657af7523e9555af0d77231179fc492162391ee0f3c6952421a57f7a059a9bd7'
ROOT = Path(__file__).resolve().parents[1]
DESTINATION = ROOT / 'build' / 'DeviceLibraries'
URL = 'https://github.com/nobeltech-git/gl-ass-Store/releases/download/idevice-ios16-v0.1.68/idevice-xcframework-ios16-v0.1.68.zip'


def prepare(archive: Path | None) -> None:
    marker = DESTINATION / 'version.txt'
    if marker.exists() and marker.read_text() == CHECKSUM:
        print(f'idevice {VERSION} is ready')
        return
    if archive is None:
        archive = ROOT / 'build' / 'downloads' / f'idevice-{VERSION}.zip'
        archive.parent.mkdir(parents=True, exist_ok=True)
        if not archive.exists():
            subprocess.run(['curl', '-fL', '--retry', '3', URL, '-o', str(archive)], check=True)
    with archive.open('rb') as handle:
        hasher = hashlib.sha256()
        for chunk in iter(lambda: handle.read(1024 * 1024), b''):
            hasher.update(chunk)
        digest = hasher.hexdigest()
    if digest != CHECKSUM:
        raise ValueError(f'idevice SDK checksum mismatch: {archive}; remove it and retry')
    DESTINATION.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive) as source:
        for item in source.infolist():
            if not item.filename.startswith('swift/IDevice.xcframework/'):
                continue
            relative = Path(item.filename).relative_to('swift')
            if '..' in relative.parts:
                raise ValueError('Unsafe SDK archive path')
            destination = DESTINATION / relative
            if item.is_dir():
                destination.mkdir(parents=True, exist_ok=True)
            else:
                destination.parent.mkdir(parents=True, exist_ok=True)
                with source.open(item) as src, destination.open('wb') as dst:
                    shutil.copyfileobj(src, dst)
    marker.write_text(CHECKSUM)
    print(f'Prepared idevice {VERSION} in {DESTINATION}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive', type=Path, help='Use an already-downloaded SDK ZIP')
    prepare(parser.parse_args().archive)
