/*
 * repo_process_security.c
 */

#include "repo_process_security.h"

#if defined(__APPLE__)
#include <sys/types.h>
#include <sys/ptrace.h>

#ifndef PT_DENY_ATTACH
#define PT_DENY_ATTACH 31
#endif
#elif defined(__linux__)
#include <sys/prctl.h>
#endif

int repo_deny_debugger_attachment(void)
{
#if defined(__APPLE__)
    return ptrace(PT_DENY_ATTACH, 0, 0, 0);
#elif defined(__linux__)
    return prctl(PR_SET_DUMPABLE, 0, 0, 0, 0);
#else
    return 0;
#endif
}
