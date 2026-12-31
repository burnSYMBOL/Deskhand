#include "CPriv.h"
#include <arpa/inet.h>
#include <dlfcn.h>
#include <libproc.h>
#include <netinet/in.h>
#include <sys/socket.h>

static void *sym(const char *name) { return dlsym(RTLD_DEFAULT, name); }

int dh_cut(int pid) {
    static int (*f)(int, int); static dispatch_once_t once;
    dispatch_once(&once, ^{ f = sym("pid_shutdown_sockets"); });
    return f && pid > 1 ? f(pid, 2) : -1;
}

int dh_responsible(int pid) {
    static int (*f)(int); static dispatch_once_t once;
    dispatch_once(&once, ^{ f = sym("responsibility_get_pid_responsible_for_pid"); });
    int r = f ? f(pid) : pid;
    return r > 0 ? r : pid;
}

// A socket has no address yet when it is announced. While connections are counted, ask again a moment later.
static _Atomic bool ask_again;
void dh_ask_again(bool on) { ask_again = on; }

bool dh_watch_connections(dispatch_queue_t queue, void (^found)(CFDictionaryRef, int64_t)) {
    void *lib = dlopen("/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics", RTLD_LAZY);
    if (!lib) return false;
    void *(*create)(CFAllocatorRef, dispatch_queue_t, void (^)(void *, void *)) = dlsym(lib, "NStatManagerCreate");
    int (*tcp)(void *) = dlsym(lib, "NStatManagerAddAllTCP");
    int (*udp)(void *) = dlsym(lib, "NStatManagerAddAllUDP");
    void (*onInfo)(void *, void (^)(CFDictionaryRef)) = dlsym(lib, "NStatSourceSetDescriptionBlock");
    void (*ask)(void *) = dlsym(lib, "NStatSourceQueryDescription");
    void (*onEnd)(void *, void (^)(void)) = dlsym(lib, "NStatSourceSetRemovedBlock");
    if (!create || !tcp || !udp || !onInfo || !ask) return false;
    static int64_t last; // only touched on this queue
    void *manager = create(kCFAllocatorDefault, queue, ^(void *source, void *unused) {
        const int64_t number = ++last;
        onInfo(source, ^(CFDictionaryRef d) { if (d) found(d, number); });
        ask(source);
        if (ask_again && onEnd) {
            __block bool gone = false; // both happen on this queue
            onEnd(source, ^{ gone = true; found(NULL, number); });
            const int ms[] = {3, 10, 30, 80, 250, 1000, 4000};
            for (int i = 0; i < 7; i++) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms[i] * NSEC_PER_MSEC), queue, ^{ if (!gone) ask(source); });
        }
    });
    if (!manager) return false;
    tcp(manager); udp(manager);
    return true;
}

dh_fds dh_scan(int pid, bool deep) {
    dh_fds r = {0};
    struct proc_fdinfo fds[1024];
    int n = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, sizeof fds) / (int)sizeof *fds;
    for (int i = 0; i < n; i++) {
        if (fds[i].proc_fdtype == 10) r.channels++;
        else if (fds[i].proc_fdtype == 9) r.policies++;
        else if (deep && fds[i].proc_fdtype == PROX_FDTYPE_SOCKET) {
            struct socket_fdinfo s;
            if (proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO, &s, sizeof s) != sizeof s) continue;
            int kind = s.psi.soi_kind;
            if (kind != SOCKINFO_TCP && kind != SOCKINFO_IN) continue;
            struct in_sockinfo *in = kind == SOCKINFO_TCP ? &s.psi.soi_proto.pri_tcp.tcpsi_ini : &s.psi.soi_proto.pri_in;
            if (in->insi_fport == 0) continue; // not talking to anyone
            bool local = in->insi_vflag & INI_IPV4
                ? (ntohl(in->insi_faddr.ina_46.i46a_addr4.s_addr) >> 24) == 127
                : IN6_IS_ADDR_LOOPBACK(&in->insi_faddr.ina_6);
            if (!local) r.inet++;
        }
    }
    return r;
}

CGWindowID dh_window_id(AXUIElementRef window) {
    static AXError (*f)(AXUIElementRef, CGWindowID *); static dispatch_once_t once;
    dispatch_once(&once, ^{ f = sym("_AXUIElementGetWindow"); });
    CGWindowID id = 0;
    return f && f(window, &id) == kAXErrorSuccess ? id : 0;
}

bool dh_window_elsewhere(CGWindowID window) {
    static int (*conn)(void); static CFArrayRef (*spaces)(int, int, CFArrayRef); static dispatch_once_t once;
    dispatch_once(&once, ^{ conn = sym("CGSMainConnectionID"); spaces = sym("CGSCopySpacesForWindows"); });
    if (!conn || !spaces) return true; // unknown: assume it is open, so nothing gets quit by mistake
    int32_t v = (int32_t)window;
    CFNumberRef n = CFNumberCreate(NULL, kCFNumberSInt32Type, &v);
    CFArrayRef list = CFArrayCreate(NULL, (const void **)&n, 1, &kCFTypeArrayCallBacks);
    CFArrayRef all = spaces(conn(), 7, list), here = spaces(conn(), 5, list); // every desktop, the current ones
    bool on = (all ? CFArrayGetCount(all) : 0) > (here ? CFArrayGetCount(here) : 0);
    if (all) CFRelease(all);
    if (here) CFRelease(here);
    CFRelease(list); CFRelease(n);
    return on;
}

uint64_t dh_event_sender(CGEventRef event) {
    static CFTypeRef (*copy)(CGEventRef); static uint64_t (*sender)(CFTypeRef); static dispatch_once_t once;
    dispatch_once(&once, ^{ copy = sym("CGEventCopyIOHIDEvent"); sender = sym("IOHIDEventGetSenderID"); });
    if (!copy || !sender) return 0;
    CFTypeRef hid = copy(event);
    if (!hid) return 0;
    uint64_t id = sender(hid);
    CFRelease(hid);
    return id;
}

// ---- The charge limit helper ----
#include "Smc.h"
#include <xpc/xpc.h>
int dh_charge_switch(void) { static int k = -1; if (k < 0) { io_connect_t c = dh_smc_open(); k = c ? dh_smc_kind(c) : 0; if (c) IOServiceClose(c); } return k; }
int dh_power(int limit, int once) {
    if (access("/Library/LaunchDaemons/com.deskhand.power.plist", F_OK) != 0) return -1;
    xpc_connection_t c = xpc_connection_create_mach_service("com.deskhand.power", NULL, XPC_CONNECTION_MACH_SERVICE_PRIVILEGED);
    xpc_connection_set_event_handler(c, ^(xpc_object_t e) {}); xpc_connection_resume(c);
    xpc_object_t m = xpc_dictionary_create(NULL, NULL, 0); xpc_dictionary_set_int64(m, "limit", limit); xpc_dictionary_set_bool(m, "once", once != 0);
    __block int done = -1; dispatch_semaphore_t s = dispatch_semaphore_create(0);
    xpc_connection_send_message_with_reply(c, m, dispatch_get_global_queue(0, 0), ^(xpc_object_t r) { if (xpc_get_type(r) == XPC_TYPE_DICTIONARY) done = xpc_dictionary_get_bool(r, "ok"); dispatch_semaphore_signal(s); });
    long late = dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    int out = late ? -1 : done; xpc_connection_cancel(c); xpc_release(m); return out;
}
#include "Hold.h"
bool dh_should_hold(bool h, int p, int l, bool j) { return dh_hold(h, p, l, j); }

#include <sys/resource.h>
#include <libproc.h>
uint64_t dh_started(int pid) { struct rusage_info_v6 r = {0}; return proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&r) ? 0 : r.ri_proc_start_abstime; }
int dh_parent(int pid) { struct proc_bsdshortinfo i; return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &i, sizeof i) == (int)sizeof i ? (int)i.pbsi_ppid : -1; }
bool dh_group(int pid, uint64_t *group) { uint64_t c[5] = {0}; if (proc_pidinfo(pid, 20, 0, c, sizeof c) <= 0) return false; *group = c[0]; return c[0] != 0; }
bool dh_group_use(uint64_t group, double *processor, double *graphics, double *seconds) {
    static int (*f)(uint64_t, void *, size_t); static dispatch_once_t once; dispatch_once(&once, ^{ f = sym("coalition_info_resource_usage"); });
    uint64_t u[80] = {0}; if (!f || f(group, u, sizeof u)) return false;
    // work done for another group counts there
    *processor = ((double)u[11] + (double)u[20] - (double)u[21]) / 1e9; *graphics = ((double)u[41] + (double)u[42] - (double)u[43]) / 1e9; *seconds = (double)u[2] / 1e9; return true;
}
#include <CoreFoundation/CoreFoundation.h>
bool dh_chip(double *processor, double *graphics, double *memory) {
    static CFDictionaryRef (*sample)(void *, CFMutableDictionaryRef, CFTypeRef); static CFStringRef (*name)(CFDictionaryRef), (*unit)(CFDictionaryRef); static int64_t (*value)(CFDictionaryRef, int);
    static void *from; static CFMutableDictionaryRef list; static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *l = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY); if (!l) return;
        CFMutableDictionaryRef (*group)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t) = dlsym(l, "IOReportCopyChannelsInGroup");
        void *(*subscribe)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef) = dlsym(l, "IOReportCreateSubscription");
        sample = dlsym(l, "IOReportCreateSamples"); name = dlsym(l, "IOReportChannelGetChannelName"); unit = dlsym(l, "IOReportChannelGetUnitLabel"); value = dlsym(l, "IOReportSimpleGetIntegerValue");
        if (!group || !subscribe || !sample || !name || !unit || !value) return;
        CFMutableDictionaryRef all = group(CFSTR("Energy Model"), NULL, 0, 0, 0); if (all) { from = subscribe(NULL, all, &list, 0, NULL); CFRelease(all); }
    });
    *processor = *graphics = *memory = 0; if (!from) return false;
    CFDictionaryRef s = sample(from, list, NULL); if (!s) return false;
    CFArrayRef a = CFDictionaryGetValue(s, CFSTR("IOReportChannels"));
    for (CFIndex i = 0; a && i < CFArrayGetCount(a); i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(a, i); CFStringRef n = name(c), u = unit(c); if (!n || !u) continue;
        double *to = CFStringHasSuffix(n, CFSTR("CPU Energy")) ? processor : CFStringHasSuffix(n, CFSTR("GPU Energy")) ? graphics : CFStringHasPrefix(n, CFSTR("DRAM")) || CFStringHasPrefix(n, CFSTR("DCS")) || CFStringHasPrefix(n, CFSTR("AMCC")) ? memory : NULL; if (!to) continue;
        double k = CFStringHasPrefix(u, CFSTR("nJ")) ? 1e-9 : CFStringHasPrefix(u, CFSTR("uJ")) ? 1e-6 : CFStringHasPrefix(u, CFSTR("mJ")) ? 1e-3 : 0; *to += (double)value(c, 0) * k;
    }
    CFRelease(s); return *processor > 0;
}
double dh_watts(const char *key) {
    io_connect_t c = dh_smc_open(); if (!c) return -1; uint8_t b[32]; float f = -1; if (dh_smc_read(c, key, b) == 4) memcpy(&f, b, 4); IOServiceClose(c);
    return f >= 0 && f < 1000 ? f : -1; // also refuses what isn't a number
}
