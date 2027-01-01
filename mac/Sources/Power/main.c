// Deskhand's charge limit for less than 80 percent, and the switch for Low Power Mode. Runs as root, because only root may work those.
// macOS starts it with the Mac while a limit is set, and otherwise only when Deskhand has something to say. It sleeps until macOS reports a change.
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <IOKit/IOMessage.h>
#include <dispatch/dispatch.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xpc/xpc.h>
#include "../CPriv/Hold.h"
#include "../CPriv/Smc.h"

static const char *Dir = "/Library/Application Support/Deskhand", *File = "/Library/Application Support/Deskhand/charge-limit";
static io_connect_t smc, root; static int limit = 100; static bool holding, once, wasOn; static IOPMAssertionID awake;

static void stayAwake(bool on) { // the Mac may turn its screen off, but falls asleep only once the battery is where it should be
    if (on && !awake) IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep, kIOPMAssertionLevelOn, CFSTR("Deskhand: charging to the limit"), &awake);
    if (!on && awake) { IOPMAssertionRelease(awake); awake = 0; }
}
static bool look(int *percent, bool *plugged) {
    CFTypeRef i = IOPSCopyPowerSourcesInfo(); if (!i) return false;
    CFArrayRef l = IOPSCopyPowerSourcesList(i); bool ok = false;
    for (CFIndex n = 0; l && n < CFArrayGetCount(l); n++) {
        CFDictionaryRef d = IOPSGetPowerSourceDescription(i, CFArrayGetValueAtIndex(l, n)); CFStringRef t = d ? CFDictionaryGetValue(d, CFSTR(kIOPSTypeKey)) : NULL;
        if (!t || !CFEqual(t, CFSTR(kIOPSInternalBatteryType))) continue;
        CFNumberRef c = CFDictionaryGetValue(d, CFSTR(kIOPSCurrentCapacityKey)); CFStringRef s = CFDictionaryGetValue(d, CFSTR(kIOPSPowerSourceStateKey));
        ok = c && CFNumberGetValue(c, kCFNumberIntType, percent); *plugged = s && CFEqual(s, CFSTR(kIOPSACPowerValue)); break;
    }
    if (l) CFRelease(l); CFRelease(i); return ok;
}
static bool work(void) {
    int p; bool on; if (!look(&p, &on)) return false;
    if (once && (p >= 100 || (wasOn && !on))) once = false;
    holding = dh_hold(holding, p, once ? 100 : limit, on && !wasOn); wasOn = on;
    stayAwake(on && !holding && !once && limit < 100);
    return dh_smc_hold(smc, holding);
}
static void changed(void *x) { work(); }
static void power(void *x, io_service_t s, natural_t what, void *arg) {
    if (what == kIOMessageSystemWillSleep || what == kIOMessageCanSystemSleep) {
        // Nobody watches the battery while the Mac sleeps, so it doesn't charge then unless it may go to 100.
        if (what == kIOMessageSystemWillSleep && limit < 100 && !once) dh_smc_hold(smc, true);
        IOAllowPowerChange(root, (long)arg);
    } else if (what == kIOMessageSystemHasPoweredOn) work();
}
static void keep(void) {
    mkdir(Dir, 0755);
    if (limit >= 100) { unlink(File); return; }
    FILE *f = fopen(File, "w"); if (f) { fprintf(f, "%d\n", limit); fclose(f); }
}
static void leave(void) { dh_smc_hold(smc, false); exit(0); } // the Mac charges as usual without this program
static bool low(bool on, bool charger) { // Low Power Mode, the switch in System Settings
    char *a[] = {"/usr/bin/pmset", charger ? "-c" : "-b", "lowpowermode", on ? "1" : "0", NULL}, *none[] = {NULL}; pid_t p; int s;
    return posix_spawn(&p, a[0], NULL, NULL, a, none) == 0 && waitpid(p, &s, 0) == p && WIFEXITED(s) && WEXITSTATUS(s) == 0;
}
static void message(xpc_connection_t c, xpc_object_t m) {
    if (xpc_get_type(m) != XPC_TYPE_DICTIONARY) return;
    struct stat s; uid_t who = xpc_connection_get_euid(c); // only the person at the screen
    xpc_object_t r = xpc_dictionary_create_reply(m); bool ok = false; int64_t want = xpc_dictionary_get_int64(m, "limit");
    bool here = who == 0 || (stat("/dev/console", &s) == 0 && s.st_uid == who);
    if (xpc_dictionary_get_value(m, "low")) {
        if (r) { xpc_dictionary_set_bool(r, "low", here && low(xpc_dictionary_get_bool(m, "low"), xpc_dictionary_get_bool(m, "charger"))); xpc_connection_send_message(c, r); xpc_release(r); }
        if (limit >= 100) { dh_smc_hold(smc, false); xpc_connection_send_barrier(c, ^{ leave(); }); }
        return;
    }
    if (here && want >= 20 && want <= 100) { limit = (int)want; once = xpc_dictionary_get_bool(m, "once"); holding = false; keep(); ok = work(); }
    if (r) { xpc_dictionary_set_bool(r, "ok", ok); xpc_connection_send_message(c, r); xpc_release(r); }
    if (limit >= 100) { dh_smc_hold(smc, false); xpc_connection_send_barrier(c, ^{ leave(); }); }
}
int main(void) {
    if (geteuid() != 0) { fputs("Deskhand starts this by itself.\n", stderr); return 1; }
    smc = dh_smc_open();
    FILE *f = fopen(File, "r"); if (f) { int n; if (fscanf(f, "%d", &n) == 1 && n >= 20 && n <= 100) limit = n; fclose(f); }
    signal(SIGTERM, SIG_IGN); dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue()); dispatch_source_set_event_handler(t, ^{ leave(); }); dispatch_resume(t);
    xpc_connection_t l = xpc_connection_create_mach_service("com.deskhand.power", dispatch_get_main_queue(), XPC_CONNECTION_MACH_SERVICE_LISTENER);
    xpc_connection_set_event_handler(l, ^(xpc_object_t c) {
        if (xpc_get_type(c) != XPC_TYPE_CONNECTION) return;
        xpc_connection_set_target_queue(c, dispatch_get_main_queue()); xpc_connection_set_event_handler(c, ^(xpc_object_t m) { message(c, m); }); xpc_connection_resume(c);
    });
    xpc_connection_resume(l);
    CFRunLoopAddSource(CFRunLoopGetMain(), IOPSNotificationCreateRunLoopSource(changed, NULL), kCFRunLoopDefaultMode);
    IONotificationPortRef port; io_object_t n; root = IORegisterForSystemPower(NULL, &port, power, &n);
    if (root) CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port), kCFRunLoopDefaultMode);
    if (limit < 100) work();
    else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (limit >= 100) leave(); });
    CFRunLoopRun();
}
