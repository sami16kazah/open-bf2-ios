// [CHOSEN, not recovered] iOS native bridge: logging, POSIX crash handler, environment setup,
// engine state forwarding, and alert callbacks. Compiled with -fobjc-arc into bf2_client.

#import "IosBridge.h"
#import <Foundation/Foundation.h>

#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <string>
#include <sys/stat.h>
#include <unistd.h>

// Engine-side exports (from patches/0001-ios-metal-port.patch).
extern "C" {
int  bf2IosPlayerControlMap(void);
int  bf2IosHudPointer(void);
void bf2IosPlaceHudPointer(float x, float y);
int  bf2IosPlayerState(void);
int  bf2IosWeaponState(void);
int  bf2IosSeatState(void);
int  bf2IosContextState(void);
void bf2IosDrainMetal(void);
}

namespace {

int g_logFd = -1;
std::atomic<bf2IosAlertCallback> g_alertCallback{nullptr};
struct sigaction g_prevSig[32];

void rawWrite(const char* s)
{
    if (!s) return;
    const size_t n = std::strlen(s);
    if (g_logFd >= 0) {
        ssize_t ignored = write(g_logFd, s, n);
        (void)ignored;
    } else {
        ssize_t ignored = write(STDERR_FILENO, s, n);
        (void)ignored;
    }
}

void writeHex(uintptr_t v)
{
    char buf[20];
    buf[0] = '0';
    buf[1] = 'x';
    static const char hex[] = "0123456789abcdef";
    int pos = 2;
    bool started = false;
    for (int shift = (int)(sizeof(uintptr_t) * 8 - 4); shift >= 0; shift -= 4) {
        const unsigned nib = (unsigned)((v >> shift) & 0xfu);
        if (nib || started || shift == 0) {
            started = true;
            buf[pos++] = hex[nib];
        }
    }
    buf[pos] = '\0';
    rawWrite(buf);
}

void crashHandler(int sig, siginfo_t* info, void* ctx)
{
    (void)ctx;
    rawWrite("\n[openbf2-ios] FATAL SIGNAL ");
    writeHex((uintptr_t)sig);
    if (info) {
        rawWrite(" fault=");
        writeHex((uintptr_t)info->si_addr);
    }
    rawWrite("\n");

    void* frames[48];
    const int count = backtrace(frames, 48);
    for (int i = 0; i < count; ++i) {
        rawWrite("  #");
        writeHex((uintptr_t)i);
        rawWrite(" ");
        writeHex((uintptr_t)frames[i]);
        Dl_info dli;
        if (dladdr(frames[i], &dli) && dli.dli_fname) {
            const char* base = std::strrchr(dli.dli_fname, '/');
            rawWrite(" ");
            rawWrite(base ? base + 1 : dli.dli_fname);
            if (dli.dli_sname) {
                rawWrite(" ");
                rawWrite(dli.dli_sname);
            }
            rawWrite("+");
            writeHex((uintptr_t)frames[i] - (uintptr_t)dli.dli_fbase);
        }
        rawWrite("\n");
    }

    if (sig >= 0 && sig < 32) {
        sigaction(sig, &g_prevSig[sig], nullptr);
    } else {
        signal(sig, SIG_DFL);
    }
    raise(sig);
}

void installCrashHandler()
{
    static bool installed = false;
    if (installed) return;
    installed = true;
    const int sigs[] = { SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT };
    for (int sig : sigs) {
        struct sigaction sa{};
        sa.sa_sigaction = crashHandler;
        sa.sa_flags = SA_SIGINFO | SA_RESETHAND;
        sigemptyset(&sa.sa_mask);
        sigaction(sig, &sa, &g_prevSig[sig]);
    }
}

void openLogFile(const char* logPath)
{
    if (!logPath || !*logPath) return;
    std::string path(logPath);
    std::string prev = path + ".prev";
    // Keep the previous session log for post-crash debugging.
    std::rename(path.c_str(), prev.c_str());

    const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return;

    g_logFd = fd;
    dup2(fd, STDOUT_FILENO);
    dup2(fd, STDERR_FILENO);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    setvbuf(stderr, nullptr, _IONBF, 0);
}

} // namespace

extern "C" {

BF2_IOS_EXPORT void bf2IosPrepareEnvironment(const char* gameDir,
                                             const char* logPath,
                                             const char* cacheDir)
{
    openLogFile(logPath);
    installCrashHandler();

    if (cacheDir && *cacheDir) {
        setenv("BF2_FX_NATIVE_CACHE", cacheDir, 1);
    }
    if (gameDir && *gameDir) {
        if (chdir(gameDir) != 0) {
            std::fprintf(stderr, "[openbf2-ios] chdir(%s) failed\n", gameDir);
        }
    }
    std::fprintf(stderr, "[openbf2-ios] prepared gameDir=%s cacheDir=%s\n",
                 gameDir ? gameDir : "(null)",
                 cacheDir ? cacheDir : "(null)");
    std::fflush(stderr);
}

BF2_IOS_EXPORT void bf2IosLog(const char* line)
{
    if (!line) return;
    std::fprintf(stderr, "[ios-ui] %s\n", line);
    std::fflush(stderr);
}

BF2_IOS_EXPORT void bf2IosSetAlertCallback(bf2IosAlertCallback cb)
{
    g_alertCallback.store(cb, std::memory_order_release);
}

// Called by MacSystem.cpp::showAlert on iOS.
void bf2IosShowAlert(const char* title, const char* message)
{
    std::fprintf(stderr, "[alert] %s: %s\n",
                 title ? title : "Battlefield 2",
                 message ? message : "");
    std::fflush(stderr);
    if (bf2IosAlertCallback cb = g_alertCallback.load(std::memory_order_acquire)) {
        cb(title ? title : "Battlefield 2", message ? message : "");
    }
}

BF2_IOS_EXPORT int bf2IosControlMap(void)
{
    return bf2IosPlayerControlMap();
}

BF2_IOS_EXPORT int bf2IosGetHudPointer(void)
{
    return bf2IosHudPointer();
}

BF2_IOS_EXPORT void bf2IosSetHudPointer(float x, float y)
{
    bf2IosPlaceHudPointer(x, y);
}

BF2_IOS_EXPORT void bf2IosGetPlayerStates(int32_t outStates[4])
{
    if (!outStates) return;
    outStates[0] = bf2IosPlayerState();
    outStates[1] = bf2IosWeaponState();
    outStates[2] = bf2IosSeatState();
    outStates[3] = bf2IosContextState();
}

} // extern "C"
