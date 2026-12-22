# GlassStore 0.2

A Liquid Glass, AltStore-compatible app store for **iOS 26 / 27**, built entirely on
GitHub Actions. Two tabs: **Home** and **Settings**.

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
| **Local dev tunnel** | ⚠️ plumbing only | `NETunnelProviderManager` wrapper; needs the Network Extension target + `packet-tunnel-provider` entitlement |
| Signing an IPA yourself / installing through `installd` | ❌ | that is what SideStore/AltStore do for you in the hand-off above |

### Why the tunnel and self-signing are marked ⚠️ / ❌

- A loopback tunnel is an **app extension** that needs
  `com.apple.developer.networking.networkextension` = `packet-tunnel-provider`.
  Free Apple IDs cannot sign that entitlement. SideStore ships its app signed with it.
  `TunnelManager` already loads/creates `NETunnelProviderManager` profiles and
  starts/stops them; add the extension target and it goes live with no UI changes.
- A real signer needs: certificate request + device registration (`developerservices2`),
  stitched-entitlement re-signing with a patched `ldid`, then upload over the tunnel.
  Until then GlassStore hands the same `.ipa` to SideStore/AltStore, which do exactly that.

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

## Safety

- Sideloading violates App Store rules, not the law — but this app uses private APIs and
  can never ship there.
- Use an Apple ID you can afford to lose; automated signing abuse gets accounts flagged.
- Treat every source as untrusted: GlassStore only parses its JSON and opens its URLs.
