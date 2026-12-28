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
/// Calls back with a description of every new network connection on this Mac.
void dh_ask_again(bool on);
bool dh_watch_connections(dispatch_queue_t queue, void (^found)(CFDictionaryRef info));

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
