#!/bin/sh
# Tests/31-box-detail.test.sh - the box detail pane and the bar under the list: the space (`box info`)
# and when it is read, which buttons each state enables, View, Open Shell and Run an Agent in
# Terminal... (their .command files), Recreate (which opens the Recreate window, Tests/66) and
# Delete with its question.
#
# agent-vm is the fake: status from fixtures/agentvm/status-variety.json (s3 running, try1
# unresponsive, cadabra-spike stopped and disposable), and `box info` from
# fixtures/agentvm/box-info.json, which describes cadabra-spike. Finder and Terminal are
# fake_open.sh.
#
# POSIX sh only. Validate with "sh -n", never "bash -n".
. "${OMCTEST_LIB:?set OMCTEST_LIB, or run via: appletbuilder test}"
. "$OMCTEST_TESTS/lib.test.agentvm.sh"

import_view_ids "$APP_SCRIPTS/lib.agentvm.main.sh"
[ -n "$MAIN_BOXES_ID" ] && [ -n "$MAIN_BOX_SPACE_ID" ] && [ -n "$MAIN_BOX_VIEW_ID" ] && [ -n "$MAIN_BOX_AGENT_ID" ] \
    && [ -n "$MAIN_BOX_RECREATE_ID" ] && [ -n "$MAIN_BOX_DELETE_ID" ] && [ -n "$MAIN_BOX_NONE_ID" ] || {
    printf '31-box-detail: no view ids imported from lib.agentvm.main.sh\n' >&2
    exit 1
}

AGENTVM_APP_AGENT_VM="$FAKE_AGENTVM"
AGENTVM_APP_PS="$TEST_HELPERS/fake_ps.sh"
AGENTVM_APP_SLEEP="$TEST_HELPERS/fake_sleep.sh"
AGENTVM_APP_OPEN="$TEST_HELPERS/fake_open.sh"
FAKE_SLEEP_LOG="$OMCTEST_WORK/sleeps"
FAKE_OPEN_LOG="$OMCTEST_WORK/opened"
TZ=UTC
export AGENTVM_APP_AGENT_VM AGENTVM_APP_PS AGENTVM_APP_SLEEP AGENTVM_APP_OPEN FAKE_SLEEP_LOG FAKE_OPEN_LOG TZ
PB="$OMC_OMC_SUPPORT_PATH/pasteboard"
UUID="$OMC_ACTIONUI_WINDOW_UUID"
APP_PID="${OMC_APP_PROCESS_ID:?31-box-detail: OMC_APP_PROCESS_ID is not set}"
KEPT='(.boxes[] | select(.box.name == "cadabra-spike")).box.disposable = false'

# store <jq edit of status-variety.json>  ->  the fake answers status with that.
store() {
    /usr/bin/jq "$1" "$FIXTURES_AGENTVM/status-variety.json" > "$FAKE_AGENTVM_DIR/status.json"
}

open_window() {
    ui_reset
    omc_control_defaults AgentVM
    omc_run AgentVM.main.init
}

poll() {
    ( AGENTVM_APP_POLL_PASSES="$1"; export AGENTVM_APP_POLL_PASSES; omc_run AgentVM.main.poll )
}

# repaint  ->  one pass of the poll loop that paints: without the answer kept beside the rows, as
# when it is older than MAIN_POLL_FRESH_SECONDS. A pass whose answer is the one the window shows
# paints nothing, and these checks change what the pane shows besides status (a measurement in
# the cache, a log file on disk).
repaint() {
    /bin/rm -f "$TMPDIR/AgentVM/$UUID/status.json"
    poll 1
}

# select_box <name>  ->  a click on that card (an empty name deselects).
select_box() {
    omc_table_cell "$MAIN_BOXES_ID" 1 "$1"
    omc_trigger "$MAIN_BOXES_ID"
    omc_run AgentVM.main.box.selected
}

# asks  ->  how many times the fake was asked to measure a box.
asks() {
    fake_log | /usr/bin/grep -c '^box info'
}

enabled() {
    [ "$(ui_enabled "$1")" = "1" ] && echo 1 || echo 0
}

# buttons  ->  the box's buttons, enabled (1) or not: View, Open Shell, Run an Agent, Recreate,
# Delete.
buttons() {
    printf '%s %s %s %s %s\n' "$(enabled "$MAIN_BOX_VIEW_ID")" \
        "$(enabled "$MAIN_BOX_SHELL_ID")" "$(enabled "$MAIN_BOX_AGENT_ID")" \
        "$(enabled "$MAIN_BOX_RECREATE_ID")" "$(enabled "$MAIN_BOX_DELETE_ID")"
}

# clear_alerts  ->  no pending alert on the window (it lives in the virtual window, which ui_reset
# wipes), and none recorded. The handlers that run next repaint what the checks read.
clear_alerts() {
    alerts_reset
    ui_reset
}

pending() {
    "$PB" "agentvm_box_$1_$UUID" get
}

# opened_file  ->  the .command file the last `open -a Terminal` was given.
opened_file() {
    /usr/bin/tail -1 "$FAKE_OPEN_LOG" | /usr/bin/sed -n 's/^-a Terminal //p'
}

fake_reset
store '.'
open_window

# -----------------------------------------------------------------------------------------------
section "a box's space, read when it is selected"
check "nothing selected at opening: nothing measured" "0" "$(asks)"
select_box cadabra-spike
check_status "the handler exits cleanly" 0
check "agent-vm measures the selected box once" "box info cadabra-spike --json" "$(fake_log | /usr/bin/grep '^box info')"
check "its space, and its own"  "40.2 GB; Delete frees 2.1 GB" "$(ui_value "$MAIN_BOX_SPACE_ID")"

section "the poll loop does not measure again; activation does"
: > "$FAKE_AGENTVM_DIR/log"
poll 2
check "status only"             "0" "$(asks)"
check "the space is still shown" "40.2 GB" "$(ui_value "$MAIN_BOX_SPACE_ID" | /usr/bin/cut -d';' -f1)"
/usr/bin/jq '.diskUsage.bytes = 41000000000' "$FIXTURES_AGENTVM/box-info.json" > "$FAKE_AGENTVM_DIR/box-info-cadabra-spike.json"
omc_run AgentVM.main.activated
check "activation: once"        "1" "$(asks)"
check "  with the new size"     "41.0 GB" "$(ui_value "$MAIN_BOX_SPACE_ID" | /usr/bin/cut -d';' -f1)"
/bin/rm -f "$FAKE_AGENTVM_DIR/box-info-cadabra-spike.json"

section "measurements belong to the box they were read for"
"$PB" "agentvm_box_$UUID" set s3
repaint
check "s3, with cadabra-spike's row in the cache: no size shown" "not measured" "$(ui_value "$MAIN_BOX_SPACE_ID")"
select_box s3
check "a box agent-vm cannot measure says why" "not measured: no box s3; \`agent-vm box list\` shows the existing ones" \
    "$(ui_value "$MAIN_BOX_SPACE_ID")"
"$PB" "agentvm_box_$UUID" set cadabra-spike
repaint
check "cadabra-spike after s3's failure: its own last measurement, not s3's reason" "41.0 GB" "$(ui_value "$MAIN_BOX_SPACE_ID" | /usr/bin/cut -d';' -f1)"
select_box try1
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.activated
check "activation with a box that does not answer selected: not measured, so not waited for" "0" "$(asks)"
select_box try1
check "  selecting it measures it, after painting" "1" "$(asks)"
/usr/bin/jq 'del(.diskUsage.unsharedBytes)' "$FIXTURES_AGENTVM/box-info.json" > "$FAKE_AGENTVM_DIR/box-info-cadabra-spike.json"
select_box cadabra-spike
check "a volume that does not report the box's own part: all of it only" "40.2 GB" "$(ui_value "$MAIN_BOX_SPACE_ID")"
/bin/rm -f "$FAKE_AGENTVM_DIR/box-info-cadabra-spike.json"

# -----------------------------------------------------------------------------------------------
section "a running box's memory: read with its entry when it is selected"
# s3 runs (status-variety.json); its entry with the figures of box-status-running.json, as
# `box info` and `box status` of agent-vm 0.8.12 answer for a running box.
MEMORY="$(/usr/bin/jq -c .memory "$FIXTURES_AGENTVM/box-status-running.json")"
s3_entry() {
    /usr/bin/jq --argjson memory "$MEMORY" "$1"' | .boxes[] | select(.box.name == "s3") | .memory = $memory' "$FIXTURES_AGENTVM/status-variety.json"
}
# memory_writes  ->  how many times the Memory row was written since the window opened.
memory_writes() {
    /usr/bin/awk -F'\t' -v id="$MAIN_BOX_MEMORY_ID" '$2 == id' "$OMCTEST_UI/journal.tsv" | /usr/bin/awk 'END { print NR }'
}
s3_entry '.' | /usr/bin/jq '. + {diskUsage: {bytes: 30000000000, unsharedBytes: 1000000000}}' > "$FAKE_AGENTVM_DIR/box-info-s3.json"
s3_entry '.' > "$FAKE_AGENTVM_DIR/box-status-s3.json"
# A pass in a new minute paints every row while a box runs, which would write the Memory row once
# more than the checks count: the clock stands still in these sections.
AGENTVM_APP_NOW="$(/bin/date -u +%s)"
export AGENTVM_APP_NOW
store '.'
poll 1
: > "$FAKE_AGENTVM_DIR/log"
select_box s3
check "programs (total less available), file cache, and what this Mac holds" \
    "programs use 0.6 GB, file cache 0.1 GB; this Mac holds 0.8 GB for it" "$(ui_value "$MAIN_BOX_MEMORY_ID")"
check "  from \`box info\` alone: selecting asks no \`box status\`" "0" "$(fake_log | /usr/bin/grep -c '^box status')"

section "the poll loop reads the selected running box's memory again"
s3_entry '.' | /usr/bin/jq '.memory.guestAvailableBytes = 2147483648 | .memory.hostFootprintBytes = 3435973837' > "$FAKE_AGENTVM_DIR/box-status-s3.json"
: > "$FAKE_AGENTVM_DIR/log"
writes="$(memory_writes)"
poll 2
check "\`box status\` of s3 once a pass, and no \`box info\`" "2|0" "$(fake_log | /usr/bin/grep -c -x 'box status s3 --json')|$(asks)"
check "  the new figures shown" "programs use 1.9 GB, file cache 0.1 GB; this Mac holds 3.2 GB for it" "$(ui_value "$MAIN_BOX_MEMORY_ID")"
check "  written once: the second pass changed no text" "$((writes + 1))" "$(memory_writes)"

section "what agent-vm could not have is said"
s3_entry '.' | /usr/bin/jq '.memory = {configuredBytes: 8589934592, sampledAt: "2026-11-16T10:11:47Z",
    notes: ["no figures: the box'"'"'s supervisor is agent-vm 0.8.11, which does not report memory; restarting the box runs this one (0.8.12)"]}' \
    > "$FAKE_AGENTVM_DIR/box-status-s3.json"
poll 1
check "a supervisor older than 0.8.12: agent-vm's note" \
    "no figures: the box's supervisor is agent-vm 0.8.11, which does not report memory; restarting the box runs this one (0.8.12)" \
    "$(ui_value "$MAIN_BOX_MEMORY_ID")"
s3_entry '.' | /usr/bin/jq 'del(.memory.guestTotalBytes, .memory.guestAvailableBytes, .memory.guestCacheBytes)
    | .memory.notes = ["the guest did not answer within 5 seconds"]' > "$FAKE_AGENTVM_DIR/box-status-s3.json"
poll 1
check "a guest that did not answer: what this Mac holds, and why the rest is missing" \
    "this Mac holds 0.8 GB for it; the guest did not answer within 5 seconds" "$(ui_value "$MAIN_BOX_MEMORY_ID")"
/bin/rm -f "$FAKE_AGENTVM_DIR/box-status-s3.json"
poll 1
check "an entry with no memory (an agent-vm before 0.8.12): -" "-" "$(ui_value "$MAIN_BOX_MEMORY_ID")"
printf 'the supervisor did not answer\n' > "$FAKE_AGENTVM_DIR/fail-box-status"
s3_entry '.' > "$FAKE_AGENTVM_DIR/box-status-s3.json"
poll 1
check "a \`box status\` that failed: -, not the figures from before" "-" "$(ui_value "$MAIN_BOX_MEMORY_ID")"
/bin/rm -f "$FAKE_AGENTVM_DIR/fail-box-status"

section "only a running box, and only the selected one, is asked"
: > "$FAKE_AGENTVM_DIR/log"
select_box cadabra-spike
check "a stopped box: -" "-" "$(ui_value "$MAIN_BOX_MEMORY_ID")"
poll 2
check "  and the poll loop does not ask it" "0" "$(fake_log | /usr/bin/grep -c '^box status')"
select_box try1
: > "$FAKE_AGENTVM_DIR/log"
poll 2
check "a box that does not answer: -, and not asked" "-|0" "$(ui_value "$MAIN_BOX_MEMORY_ID")|$(fake_log | /usr/bin/grep -c '^box status')"
store '(.boxes[] | select(.box.name == "s3")).state = "stopping"'
select_box s3
: > "$FAKE_AGENTVM_DIR/log"
poll 1
check "a box that is stopping: -, and not asked" "-|0" "$(ui_value "$MAIN_BOX_MEMORY_ID")|$(fake_log | /usr/bin/grep -c '^box status')"
/bin/rm -f "$FAKE_AGENTVM_DIR/box-info-s3.json" "$FAKE_AGENTVM_DIR/box-status-s3.json"
store '.'
poll 1
unset AGENTVM_APP_NOW

# -----------------------------------------------------------------------------------------------
section "which buttons each state enables"
select_box s3
check "running: the screen, a shell and avm; not Recreate or Delete" "1 1 1 0 0" "$(buttons)"
select_box try1
check "not responding: nothing (it may still hold its virtual machine)" "0 0 0 0 0" "$(buttons)"
select_box cadabra-spike
check "stopped and disposable: only Delete" "0 0 0 0 1" "$(buttons)"
store "$KEPT"
poll 1
check "stopped and kept: avm, Recreate and Delete" "0 0 1 1 1" "$(buttons)"
store "$KEPT"' | (.images[] | select(.name == "dev-agents")).state = "provisioning"'
poll 1
check "  its image not ready: Recreate all the same, since its window chooses the image" "0 0 1 1 1" "$(buttons)"
store "$KEPT"' | del(.images[] | select(.name == "dev-agents"))'
poll 1
check "  its image deleted: Recreate all the same" "0 0 1 1 1" "$(buttons)"
store '(.boxes[] | select(.box.name == "s3")).box.disposable = true'
poll 1
select_box s3
check "running and disposable: the screen and a shell, no avm" "1 1 0 0 0" "$(buttons)"
store '(.boxes[] | select(.box.name == "s3")).state = "starting"'
poll 1
check "starting: nothing yet" "0 0 0 0 0" "$(buttons)"
store '.'
poll 1

# -----------------------------------------------------------------------------------------------
section "View"
select_box s3
alerts_reset
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.view
check_status "View exits cleanly" 0
check "the screen, with keys and clicks reaching the box" "box view s3 --interactive --json" \
    "$(fake_log | /usr/bin/paste -sd '|' -)"
check "there is no handler that shows the screen only" "no" \
    "$([ -e "$APP_SCRIPTS/AgentVM.main.box.control.sh" ] && echo yes || echo no)"
check "  no alert"              "" "$(ui_alert_title)"
printf 'box s3 is not running\n' > "$FAKE_AGENTVM_DIR/fail-box-view"
omc_run AgentVM.main.box.view
check "a refusal is shown"      "Could not show box s3" "$(ui_alert_title)"
check "  in agent-vm's words"   "box s3 is not running" "$(ui_alert_message)"
/bin/rm -f "$FAKE_AGENTVM_DIR/fail-box-view"
select_box ""
alerts_reset
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.view
check "no box selected: agent-vm is not asked" "" "$(fake_log)"

# -----------------------------------------------------------------------------------------------
section "Open Shell"
select_box s3
: > "$FAKE_OPEN_LOG"
clear_alerts
omc_run AgentVM.main.box.shell
check_status "exits cleanly" 0
file="$(opened_file)"
check "Terminal is asked to open a .command file" "yes" "$(case "$file" in (*/AgentVM/Terminal/s3-shell-*.command) echo yes ;; esac)"
check "  which runs agent-vm's shell in s3" "exec '$FAKE_AGENTVM' box shell s3" "$(/usr/bin/tail -1 "$file")"
check "  no alert"              "" "$(ui_alert_title)"
FAKE_OPEN_STATUS=1
export FAKE_OPEN_STATUS
omc_run AgentVM.main.box.shell
unset FAKE_OPEN_STATUS
file="$(opened_file)"
check "Terminal cannot open it: an alert" "Could not open Terminal for box s3" "$(ui_alert_title)"
check "  and the file is not left behind" "no" "$([ -e "$file" ] && echo yes || echo no)"

section "Run an Agent in Terminal..."
project="$OMCTEST_WORK/src/app"
/bin/mkdir -p "$project"
: > "$FAKE_OPEN_LOG"
alerts_reset
omc_dialog_answer choose_folder "$project"
omc_run AgentVM.main.box.agent
check_status "exits cleanly" 0
file="$(opened_file)"
check "Terminal runs avm on the box from the chosen folder" \
    "cd '$project' && exec '$HOME/Library/Application Support/AgentVM/bin/avm' --box s3" "$(/usr/bin/tail -1 "$file")"
: > "$FAKE_OPEN_LOG"
omc_dialog_answer choose_folder ""
omc_run AgentVM.main.box.agent
check "Cancel in the chooser: nothing opens" "" "$(/bin/cat "$FAKE_OPEN_LOG")"
omc_dialog_answer choose_folder "$OMCTEST_WORK/gone"
omc_run AgentVM.main.box.agent
check "a folder that is gone: nothing opens" "" "$(/bin/cat "$FAKE_OPEN_LOG")"
check "  an alert says why"     "Could not open Terminal for box s3|There is no folder at $OMCTEST_WORK/gone." \
    "$(ui_alert_title)|$(ui_alert_message)"

# -----------------------------------------------------------------------------------------------
section "Recreate: the button opens the Recreate window"
# opened_for  ->  whether the handler asked for the Recreate window, the request, and the box handed over.
opened_for() {
    printf '%s|%s|%s\n' "$(chain_asked AgentVM.recreate)" "$("$PB" agentvm_open_request_recreate get)" "$("$PB" agentvm_recreate_of get)"
}
forget_request() {
    "$PB" agentvm_open_request_recreate set ""
    "$PB" agentvm_recreate_of set ""
}
store "$KEPT"
poll 1
select_box cadabra-spike
clear_alerts
chains_reset
forget_request
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.recreate
check_status "exits cleanly" 0
check "reads status again first, and recreates nothing" "status --json" "$(fake_log | /usr/bin/paste -sd '|' -)"
check "  asks no question: the window asks for the image" "" "$(ui_alert_title)"
check "  asks for the window, with a request of this run and the box" "1|$APP_PID recreate:window|$APP_PID cadabra-spike" "$(opened_for)"
forget_request
store "$KEPT"' | del(.images[] | select(.name == "dev-agents"))'
poll 1
chains_reset
omc_run AgentVM.main.box.recreate
check "a box whose image was deleted: the window all the same" "1|$APP_PID recreate:window|$APP_PID cadabra-spike" "$(opened_for)"
forget_request

section "Recreate: no window"
for edit in "." "$KEPT"' | (.boxes[] | select(.box.name == "cadabra-spike")).state = "running"'; do
    store "$KEPT"
    poll 1
    select_box cadabra-spike
    store "$edit"
    chains_reset
    omc_run AgentVM.main.box.recreate
    check "for what was read now ($edit)" "0||" "$(opened_for)"
done
check "  the pane follows what was read: Recreate disabled" "0" "$(enabled "$MAIN_BOX_RECREATE_ID")"
store "$KEPT"
poll 1
select_box cadabra-spike
printf 'the store is locked\n' > "$FAKE_AGENTVM_DIR/fail-status"
chains_reset
omc_run AgentVM.main.box.recreate
check "status fails: no window for rows that may be old" "0||" "$(opened_for)"
/bin/rm -f "$FAKE_AGENTVM_DIR/fail-status"

# -----------------------------------------------------------------------------------------------
section "Delete: the question"
store '.'
poll 1
select_box cadabra-spike
alerts_reset
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.delete
check_status "exits cleanly" 0
check "reads status and measures the box again first" "status --json|box info cadabra-spike --json" \
    "$(fake_log | /usr/bin/paste -sd '|' -)"
check "asks"                    "Delete box cadabra-spike?" "$(ui_alert_title)"
check "  what it frees, and that its image stays" \
    "Everything installed or saved in the box is deleted, freeing about 2.1 GB. You can't undo this action." \
    "$(ui_alert_message)"
check "  Delete confirms"       "AgentVM.main.box.delete.confirmed" "$(ui_alert_action Delete)"
check "  the box asked about is kept" "cadabra-spike" "$(pending delete)"

section "Delete: the box asked about is the one deleted"
select_box s3
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.delete.confirmed
check "a selection changed after the question does not change what is deleted" \
    "1" "$(fake_log | /usr/bin/grep -c -x 'box delete cadabra-spike --json')"
check "  the other box stays selected" "s3" "$("$PB" "agentvm_box_$UUID" get)"
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.delete.confirmed
check "a second confirmation deletes nothing" "0" "$(fake_log | /usr/bin/grep -c '^box delete')"

section "Delete: agent-vm refuses"
select_box cadabra-spike
omc_run AgentVM.main.box.delete
printf 'box cadabra-spike is running; stop it first\n' > "$FAKE_AGENTVM_DIR/fail-box-delete"
alerts_reset
omc_run AgentVM.main.box.delete.confirmed
check "the reason is shown"     "Box cadabra-spike was not deleted|box cadabra-spike is running; stop it first" \
    "$(ui_alert_title)|$(ui_alert_message)"
check "  and the box stays selected" "cadabra-spike" "$("$PB" "agentvm_box_$UUID" get)"
/bin/rm -f "$FAKE_AGENTVM_DIR/fail-box-delete"

section "Delete: done"
omc_run AgentVM.main.box.delete
store 'del(.boxes[] | select(.box.name == "cadabra-spike"))'
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.delete.confirmed
check "agent-vm deletes it, and the lists are read again" "box delete cadabra-spike --json|status --json" \
    "$(fake_log | /usr/bin/paste -sd '|' -)"
check "  the selection is gone" "" "$("$PB" "agentvm_box_$UUID" get)"
check "  the placeholder is back" "1" "$(ui_visible "$MAIN_BOX_NONE_ID")"
check "  and its card"          "" "$(ui_rows "$MAIN_BOXES_ID" | row_named cadabra-spike)"

section "Delete: nothing to ask about"
store '.'
poll 1
select_box cadabra-spike
store '(.boxes[] | select(.box.name == "cadabra-spike")).state = "running"'
clear_alerts
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.delete
check "a box started meanwhile: no question, and not measured" "|status --json" \
    "$(ui_alert_title)|$(fake_log | /usr/bin/paste -sd '|' -)"
check "  Delete is disabled now" "0" "$(enabled "$MAIN_BOX_DELETE_ID")"
store '.'
poll 1
select_box cadabra-spike
printf 'the store is locked\n' > "$FAKE_AGENTVM_DIR/fail-status"
clear_alerts
omc_run AgentVM.main.box.delete
check "status fails: no question about rows that may be old" "" "$(ui_alert_title)"
check "  the note says why"     "the store is locked" "$(ui_value "$MAIN_BOXES_NOTE_ID")"
/bin/rm -f "$FAKE_AGENTVM_DIR/fail-status"
"$PB" "agentvm_box_delete_$UUID" set "-rf"
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.delete.confirmed
check "a pending name agent-vm would refuse is not passed on" "" "$(fake_log)"

section "closing the window forgets the pending question"
store "$KEPT"
poll 1
select_box cadabra-spike
omc_run AgentVM.main.box.delete
check "a question was asked" "cadabra-spike" "$(pending delete)"
omc_run AgentVM.main.close
check "  closing forgets it" "" "$(pending delete)"

# -----------------------------------------------------------------------------------------------
section "a Linux box"
# The store with both kinds, with its Linux box and one macOS box running. `box info` is answered
# for lb, the box the Linux capture measured.
visible() {
    [ "$(ui_visible "$1")" = "1" ] && echo 1 || echo 0
}

# in_view <view-id>  ->  0 when a handler hid the view, else 1: for views the window shows from the
# start, which no handler need show.
in_view() {
    [ "$(ui_visible "$1")" = "0" ] && echo 0 || echo 1
}
fake_reset
/usr/bin/jq '(.boxes[] | select(.box.name == "lb" or .box.name == "s3")) |= . + {state: "running", running: true, pid: 4242, startedAt: "2026-09-29T14:02:10Z"}
    | .runningVMs = {count: 2, limit: 2, linuxBoxes: 1}' "$FIXTURES_AGENTVM/status-mixed.json" > "$FAKE_AGENTVM_DIR/status.json"
/bin/cp "$FIXTURES_AGENTVM/box-info-linux.json" "$FAKE_AGENTVM_DIR/box-info-lb.json"
open_window
select_box lb
check_status "the handler exits cleanly" 0
# The capture is of a box made before agent-vm kept a kernel's page size: 4 KiB pages.
check "its image, what it runs in agent-vm's words, and its kernel's pages" \
    "deb (Debian GNU/Linux 13 (trixie)); kernel with 4 KiB pages" "$(ui_value "$MAIN_BOX_IMAGE_ID")"
# The page size is the box's own: its image may have been updated since.
/usr/bin/jq '(.boxes[] | select(.box.name == "lb")).box.linux.pageSize = 16384' "$FAKE_AGENTVM_DIR/status.json" > "$FAKE_AGENTVM_DIR/status.new" \
    && /bin/mv "$FAKE_AGENTVM_DIR/status.new" "$FAKE_AGENTVM_DIR/status.json"
poll 1
check "  a box with the Mac's page size says that, whatever its image has" \
    "deb (Debian GNU/Linux 13 (trixie)); kernel with 16 KiB pages" "$(ui_value "$MAIN_BOX_IMAGE_ID")"
/usr/bin/jq '(.boxes[] | select(.box.name == "lb")).box.linux |= del(.pageSize)' "$FAKE_AGENTVM_DIR/status.json" > "$FAKE_AGENTVM_DIR/status.new" \
    && /bin/mv "$FAKE_AGENTVM_DIR/status.new" "$FAKE_AGENTVM_DIR/status.json"
poll 1
check "its space, and its own"  "2.0 GB; Delete frees 160 MB" "$(ui_value "$MAIN_BOX_SPACE_ID")"
check "it runs: Stop and Connect are on" "1 1" "$(enabled "$MAIN_BOX_STOP_ID") $(enabled "$MAIN_BOX_SHELL_ID")"
check "  and View is shown and on: the box has a screen, from its image's desktop" "1 1" "$(in_view "$MAIN_BOX_VIEW_ID") $(enabled "$MAIN_BOX_VIEW_ID")"
alerts_reset
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.view
check "  View asks for its screen, with keys and clicks reaching the box" "box view lb --interactive --json|" "$(fake_log)|$(ui_alert_title)"
# The box's own screen counts, not its image's: a box made before its image got the desktop has
# none until it is recreated.
/usr/bin/jq '(.boxes[] | select(.box.name == "lb")).box |= del(.screen) | (.images[] | select(.name == "deb")).screen = true' \
    "$FAKE_AGENTVM_DIR/status.json" > "$FAKE_AGENTVM_DIR/status.new" && /bin/mv "$FAKE_AGENTVM_DIR/status.new" "$FAKE_AGENTVM_DIR/status.json"
poll 1
check "a Linux box with no screen of its own, whose image has one now: View is shown and off" "1 0" "$(in_view "$MAIN_BOX_VIEW_ID") $(enabled "$MAIN_BOX_VIEW_ID")"
# The handler behind View, run as a URL naming it would run it: the button is off.
alerts_reset
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.view
check "View, however it came to run, asks agent-vm nothing and says nothing" "|" "$(fake_log)|$(ui_alert_title)"
select_box s3
check "a macOS box selected after it has View on again" "1 1" "$(in_view "$MAIN_BOX_VIEW_ID") $(enabled "$MAIN_BOX_VIEW_ID")"
check "  and its image with the macOS it was made with" "dev-acp (macOS 27.0, 26A428)" "$(ui_value "$MAIN_BOX_IMAGE_ID")"
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.view
check "  and its screen is asked for" "box view s3 --interactive --json" "$(fake_log)"
/usr/bin/jq '.' "$FIXTURES_AGENTVM/status-mixed.json" > "$FAKE_AGENTVM_DIR/status.json"
omc_run AgentVM.main.activated
select_box lb
check "stopped: Start, Run an Agent, Recreate and Delete, as for a macOS box" "1 1 1 1" \
    "$(enabled "$MAIN_BOX_START_ID") $(enabled "$MAIN_BOX_AGENT_ID") $(enabled "$MAIN_BOX_RECREATE_ID") $(enabled "$MAIN_BOX_DELETE_ID")"
check "  Connect and View stay in view, off" "1 0 1 0" \
    "$(in_view "$MAIN_BOX_SHELL_ID") $(enabled "$MAIN_BOX_SHELL_ID") $(in_view "$MAIN_BOX_VIEW_ID") $(enabled "$MAIN_BOX_VIEW_ID")"

section "the Logs row: where agent-vm keeps what a box ran and contacted"
# The row points to the files in the box's folder, and nothing is read from them. The folders are
# made here: the fixtures' are not on this Mac.
logs_row() {
    printf '%s|%s|%s\n' "$(ui_value "$MAIN_BOX_LOGS_ID")" "$(enabled "$MAIN_BOX_LOGS_SHOW_ID")" "$(enabled "$MAIN_BOX_LOGS_CONSOLE_ID")"
}
opened() {
    /bin/cat "$FAKE_OPEN_LOG"
}
fake_reset
mac_folder="$OMCTEST_WORK/logs store/Boxes/s3"
linux_folder="$OMCTEST_WORK/logs store/Boxes/lb"
/bin/mkdir -p "$mac_folder" "$linux_folder"
/usr/bin/jq --arg mac "$mac_folder" --arg linux "$linux_folder" \
    '(.boxes[] | select(.box.name == "s3")).path = $mac | (.boxes[] | select(.box.name == "lb")).path = $linux' \
    "$FIXTURES_AGENTVM/status-mixed.json" > "$FAKE_AGENTVM_DIR/status.json"
open_window
select_box s3
check "a box that has logged nothing: the row says so, and both buttons are off" "Nothing logged yet|0|0" "$(logs_row)"
: > "$FAKE_OPEN_LOG"
omc_run AgentVM.main.box.logs.show
omc_run AgentVM.main.box.logs.console
check "  the handlers, run anyway, open nothing" "" "$(opened)"
: > "$mac_folder/supervisor.log"
repaint
check "the box's own log is there: the row says what the files are, and both buttons are on" "Programs, connections and the box's own log|1|1" "$(logs_row)"
omc_run AgentVM.main.box.logs.show
check "  Show in Finder selects it"  "-R $mac_folder/supervisor.log" "$(opened)"
: > "$FAKE_OPEN_LOG"
omc_run AgentVM.main.box.logs.console
check "  Open in Console opens it in Console" "-a Console $mac_folder/supervisor.log" "$(opened)"
: > "$mac_folder/network.jsonl"
: > "$mac_folder/network-allowed.jsonl"
: > "$mac_folder/exec.jsonl"
: > "$FAKE_OPEN_LOG"
omc_run AgentVM.main.box.logs.show
check "with every log there, the programs' is the one selected" "-R $mac_folder/exec.jsonl" "$(opened)"
/bin/rm -f "$mac_folder/exec.jsonl"
: > "$FAKE_OPEN_LOG"
omc_run AgentVM.main.box.logs.show
check "  without it, the connections let through" "-R $mac_folder/network-allowed.jsonl" "$(opened)"
/bin/rm -f "$mac_folder/supervisor.log" "$mac_folder/network-allowed.jsonl"
repaint
check "connections refused, and no log of the box's own: Show in Finder is on, Open in Console is off" \
    "Programs, connections and the box's own log|1|0" "$(logs_row)"
: > "$FAKE_OPEN_LOG"
omc_run AgentVM.main.box.logs.console
omc_run AgentVM.main.box.logs.show
check "  Console is given nothing to open; Finder selects the connections refused" "-R $mac_folder/network.jsonl" "$(opened)"
/bin/rm -f "$mac_folder/network.jsonl"
/bin/mkdir "$mac_folder/exec.jsonl"
repaint
check "a folder of a log's name is not a log" "Nothing logged yet|0|0" "$(logs_row)"
: > "$linux_folder/console.log"
select_box lb
check "a Linux box: the row names its console too, and the console alone gives Console nothing to open" \
    "Programs, connections, the box's own log and console|1|0" "$(logs_row)"
: > "$FAKE_OPEN_LOG"
omc_run AgentVM.main.box.logs.show
check "  Show in Finder selects the console" "-R $linux_folder/console.log" "$(opened)"
select_box cadabra-spike
check "a box whose folder is not on this Mac: nothing to show" "Nothing logged yet|0|0" "$(logs_row)"
select_box ""
: > "$FAKE_OPEN_LOG"
omc_run AgentVM.main.box.logs.show
omc_run AgentVM.main.box.logs.console
check "no box selected: nothing opens" "" "$(opened)"
check "nothing was asked of agent-vm about a log" "0" "$(fake_log | /usr/bin/grep -c 'log')"

section "a box deleted or recreated: agent-vm keeps its logs, and the app says so"
# kept_store <jq object: what status says of the logs of deleted boxes> [jq edit]  ->  the store
# with both kinds, s3's folder on this Mac.
kept_store() {
    /usr/bin/jq --arg mac "$mac_folder" "(.boxes[] | select(.box.name == \"s3\")).path = \$mac | .keptLogs = $1 | ${2:-.}" \
        "$FIXTURES_AGENTVM/status-mixed.json" > "$FAKE_AGENTVM_DIR/status.json"
}
# asked <handler>  ->  the message of the question that handler asks about the selected box.
asked() {
    alerts_reset
    omc_run "$1"
    ui_alert_message
}
KEPT_FOLDER="$OMCTEST_WORK/logs store/Logs"
DELETE_TEXT="Everything installed or saved in the box is deleted."
fake_reset
/bin/rm -rf "$mac_folder/exec.jsonl"
: > "$mac_folder/supervisor.log"
kept_store "{count: 0, bytes: 0, holdDays: 30, directory: \"$KEPT_FOLDER\"}"
open_window
select_box s3
check "a box that has logs: the Delete question says they are kept, and for how long" "$DELETE_TEXT Its logs are kept for 30 days. You can't undo this action." \
    "$(asked AgentVM.main.box.delete)"
kept_store '{count: 0, bytes: 0, holdDays: 1, directory: "/x/Logs"}'
check "a store that keeps them for one day" "$DELETE_TEXT Its logs are kept for 1 day. You can't undo this action." "$(asked AgentVM.main.box.delete)"
kept_store '{count: 3, bytes: 4096, holdDays: 0, directory: "/x/Logs"}'
check "a store that keeps none: the question does not say they are kept" "$DELETE_TEXT You can't undo this action." "$(asked AgentVM.main.box.delete)"
kept_store 'null'
check "an agent-vm that says nothing of kept logs: nothing is promised" "$DELETE_TEXT You can't undo this action." "$(asked AgentVM.main.box.delete)"
kept_store "{count: 0, bytes: 0, holdDays: 30, directory: \"$KEPT_FOLDER\"}"
/bin/rm -f "$mac_folder/supervisor.log"
check "a box that has logged nothing leaves none: nothing is promised" "$DELETE_TEXT You can't undo this action." "$(asked AgentVM.main.box.delete)"
check "nothing is kept yet: Show in Finder, in Settings, is off" "0" "$(enabled "$MAIN_KEPT_SHOW_ID")"
# The delete: agent-vm moves the logs and says where; the store then holds one box's logs.
: > "$mac_folder/supervisor.log"
omc_run AgentVM.main.box.delete
printf '%s\n' "$KEPT_FOLDER/s3-20261008T120000Z" > "$FAKE_AGENTVM_DIR/kept-logs"
kept_store "{count: 1, bytes: 2048, holdDays: 30, directory: \"$KEPT_FOLDER\"}" 'del(.boxes[] | select(.box.name == "s3"))'
omc_run AgentVM.main.box.delete.confirmed
check "Delete: agent-vm kept the box's logs, and a toast says so, and for how long" "1" \
    "$(ui_calls 'omc_present_toast.Box s3 is deleted\. Its logs are kept for 30 days\..5')"
check "  their folder is not on this Mac: Show in Finder stays off, and opens nothing" "0|" \
    "$(enabled "$MAIN_KEPT_SHOW_ID")|$(: > "$FAKE_OPEN_LOG"; omc_run AgentVM.main.box.logs.kept; opened)"
/bin/mkdir -p "$KEPT_FOLDER/s3-20261008T120000Z"
repaint
check "  with the folder on this Mac: on" "1" "$(enabled "$MAIN_KEPT_SHOW_ID")"
: > "$FAKE_OPEN_LOG"
omc_run AgentVM.main.box.logs.kept
check "  and it opens the folder of all the kept logs in Finder" "$KEPT_FOLDER" "$(opened)"
kept_store "{count: 0, bytes: 0, holdDays: 30, directory: \"$KEPT_FOLDER\"}" 'del(.boxes[] | select(.box.name == "s3"))'
poll 1
check "agent-vm removed them since: off again, and it opens nothing" "0|" \
    "$(enabled "$MAIN_KEPT_SHOW_ID")|$(: > "$FAKE_OPEN_LOG"; omc_run AgentVM.main.box.logs.kept; opened)"
/bin/rm -f "$FAKE_AGENTVM_DIR/kept-logs"
select_box lb
omc_run AgentVM.main.box.delete
toasts="$(ui_calls omc_present_toast)"
omc_run AgentVM.main.box.delete.confirmed
check "a box whose delete names no kept logs: the box is deleted, and no toast is shown" "1|$toasts" \
    "$(fake_log | /usr/bin/grep -c -x 'box delete lb --json')|$(ui_calls omc_present_toast)"
# agent-vm deletes a box whose logs it cannot move all the same, and says why: the question had
# said they would be kept, so this is said in an alert, not passed over.
: > "$linux_folder/supervisor.log"
printf '%s\n' "$KEPT_FOLDER/lb-20261008T120500Z" > "$FAKE_AGENTVM_DIR/kept-logs"
printf 'network.jsonl: No space left on device\n' > "$FAKE_AGENTVM_DIR/kept-logs-problem"
select_box lb
omc_run AgentVM.main.box.delete
toasts="$(ui_calls omc_present_toast)"
alerts_reset
omc_run AgentVM.main.box.delete.confirmed
check "agent-vm could not keep all of the logs: an alert says why, in place of the toast" \
    "Box lb is deleted, and not all of its logs were kept|network.jsonl: No space left on device|$toasts" \
    "$(ui_alert_title)|$(ui_alert_message)|$(ui_calls omc_present_toast)"
/bin/rm -f "$FAKE_AGENTVM_DIR/kept-logs" "$FAKE_AGENTVM_DIR/kept-logs-problem"

section "no writes to views the window does not have"
check "no undeclared ids" "" "$(ui_unknown_writes)"
check "no harness errors" "" "$(ui_errors)"

omctest_end
