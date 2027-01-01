#!/usr/bin/env python3
"""Make a stand-in for the device library, which only exists for real iPhones.

It has every function, and none does anything but stop the app, so GlassStore can be
opened in the simulator as long as nothing is installed there.
"""
from pathlib import Path
import re
import shutil
import subprocess

LIBRARIES = Path(__file__).resolve().parents[1] / 'build' / 'DeviceLibraries'
REAL = LIBRARIES / 'IDevice.xcframework'


def run(*command: str) -> str:
    return subprocess.run(command, check=True, text=True, capture_output=True).stdout


headers = next(REAL.glob('*/Headers'))
archive = next(path for path in REAL.glob('*/*.a'))
names = set()
for line in run('xcrun', 'nm', '-gUj', str(archive)).splitlines():
    if re.fullmatch(r'_[a-z]\w+', line):
        names.add(line[1:])
declared = '\n'.join(path.read_text() for path in headers.rglob('*.h'))
names = sorted(name for name in names if re.search(rf'\b{name}\s*\(', declared))
assert len(names) > 100, names

work = LIBRARIES / 'simulator'
shutil.rmtree(work, ignore_errors=True)
work.mkdir(parents=True)
shutil.copytree(headers, work / 'Headers')
(work / 'stub.c').write_text('#include <stdlib.h>\n' + ''.join(f'void {name}(void) {{ abort(); }}\n' for name in names))
sdk = run('xcrun', '--sdk', 'iphonesimulator', '--show-sdk-path').strip()
run('xcrun', '--sdk', 'iphonesimulator', 'clang', '-target', 'arm64-apple-ios16.0-simulator', '-isysroot', sdk,
    '-fno-builtin', '-c', str(work / 'stub.c'), '-o', str(work / 'stub.o'))
library = work / archive.name
run('xcrun', 'ar', 'rcs', str(library), str(work / 'stub.o'))
both = work / 'IDevice.xcframework'
run('xcodebuild', '-create-xcframework', '-library', str(archive), '-headers', str(headers),
    '-library', str(library), '-headers', str(work / 'Headers'), '-output', str(both))
shutil.rmtree(REAL)
shutil.move(both, REAL)
print(f'{len(names)} functions')
