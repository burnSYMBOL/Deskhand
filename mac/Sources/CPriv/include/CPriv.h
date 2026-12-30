// The handful of macOS functions Apple ships without headers. Everything is looked up at run time,
// so a missing one turns a feature off instead of stopping the app from opening.
#pragma once
#include <notify.h>
#include <ApplicationServices/ApplicationServices.h>
#include <dispatch/dispatch.h>
#include <stdbool.h>
#include <stdint.h>

/// Closes every internet connection a process of this user has open. 0 when it worked.
int dh_cut(int pid);
/// The app a helper process works for (WebKit's network process -> the app showing the page).
int dh_responsible(int pid);
/// Calls back with a description of every new network connection on this Mac, and its number. The `uuid` in the description is the program's,
/// not the connection's. While connections are counted, NULL says that this one is over.
void dh_ask_again(bool on);
bool dh_watch_connections(dispatch_queue_t queue, void (^found)(CFDictionaryRef info, int64_t number));

typedef struct { int channels; int policies; int inet; } dh_fds;
/// What network handles a process holds. `inet` is only filled in when `deep` is true.
dh_fds dh_scan(int pid, bool deep);

/// The window number of an accessibility window, 0 if unknown.
CGWindowID dh_window_id(AXUIElementRef window);
/// Whether a window sits on a desktop other than the ones showing now.
/// (A closed window that its app keeps for later still counts as being on the current desktop.)
bool dh_window_elsewhere(CGWindowID window);
/// The I/O registry ID of the device that made an event, 0 if unknown.
uint64_t dh_event_sender(CGEventRef event);

// Battery (Limit.m)
bool dh_limit_supported(void);
int dh_limit_get(void); // 100 when there is none
bool dh_limit_set(int percent);
bool dh_limit_off(void);
bool dh_limit_once(void); // full this one time
int dh_charge_switch(void); // whether the chip has a switch for limits under 80: 0, 1 or 2
int dh_power(int limit, int once); // tells the helper. 1 done, 0 refused, -1 no helper
bool dh_should_hold(bool holding, int percent, int limit, bool justPluggedIn); // the rule the helper follows (Hold.h)

/// The energy a program of this user has used since it started, in nanojoules, as macOS counts it. False for programs of the system.
bool dh_energy(int pid, uint64_t *used, uint64_t *started);
