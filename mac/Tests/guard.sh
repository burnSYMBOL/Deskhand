#!/bin/bash
# Proves that blocking goes on when Deskhand is closed or crashes: guard.sh <Deskhand.app> <Check.app>
# Uses the real settings and Login Items, so it refuses to run once Deskhand has settings of its own. Cleans up after itself.
APP=$(cd "$1" && pwd); CHECK=$(cd "$2" && pwd); D=com.deskhand.Deskhand; P=~/Library/LaunchAgents/com.deskhand.blocking.plist; LOG=$(mktemp); BAD=0
if defaults read $D >/dev/null 2>&1 || [ -f "$P" ]; then echo "Deskhand is already in use here: not run"; exit 2; fi
say() { if [ "$1" = 0 ]; then echo "  ok      $2"; else echo "  FAILED  $2"; BAD=1; fi; }
clean() { pkill -f "$APP/Contents/MacOS/Deskhand"; pkill -f "$CHECK/Contents/MacOS"; launchctl bootout gui/$(id -u)/com.deskhand.blocking 2>/dev/null; rm -f "$P" "$LOG"; defaults delete $D 2>/dev/null; }
trap clean EXIT
prefs() {
  local j='{"welcomed":true,"snapOn":false,"mouseOn":false,"barOn":false,"mcOn":false,"quitOn":false,"menuIcon":false,"netOn":'$1',"blocked":[{"name":"Check","path":"'$CHECK'","bundleID":"com.deskhand.check"}]}'
  local h=$(printf '%s' "$j" | xxd -p | tr -d '\n'); defaults write $D prefs -data "$h" || exit 2
}
start() { open -g -n "$APP" --args --quiet; sleep 4; }
# the test app tries without a pause: how many downloads got through in 6 seconds?
through() { : > "$LOG"; sleep 6; echo $(grep -c '^got' "$LOG") $(grep -c '^stopped' "$LOG"); }
prefs true; start
MAIN=$(pgrep -f "Deskhand --quiet"); G=$(pgrep -f "Deskhand --guard"); [ -n "$MAIN" ] && [ -n "$G" ]; say $? "Deskhand and its background copy run"
open -g -n "$CHECK" --args "$LOG" web hammer; sleep 1
set -- $(through); [ $1 = 0 ] && [ $2 -gt 0 ]; say $? "Deskhand open: $1 got through, $2 stopped"
T=$(ps -o cputime= -p $G); kill $MAIN; : > "$LOG"; sleep 2; echo "          in the 2 seconds around closing: $(grep -c '^got' "$LOG") got through"
set -- $(through); [ $1 = 0 ] && [ $2 -gt 0 ]; say $? "Deskhand closed: $1 got through, $2 stopped"
start; MAIN=$(pgrep -f "Deskhand --quiet"); set -- $(through); [ $1 = 0 ] && [ $2 -gt 0 ]; say $? "opened again: $1 got through, $2 stopped"
kill -9 $MAIN; sleep 2; set -- $(through); [ $1 = 0 ] && [ $2 -gt 0 ]; say $? "Deskhand crashed: $1 got through, $2 stopped"
kill -9 $(pgrep -f "Deskhand --guard"); sleep 11; pgrep -f "Deskhand --guard" >/dev/null; say $? "macOS brings the background copy back"
prefs false; start; set -- $(through); [ $1 -gt 0 ]; say $? "blocking switched off: $1 got through"
[ ! -f "$P" ] && ! pgrep -f "Deskhand --guard" >/dev/null; say $? "and the background copy is gone"
exit $BAD
