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

/// Counts what every connection moves. macOS adds it up by itself: `began` comes when a connection is new, `ended` with the final sums when it is over, so nobody has to look in between.
/// dh_data_ask brings `ended` with the sums so far for every open connection, and then calls back. Sums only ever grow.
void *dh_data_start(dispatch_queue_t queue, void (^began)(int64_t number, int pid, const char *name), void (^sum)(int64_t number, uint64_t down, uint64_t up, bool over));
void dh_data_ask(void *m, void (^done)(void));
void dh_data_stop(void *m);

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
/// Plays what these Core Audio processes play at another volume, on the output with this UID. NULL when macOS doesn't allow it.
void *dh_tap_start(const uint32_t *processes, int count, const char *output, float gain);
void dh_tap_gain(void *tap, float gain);
void dh_tap_stop(void *tap);
int dh_low(bool on, bool charger); // has the helper turn Low Power Mode on or off, for the battery or the charger. 1 done, 0 refused, -1 no helper that can
int dh_tcc(const char *service); // 0 allowed, 1 refused, 2 not asked yet
void dh_tcc_ask(const char *service, void (^done)(bool));
bool dh_should_hold(bool holding, int percent, int limit, bool justPluggedIn); // the rule the helper follows (Hold.h)

/// macOS keeps everything an app starts together in one group, also for its own programs, and adds up what the group used, including programs that have ended. Anybody may read it. Joules.
bool dh_group(int pid, uint64_t *group);
bool dh_group_use(uint64_t group, double *processor, double *graphics, double *seconds); // seconds: how long it has had programs
/// What the parts of the chip used since the Mac started, in joules. False when this Mac doesn't tell.
bool dh_chip(double *processor, double *graphics, double *memory);
double dh_watts(const char *key); // a power meter of the Mac, such as PDBR for the light of the screen. Below zero: there is none
int dh_parent(int pid);
uint64_t dh_started(int pid); // 0 for programs of the system
