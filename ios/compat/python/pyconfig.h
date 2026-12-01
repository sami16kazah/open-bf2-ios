/* [CHOSEN, not recovered] iOS port: OpenBF2's macOS arm64 configure output for Python 2.3
 * (Code/BF2/External/python-embedded/macos/pyconfig.h, next on the include path), with
 * process-spawning, PTY, and ncurses features disabled for the iOS SDK (arm64-apple-ios). */
#include_next <pyconfig.h>
#undef HAVE_NCURSES_H
#undef HAVE_CURSES_H
#undef HAVE_FORK
#undef HAVE_FORK1
#undef HAVE_FORKPTY
#undef HAVE_OPENPTY
#undef HAVE_DEV_PTMX
#undef HAVE_DEV_PTC
#undef HAVE__GETPTY
#undef HAVE_EXECV
#undef HAVE_SYSTEM
#undef HAVE_POPEN
#undef HAVE_WAIT
#undef HAVE_WAITPID
#undef HAVE_GETLOADAVG
#undef HAVE_CONFSTR
#undef HAVE_SETPGRP
#undef HAVE_CTERMID
#undef HAVE_CTERMID_R
