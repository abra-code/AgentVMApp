#!/bin/sh
# Tests/35-box-sudo.test.sh - the Sudo row of the box detail pane (`agent-vm box sudo`, agent-vm
# 0.10.0): a switch, which only a Linux box can use, and after it what the switch does not say
# (until the box stops, kept across restarts, from its image, why it cannot be turned on, and that
# the box had root). Switching on asks first and turns sudo on for one run or kept, switching off
# takes it away without a question, and the switch can be clicked only when agent-vm would do it.
# It stays where the click put it while the question is open and while agent-vm works, and goes
# back when nothing came of it. A refusal is shown in agent-vm's words.
#
# agent-vm is the fake: status from fixtures/agentvm/status-mixed.json (lb, a Linux box; s3 and
# cadabra-spike, macOS boxes), which `box sudo` changes as agent-vm would.
#
# POSIX sh only. Validate with "sh -n", never "bash -n".
. "${OMCTEST_LIB:?set OMCTEST_LIB, or run via: appletbuilder test}"
. "$OMCTEST_TESTS/lib.test.agentvm.sh"

import_view_ids "$APP_SCRIPTS/lib.agentvm.main.sh"
[ -n "$MAIN_BOXES_ID" ] && [ -n "$MAIN_BOX_SUDO_ID" ] \
    && [ -n "$MAIN_BOX_SUDO_SWITCH_ID" ] || {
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

# row  ->  the Sudo row: the switch and whether it can be clicked, and the text after it.
row() {
    printf '%s %s|%s\n' "$(ui_value "$MAIN_BOX_SUDO_SWITCH_ID")" \
        "$(enabled "$MAIN_BOX_SUDO_SWITCH_ID")" "$(ui_value "$MAIN_BOX_SUDO_ID")"
}

# switch <true|false>  ->  the switch clicked: it shows, and its value is, the new one when the
# handler runs.
switch() {
    "$OMC_OMC_SUPPORT_PATH/omc_dialog_control" "$UUID" "$MAIN_BOX_SUDO_SWITCH_ID" "$1"
    omc_control "$MAIN_BOX_SUDO_SWITCH_ID" "$1"
    omc_trigger "$MAIN_BOX_SUDO_SWITCH_ID"
    omc_run AgentVM.main.box.sudo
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
section "a switch to use for a Linux box only"
select_box lb
check_status "the handler exits cleanly" 0
check "a running Linux box without sudo: the switch off, and nothing after it" "false 1|" "$(row)"
select_box s3
check "a macOS box: the switch off and off limits, and why" "false 0|for Linux boxes only" "$(row)"
: > "$FAKE_AGENTVM_DIR/log"
switch true
check "  a click asks nothing, and the switch goes back" "||false 0|for Linux boxes only" "$(ui_alert_title)|$(sudo_calls)|$(row)"
edit '(.boxes[] | select(.box.name == "lb")) |= del(.sudo)'
poll 1
select_box lb
check "a Linux box from an agent-vm that says nothing of sudo: the switch off and off limits" "false 0|" "$(row)"
edit '(.boxes[] | select(.box.name == "lb")).sudo = {on: false, keep: false, hadRoot: false, image: false}'
poll 1

# -----------------------------------------------------------------------------------------------
section "switching on asks first"
alerts_reset
: > "$FAKE_AGENTVM_DIR/log"
switch true
check "asks"                    "Turn on sudo in box lb?" "$(ui_alert_title)"
check "  saying what it gives, and what only Recreate undoes" \
    "Every program in the box, an agent included, can then become root. Turning it off later takes the rule away, but only recreating the box makes it clean again." \
    "$(ui_alert_message)"
check "  Turn On for one run, Keep After Restarts across them" \
    "AgentVM.main.box.sudo.on.confirmed|AgentVM.main.box.sudo.keep.confirmed|AgentVM.main.box.sudo.canceled" \
    "$(ui_alert_action "Turn On")|$(ui_alert_action "Keep After Restarts")|$(ui_alert_action "Cancel")"
check "  nothing turned on yet" "" "$(sudo_calls)"
check "  the box asked about is pending" "lb" "$(pending)"
poll 1
check "  the switch stays on behind the question when the window is painted again" "true" "$(ui_value "$MAIN_BOX_SUDO_SWITCH_ID")"
omc_run AgentVM.main.box.sudo.canceled
check "Cancel: the switch goes back, and nothing is pending or turned on" "false 1|||" "$(row)|$(pending)|$(sudo_calls)"
omc_run AgentVM.main.box.sudo.on.confirmed
check "  a confirmation after it turns nothing on" "" "$(sudo_calls)"
switch true
omc_run AgentVM.main.box.sudo.on.confirmed
check_status "the confirmation exits cleanly" 0
check "Turn On: on until the box stops" "box sudo lb on --json" "$(sudo_calls)"
check "  the switch is on, for how long after it" "true 1|until the box stops" "$(row)"
check "  the question is used up" "" "$(pending)"
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.sudo.on.confirmed
check "a second confirmation turns nothing on" "" "$(sudo_calls)"

section "switching off: at once, no question"
clear_alerts
switch false
check "takes it away"           "box sudo lb off --json" "$(sudo_calls)"
check "  without asking"        "" "$(ui_alert_title)"
check "  and the row says the box had root, which Recreate undoes" "false 1|had root before (recreate the box to make it clean)" "$(row)"

section "Keep After Restarts"
: > "$FAKE_AGENTVM_DIR/log"
switch true
omc_run AgentVM.main.box.sudo.keep.confirmed
check "kept across restarts"    "box sudo lb on --keep --json" "$(sudo_calls)"
check "  the row"               "true 1|kept across restarts" "$(row)"
edit '(.boxes[] | select(.box.name == "lb")) |= . + {state: "stopped", running: false} | del(.pid, .startedAt)'
poll 1
check "stopped, a kept rule stays on, and can still be switched off" "true 1|kept across restarts" "$(row)"
: > "$FAKE_AGENTVM_DIR/log"
switch false
check "  as agent-vm does for a stopped box" "box sudo lb off --json" "$(sudo_calls)"
check "  off, had root"         "false 0|start the box to turn it on; had root before (recreate the box to make it clean)" "$(row)"

section "what is not offered"
clear_alerts
: > "$FAKE_AGENTVM_DIR/log"
switch true
check "a stopped box is not asked about, and the switch goes back" "||false 0|start the box to turn it on; had root before (recreate the box to make it clean)" \
    "$(ui_alert_title)|$(sudo_calls)|$(row)"
edit '(.boxes[] | select(.box.name == "lb")).sudo = {on: false, keep: false, hadRoot: false, image: false}'
poll 1
check "a stopped box that never had it: why the switch is off limits" "false 0|start the box to turn it on" "$(row)"
edit '(.boxes[] | select(.box.name == "lb")) |= . + {state: "running", running: true, pid: 4242} | (.boxes[] | select(.box.name == "lb")).sudo = {on: false, keep: false, hadRoot: false, image: true}'
poll 1
check "sudo from its image: on, and not to be clicked" "true 0|from its image" "$(row)"
clear_alerts
switch true
switch false
check "  neither way asks agent-vm" "|" "$(ui_alert_title)|$(sudo_calls)"

section "while agent-vm works"
edit '(.boxes[] | select(.box.name == "lb")).sudo = {on: false, keep: false, hadRoot: false, image: false}'
"$PB" "agentvm_box_sudo_turning_$UUID" set "$$ on lb"
poll 1
check "turning on: the switch on and off limits, and the row says so" "true 0|turning on..." "$(row)"
"$PB" "agentvm_box_sudo_turning_$UUID" set "$$ on other"
select_box lb
check "another box's is not this one's" "false 1|" "$(row)"
edit '(.boxes[] | select(.box.name == "lb")).sudo = {on: true, keep: false, hadRoot: true, image: false}'
"$PB" "agentvm_box_sudo_turning_$UUID" set "$$ off lb"
poll 1
check "turning off" "false 0|turning off..." "$(row)"
( exit 0 ) &
gone=$!
wait "$gone"
"$PB" "agentvm_box_sudo_turning_$UUID" set "$gone off lb"
select_box lb
check "a handler that was killed turns nothing: the row as status says" "true 1|until the box stops" "$(row)"
"$PB" "agentvm_box_sudo_turning_$UUID" set ""
"$PB" "agentvm_busy_$UUID" set "click-$$"
: > "$FAKE_AGENTVM_DIR/log"
switch false
check "a click while another is worked on changes nothing, and the switch goes back" "|true 1|until the box stops" "$(sudo_calls)|$(row)"
"$PB" "agentvm_busy_$UUID" set ""

section "a refusal is said in agent-vm's words"
edit '(.boxes[] | select(.box.name == "lb")).sudo = {on: false, keep: false, hadRoot: false, image: false}'
poll 1
printf 'box lb was left as it was: it is starting, and sudo can be turned on once it runs; try again in a moment\n' > "$FAKE_AGENTVM_DIR/fail-box-sudo"
alerts_reset
switch true
omc_run AgentVM.main.box.sudo.on.confirmed
check "an alert"                "Sudo in box lb was not turned on" "$(ui_alert_title)"
check "  with agent-vm's message" "box lb was left as it was: it is starting, and sudo can be turned on once it runs; try again in a moment" "$(ui_alert_message)"
check "  the row as status says" "false 1|" "$(row)"
/bin/rm -f "$FAKE_AGENTVM_DIR/fail-box-sudo"

section "the window is painted again while agent-vm is read"
# An agent-vm slow enough to answer `status` for the window to be painted meanwhile, as the poll
# loop or an activation does. What the switch then shows goes to the file painted.
/bin/cat > "$OMCTEST_WORK/agent-vm-painting.sh" <<EOF
#!/bin/sh
if [ "\$1" = "status" ]; then
    ( . "$APP_SCRIPTS/lib.agentvm.main.sh"; main_paint_box_detail "$UUID" )
    printf '%s\n' "\$(/bin/cat "$(omctest_win_dir)/v$MAIN_BOX_SUDO_SWITCH_ID.value")" >> "$OMCTEST_WORK/painted"
fi
exec "$FAKE_AGENTVM" "\$@"
EOF
/bin/chmod +x "$OMCTEST_WORK/agent-vm-painting.sh"
painting() {
    : > "$OMCTEST_WORK/painted"
    ( AGENTVM_APP_AGENT_VM="$OMCTEST_WORK/agent-vm-painting.sh"; export AGENTVM_APP_AGENT_VM; "$@" )
}
painting switch true
check "before the question: the switch is on behind it" "lb|true" "$(pending)|$(ui_value "$MAIN_BOX_SUDO_SWITCH_ID")"
painting omc_run AgentVM.main.box.sudo.on.confirmed
check "after the answer, and after sudo was turned on: the switch stays on" "true|true" \
    "$(/usr/bin/paste -sd '|' - < "$OMCTEST_WORK/painted")"
switch false

section "nothing comes of the question"
switch true
"$PB" "agentvm_busy_$UUID" set "click-$$"
: > "$FAKE_AGENTVM_DIR/log"
omc_run AgentVM.main.box.sudo.keep.confirmed
check "confirmed while another click is worked on: nothing turned on, and the switch goes back" "|false" \
    "$(sudo_calls)|$(ui_value "$MAIN_BOX_SUDO_SWITCH_ID")"
"$PB" "agentvm_busy_$UUID" set ""
# A window shows one alert, the newest, so the question's buttons can no longer be clicked.
switch true
( . "$APP_SCRIPTS/lib.agentvm.main.sh"; main_alert "$UUID" "Image dev was not built" "The disk is full." )
poll 1
check "another alert takes the question's place: forgotten, and the switch goes back" "|false" "$(pending)|$(ui_value "$MAIN_BOX_SUDO_SWITCH_ID")"
omc_run AgentVM.main.box.sudo.on.confirmed
check "  its confirmation turns nothing on" "|false" "$(sudo_calls)|$(ui_value "$MAIN_BOX_SUDO_SWITCH_ID")"

section "closing forgets a pending sudo"
"$PB" "agentvm_box_sudo_$UUID" set lb
omc_run AgentVM.main.close
check "forgotten"               "" "$(pending)"

section "no writes to views the window does not have"
check "no undeclared ids" "" "$(ui_unknown_writes)"
check "no harness errors" "" "$(ui_errors)"

omctest_end
