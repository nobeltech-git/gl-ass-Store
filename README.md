# GlassStore 0.3

An AltStore-compatible store for **iOS 26.5 / 27 and later**, with device-following
light/dark themes and local Apple ID signing. Routine installs and refreshes run
on the iPhone using remote pairing and a local VPN. A Mac helper performs the
one-time USB pairing setup.

## Set up on-device installation

1. Install the unsigned GlassStore IPA using your usual desktop sideloader. Use
   the same Apple ID later when refreshing GlassStore itself.
2. Connect your unlocked iPhone to your Mac over USB and trust the Mac in Finder.
   Open **GlassStore Pairing Helper**, choose the device, and create its remote
   pairing file. AirDrop the file to the iPhone. The helper is no longer needed
   for routine installation after setup.
3. In GlassStore, open **Settings → On-device installation**. Sign in with your
   Apple ID and complete 2FA, then import the remote pairing file. A single team
   is selected automatically; accounts with multiple teams must select one.
4. Enable an existing [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) installation, then
   use **Check device connection**. It reads the hardware UDID from the paired
   device. Enable Developer Mode and trust the signing certificate in iOS Settings
   if requested by iOS.
5. Add a recommended source and tap **Install** with **GlassStore · Apple ID**
   selected. GlassStore downloads the app, provisions its identifier/profile,
   signs locally, sends it through AFC, and waits for the device installer to
   report success.
6. **Home → My apps** shows installed versions and signing expiration dates.
   **Refresh** re-signs/reinstalls the retained original version. **Refresh
   GlassStore** updates the store itself; iOS may close it during the update.

The local connection defaults to `10.7.0.1:49152`, matching LocalDevVPN. Advanced
settings accept private/loopback IPv4 addresses only. The actual connected UDID
must match the signing target before an installation is sent.

## Signing and refresh behavior

- Certificates and pending CSR/private keys are retained in the device Keychain.
  Only the CSR is uploaded to Apple. A retry can recover a previously issued
  certificate; other tools' certificates are never automatically revoked.
- Source/local app identifiers become `<original>.gs.<team-id>`. Subsequent
  refreshes retain that identity. Self-refresh preserves GlassStore's currently
  installed identifier so its container and Keychain remain accessible.
- Provisioning validates certificate/key correspondence, profile expiration,
  bundle ID, team and target device. Apple ID passwords are not persisted.
- Original IPAs are retained in Application Support, excluded from backups, for
  refresh without upgrading the app. A managed-app entry is written only after
  installation succeeds. Errors do not advance its recorded expiration date.
- iOS background refresh opportunistically attempts renewal for apps expiring
  within 24 hours, then GlassStore itself. iOS controls scheduling; the local VPN
  must remain available, and opening GlassStore before expiry may be necessary.
- Existing LiveContainer, SideStore, AltStore and Safari hand-offs remain
  available. Advanced **Local IPA signing** can still import a `.p12`/profile
  and export signed IPAs separately.

## Pairing, credits and sources

Remote pairing records use `identifier`, `private_key` and `public_key`; the
public/private keys are validated before storage. The helper includes the device
UDID as metadata. Updated remote-session credentials are merged back into the
Keychain without discarding custom metadata. Legacy lockdown pairing records
remain importable/exportable, but do not establish the modern install transport.
**Pairing → Export pairing file** exports the current private record. Keep it
private: it contains device-access credentials.

Credits include **Kyrri (@KyrKatMeow)** and **Nobel Tech (@nobeltech-git)** with
bundled GitHub avatars. Recommended sources are opt-in: **Orbyte**, AltStore,
UTM, DolphiniOS and Provenance. Feeds without `identifier`, including Orbyte, and
legacy app-version fields are supported.

## Current limits and verification

- LocalDevVPN's upstream project reports its removal from the App Store. Existing
  users may restore it from purchase history. The on-device route requires an
  available compatible local VPN; a new free-account setup cannot obtain that
  capability merely by signing a VPN extension with GlassStore.
- Live Apple ID sign-in, provisioning and successful installation on physical
  hardware still need validation. Simulator tests exercise request shapes,
  key/CSR/PKCS#12 interoperability, profile matching, quota/recovery paths,
  remote-pair validation, metadata, managed-cache updates and error handling.
  A synthetic identity is not treated as a successful Apple code signature.
- Apps containing extensions/nested apps need separate provisioning profiles and
  are currently rejected. Some special capabilities need additional support.
- Apple's free-account certificate, app-ID, active-app and expiration limits
  apply. Expired sessions require signing in again. Account quotas are reported
  as errors. Private developer endpoints can change.
- The pinned idevice SDK's native objects target iOS 26.5+, which is the minimum
  for this release. The Mac pairing helper requires macOS 13+ and supports both
  Apple Silicon and Intel.

Developer requests are checked against the public
[AltSign developer client](https://github.com/rileytestut/AltSign/blob/master/AltSign/Apple%20API/ALTAppleAPI.m).
Device transport uses [idevice](https://github.com/jkcoxson/idevice) v0.1.68's
remote-pairing, AFC and installation-proxy APIs without altering their protocols.
Recommended publisher URLs were checked in December 2026 against their feeds and
[AltStore's source list](https://faq.altstore.io/altstore-classic/trusted-sources).

## Build and test

Requires Xcode with iOS 26.5+ SDK, Python 3 and XcodeGen (`brew install xcodegen`).
The native SDK is downloaded from its pinned upstream release and SHA-256 checked;
large binary libraries are kept under the ignored `build/` directory.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 scripts/prepare-device-libraries.py
python3 scripts/generate-test-fixtures.py
xcodegen generate
xcodebuild -project GlassStore.xcodeproj -scheme GlassStore \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
python3 scripts/build-pairing-helper.py
```

Use an installed iOS 26.5+ Simulator name. Synthetic test credentials expire after
2 days and are ignored by Git; regenerate them before testing. No genuine Apple
credentials, private pairing files or development identities are included.

Package a release app with:

```sh
python3 scripts/package-ipa.py path/to/GlassStore.app GlassStore-unsigned.ipa
```

The packager preserves executable bits and makes bundled files owner-writable so
external sideloaders can re-sign frameworks such as OpenSSL. GitHub Actions uses
GitHub's [`xcode-27` image](https://github.com/actions/runner-images/issues/15397)
and produces the unsigned IPA plus the one-time Mac pairing-helper ZIP.

Zsign's pinned source and the local integration fixes are described in
[Vendor/Zsign/UPSTREAM.md](Vendor/Zsign/UPSTREAM.md). ZIPFoundation, OpenSSL and
idevice are version-pinned; license notices are bundled under Credits.
