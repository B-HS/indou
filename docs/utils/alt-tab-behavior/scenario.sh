#!/bin/bash
set -u
TOOLS="${1:?usage: scenario.sh <tools dir> <log file> <bundle id to restore>}"
LOG="${2:?log file}"
RESTORE="${3:?bundle id}"

wid() { "$TOOLS/widinfo" | grep "$1" | head -1 | awk '{print $1}'; }
front() { lsappinfo info -only name "$(lsappinfo front)" | sed -E 's/^"([^"]*)".*/\1/' | head -1; }
mark() { MARK=$(wc -l < "$LOG"); }
show() {
    sleep 0.9
    tail -n +$((MARK + 1)) "$LOG" | grep -E "session windows|commit focus|quit pid|focus wid" | sed -E 's/^.*\[com.hyunseokbyun.indou:([a-z]+)\]/  [\1]/' | cut -c1-200 | head -"${1:-6}"
    echo "  => front: $(front)"
}

open -a Dictionary; sleep 3; open -a Chess; sleep 2
CHESS=$(wid Chess); DICT=$(wid Dictionary)
echo "1 new launch then tap: order starts [$CHESS, $DICT], commit=$DICT"; mark; "$TOOLS/drive" tap > /dev/null; show
echo "2 tap again: commit=$CHESS"; mark; "$TOOLS/drive" tap > /dev/null; show
echo "3 activate Dictionary outside Indou then tap: current=$DICT commit=$CHESS"; open -a Dictionary; sleep 1.5; mark; "$TOOLS/drive" tap > /dev/null; show
open -a Calculator; sleep 2; CALC=$(wid Calculator)
echo "4 tap twice: order starts [$CALC, $CHESS, $DICT], commit=$DICT"; mark; "$TOOLS/drive" tap 2 > /dev/null; show
echo "5 windowless app in front then tap: current=0 selected=0 commit=$DICT"; open -a Chess; sleep 1.5; "$TOOLS/axclose" "$(pgrep -x Chess)" > /dev/null; sleep 1; mark; "$TOOLS/drive" tap > /dev/null; show
echo "6 close Calculator's only window: quit pid=$(pgrep -x Calculator) force=false"; mark; "$TOOLS/drive" close > /dev/null; show 8; sleep 1
pgrep -x Calculator > /dev/null && echo "  Calculator still running" || echo "  Calculator exited"
echo "7 hover: selection stays until the pointer really moves"; mark; "$TOOLS/drive" hover; show 4
STUBBORN=$(pgrep -f StubbornTest | head -1)
echo "8 close an app that ignores quit twice: quit pid=$STUBBORN force=false, then force=true"; mark; "$TOOLS/drive" forcequit > /dev/null; show 10
kill -0 "$STUBBORN" 2> /dev/null && echo "  stubborn app still running" || echo "  stubborn app exited"

osascript -e 'tell application "Dictionary" to quit' -e 'tell application "Chess" to quit' 2> /dev/null
open -b "$RESTORE"
