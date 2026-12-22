#!/usr/bin/env python3
"""Build the one-time Mac pairing helper with pinned idevice binaries."""
import hashlib
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build'
APP = BUILD / 'GlassStore Pairing Helper.app'
RELEASE = 'https://github.com/jkcoxson/idevice/releases/download/v0.1.68'
TOOLS = {
    'arm64': ('arm', 'fc4c2a74a3d2899bc33a7c2ed42d367e843b9dd6854bb3b1b257274b1ce712fa'),
    'x86_64': ('intel', 'ba27ffd646a06ac411e185607343a8e8da437d1fa52a24a2d7c6411d4d8d1447'),
}

resources = APP / 'Contents' / 'Resources'
resources.mkdir(parents=True, exist_ok=True)
for architecture, (name, checksum) in TOOLS.items():
    archive = BUILD / 'downloads' / f'idevice-tools-{architecture}.zip'
    archive.parent.mkdir(parents=True, exist_ok=True)
    if not archive.exists():
        subprocess.run(['curl', '-fL', '--retry', '3', f'{RELEASE}/idevice-tools-macos-{name}-v0.1.68.zip', '-o', str(archive)], check=True)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != checksum:
        raise ValueError(f'Checksum mismatch: {archive}')
    with zipfile.ZipFile(archive) as source:
        for tool in ['idevice-tools', 'idevice_id']:
            output = resources / f'{tool}-{architecture}'
            output.write_bytes(source.read(tool))
            output.chmod(0o755)
binary = APP / 'Contents' / 'MacOS' / 'GlassStorePairingHelper'
binary.parent.mkdir(parents=True, exist_ok=True)
parts = []
for architecture in TOOLS:
    part = BUILD / f'PairingHelper-{architecture}'
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', '-O', '-target', f'{architecture}-apple-macos13.0',
        str(ROOT / 'PairingHelper/GlassStorePairingHelper.swift'), '-o', str(part)], check=True)
    parts.append(str(part))
subprocess.run(['xcrun', 'lipo', '-create', *parts, '-output', str(binary)], check=True)
(APP / 'Contents' / 'Info.plist').write_bytes(plistlib.dumps({
    'CFBundleExecutable': binary.name, 'CFBundleIdentifier': 'com.kyrri.GlassStorePairingHelper',
    'CFBundleName': 'GlassStore Pairing Helper', 'CFBundlePackageType': 'APPL',
    'CFBundleShortVersionString': '1.0', 'CFBundleVersion': '1',
    'LSMinimumSystemVersion': '13.0', 'NSHighResolutionCapable': True,
}))
shutil.copyfile(ROOT / 'GlassStore/Resources/THIRD_PARTY_LICENSES.txt', resources / 'THIRD_PARTY_LICENSES.txt')
subprocess.run(['codesign', '--force', '--deep', '--sign', '-', str(APP)], check=True)
archive = BUILD / 'GlassStore-Pairing-Helper.zip'
if archive.exists(): archive.unlink()
subprocess.run(['/usr/bin/ditto', '-c', '-k', '--keepParent', str(APP), str(archive)], check=True)
print(archive)
