#ifndef OPENBF2_IOS_BRIDGE_H
#define OPENBF2_IOS_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define BF2_IOS_EXPORT __attribute__((visibility("default")))

// Entry point into the OpenBF2 engine (Code/BF2/Game/Main/BF2.cpp).
// Must be invoked on the main thread; pumps UIKit/CFRunLoop inside ClientHost::pumpEvents().
BF2_IOS_EXPORT int bf2_ios_main(int argc, const char** argv);

// Game directory, log redirection, crash signal handler, and shader cache setup.
// Call before bf2_ios_main().
BF2_IOS_EXPORT void bf2IosPrepareEnvironment(const char* gameDir,
                                             const char* logPath,
                                             const char* cacheDir);

// Attach the UIView whose backing layer is CAMetalLayer, and set the requested back-buffer size.
BF2_IOS_EXPORT void bf2IosSetMetalView(void* uiView);
BF2_IOS_EXPORT void bf2IosSetRenderSize(int width, int height, int refreshHz);
BF2_IOS_EXPORT int  bf2IosBackbufferWidth(void);
BF2_IOS_EXPORT int  bf2IosBackbufferHeight(void);

// Lifecycle: called from UIApplication/Scene notifications on the main thread.
// When entering background, drains in-flight Metal command buffers and blocks pumpEvents()
// until foregrounded so iOS never terminates the app for background GPU submissions.
BF2_IOS_EXPORT void bf2IosSetBackgrounded(bool backgrounded);
BF2_IOS_EXPORT bool bf2IosIsBackgrounded(void);
BF2_IOS_EXPORT void bf2IosRequestQuit(void);

// Input injection (safe to call from main thread UIKit gestures/controls).
// dik: DirectInput scan code (1..237).
BF2_IOS_EXPORT void bf2IosKeyDown(uint8_t dik);
BF2_IOS_EXPORT void bf2IosKeyUp(uint8_t dik);
BF2_IOS_EXPORT void bf2IosTextInput(const uint16_t* utf16, int count);
BF2_IOS_EXPORT void bf2IosMouseMove(float dx, float dy, float x, float y, bool relative);
BF2_IOS_EXPORT void bf2IosMouseButton(int button, bool down, float x, float y, bool relative);
BF2_IOS_EXPORT void bf2IosMouseWheel(int delta);

// Engine state queries for FpsPadView and MetalGameView.
// inGame: 1 when ClientHost is in relative mouse mode (3D play or in-game HUD), 0 in main menu.
BF2_IOS_EXPORT int  bf2IosInGame(void);
BF2_IOS_EXPORT int  bf2IosControlMap(void);
BF2_IOS_EXPORT int  bf2IosGetHudPointer(void);
BF2_IOS_EXPORT void bf2IosSetHudPointer(float x, float y);
BF2_IOS_EXPORT void bf2IosGetPlayerStates(int32_t outStates[4]);

// UI callbacks invoked from the engine (e.g. fatal alerts or virtual keyboard requests).
typedef void (*bf2IosAlertCallback)(const char* title, const char* message);
BF2_IOS_EXPORT void bf2IosSetAlertCallback(bf2IosAlertCallback cb);
BF2_IOS_EXPORT void bf2IosLog(const char* line);

#ifdef __cplusplus
}
#endif

#endif // OPENBF2_IOS_BRIDGE_H
