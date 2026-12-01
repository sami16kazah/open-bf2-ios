# OpenBF2 for iOS (iPhone 16 Pro)

Native **iOS 18 / ARM64 / Metal 3** port of **Battlefield 2** (based on [OpenBF2](https://github.com/kr4uzi/OpenBF2)), specifically engineered and tuned for **iPhone 16 Pro** (A18 Pro, Apple GPU Family 9, 8 GB RAM, 6.3" 2622×1206 Super Retina XDR 120 Hz ProMotion OLED, Dynamic Island, and iOS 18 Game Mode).

> **Note:** No copyrighted Battlefield 2 game files are included in this repository. Bring your own Battlefield 2 v1.50 installation (`mods/bf2/...`) and import it via the iOS Files app or Finder USB-C File Sharing.

## Highlights

- **Native Metal 3 Renderer (Zero OpenGL ES / Zero MoltenVK):** Reuses OpenBF2's native Direct3D 9 → Metal 3 backend with iOS adaptations:
  - Software BC1/BC2/BC3 (DXT1/DXT3/DXT5) upload decompression to `MTLPixelFormatRGBA8Unorm` with compact block backup for `LockRect` readbacks.
  - Native `Depth32Float_Stencil8` and unified Apple Silicon `MTLStorageModeShared` memory.
  - Safe iOS background GPU draining (`bf2IosDrainMetal`) so app switching never triggers an iOS GPU background-execution kill.
  - Runtime native HLSL/FX → DXBC → Metal Shading Language compilation (`vkd3d-shader 2.1` + `MojoShader`) cached in `Library/Caches/OpenBF2/FxNative`.
- **Tuned for iPhone 16 Pro:**
  - **High** graphics preset enabled by default on A18 Pro.
  - Aspect-matched resolution presets for iPhone 16 Pro's 19.5:9 screen: **720p** (1564×720), **900p** (1966×904, default), **1080p** (2348×1080), and **Native XDR** (2622×1206).
  - **120 Hz ProMotion** (`CADisableMinimumFrameDurationOnPhone`) + **iOS 18 Game Mode** (`LSSupportsGameMode`, `GCSupportsGameMode`).
  - `com.apple.developer.kernel.increased-memory-limit` entitlement for large 64-player battles.
- **Full Feature Parity with the Android Port:**
  - **Context-Aware Touch Controls (`FpsPadView`):** 12 live play situations (infantry, skydive, parachute, ladder, dead/spectate, tank, car, gunner, passenger, jet, helicopter, boat), smart AIM (Toggle / Hold / Toggle + Peek), smart RELOAD, hold-to-EXIT confirmation ring for aircraft, expandable SEAT chips (`F1–F8`), WPN slot bar (`1–9`), MORE 5×6 key drawer, commo rose (`Q`/`T`), floating move stick with `RUN LOCK` / `THR LOCK`, flight rate-stick, Dynamic Island safe-area avoidance, and Taptic Engine haptics.
  - **Hardware Controllers & Peripherals:** Native `GCController` support (Xbox, PlayStation DualSense, Backbone USB-C) plus Bluetooth/USB-C keyboard (`UIKey`) and raw mouse (`GCMouse`) support.
  - **16 / 32 / 64-Player Bot Support (`MapSizes` v10):** Built-in pure-Swift map patcher adds `gpm_coop`, `sp2` and `sp3` layers on-device. A 32/64 bot layer that comes with the level or a community pack is kept, so packs with whole-map navigation data play the full map. Otherwise the shipped navigation data covers only the 16-player area, so 32/64-player bot games play the 16-player bot layout (DICE's own AI areas) with more bots; generated areas are the last resort.
  - **Bot Settings & Unlocks:** Configure up to 128 total players, bot skill, ticket ratio, spawn time, and singleplayer weapon unlocks (`BF2_UNLOCK_ALL=1`) right from the SwiftUI launcher.
  - **Audio:** Bundled **OpenAL Soft 1.25.2** (`OpenALSoft.framework`, CoreAudio/AudioUnit), AudioQueue Bink movie audio, and AudioQueue Voice2 playback (`gvIOSAudio.c`).
  - **No SDL3 Required:** Direct `UIKit` implementation of `dice::hfe::host::ClientHost` (`ios/native/UIKitHost.mm`).

## Installing on iPhone 16 Pro

### 1. Build or Download `OpenBF2-iOS.ipa`
- **From GitHub Actions:** Grab the `OpenBF2-iOS-arm64` artifact from the latest green **Build iOS IPA (iPhone 16 Pro)** workflow run.
- **Sideload:** Sign and install `OpenBF2-iOS.ipa` onto your iPhone 16 Pro using **AltStore**, **SideStore**, **Sideloadly**, **TrollStore**, or **Xcode** (open `ios/OpenBF2.xcodeproj` and choose your Apple Team).

### 2. Import Battlefield 2 v1.50 Game Data
1. Launch **OpenBF2** on your iPhone 16 Pro.
2. Either:
   - Tap **Select BF2 Folder** to pick your Battlefield 2 folder from Files / iCloud Drive / a USB-C SSD, **or**
   - Connect your iPhone 16 Pro via USB-C to a Mac/PC (or use the iOS Files app) and copy your `mods/` folder straight into **`On My iPhone → OpenBF2 → game`**, then tap **Re-scan**.
3. OpenBF2 will automatically prepare 16/32/64-player bot maps (`MapSizes` v10) on first launch.
4. Pick your graphics preset, resolution, ProMotion FPS, and bot count, then tap **DEPLOY TO BATTLEFIELD 2**.

## Building Locally on macOS (Xcode 16+)

```bash
git clone --recursive https://github.com/sami16kazah/open-bf2-ios.git
cd open-bf2-ios

brew install flex bison mingw-w64 autoconf automake libtool pkgconf cpanminus \
             vulkan-headers spirv-headers cmake ninja xcodegen
cpanm --notest --local-lib "$HOME/perl5" JSON
export PERL5LIB="$HOME/perl5/lib/perl5"

# 1. Cross-compile vkd3d-shader 2.1, MojoShader (Metal), and OpenAL Soft 1.25.2 for iOS arm64
bash tools/build_ios_deps.sh

# 2. Apply patches/0001-ios-metal-port.patch and build OpenBF2Engine, DicePy, BF2AI, OpenALSoft frameworks
bash tools/build_ios_engine.sh

# 3. Generate ios/OpenBF2.xcodeproj and build out/OpenBF2-iOS.ipa
#    (Optionally pass DEVELOPMENT_TEAM=YOURTEAMID for a signed build)
bash tools/build_ipa.sh
```

## Repository Structure

```
open-bf2-ios/
├── engine/                       # Upstream OpenBF2 git submodule (unmodified)
├── patches/
│   └── 0001-ios-metal-port.patch # Clean iOS Metal 3 / CMake / Python / HUD state patch
├── ios/
│   ├── project.yml               # XcodeGen project specification (iOS 18.0, arm64)
│   ├── compat/                   # Minimal iOS SDK shims (curses.h, python/pyconfig.h)
│   ├── native/                   # UIKitHost.mm, IosBridge.{h,mm}, gvIOSAudio.c
│   └── OpenBF2/                  # SwiftUI launcher, MetalGameView, FpsPadView, MapSizes, etc.
├── tools/
│   ├── ios.toolchain.cmake       # CMake iOS arm64 cross-compilation toolchain
│   ├── build_ios_deps.sh         # Builds vkd3d-shader, MojoShader, OpenAL Soft for iOS
│   ├── build_ios_engine.sh       # Builds & wraps the 4 embedded iOS .frameworks
│   ├── build_ipa.sh              # Generates Xcode project & packages OpenBF2-iOS.ipa
│   ├── map_sizes.py              # Optional desktop 16/32/64 bot map patcher
│   └── bot_settings.py           # Optional desktop bot settings editor
├── docs/
│   └── ios-metal-backend.md      # Technical architecture notes
└── .github/workflows/
    └── build-ios.yml             # Automated macOS 15 / Xcode 16 iOS CI build
```

## License

The upstream [OpenBF2](https://github.com/kr4uzi/OpenBF2) engine and third-party libraries (`vkd3d-shader` LGPL-2.1+, `MojoShader` zlib, `OpenAL Soft` LGPL-2.0+, `Python 2.3.4` PSF) retain their respective licenses.
