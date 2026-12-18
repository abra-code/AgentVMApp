#!/bin/sh
# Tests/35-box-sudo.test.sh - the Sudo row of the box detail pane (`agent-vm box sudo`, agent-vm
# 0.10.0): shown for a Linux box only, with what the box's status says (off, on until the box
# stops, kept across restarts, from its image, and that it had root); Turn On... asks first and
# turns it on for one run or kept, Turn Off takes it away without a question, and each is on only
# when agent-vm would do it. A refusal is shown in agent-vm's words.
#
# agent-vm is the fake: status from fixtures/agentvm/status-mixed.json (lb, a Linux box; s3 and
# cadabra-spike, macOS boxes), which `box sudo` changes as agent-vm would.
#
# POSIX sh only. Validate with "sh -n", never "bash -n".
. "${OMCTEST_LIB:?set OMCTEST_LIB, or run via: appletbuilder test}"
. "$OMCTEST_TESTS/lib.test.agentvm.sh"

import_view_ids "$APP_SCRIPTS/lib.agentvm.main.sh"
[ -n "$MAIN_BOXES_ID" ] && [ -n "$MAIN_BOX_SUDO_ROW_ID" ] && [ -n "$MAIN_BOX_SUDO_ID" ] && [ -n "$MAIN_BOX_SUDO_ON_ID" ] \
    && [ -n "$MAIN_BOX_SUDO_OFF_ID" ] || {
    printf '35-box-sudo: no view ids imported from lib.agentvm.main.sh\n' >&2
    exit 1
}

AGENTVM_APP_AGENT_VM="$FAKE_AGENTVM"
AGENTVM_APP_PS="$TEST_HELPERS/fake_ps.sh"
AGENTVM_APP_SLEEP="$TEST_HELPERS/fake_sleep.sh"
FAKE_SLEEP_LOG="$OMCTEST_WORK/sleeps"
TZ=UTC
export AGENTVM_APP_AGENT_VM AGENTVM_APP_PS AGENTVM_APP_SLEEP FAKE_SLEEP_LOG TZ
PB="$OMC_OMC_SUPPORT_PATH/pasteboard"
UUID="$OMC_ACTIONUI_WINDOW_UUID"

# edit <jq filter>  ->  the fake's status changed by it.
edit() {
    /usr/bin/jq "$1" "$FAKE_AGENTVM_DIR/status.json" > "$FAKE_AGENTVM_DIR/status.new" \
        && /bin/mv "$FAKE_AGENTVM_DIR/status.new" "$FAKE_AGENTVM_DIR/status.json"
}

open_window() {
    ui_reset
    omc_control_defaults AgentVM
    omc_run AgentVM.main.init
}

poll() {
    ( AGENTVM_APP_POLL_PASSES="$1"; export AGENTVM_APP_POLL_PASSES; omc_run AgentVM.main.poll )
}

select_box() {
    omc_table_cell "$MAIN_BOXES_ID" 1 "$1"
    omc_trigger "$MAIN_BOXES_ID"
    omc_run AgentVM.main.box.selected
}

enabled() {
    [ "$(ui_enabled "$1")" = "1" ] && echo 1 || echo 0
}

visible() {
    [ "$(ui_visible "$1")" = "1" ] && echo 1 || echo 0
}

# row  ->  the Sudo row: shown, its text, Turn On... and Turn Off enabled.
row() {
    printf '%s|%s|%s %s\n' "$(visible "$MAIN_BOX_SUDO_ROW_ID")" "$(ui_value "$MAIN_BOX_SUDO_ID")" \
        "$(enabled "$MAIN_BOX_SUDO_ON_ID")" "$(enabled "$MAIN_BOX_SUDO_OFF_ID")"
}

# clear_alerts  ->  no pending alert on the window (it lives in the virtual window, which ui_reset
# wipes), and none recorded. The handlers that run next repaint what the checks read.
clear_alerts() {
    alerts_reset
    ui_reset
}

pending() {
    "$PB" "agentvm_box_sudo_$UUID" get
}

sudo_calls() {
    fake_log | /usr/bin/grep '^box sudo' | /usr/bin/paste -sd '|' -
}

fake_reset
# lb runs; s3 runs too.
/usr/bin/jq '(.boxes[] | select(.box.name == "lb" or .box.name == "s3")) |= . + {state: "running", running: true, pid: 4242, startedAt: "2026-09-29T14:02:10Z"}
    | .runningVMs = {count: 2, limit: 2, linuxBoxes: 1}' "$FIXTURES_AGENTVM/status-mixed.json" > "$FAKE_AGENTVM_DIR/status.json"
/bin/cp "$FIXTURES_AGENTVM/box-info-linux.json" "$FAKE_AGENTVM_DIR/box-info-lb.json"
open_window

# -----------------------------------------------------------------------------------------------
section "shown for a Linux box only"
select_box lb
check_status "the handler exits cleanly" 0
check "a running Linux box without sudo: off, Turn On... on, Turn Off off" "1|off|1 0" "$(row)"
select_box s3
check "a macOS box: no Sudo row" "0" "$(visible "$MAIN_BOX_SUDO_ROW_ID")"
edit '(.boxes[] | select(.box.name == "lb")) |= del(.sudo)'
poll 1
select_box lb
check "a Linux box from an agent-vm that says nothing of sudo: no row" "0" "$(visible "$MAIN_BOX_SUDO_ROW_ID")"
edit '(.boxes[] | select(.box.name == "lb")).sudo = {on: false, keep: false, hadRoot: false, image: false}'
poll 1

# -----------------------------------------------------------------------------------------------
section "Turn On... asks first"
alerts_reset
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.sudo.on
check "asks"                    "Turn on sudo in box lb?" "$(ui_alert_title)"
check "  saying what it gives, and what only Recreate undoes" \
    "Every program in the box, an agent included, can then become root. Turn Off takes the rule away, but only Recreate makes the box clean again." \
    "$(ui_alert_message)"
check "  Turn On for one run, Keep After Restarts across them" \
    "AgentVM.main.box.sudo.on.confirmed|AgentVM.main.box.sudo.keep.confirmed" \
    "$(ui_alert_action "Turn On")|$(ui_alert_action "Keep After Restarts")"
check "  nothing turned on yet" "" "$(sudo_calls)"
check "  the box asked about is pending" "lb" "$(pending)"
omc_run AgentVM.main.box.sudo.on.confirmed
check_status "the confirmation exits cleanly" 0
check "Turn On: on until the box stops" "box sudo lb on --json" "$(sudo_calls)"
check "  the row says so, and only Turn Off is on" "1|on until the box stops|0 1" "$(row)"
check "  the question is used up" "" "$(pending)"
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.sudo.on.confirmed
check "a second confirmation turns nothing on" "" "$(sudo_calls)"

section "Turn Off: at once, no question"
clear_alerts
omc_run AgentVM.main.box.sudo.off
check "takes it away"           "box sudo lb off --json" "$(sudo_calls)"
check "  without asking"        "" "$(ui_alert_title)"
check "  and the row says the box had root, which Recreate undoes" "1|off; had root, Recreate makes it clean|1 0" "$(row)"

section "Keep After Restarts"
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.sudo.on
omc_run AgentVM.main.box.sudo.keep.confirmed
check "kept across restarts"    "box sudo lb on --keep --json" "$(sudo_calls)"
check "  the row"               "1|on, kept across restarts|0 1" "$(row)"
edit '(.boxes[] | select(.box.name == "lb")) |= . + {state: "stopped", running: false} | del(.pid, .startedAt)'
poll 1
check "stopped, a kept rule stays on, and Turn Off still takes it away" "1|on, kept across restarts|0 1" "$(row)"
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.sudo.off
check "  as agent-vm does for a stopped box" "box sudo lb off --json" "$(sudo_calls)"
check "  off, had root"         "1|off; had root, Recreate makes it clean|0 0" "$(row)"

section "what is not offered"
clear_alerts
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.sudo.on
check "a stopped box is not asked about" "|" "$(ui_alert_title)|$(sudo_calls)"
edit '(.boxes[] | select(.box.name == "lb")) |= . + {state: "running", running: true, pid: 4242} | (.boxes[] | select(.box.name == "lb")).sudo = {on: false, keep: false, hadRoot: false, image: true}'
poll 1
check "sudo from its image: no button" "1|on, from its image|0 0" "$(row)"
clear_alerts
omc_run AgentVM.main.box.sudo.on
omc_run AgentVM.main.box.sudo.off
check "  neither handler asks agent-vm" "|" "$(ui_alert_title)|$(sudo_calls)"

section "a refusal is said in agent-vm's words"
edit '(.boxes[] | select(.box.name == "lb")).sudo = {on: false, keep: false, hadRoot: false, image: false}'
poll 1
printf 'box lb was left as it was: it is starting, and sudo can be turned on once it runs; try again in a moment\n' > "$FAKE_AGENTVM_DIR/fail-box-sudo"
alerts_reset
omc_run AgentVM.main.box.sudo.on
omc_run AgentVM.main.box.sudo.on.confirmed
check "an alert"                "Sudo in box lb was not turned on" "$(ui_alert_title)"
check "  with agent-vm's message" "box lb was left as it was: it is starting, and sudo can be turned on once it runs; try again in a moment" "$(ui_alert_message)"
check "  the row as status says" "1|off|1 0" "$(row)"
/bin/rm -f "$FAKE_AGENTVM_DIR/fail-box-sudo"

section "closing forgets a pending sudo"
"$PB" "agentvm_box_sudo_$UUID" set lb
omc_run AgentVM.main.close
check "forgotten"               "" "$(pending)"

section "no writes to views the window does not have"
check "no undeclared ids" "" "$(ui_unknown_writes)"
check "no harness errors" "" "$(ui_errors)"

omctest_end
