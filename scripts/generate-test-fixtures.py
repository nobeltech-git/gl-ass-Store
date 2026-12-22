#!/usr/bin/env python3
"""Generate synthetic signing assets for tests. Never use these to distribute apps."""
import datetime
import plistlib
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
fixtures = root / 'Tests' / 'Fixtures'
fixtures.mkdir(parents=True, exist_ok=True)

def run(*args):
    subprocess.run(args, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)

with tempfile.TemporaryDirectory(prefix='glassstore-tests-') as temporary:
    work = Path(temporary)
    key, cert, der = [work / name for name in ['key.pem', 'cert.pem', 'cert.der']]
    run('openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2',
        '-keyout', str(key), '-out', str(cert), '-subj', '/CN=GlassStore Synthetic Test Identity/OU=TESTTEAM01')
    run('openssl', 'x509', '-in', str(cert), '-outform', 'DER', '-out', str(der))
    (fixtures / 'synthetic.key.pem').write_bytes(key.read_bytes())
    (fixtures / 'synthetic.cer').write_bytes(der.read_bytes())
    run('openssl', 'pkcs12', '-export', '-inkey', str(key), '-in', str(cert),
        '-out', str(fixtures / 'synthetic.p12'), '-passout', 'pass:glassstore-tests')
    metadata = {
        'Name': 'GlassStore Synthetic Test Profile',
        'UUID': '00000000-0000-0000-0000-000000000001',
        'TeamIdentifier': ['TESTTEAM01'],
        'ApplicationIdentifierPrefix': ['TESTTEAM01'],
        'CreationDate': datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
        'ExpirationDate': (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=2)).replace(tzinfo=None),
        'DeveloperCertificates': [der.read_bytes()],
        'ProvisionedDevices': ['00008030-0000000000000001'],
        'Entitlements': {
            'application-identifier': 'TESTTEAM01.com.glassstore.fixture',
            'com.apple.developer.team-identifier': 'TESTTEAM01',
            'get-task-allow': True,
            'keychain-access-groups': ['TESTTEAM01.com.glassstore.fixture'],
        },
    }
    profile = work / 'profile.plist'
    profile.write_bytes(plistlib.dumps(metadata))
    run('openssl', 'smime', '-sign', '-nodetach', '-binary', '-in', str(profile),
        '-signer', str(cert), '-inkey', str(key), '-outform', 'DER',
        '-out', str(fixtures / 'synthetic.mobileprovision'))
    metadata['Entitlements']['application-identifier'] = 'TESTTEAM01.com.glassstore.fixture.gs.testteam01'
    metadata['Entitlements']['keychain-access-groups'] = ['TESTTEAM01.com.glassstore.fixture.gs.testteam01']
    profile.write_bytes(plistlib.dumps(metadata))
    run('openssl', 'smime', '-sign', '-nodetach', '-binary', '-in', str(profile),
        '-signer', str(cert), '-inkey', str(key), '-outform', 'DER',
        '-out', str(fixtures / 'synthetic.apple.mobileprovision'))
    source = work / 'main.c'
    source.write_text('int main(void) { return 0; }\n')
    sdk = subprocess.check_output(['xcrun', '--sdk', 'iphonesimulator', '--show-sdk-path'], text=True).strip()
    run('xcrun', '--sdk', 'iphonesimulator', 'clang', '-target', 'arm64-apple-ios18.0-simulator',
        '-isysroot', sdk, str(source), '-o', str(fixtures / 'FixtureExecutable'))
print('Generated synthetic test fixtures (expire in two days).')
