# Build GlassStore (iOS 16.4)

This is the **correct** way to produce the Xcode project. Do not use hand-edited `.pbxproj` files.

## Requirements
- Mac with Xcode installed
- Homebrew
- Python 3

```sh
brew install xcodegen
```

## Steps (run in this folder)

```sh
# 1. Download the idevice native framework (required)
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 scripts/prepare-device-libraries.py

# 2. Generate the Xcode project from project.yml
xcodegen generate

# 3. Open it
open GlassStore.xcodeproj
```

Then in Xcode:
1. Select the **GlassStore** target → Signing & Capabilities → choose your Team
2. Build for a real device (arm64)

## What this sets up automatically
- Deployment target **iOS 16.4**
- Local package: `Vendor/Zsign`
- Remote packages: ZIPFoundation 0.9.20, OpenSSL 3.6.5000
- Framework: `build/DeviceLibraries/IDevice.xcframework` (not embedded)
- Entitlements, Info.plist, assets, all sources under `GlassStoreAI/`

## If packages fail to resolve
```sh
# From the project directory after xcodegen
xcodebuild -resolvePackageDependencies -project GlassStore.xcodeproj
```
Then reopen the project.

## Optional: run tests / package IPA
```sh
python3 scripts/generate-test-fixtures.py
xcodebuild -project GlassStore.xcodeproj -scheme GlassStore \
  -destination 'platform=iOS,name=YOUR_DEVICE' build

# After a successful build:
python3 scripts/package-ipa.py path/to/GlassStore.app GlassStore-unsigned.ipa
```

## Known constraint
The pinned idevice SDK (v0.1.68) was built against a newer iOS SDK.  
The app target is 16.4 as requested, but some on-device install features may require a recent Xcode and may not run on very old iOS versions.
