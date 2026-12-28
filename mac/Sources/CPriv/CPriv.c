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

bool dh_watch_connections(dispatch_queue_t queue, void (^found)(CFDictionaryRef)) {
    void *lib = dlopen("/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics", RTLD_LAZY);
    if (!lib) return false;
    void *(*create)(CFAllocatorRef, dispatch_queue_t, void (^)(void *, void *)) = dlsym(lib, "NStatManagerCreate");
    int (*tcp)(void *) = dlsym(lib, "NStatManagerAddAllTCP");
    int (*udp)(void *) = dlsym(lib, "NStatManagerAddAllUDP");
    void (*onInfo)(void *, void (^)(CFDictionaryRef)) = dlsym(lib, "NStatSourceSetDescriptionBlock");
    void (*ask)(void *) = dlsym(lib, "NStatSourceQueryDescription");
    void (*onEnd)(void *, void (^)(void)) = dlsym(lib, "NStatSourceSetRemovedBlock");
    if (!create || !tcp || !udp || !onInfo || !ask) return false;
    void *manager = create(kCFAllocatorDefault, queue, ^(void *source, void *unused) {
        onInfo(source, ^(CFDictionaryRef d) { if (d) found(d); });
        ask(source);
        if (ask_again && onEnd) {
            __block bool gone = false; // both happen on this queue
            onEnd(source, ^{ gone = true; });
            const int ms[] = {10, 30, 80, 250, 1000, 4000};
            for (int i = 0; i < 6; i++) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms[i] * NSEC_PER_MSEC), queue, ^{ if (!gone) ask(source); });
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
