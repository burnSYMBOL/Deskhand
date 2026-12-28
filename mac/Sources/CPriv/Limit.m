// macOS's own charge limit (macOS 26.4 and later), the one in System Settings > Battery. It works for any program, needs no password,
// and the battery chip keeps to it by itself, also while the Mac sleeps. It only takes 80 to 100 percent.
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <dlfcn.h>
#include "CPriv.h"

static id client(void) {
    static id c; static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_LAZY);
        Class k = NSClassFromString(@"PowerUISmartChargeClient"); SEL make = NSSelectorFromString(@"initWithClientName:");
        for (NSString *s in @[@"isMCLSupported", @"isMCLCurrentlyEnabled:", @"getMCLLimitWithError:", @"enableMCL:", @"disableMCL:", @"setMCLLimit:error:", @"temporarilyDisableMCL:"])
            if (![k instancesRespondToSelector:NSSelectorFromString(s)]) return;
        if ([k instancesRespondToSelector:make]) c = ((id (*)(id, SEL, id))objc_msgSend)([k alloc], make, @"Deskhand");
    });
    return c;
}
static bool ask(const char *s) {
    id c = client(); NSError *e = nil; if (!c) return false;
    @try { return ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(c, sel_registerName(s), &e) && !e; } @catch (id x) { return false; }
}
bool dh_limit_supported(void) { id c = client(); @try { return c && ((BOOL (*)(id, SEL))objc_msgSend)(c, sel_registerName("isMCLSupported")); } @catch (id x) { return false; } }
int dh_limit_get(void) {
    id c = client(); NSError *e = nil; if (!c) return 100;
    @try {
        if (((NSUInteger (*)(id, SEL, NSError **))objc_msgSend)(c, sel_registerName("isMCLCurrentlyEnabled:"), &e) != 1 || e) return 100;
        return ((unsigned char (*)(id, SEL, NSError **))objc_msgSend)(c, sel_registerName("getMCLLimitWithError:"), &e);
    } @catch (id x) { return 100; }
}
bool dh_limit_set(int percent) {
    if (percent < 80 || percent > 99 || !ask("enableMCL:")) return false; // macOS crashes the caller below 80
    id c = client(); NSError *e = nil;
    @try { return ((BOOL (*)(id, SEL, unsigned char, NSError **))objc_msgSend)(c, sel_registerName("setMCLLimit:error:"), (unsigned char)percent, &e) && !e; } @catch (id x) { return false; }
}
bool dh_limit_off(void) { return ask("disableMCL:"); }
bool dh_limit_once(void) { return ask("temporarilyDisableMCL:"); }
