# OpenBF2 iOS Metal 3 Backend Architecture

## Why Native Metal 3 (Not OpenGL ES)

On Android, `BF2-Android-Port` had to write a custom OpenGL ES 3.0 backend because Android devices do not expose Metal. On iPhone 16 Pro (A18 Pro / Apple GPU Family 9), OpenBF2's existing macOS ARM64 **Metal 3** renderer (`Code/BF2/Platform/Gfx/Metal/`) already translates D3D9 draw calls, state blocks, and HLSL/FX shaders directly into Metal pipelines via `vkd3d-shader 2.1` + `MojoShader` (`-DPROFILE_METAL=ON`).

Reusing the Metal 3 backend on iOS yields:
- Full Shader Model 3.0 fidelity (water, terrain splatting, shadows, post-processing, lighting).
- Direct Apple Silicon tile-based deferred rendering efficiency and low thermal draw at 120 Hz.
- Minimal engine diff (`patches/0001-ios-metal-port.patch`, ~690 lines across 23 files) while keeping `engine/` completely unmodified.

## Key iOS vs macOS Metal Adaptations

1. **DXT1 / DXT3 / DXT5 Texture Decompression (`ResourceBridge.inc`, `MetalBridge.mm`)**
   - iOS Metal does not expose `MTLPixelFormatBC1_RGBA` / `BC2` / `BC3` (`supportsBCTextureCompression` is macOS-only).
   - `supportsBC()` returns `true` on iOS so BF2's D3D9 initialization accepts the Apple GPU; `metalFormat()` maps DXT1/3/5 to `MTLPixelFormatRGBA8Unorm`.
   - `uploadRegion()` and `transferSingle()` unpack 4×4 DXT blocks to RGBA8 on CPU during texture upload and retain a compact copy of the raw DXT blocks in `Texture::blocks` only when readbacks (`LockRect`) are needed.
2. **Depth / Stencil Format (`MetalBridge.mm`, `ResourceBridge.inc`, `ShaderPrebuild.inc`)**
   - `MTLPixelFormatDepth24Unorm_Stencil8` is unavailable on iOS; all depth/stencil targets use `MTLPixelFormatDepth32Float_Stencil8`.
3. **Unified Memory (`DrawBridge.inc`)**
   - `MTLStorageModeManaged` is macOS-only; fallback unbound textures use `MTLStorageModeShared` on iOS.
4. **Presentation & Background Safety (`MetalBridge.mm`, `UIKitHost.mm`)**
   - `CAMetalLayer.displaySyncEnabled` is omitted on iOS; frame pacing uses iOS ProMotion (`CADisableMinimumFrameDurationOnPhone`) and `CADisplayLink`.
   - On `UIApplicationWillResignActiveNotification` / `UIApplicationDidEnterBackgroundNotification`, `bf2IosSetBackgrounded(true)` calls `bf2IosDrainMetal()` (synchronously draining in-flight Metal command buffers via `bf2metal::finish`), notifies focus loss, and holds `UIKitHost::pumpEvents()` inside `CFRunLoopRunInMode` until the app becomes active again. This prevents iOS from terminating the process for submitting GPU commands in the background.

## Threading & Host Architecture (`UIKitHost.mm`)

`MetalBridge.mm` enforces main-thread execution (`[NSThread isMainThread]`), matching Apple's UIKit + Metal best practices. Rather than cross-compiling SDL3, `ios/native/UIKitHost.mm` implements `dice::hfe::host::ClientHost` directly on UIKit:

- `OpenBF2App` launches the SwiftUI launcher normally.
- When the user taps **Deploy**, `GameViewController` locks landscape orientation, attaches `MetalGameView` (`CAMetalLayer`) and `FpsPadView`, and invokes `bf2_ios_main(argc, argv)` on the main thread.
- Inside the engine loop, `UIKitHost::pumpEvents()` and `serviceWhileBusy()` pump `CFRunLoopRunInMode(kCFRunLoopDefaultMode, ...)` so UIKit touches, `FpsPadView`, `CADisplayLink`, `GCMouse`, `GCController`, alerts, and background notifications execute with minimal latency on the main thread.

## Embedded Frameworks Layout

iOS code signing and sideloading tools (Xcode, AltStore, SideStore, Sideloadly, TrollStore) expect dynamic libraries inside `OpenBF2.app/Frameworks/<Name>.framework/<Name>` with `@rpath` install names:

| Framework | Engine Target / Source | Loaded By |
|---|---|---|
| `OpenBF2Engine.framework` | `bf2_client` (`SHARED` on iOS) | Linked by `OpenBF2` Swift app |
| `DicePy.framework` | `dice_py` (CPython 2.3.4) | Linked by `OpenBF2Engine.framework` |
| `BF2AI.framework` | `bf2_aidll` (64-bit Bot AI) | `dlopen("@rpath/BF2AI.framework/BF2AI")` |
| `OpenALSoft.framework` | OpenAL Soft 1.25.2 (CoreAudio) | `dlopen("@rpath/OpenALSoft.framework/OpenALSoft")` |
