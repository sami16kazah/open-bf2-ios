// [CHOSEN, not recovered] Native iOS UIKit ClientHost implementation for OpenBF2.
// Replaces macOS CocoaHost.mm on iOS (no AppKit, no SDL3). All engine calls run on the main
// thread; pumpEvents() services the main CFRunLoop so UIKit touch controls, CADisplayLink,
// GameController, and lifecycle notifications remain responsive at 60-120 Hz.

#include "Platform/Host/ClientHost.h"
#include "Platform/Host/KeyMap.h"
#include "Platform/macOS/MacRawMouse.h"
#include "IosBridge.h"

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/CAMetalLayer.h>
#import <GameController/GameController.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <mach/mach_time.h>
#include <string>
#include <vector>

#if !__has_feature(objc_arc)
#error "UIKitHost.mm must be compiled with -fobjc-arc"
#endif

extern "C" void bf2IosDrainMetal(void);

namespace dice {
namespace hfe {
namespace host {

namespace {

enum class QueuedKind {
    Key,
    Text,
    MouseMove,
    MouseButton,
    MouseWheel,
    Focus,
    AppActive,
    Resize
};

struct QueuedEvent {
    QueuedKind kind = QueuedKind::Key;
    HostKeyEvent key{};
    HostTextEvent text{};
    HostMouseMoveEvent move{};
    HostMouseButtonEvent button{};
    HostMouseWheelEvent wheel{};
    bool flagA = false;
    bool flagB = false;
    int width = 0;
    int height = 0;
};

__weak UIView* g_attachedMetalView = nil;
int g_requestedWidth = 1966;
int g_requestedHeight = 904;
int g_requestedRefreshHz = 120;
std::atomic<bool> g_backgrounded{false};
std::atomic<bool> g_inGameRelative{false};
std::atomic<int> g_liveWidth{1966};
std::atomic<int> g_liveHeight{904};

// Cursor tokens (no visible cursor on touch screens, kept non-null to satisfy Win32 contracts).
int g_cursorArrowToken = 1;
int g_cursorBusyToken = 2;

unsigned int monotonicMs()
{
    static mach_timebase_info_data_t info = {0, 0};
    if (info.denom == 0) {
        mach_timebase_info(&info);
    }
    const uint64_t ns = (mach_absolute_time() * info.numer) / info.denom;
    return static_cast<unsigned int>(ns / 1000000ull);
}

void updateModifiersForDik(unsigned int& mods, unsigned char dik, bool down)
{
    auto setBit = [&](unsigned int bit, unsigned int agg) {
        if (down) mods |= bit;
        else mods &= ~bit;
        if (agg) {
            if (down) mods |= agg;
        }
    };
    switch (dik) {
    case 42: setBit(HostModLeftShift, 0); break;
    case 54: setBit(HostModRightShift, 0); break;
    case 29: setBit(HostModLeftControl, 0); break;
    case 157: setBit(HostModRightControl, 0); break;
    case 56: setBit(HostModLeftAlt, 0); break;
    case 184: setBit(HostModRightAlt, 0); break;
    case 219: setBit(HostModLeftSuper, 0); break;
    case 220: setBit(HostModRightSuper, 0); break;
    case 58: if (down) mods ^= HostModCapsLock; break;
    default: break;
    }
    if (mods & (HostModLeftShift | HostModRightShift)) mods |= HostModShift; else mods &= ~HostModShift;
    if (mods & (HostModLeftControl | HostModRightControl)) mods |= HostModControl; else mods &= ~HostModControl;
    if (mods & (HostModLeftAlt | HostModRightAlt)) mods |= HostModAlt; else mods &= ~HostModAlt;
    if (mods & (HostModLeftSuper | HostModRightSuper)) mods |= HostModSuper; else mods &= ~HostModSuper;
}

char16_t asciiFromDik(unsigned char dik, bool shift)
{
    static const char kDigits[]      = "1234567890-=";
    static const char kDigitsShift[] = "!@#$%^&*()_+";
    static const char kRowQ[] = "qwertyuiop[]";
    static const char kRowQShift[] = "QWERTYUIOP{}";
    static const char kRowA[] = "asdfghjkl;'`";
    static const char kRowAShift[] = "ASDFGHJKL:\"~";
    static const char kRowZ[] = "zxcvbnm,./";
    static const char kRowZShift[] = "ZXCVBNM<>?";

    if (dik >= 2 && dik <= 13) return static_cast<char16_t>((shift ? kDigitsShift : kDigits)[dik - 2]);
    if (dik >= 16 && dik <= 27) return static_cast<char16_t>((shift ? kRowQShift : kRowQ)[dik - 16]);
    if (dik >= 30 && dik <= 41) return static_cast<char16_t>((shift ? kRowAShift : kRowA)[dik - 30]);
    if (dik == 43) return shift ? u'|' : u'\\';
    if (dik >= 44 && dik <= 53) return static_cast<char16_t>((shift ? kRowZShift : kRowZ)[dik - 44]);
    if (dik == 57) return u' ';
    return 0;
}

} // namespace

struct ClientHost::Impl
{
    bool appInitialized = false;
    bool hasWin = false;
    bool visible = false;
    bool fullscreen = true;
    bool focused = true;
    bool appActive = true;
    bool quit = false;
    bool relativeMouse = false;
    bool cursorHiddenInView = true;
    int  cursorCounter = 0;
    int  width = 1966;
    int  height = 904;
    unsigned int deactivations = 0;
    unsigned int modifiers = 0;
    bool enterDown = false;
    bool enterPressedSinceQuery = false;
    unsigned int lastBusyServiceMs = 0;
    UIView* retainedView = nil;
    std::vector<IHostEventListener*> listeners;
    std::deque<QueuedEvent> queue;
    id mouseConnectObserver = nil;
    NSMutableSet<GCMouse*>* wiredMouseButtons = nil;

    void attachMouseButtons(GCMouse* mouse)
    {
        if (!mouse || !wiredMouseButtons || [wiredMouseButtons containsObject:mouse]) return;
        [wiredMouseButtons addObject:mouse];
        GCMouseInput* input = mouse.mouseInput;
        auto wireButton = ^(GCControllerButtonInput* btn, int idx) {
            if (!btn) return;
            btn.pressedChangedHandler = ^(GCControllerButtonInput* b, float v, BOOL pressed) {
                (void)b; (void)v;
                dispatch_async(dispatch_get_main_queue(), ^{
                    bf2IosMouseButton(idx, pressed ? true : false, 0.0f, 0.0f,
                                      g_inGameRelative.load(std::memory_order_relaxed));
                });
            };
        };
        wireButton(input.leftButton, 0);
        wireButton(input.rightButton, 1);
        wireButton(input.middleButton, 2);
        if (input.scroll) {
            input.scroll.yAxis.valueChangedHandler = ^(GCControllerAxisInput* axis, float value) {
                (void)axis;
                if (std::fabs(value) > 0.01f) {
                    const int delta = value > 0.0f ? 120 : -120;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        bf2IosMouseWheel(delta);
                    });
                }
            };
        }
    }

    void deliver(const QueuedEvent& ev)
    {
        auto snapshot = listeners;
        switch (ev.kind) {
        case QueuedKind::Key:
            for (IHostEventListener* l : snapshot) l->onKey(ev.key);
            break;
        case QueuedKind::Text:
            for (IHostEventListener* l : snapshot) l->onText(ev.text);
            break;
        case QueuedKind::MouseMove:
            for (IHostEventListener* l : snapshot) l->onMouseMove(ev.move);
            break;
        case QueuedKind::MouseButton:
            for (IHostEventListener* l : snapshot) l->onMouseButton(ev.button);
            break;
        case QueuedKind::MouseWheel:
            for (IHostEventListener* l : snapshot) l->onMouseWheel(ev.wheel);
            break;
        case QueuedKind::Focus:
            for (IHostEventListener* l : snapshot) l->onFocusChanged(ev.flagA, ev.flagB);
            break;
        case QueuedKind::AppActive:
            for (IHostEventListener* l : snapshot) l->onAppActivationChanged(ev.flagA);
            break;
        case QueuedKind::Resize:
            for (IHostEventListener* l : snapshot) l->onResize(ev.width, ev.height, ev.flagA);
            break;
        }
    }

    void drainRawMouse()
    {
        if (!focused || !appActive) {
            macos::RawMouseSample discard[64];
            while (macos::rawMouseDrain(discard, 64) > 0) {}
            return;
        }
        macos::RawMouseSample batch[128];
        const std::size_t n = macos::rawMouseDrain(batch, 128);
        if (n == 0) return;
        float sumDx = 0.0f, sumDy = 0.0f;
        unsigned int lastTime = batch[n - 1].timeMs;
        for (std::size_t i = 0; i < n; ++i) {
            sumDx += batch[i].dx;
            sumDy += batch[i].dy;
        }
        if (sumDx == 0.0f && sumDy == 0.0f) return;
        QueuedEvent ev;
        ev.kind = QueuedKind::MouseMove;
        ev.move.dx = sumDx;
        ev.move.dy = sumDy;
        ev.move.x = 0.0f;
        ev.move.y = 0.0f;
        ev.move.insideView = true;
        ev.move.captured = relativeMouse;
        ev.move.timeMs = lastTime;
        queue.push_back(ev);
    }
};

static ClientHost::Impl* g_hostImpl = nullptr;

ClientHost& ClientHost::instance()
{
    static ClientHost host;
    return host;
}

ClientHost::ClientHost() : m_impl(new Impl) { g_hostImpl = m_impl; }
ClientHost::~ClientHost() { if (g_hostImpl == m_impl) g_hostImpl = nullptr; delete m_impl; }

bool ClientHost::initApplication()
{
    if (m_impl->appInitialized) return true;
    m_impl->appInitialized = true;
    m_impl->width = g_requestedWidth;
    m_impl->height = g_requestedHeight;
    g_liveWidth.store(m_impl->width, std::memory_order_relaxed);
    g_liveHeight.store(m_impl->height, std::memory_order_relaxed);

    macos::rawMouseStart();
    m_impl->wiredMouseButtons = [NSMutableSet set];
    for (GCMouse* m in [GCMouse mice]) {
        m_impl->attachMouseButtons(m);
    }
    Impl* impl = m_impl;
    m_impl->mouseConnectObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:GCMouseDidConnectNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification* note) {
                    impl->attachMouseButtons((GCMouse*)note.object);
                }];
    return true;
}

bool ClientHost::createWindow(const HostWindowDesc& desc)
{
    if (m_impl->hasWin) return false;
    UIView* view = g_attachedMetalView;
    if (!view || ![view.layer isKindOfClass:[CAMetalLayer class]]) {
        std::fprintf(stderr, "[openbf2-ios] UIKitHost::createWindow: no CAMetalLayer view attached\n");
        return false;
    }
    m_impl->retainedView = view;
    m_impl->width = desc.width > 0 ? desc.width : g_requestedWidth;
    m_impl->height = desc.height > 0 ? desc.height : g_requestedHeight;
    g_liveWidth.store(m_impl->width, std::memory_order_relaxed);
    g_liveHeight.store(m_impl->height, std::memory_order_relaxed);
    m_impl->fullscreen = true;
    m_impl->visible = true;
    m_impl->hasWin = true;
    m_impl->focused = !g_backgrounded.load(std::memory_order_acquire);
    m_impl->appActive = m_impl->focused;
    [UIApplication sharedApplication].idleTimerDisabled = YES;

    std::fprintf(stderr, "[openbf2-ios] UIKitHost window attached (%dx%d @ %dHz)\n",
                 m_impl->width, m_impl->height, g_requestedRefreshHz);
    return true;
}

void ClientHost::destroyWindow()
{
    m_impl->hasWin = false;
    m_impl->visible = false;
    m_impl->relativeMouse = false;
    g_inGameRelative.store(false, std::memory_order_relaxed);
    m_impl->retainedView = nil;
    [UIApplication sharedApplication].idleTimerDisabled = NO;
}

bool ClientHost::hasWindow() const { return m_impl->hasWin; }

void* ClientHost::rendererWindowHandle() const
{
    return m_impl->retainedView ? (__bridge void*)m_impl->retainedView : nullptr;
}

int ClientHost::clientWidth() const { return m_impl->width; }
int ClientHost::clientHeight() const { return m_impl->height; }

void ClientHost::show(bool visible) { m_impl->visible = visible; }
bool ClientHost::isVisible() const { return m_impl->visible; }
void ClientHost::minimize() {}
void ClientHost::setTitle(const std::string&) {}

void ClientHost::resizeClient(int width, int height)
{
    if (width <= 0 || height <= 0) return;
    if (m_impl->width == width && m_impl->height == height) return;
    m_impl->width = width;
    m_impl->height = height;
    g_liveWidth.store(width, std::memory_order_relaxed);
    g_liveHeight.store(height, std::memory_order_relaxed);
    QueuedEvent ev;
    ev.kind = QueuedKind::Resize;
    ev.width = width;
    ev.height = height;
    ev.flagA = false;
    m_impl->queue.push_back(ev);
}

void ClientHost::setFullscreen(bool fullscreen) { m_impl->fullscreen = fullscreen; }
bool ClientHost::isFullscreen() const { return m_impl->fullscreen; }
bool ClientHost::hasFocus() const { return m_impl->focused && m_impl->appActive; }
bool ClientHost::isAppActive() const { return m_impl->appActive; }
unsigned int ClientHost::deactivationCount() const { return m_impl->deactivations; }

bool ClientHost::pumpEvents()
{
    // If backgrounded, pump the main runloop gently without returning to the render loop
    // so zero Metal command buffers are ever encoded in the background.
    while (g_backgrounded.load(std::memory_order_acquire) && !m_impl->quit) {
        @autoreleasepool {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
        }
    }

    // Service pending UIKit touch/gesture/CADisplayLink/notification callbacks non-blockingly.
    @autoreleasepool {
        while (CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.0, true) == kCFRunLoopRunHandledSource) {}
    }

    m_impl->drainRawMouse();

    // Deliver queued events in FIFO order.
    while (!m_impl->queue.empty()) {
        QueuedEvent ev = std::move(m_impl->queue.front());
        m_impl->queue.pop_front();
        m_impl->deliver(ev);
    }

    return m_impl->quit;
}

bool ClientHost::waitEvents(double timeoutSeconds)
{
    if (timeoutSeconds > 0.0 && m_impl->queue.empty() && !m_impl->quit) {
        @autoreleasepool {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, timeoutSeconds, true);
        }
    }
    return pumpEvents();
}

void ClientHost::serviceWhileBusy()
{
    const unsigned int now = monotonicMs();
    if (now - m_impl->lastBusyServiceMs < 32u) return;
    m_impl->lastBusyServiceMs = now;
    @autoreleasepool {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.001, true);
    }
}

void ClientHost::requestQuit()
{
    auto snapshot = m_impl->listeners;
    for (IHostEventListener* l : snapshot) l->onCloseRequested();
    m_impl->quit = true;
}

void ClientHost::postQuitMessage() { m_impl->quit = true; }
bool ClientHost::quitRequested() const { return m_impl->quit; }

void ClientHost::addListener(IHostEventListener* listener)
{
    if (!listener) return;
    if (std::find(m_impl->listeners.begin(), m_impl->listeners.end(), listener) == m_impl->listeners.end()) {
        m_impl->listeners.push_back(listener);
    }
}

void ClientHost::removeListener(IHostEventListener* listener)
{
    auto it = std::remove(m_impl->listeners.begin(), m_impl->listeners.end(), listener);
    m_impl->listeners.erase(it, m_impl->listeners.end());
}

int ClientHost::showCursor(bool show)
{
    m_impl->cursorCounter += show ? 1 : -1;
    return m_impl->cursorCounter;
}

void ClientHost::setCursorHiddenInView(bool hidden) { m_impl->cursorHiddenInView = hidden; }
void ClientHost::setCursorShape(HostCursorShape) {}

void* ClientHost::cursorHandle(HostCursorShape shape)
{
    return shape == HostCursorBusy ? static_cast<void*>(&g_cursorBusyToken)
                                   : static_cast<void*>(&g_cursorArrowToken);
}

void* ClientHost::loadCursorFromFile(const char*)
{
    return static_cast<void*>(&g_cursorArrowToken);
}

void ClientHost::setCursor(void* handle)
{
    m_impl->cursorHiddenInView = (handle == nullptr);
}

void ClientHost::setRelativeMouseMode(bool enabled)
{
    m_impl->relativeMouse = enabled;
    g_inGameRelative.store(enabled, std::memory_order_relaxed);
}

bool ClientHost::relativeMouseMode() const { return m_impl->relativeMouse; }

// Returning false routes both touch-look deltas AND drained GCMouse deltas through onMouseMove
// so touch and hardware mouse coexist without muting each other.
bool ClientHost::rawMouseAvailable() const { return false; }

unsigned int ClientHost::modifierFlags() const { return m_impl->modifiers; }

unsigned short ClientHost::consumeAsyncEnterState()
{
    unsigned short state = 0;
    if (m_impl->enterDown) state |= 0x8000u;
    if (m_impl->enterPressedSinceQuery) {
        state |= 0x0001u;
        m_impl->enterPressedSinceQuery = false;
    }
    return state;
}

bool ClientHost::controlShortcutDown() const
{
    return (m_impl->modifiers & (HostModControl | HostModSuper)) != 0;
}

std::u16string ClientHost::keyCharacter(unsigned char dik, unsigned int modifiers) const
{
    const bool shift = ((modifiers & HostModShift) != 0) ^ ((modifiers & HostModCapsLock) != 0);
    const char16_t ch = asciiFromDik(dik, shift);
    return ch ? std::u16string(1, ch) : std::u16string();
}

const char* ClientHost::keyDisplayName(unsigned char dik) const
{
    return dikDisplayName(dik);
}

bool ClientHost::setClipboardText(const std::string& text)
{
    @autoreleasepool {
        NSString* str = [[NSString alloc] initWithBytes:text.data()
                                                 length:text.size()
                                               encoding:NSWindowsCP1252StringEncoding];
        if (!str) str = [NSString stringWithUTF8String:text.c_str()];
        if (!str) return false;
        [UIPasteboard generalPasteboard].string = str;
        return true;
    }
}

bool ClientHost::getClipboardText(std::string& text) const
{
    @autoreleasepool {
        NSString* str = [UIPasteboard generalPasteboard].string;
        if (!str) {
            text.clear();
            return false;
        }
        NSData* data = [str dataUsingEncoding:NSWindowsCP1252StringEncoding allowLossyConversion:YES];
        if (!data) {
            text.clear();
            return false;
        }
        text.assign(static_cast<const char*>(data.bytes), data.length);
        return true;
    }
}

std::vector<HostDisplayModeInfo> ClientHost::displayModes() const
{
    std::vector<HostDisplayModeInfo> modes;
    auto pushUnique = [&](int w, int h, int hz) {
        if (w < 640 || h < 480) return;
        for (const auto& m : modes) {
            if (m.width == w && m.height == h && m.refreshHz == hz) return;
        }
        modes.push_back({w, h, hz, 32});
    };

    const int hz = g_requestedRefreshHz > 0 ? g_requestedRefreshHz : 60;
    // Primary requested mode first (matches iPhone 16 Pro aspect ratio 2622:1206).
    pushUnique(g_requestedWidth, g_requestedHeight, hz);
    if (hz != 60) pushUnique(g_requestedWidth, g_requestedHeight, 60);

    // Standard iPhone 16 Pro aspect-matched presets + classic 16:9 / 4:3 fallbacks for BF2 VideoOptions.
    pushUnique(2622, 1206, hz);
    pushUnique(2348, 1080, hz);
    pushUnique(1966, 904, hz);
    pushUnique(1564, 720, hz);
    pushUnique(1280, 720, 60);
    pushUnique(1024, 768, 60);
    pushUnique(800, 600, 60);
    return modes;
}

HostDisplayModeInfo ClientHost::desktopMode() const
{
    return {g_requestedWidth, g_requestedHeight, g_requestedRefreshHz > 0 ? g_requestedRefreshHz : 60, 32};
}

void ClientHost::preventDisplaySleep(bool prevent)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication sharedApplication].idleTimerDisabled = prevent ? YES : NO;
    });
}

bool ClientHost::openURL(const std::string& url)
{
    @autoreleasepool {
        NSString* str = [NSString stringWithUTF8String:url.c_str()];
        NSURL* target = str ? [NSURL URLWithString:str] : nil;
        if (!target) return false;
        [[UIApplication sharedApplication] openURL:target options:@{} completionHandler:nil];
        return true;
    }
}

unsigned int ClientHost::tickCountMs()
{
    return monotonicMs();
}

} // namespace host
} // namespace hfe
} // namespace dice

// ── C bridge entry points called from Swift (GameViewController / MetalGameView / FpsPadView) ──

using namespace dice::hfe::host;

extern "C" {

BF2_IOS_EXPORT void bf2IosSetMetalView(void* uiView)
{
    g_attachedMetalView = (__bridge UIView*)uiView;
}

BF2_IOS_EXPORT void bf2IosSetRenderSize(int width, int height, int refreshHz)
{
    if (width > 0 && height > 0) {
        g_requestedWidth = width;
        g_requestedHeight = height;
        g_liveWidth.store(width, std::memory_order_relaxed);
        g_liveHeight.store(height, std::memory_order_relaxed);
    }
    if (refreshHz > 0) {
        g_requestedRefreshHz = refreshHz;
    }
}

BF2_IOS_EXPORT int bf2IosBackbufferWidth(void)
{
    return g_liveWidth.load(std::memory_order_relaxed);
}

BF2_IOS_EXPORT int bf2IosBackbufferHeight(void)
{
    return g_liveHeight.load(std::memory_order_relaxed);
}

BF2_IOS_EXPORT void bf2IosSetBackgrounded(bool backgrounded)
{
    const bool prev = g_backgrounded.exchange(backgrounded, std::memory_order_acq_rel);
    if (prev == backgrounded) return;

    (void)ClientHost::instance();
    if (backgrounded) {
        bf2IosDrainMetal();
        if (g_hostImpl) {
            ++g_hostImpl->deactivations;
            g_hostImpl->focused = false;
            g_hostImpl->appActive = false;
            auto snapshot = g_hostImpl->listeners;
            for (IHostEventListener* l : snapshot) l->onFocusChanged(false, false);
            for (IHostEventListener* l : snapshot) l->onAppActivationChanged(false);
        }
    } else {
        if (g_hostImpl) {
            g_hostImpl->focused = true;
            g_hostImpl->appActive = true;
            QueuedEvent act;
            act.kind = QueuedKind::AppActive;
            act.flagA = true;
            g_hostImpl->queue.push_back(act);
            QueuedEvent foc;
            foc.kind = QueuedKind::Focus;
            foc.flagA = true;
            foc.flagB = true;
            g_hostImpl->queue.push_back(foc);
        }
    }
    std::fprintf(stderr, "[openbf2-ios] lifecycle backgrounded=%d\n", backgrounded ? 1 : 0);
    std::fflush(stderr);
}

BF2_IOS_EXPORT bool bf2IosIsBackgrounded(void)
{
    return g_backgrounded.load(std::memory_order_acquire);
}

BF2_IOS_EXPORT void bf2IosRequestQuit(void)
{
    ClientHost::instance().requestQuit();
}

BF2_IOS_EXPORT int bf2IosInGame(void)
{
    return g_inGameRelative.load(std::memory_order_relaxed) ? 1 : 0;
}

BF2_IOS_EXPORT void bf2IosKeyDown(uint8_t dik)
{
    if (!dik) return;
    (void)ClientHost::instance();
    if (!g_hostImpl) return;
    updateModifiersForDik(g_hostImpl->modifiers, dik, true);
    if (dik == 28 || dik == 156) {
        if (!g_hostImpl->enterDown) g_hostImpl->enterPressedSinceQuery = true;
        g_hostImpl->enterDown = true;
    }
    QueuedEvent ev;
    ev.kind = QueuedKind::Key;
    ev.key.dik = dik;
    ev.key.down = true;
    ev.key.repeat = false;
    ev.key.modifiers = g_hostImpl->modifiers;
    ev.key.timeMs = monotonicMs();
    g_hostImpl->queue.push_back(ev);

    // Synthesize control character text events for Enter/Backspace/Tab used by Swiff menus & chat.
    uint16_t ctrlChar = 0;
    if (dik == 28 || dik == 156) ctrlChar = 0x000D;
    else if (dik == 14) ctrlChar = 0x0008;
    else if (dik == 15) ctrlChar = 0x0009;
    if (ctrlChar) {
        QueuedEvent te;
        te.kind = QueuedKind::Text;
        te.text.dik = dik;
        te.text.modifiers = g_hostImpl->modifiers;
        te.text.characters.push_back(ctrlChar);
        te.text.repeat = false;
        g_hostImpl->queue.push_back(te);
    }
}

BF2_IOS_EXPORT void bf2IosKeyUp(uint8_t dik)
{
    if (!dik) return;
    (void)ClientHost::instance();
    if (!g_hostImpl) return;
    updateModifiersForDik(g_hostImpl->modifiers, dik, false);
    if (dik == 28 || dik == 156) {
        g_hostImpl->enterDown = false;
    }
    QueuedEvent ev;
    ev.kind = QueuedKind::Key;
    ev.key.dik = dik;
    ev.key.down = false;
    ev.key.repeat = false;
    ev.key.modifiers = g_hostImpl->modifiers;
    ev.key.timeMs = monotonicMs();
    g_hostImpl->queue.push_back(ev);
}

BF2_IOS_EXPORT void bf2IosTextInput(const uint16_t* utf16, int count)
{
    if (!utf16 || count <= 0) return;
    (void)ClientHost::instance();
    if (!g_hostImpl) return;
    QueuedEvent te;
    te.kind = QueuedKind::Text;
    te.text.dik = 0;
    te.text.modifiers = g_hostImpl->modifiers;
    te.text.characters.assign(utf16, utf16 + count);
    te.text.repeat = false;
    g_hostImpl->queue.push_back(te);
}

BF2_IOS_EXPORT void bf2IosMouseMove(float dx, float dy, float x, float y, bool relative)
{
    (void)ClientHost::instance();
    if (!g_hostImpl) return;
    QueuedEvent ev;
    ev.kind = QueuedKind::MouseMove;
    ev.move.dx = dx;
    ev.move.dy = dy;
    ev.move.x = x;
    ev.move.y = y;
    ev.move.insideView = true;
    ev.move.captured = relative || g_hostImpl->relativeMouse;
    ev.move.timeMs = monotonicMs();
    g_hostImpl->queue.push_back(ev);
}

BF2_IOS_EXPORT void bf2IosMouseButton(int button, bool down, float x, float y, bool relative)
{
    (void)ClientHost::instance();
    if (!g_hostImpl) return;
    QueuedEvent ev;
    ev.kind = QueuedKind::MouseButton;
    ev.button.button = button;
    ev.button.down = down;
    ev.button.clickCount = down ? 1 : 0;
    ev.button.x = x;
    ev.button.y = y;
    ev.button.captured = relative || g_hostImpl->relativeMouse;
    ev.button.timeMs = monotonicMs();
    g_hostImpl->queue.push_back(ev);
}

BF2_IOS_EXPORT void bf2IosMouseWheel(int delta)
{
    if (delta == 0) return;
    (void)ClientHost::instance();
    if (!g_hostImpl) return;
    QueuedEvent ev;
    ev.kind = QueuedKind::MouseWheel;
    ev.wheel.delta = delta;
    ev.wheel.captured = g_hostImpl->relativeMouse;
    ev.wheel.timeMs = monotonicMs();
    g_hostImpl->queue.push_back(ev);
}

} // extern "C"

namespace dice {
namespace hfe {

namespace macos {
// iOS manages foreground activation through UIKit scenes; no cross-process activation handover.
void handOverActivation(int) {}
} // namespace macos

namespace inputscript {
namespace keys {

namespace {
struct KeyName { const char* name; unsigned short code; };
// DirectInput (DIK) scan codes matching DikCodes.swift / BF2 Controls.con.
const KeyName kKeys[] = {
    {"escape", 0x01}, {"esc", 0x01},
    {"1", 0x02}, {"2", 0x03}, {"3", 0x04}, {"4", 0x05}, {"5", 0x06},
    {"6", 0x07}, {"7", 0x08}, {"8", 0x09}, {"9", 0x0A}, {"0", 0x0B},
    {"minus", 0x0C}, {"equals", 0x0D}, {"backspace", 0x0E}, {"tab", 0x0F},
    {"q", 0x10}, {"w", 0x11}, {"e", 0x12}, {"r", 0x13}, {"t", 0x14},
    {"y", 0x15}, {"u", 0x16}, {"i", 0x17}, {"o", 0x18}, {"p", 0x19},
    {"leftbracket", 0x1A}, {"rightbracket", 0x1B}, {"enter", 0x1C}, {"return", 0x1C},
    {"leftctrl", 0x1D}, {"ctrl", 0x1D},
    {"a", 0x1E}, {"s", 0x1F}, {"d", 0x20}, {"f", 0x21}, {"g", 0x22},
    {"h", 0x23}, {"j", 0x24}, {"k", 0x25}, {"l", 0x26}, {"semicolon", 0x27},
    {"apostrophe", 0x28}, {"grave", 0x29}, {"leftshift", 0x2A}, {"shift", 0x2A},
    {"backslash", 0x2B}, {"z", 0x2C}, {"x", 0x2D}, {"c", 0x2E}, {"v", 0x2F},
    {"b", 0x30}, {"n", 0x31}, {"m", 0x32}, {"comma", 0x33}, {"period", 0x34},
    {"slash", 0x35}, {"rightshift", 0x36}, {"leftalt", 0x38}, {"alt", 0x38},
    {"space", 0x39}, {"capital", 0x3A},
    {"f1", 0x3B}, {"f2", 0x3C}, {"f3", 0x3D}, {"f4", 0x3E}, {"f5", 0x3F},
    {"f6", 0x40}, {"f7", 0x41}, {"f8", 0x42}, {"f9", 0x43}, {"f10", 0x44},
    {"f11", 0x57}, {"f12", 0x58},
    {"numpadenter", 0x9C}, {"rightctrl", 0x9D}, {"rightalt", 0xB8},
    {"home", 0xC7}, {"up", 0xC8}, {"arrowup", 0xC8}, {"pageup", 0xC9},
    {"left", 0xCB}, {"arrowleft", 0xCB}, {"right", 0xCD}, {"arrowright", 0xCD},
    {"end", 0xCF}, {"down", 0xD0}, {"arrowdown", 0xD0}, {"pagedown", 0xD1},
    {"insert", 0xD2}, {"delete", 0xD3},
};
} // namespace

bool lookup(const std::string& name, unsigned short& code)
{
    for (const KeyName& k : kKeys)
        if (name == k.name) { code = k.code; return true; }
    return false;
}

std::u16string controlCharacters(unsigned short code)
{
    switch (code) {
    case 0x1C: return std::u16string(1, u'\r');
    case 0x0F: return std::u16string(1, u'\t');
    case 0x01: return std::u16string(1, u'\x1B');
    case 0x0E: return std::u16string(1, u'\x7F');
    case 0x9C: return std::u16string(1, u'\x03');
    default:   return std::u16string();
    }
}

bool isModifier(unsigned short code)
{
    return code == 0x2A || code == 0x36 || code == 0x1D || code == 0x9D ||
           code == 0x38 || code == 0xB8 || code == 0x3A;
}

bool isShift(unsigned short code) { return code == 0x2A || code == 0x36; }
unsigned short leftShift() { return 0x2A; }
unsigned short grave()     { return 0x29; }
unsigned short enter()     { return 0x1C; }
unsigned short w()         { return 0x11; }

} // namespace keys
} // namespace inputscript
} // namespace hfe
} // namespace dice
