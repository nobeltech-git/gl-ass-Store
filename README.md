# GlassStore 0.2

A Liquid Glass, AltStore-compatible app store for **iOS 26 / 27**, built entirely on
GitHub Actions. Two tabs: **Home** and **Settings**.

### Local signing, exports and discovery

- **Apple ID signing:** sign in under Settings → Apple ID, including 2FA, then
  open **Apple ID signing**, select your developer team and confirm the hardware
  UDID. Tap **Set up Apple ID signing** to request a development certificate and
  register the device. Only the CSR is uploaded; the private key stays in the
  Keychain. Existing certificates are not automatically revoked.
- **Settings → Local IPA signing:** choose **Apple ID** or **Imported certificate**.
  The latter accepts your own `.p12` (including its private key), password and
  matching `.mobileprovision`. Credentials live in the device Keychain.
- Choose an IPA in that screen, or select a signing method on an app detail page.
  **Export signed IPA** opens the share sheet, including Save to Files. Exports
  are cached for seven days and may be evicted by iOS earlier.
- Apple ID signing reuses its retained certificate, registers an app-specific
  bundle ID (`<original>.gs.<team-id>`) and downloads a matching profile. A pending
  key/CSR and any issued response are kept for recovery after failures. Certificate
  quotas are reported without deleting other tools' certificates.
- Signing does **not** install the result. Use a compatible installer. Profiles
  must match the app's bundle identifier, certificate, capabilities and target
  device. Special capabilities may need additional support; extensions/nested
  apps currently need SideStore or AltStore because they need separate profiles.
- **Settings → Pairing record → Export pairing file** exports the original
  imported bytes, including optional fields, as `.mobiledevicepairing`. Treat this
  file as a secret: it contains private keys and device-pairing credentials.
- Light/dark backgrounds follow the device appearance automatically. Credits in
  Settings include Kyrri and Nobel Tech with bundled GitHub avatars and links.
- Recommended sources are opt-in: Orbyte (`https://as.orbyte.fun/source.json`),
  AltStore, UTM, DolphiniOS and Provenance. Publisher feeds were checked in
  December 2026. Orbyte feeds without `identifier` and legacy source version
  fields are supported. Other recommendations come from the
  [AltStore source list](https://faq.altstore.io/altstore-classic/trusted-sources).

> Read [What is real](#what-is-real) before installing. Two things work with no
> certificate at all (browsing + LiveContainer hand-off). Apple ID sign-in now uses
> Apple's Grand Slam SRP flow (the old `idmsa` web sign-in endpoint was retired by
> Apple and returned HTTP 503); it is implemented but still unverified on a real
> Apple ID.

---

## What is real

| Area | State | How |
| --- | --- | --- |
| Liquid Glass UI (glass cards/buttons/tab bar, mesh backdrop) | ✅ | iOS 26 APIs, compiled when the runner has Xcode 26+ |
| Add/remove/refresh sources, persistence | ✅ | AltStore `apps.json` parser |
| Home: app list with **status** (Installed / Update X / version) | ✅ | `LSApplicationWorkspace` via objc runtime, version comparison |
| **Refresh all** and **refresh one app** | ✅ | Toolbar button, pull-to-refresh, swipe right on a row, context menu |
| Detect LiveContainer / SideStore / AltStore | ✅ | URL schemes (`LSApplicationQueriesSchemes`) + installed bundle IDs |
| **Install via LiveContainer** (no certificate) | ✅ | `livecontainer://install?url=<ipa>` |
| **Install via SideStore / AltStore** (they sign with your Apple ID) | ✅ | `sidestore://install?url=<ipa>`, `altstore://install?url=<ipa>` |
| Download in Safari | ✅ | opens the `.ipa` URL |
| **Anisette client** | ✅ | fetches `X-Apple-I-MD*` headers from a configurable server |
| **Pairing record import** (paste XML or pick `.mobiledevicepairing`) | ✅ | plist validation + Keychain |
| **Device UDID** | ✅ | MobileGestalt `UniqueDeviceID` |
| **Apple ID sign-in + 2FA + teams** | ⚠️ implemented, untested on a real account | Grand Slam SRP (`gsa.apple.com`) → 2FA verify → encrypted app token → teams |
| **Apple ID provisioning** | ⚠️ implemented; tested with mocked Apple responses | CSR/certificate, device registration, app ID, profile download, Keychain recovery; real-account validation still needed |
| **Local dev tunnel** | ⚠️ plumbing only | `NETunnelProviderManager` wrapper; needs the Network Extension target + `packet-tunnel-provider` entitlement |
| Sign and export an IPA locally | ✅ implemented | Zsign + Apple ID provisioning or imported `.p12`/profile; real-device validation still needed |
| Install directly through `installd` | ❌ | use a compatible installer after exporting, or the existing hand-off |

### Provisioning and installation limitations

- A loopback tunnel is an **app extension** that needs
  `com.apple.developer.networking.networkextension` = `packet-tunnel-provider`.
  Free Apple IDs cannot sign that entitlement. SideStore ships its app signed with it.
  `TunnelManager` already loads/creates `NETunnelProviderManager` profiles and
  starts/stops them; add the extension target and it goes live with no UI changes.
- Apple ID provisioning uses private developer-service endpoints. Apple can
  change them or enforce account, device, certificate and app-ID quotas. Free
  profiles expire quickly; sign again to obtain an updated profile. Session
  expiration requires signing in again. This flow has not been exercised on a
  live account. Direct installation still needs a functioning device transport.
- The developer-request shapes are checked against the public
  [AltSign developer client](https://github.com/rileytestut/AltSign/blob/master/AltSign/Apple%20API/ALTAppleAPI.m).
  No Apple credentials or certificates are included in this repository.

### Apple ID sign-in caveat

The legacy `idmsa.apple.com/appleauth/auth/signin` endpoint now answers with an
Apple HTML **HTTP 503** for everyone, so the app no longer uses it.

`AppleIDClient.swift` implements the Xcode-style flow instead, the same protocol
SideStore, SideSign and AltStore use:

1. **SRP-6a** at `https://gsa.apple.com/grandslam/GsService2`: `init` with the
   anisette headers in `cpd`, solve the 2048-bit SRP challenge (`s2k`/`s2k_fo` +
   PBKDF2-HMAC-SHA256), send `complete` with `M1`, verify Apple's `M2`.
2. Decrypt `spd` (AES-128-CBC, keys derived from the SRP session key) to read
   `dsid`, `GsIdmsToken` and the app-token keys.
3. If Apple asks, deliver and verify a 2FA code: trusted-device push/validate or
   SMS/voice code, then run the SRP handshake again.
4. Request the encrypted Xcode app token (`et`), decrypt it with AES-GCM, and
   fetch teams from `developerservices2.apple.com`.

`SRP.swift` contains the supporting math and crypto: a small `BigUInt`,
Montgomery modular multiplication/exponentiation for the 2048-bit group, the SRP
client, and wrappers over CryptoKit/CommonCrypto (SHA-256, HMAC, PBKDF2,
AES-CBC, AES-GCM).

This still talks to Apple's **private** endpoints and relies on a public
**anisette** server for the machine headers. Apple can change the protocol or
reject an anisette server at any time, and this flow has not been verified on a
real Apple ID yet. If Apple says the anisette/IDMS/SRP data was rejected, try a
different anisette server in Settings. Use an Apple ID you can afford to lose;
your password is kept only in memory while a 2FA code is pending.

---

## Runner note (`macos-15-intel` vs `macos-15`)

The workflow runs on **`macos-15-intel`** because the arm64 `macos-15` pool queues long and
has half the RAM (exit 137 = SIGTERM/OOM). The image currently ships **Xcode 26.3 /
iOS 26.2 SDK**, so the build uses the full Liquid Glass path with
`IPHONEOS_DEPLOYMENT_TARGET=26.0`. If a runner only has Xcode 16, the code falls back via
`#if compiler(>=6.2)` to the frosted UI and target 18.0.

---

## Build & install

1. Put this folder's contents in the repo (GitHub Desktop handles `.github`; the web
   uploader ignores dot-folders).
2. Push to `main` → **Actions → Build GlassStore** → artifact **`GlassStore-unsigned-ipa`**.
3. Unzip, then install `GlassStore-unsigned.ipa` with SideStore / AltStore / Sideloadly.
4. First launch: **Settings → Sources → Add source** (e.g. `https://apps.altstore.io`).
   Home fills up. Tap an app → choose **Install** target (LiveContainer first if present).
5. To let the app sign in: Settings → Anisette → check server → Apple ID → sign in → 2FA.
   Pairing: run `jitterbugpair` on a computer, then Settings → Pairing record → import file.

---

## Layout

```
project.yml                     XcodeGen spec (Info.plist generated, incl. URL schemes)
Config/GlassStore.entitlements
GlassStore/
  GlassStoreApp.swift
  StoreModel.swift              @MainActor @Observable state, auth, pairing, refresh
  Models/StoreModels.swift      source JSON + StoreApp.sourceURL
  Services/
    SourceLoader.swift          AltStore apps.json fetch/validate
    AppleIDClient.swift         Grand Slam SRP sign-in, 2FA, app token, teams
    SRP.swift                   BigUInt, Montgomery math, SRP-6a client, crypto
    AnisetteClient.swift        X-Apple-I-MD* headers
    PairingStore.swift          pairing plist validate + Keychain
    Keychain.swift
    DeviceInfo.swift            MobileGestalt UDID
    AppInventory.swift          LSApplicationWorkspace installed apps + versions
    InstallRouter.swift         LiveContainer / SideStore / AltStore / Safari hand-off
    TunnelManager.swift         NETunnelProviderManager wrapper
  Design/GlassStyle.swift
  Views/                        Root, Home, AppDetail, Settings, AppleID, Pairing,
                                Sources, AppIcon
.github/workflows/build.yml     macos-15-intel → unsigned .ipa
```

## Local development and tests

Requires Xcode with an iOS SDK and XcodeGen (`brew install xcodegen`). Select
Xcode via `DEVELOPER_DIR` if command line tools are currently selected.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 scripts/generate-test-fixtures.py
xcodegen generate
xcodebuild -project GlassStore.xcodeproj -scheme GlassStore \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
```

Use an installed simulator name on your Mac. Tests generate a synthetic,
self-signed identity valid for two days; it is never suitable for installing apps
on a real device. They exercise signing failure handling, profile embedding,
certificate/profile validation, unsafe archive rejection, source compatibility
and pairing export. Apple provisioning tests use an in-memory server and exercise
certificate recovery/reuse, app/device registration, profile matching, quota
failures, and CSR/PKCS#12 interoperability with iOS Security. Successful live
Apple ID provisioning, certificate signing and device installation must
still be tested with a genuine supported Apple-issued identity and profile.
Zsign is vendored at a pinned upstream revision with a provisioning-file packaging
fix documented in `Vendor/Zsign/UPSTREAM.md`. ZIPFoundation and OpenSSL are pinned
to releases in `project.yml`.
Their license notices are bundled and accessible from Credits.

Package unsigned builds with `python3 scripts/package-ipa.py path/to/GlassStore.app
GlassStore-unsigned.ipa` (on one line). This preserves executable bits and makes
bundled files owner-writable, including SwiftPM's otherwise read-only OpenSSL
binary, so sideloaders can re-sign the extracted app.

## Safety

- Sideloading violates App Store rules, not the law — but this app uses private APIs and
  can never ship there.
- Use an Apple ID you can afford to lose; automated signing abuse gets accounts flagged.
- Treat sources as untrusted. Check publishers and download URLs before signing
  an app with your certificate.
