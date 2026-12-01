// [CHOSEN, not recovered] iOS port: iOS has no terminal or libncurses. The dedicated-server
// status monitor (Game/Main/StatusMonitorImpl/posix.cpp) gives up when initscr() returns null,
// so these inline stubs keep it building with zero runtime cost.
#pragma once
#ifdef __cplusplus
extern "C" {
#endif
typedef struct bf2_ios_window WINDOW;
typedef unsigned int chtype;
#ifndef TRUE
#define TRUE 1
#endif
#ifndef FALSE
#define FALSE 0
#endif
#define ERR (-1)
#define OK 0
#define KEY_DOWN 0402
#define KEY_UP 0403
#define KEY_BACKSPACE 0407
#define KEY_NPAGE 0522
#define KEY_PPAGE 0523
#define KEY_ENTER 0527
#define KEY_RESIZE 0632
#define stdscr ((WINDOW*)0)
#define curscr ((WINDOW*)0)
static inline WINDOW* initscr(void) { return 0; }
static inline int endwin(void) { return OK; }
static inline int cbreak(void) { return OK; }
static inline int noecho(void) { return OK; }
static inline int intrflush(WINDOW*, int) { return OK; }
static inline WINDOW* newwin(int, int, int, int) { return 0; }
static inline int delwin(WINDOW*) { return OK; }
static inline int nodelay(WINDOW*, int) { return OK; }
static inline int keypad(WINDOW*, int) { return OK; }
static inline int wgetch(WINDOW*) { return ERR; }
static inline int wmove(WINDOW*, int, int) { return OK; }
static inline int wrefresh(WINDOW*) { return OK; }
static inline int werase(WINDOW*) { return OK; }
static inline int refresh(void) { return OK; }
static inline int nonl(void) { return OK; }
static inline int wtouchln(WINDOW*, int, int, int) { return OK; }
static inline int touchwin(WINDOW*) { return OK; }
static inline int getmaxy(const WINDOW*) { return 0; }
static inline int getmaxx(const WINDOW*) { return 0; }
static inline int clearok(WINDOW*, int) { return OK; }
static inline int scrollok(WINDOW*, int) { return OK; }
static inline int wclear(WINDOW*, int) { return OK; }
static inline int wnoutrefresh(WINDOW*) { return OK; }
static inline int doupdate(void) { return OK; }
static inline int waddstr(WINDOW*, const char*) { return OK; }
static inline int waddnstr(WINDOW*, const char*, int) { return OK; }
static inline int wclrtoeol(WINDOW*) { return OK; }
static inline int mvwaddstr(WINDOW*, int, int, const char*) { return OK; }
static inline int mvwprintw(WINDOW*, int, int, const char*, ...) { return OK; }
static inline int wprintw(WINDOW*, const char*, ...) { return OK; }
#define getmaxyx(w, y, x) ((y) = 0, (x) = 0)
#ifdef __cplusplus
}
#endif
