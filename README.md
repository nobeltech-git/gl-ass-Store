# GlassStore AI – Ready Xcode Project (iOS 16.4)

Open **GlassStore.xcodeproj** in Xcode.

## What is already included
- All app sources (`GlassStoreAI/`)
- Info.plist + entitlements
- Local package: `Vendor/Zsign`
- Remote packages: OpenSSL 3.6.5000, ZIPFoundation 0.9.20
- `IDevice.xcframework` (ios-arm64 only) under `build/DeviceLibraries/`
- System libs: Security, SystemConfiguration, libresolv, libiconv, libz
- Deployment target: **iOS 16.4**

## Steps
1. Open `GlassStore.xcodeproj`
2. Wait for packages to resolve (Zsign, OpenSSL, ZIPFoundation)
3. Select **GlassStore** target → Signing & Capabilities → choose your **Team**
4. Build for a **physical iPhone** (arm64). Simulator is not supported with this IDevice slice.

If packages show errors:
- File → Packages → Reset Package Caches
- File → Packages → Resolve Package Versions
- Clean Build Folder (⇧⌘K), then build again

## Note
The original idevice SDK was built for newer iOS. The app target is 16.4 as requested; some native install features may still require a recent Xcode.
