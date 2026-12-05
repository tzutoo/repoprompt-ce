#include "startup_termination_signal.h"

#include <errno.h>
#include <string.h>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

static volatile LONG rpce_startup_sigterm_flag = 0;
static int rpce_startup_sigterm_installed = 0;

static BOOL WINAPI rpce_startup_win_ctrl_handler(DWORD ctrl_type) {
    switch (ctrl_type) {
    case CTRL_C_EVENT:
    case CTRL_BREAK_EVENT:
    case CTRL_CLOSE_EVENT:
    case CTRL_SHUTDOWN_EVENT:
        InterlockedExchange(&rpce_startup_sigterm_flag, 1);
        return TRUE;
    default:
        return FALSE;
    }
}

int rpce_startup_sigterm_install(void) {
    InterlockedExchange(&rpce_startup_sigterm_flag, 0);
    if (!SetConsoleCtrlHandler(rpce_startup_win_ctrl_handler, TRUE)) {
        return (int)GetLastError();
    }
    rpce_startup_sigterm_installed = 1;
    return 0;
}

int rpce_startup_sigterm_requested(void) {
    return InterlockedCompareExchange(&rpce_startup_sigterm_flag, 0, 0) != 0;
}

int rpce_startup_sigterm_restore(void) {
    if (!rpce_startup_sigterm_installed) return 0;
    rpce_startup_sigterm_installed = 0;
    return SetConsoleCtrlHandler(rpce_startup_win_ctrl_handler, FALSE) ? 0 : (int)GetLastError();
}
#else
#include <signal.h>

static volatile sig_atomic_t rpce_startup_sigterm_flag = 0;
static struct sigaction rpce_startup_sigterm_previous;
static int rpce_startup_sigterm_installed = 0;

static void rpce_startup_sigterm_record(int signal_number) {
    (void)signal_number;
    rpce_startup_sigterm_flag = 1;
}

int rpce_startup_sigterm_install(void) {
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_handler = rpce_startup_sigterm_record;
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_RESTART;
    rpce_startup_sigterm_flag = 0;
    if (sigaction(SIGTERM, &action, &rpce_startup_sigterm_previous) != 0) return errno;
    rpce_startup_sigterm_installed = 1;
    return 0;
}

int rpce_startup_sigterm_requested(void) {
    return rpce_startup_sigterm_flag != 0;
}

int rpce_startup_sigterm_restore(void) {
    if (!rpce_startup_sigterm_installed) return 0;
    rpce_startup_sigterm_installed = 0;
    return sigaction(SIGTERM, &rpce_startup_sigterm_previous, NULL) == 0 ? 0 : errno;
}
#endif
