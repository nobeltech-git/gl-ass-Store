<p align="center"><img src="docs/img/logo.png" width="150" alt="GlassStore logo"></p>

<h1 align="center">GlassStore</h1>

<p align="center"><b>Install apps on your iPhone, right from your iPhone.</b><br>Signed with your own Apple ID. iOS 16 and later.</p>

<p align="center"><a href="https://github.com/nobeltech-git/gl-ass-Store/releases/latest"><b>Download</b></a> · <a href="https://github.com/nobeltech-git/gl-ass-Store/releases">All versions</a> · <a href="https://github.com/nobeltech-git/gl-ass-Store/archive/refs/heads/main.zip">Source code</a> · <a href="https://github.com/nobeltech-git/gl-ass-Store/issues">Report a problem</a></p>

<p align="center">
  <img src="docs/img/welcome-n-t.jpg" width="24%" alt="Setup">
  <img src="docs/img/home-n-t.jpg" width="24%" alt="Home">
  <img src="docs/img/glass-n-t.jpg" width="24%" alt="Sources with Liquid Glass">
  <img src="docs/img/flat-n-t.jpg" width="24%" alt="Sources without Liquid Glass">
</p>

## What it does

- **Install IPAs** from your files or from a source. GlassStore signs them on the phone with your Apple ID.
- **Sources built in.** Search for an app and tap Install. Any AltStore or SideStore source works too, and you can make your own.
- **Refresh** apps before they expire. Every app shows the time it has left, and GlassStore can remind you the day before.
- **Updates.** GlassStore tells you when a new version of itself is out. Your other apps show an Update button when a source has a newer version.
- **Liquid Glass, or not.** One switch changes the whole look.
- **Use your own certificate** to sign an IPA and export it.

## Get started

You need an iPhone with iOS 16 or later, an Apple ID (a free one works) and Wi-Fi.

1. **Download** GlassStore.ipa from the [newest release](https://github.com/nobeltech-git/gl-ass-Store/releases/latest), under Assets.
2. **Install it the first time** with a sideloading tool you already have, such as SideStore or AltStore.
3. **Open GlassStore** and follow the setup:
   - **VPN:** turn on LocalDevVPN, or use WireGuard (beta).
   - **Pairing:** on iOS 27 you can pair right on the iPhone. On older versions, import a pairing file made on a computer with GlassStore Pairing Helper, idevice_pair or iloader.
   - **Apple ID:** sign in and pick your team.

After that, GlassStore refreshes and updates itself.

### Example: install PPSSPP

1. Turn on your VPN and open **Sources**.
2. Find **PPSSPP** and tap **Install**.
3. Wait for "PPSSPP is ready", then open it from your Home Screen.

## Good to know

- Apps signed with a free Apple ID last **7 days**. Tap **Refresh** before then. Apple allows 3 of them at a time, and GlassStore counts as one.
- The VPN has to be on when you install or refresh. It only leads back to your iPhone, so your internet traffic does not go through it.
- Your password goes only to Apple's sign-in and is not saved. Apple can flag accounts used for sideloading, so **use an Apple ID you can afford to lose**.
- A pairing file holds private keys. Do not share it.
- GlassStore may not work on every iPhone.

## Source code

GlassStore is open source under the [MIT License](LICENSE). You can read it, change it and share your own version, as long as you keep the license text with it.

**[Download the source code (.zip)](https://github.com/nobeltech-git/gl-ass-Store/archive/refs/heads/main.zip)**, or clone it:

```sh
git clone https://github.com/nobeltech-git/gl-ass-Store.git
```

## Build it yourself

You need a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
python3 scripts/prepare-device-libraries.py
xcodegen generate
open GlassStore.xcodeproj
```

Pick your team under **Signing & Capabilities** and run it on an iPhone. More in [BUILD.md](BUILD.md).

The website is in [`docs`](docs).

## Credits

Made by **Nobel Tech** with [Claude](https://claude.com/claude-code), Anthropic's AI, which helped write the app and the website.

Built with idevice, Zsign, OpenSSL and ZIPFoundation. The Apple sign-in follows [BariStore](https://github.com/barismd/BariStore). They keep their own licenses, which are all in [THIRD_PARTY_LICENSES.txt](GlassStore/Resources/THIRD_PARTY_LICENSES.txt). The website uses three.js and Mona Sans.

The MIT License covers the code, not the GlassStore name and logo or other companies' trademarks.

GlassStore is not made or approved by Apple. Only install apps you are allowed to use.
