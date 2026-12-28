#include "RepoPromptTestSandboxPreflight.h"

#include <stdio.h>
#ifndef _WIN32
    #include <sysexits.h>
    #include <unistd.h>
#else
    #include <stdlib.h>
#endif
#ifndef EX_CONFIG
    #define EX_CONFIG 78
#endif

#if !defined(__APPLE__)
    #include <stdlib.h>

// Non-Apple isolation has no NSUserDefaults suite swizzle (the Objective-C
// implementation in RepoPromptTestDefaults.m is Apple-only). Redirect HOME
// (and XDG_CONFIG_HOME) to a fresh temporary directory before any test code
// runs, so `UserDefaults.standard` is backed by throwaway storage. The
// temporary directory is intentionally leaked: test processes are short
// lived and CI machines are ephemeral.
bool rp_test_install_defaults(void) {
    #ifdef _WIN32
        return true;
    #else
        char tmpl[] = "/tmp/rpce-test-home-XXXXXX";
        char *dir = mkdtemp(tmpl);
        if (!dir) {
            return false;
        }
        if (setenv("HOME", dir, 1) != 0 || setenv("XDG_CONFIG_HOME", dir, 1) != 0) {
            return false;
        }
        return true;
    #endif
}

bool rp_test_is_isolated_defaults(const void *defaults) {
    return defaults != NULL;
}
#else
extern bool rp_test_install_defaults(void);
#endif
static bool gPreflightPassed = false;

bool rp_test_sandbox_preflight_passed(void) {
#if defined(_WIN32)
    // The .CRT$XCU constructor below does not reliably run for swift-test
    // bundles on Windows; install lazily on first query instead.
    if (!gPreflightPassed) {
        if (!rp_test_install_defaults()) return false;
        gPreflightPassed = true;
    }
#endif
    return gPreflightPassed;
}

// Discovery also loads the bundle and can run code before XCTest setUp.
#if defined(_WIN32)
    #define RP_TEST_CONSTRUCTOR_FN
#else
    #define RP_TEST_CONSTRUCTOR_FN __attribute__((constructor))
#endif
RP_TEST_CONSTRUCTOR_FN static void rp_test_sandbox_preflight(void) {
    if (!rp_test_install_defaults()) {
        fputs("RepoPromptTests refused to start: cannot isolate standard preferences.\n", stderr);
        _exit(EX_CONFIG);
    }
    gPreflightPassed = true;
}

#if defined(_WIN32)
    #pragma section(".CRT$XCU", read)
    __declspec(allocate(".CRT$XCU")) static void (*rp_test_preflight_ctor)(void) = rp_test_sandbox_preflight;
#endif
