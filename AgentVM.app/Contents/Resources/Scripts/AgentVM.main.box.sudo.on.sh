#!/bin/sh
# AgentVM.main.box.sudo.on.sh
# Turn On..., on the box pane's Sudo row: asks before the selected running Linux box's user gets
# sudo without a password (`agent-vm box sudo <name> on`). Status is read first: a box that no
# longer runs, already has sudo, or that a job holds is not asked about. The box asked about is
# kept as the window's pending sudo; Turn On in the question runs
# AgentVM.main.box.sudo.on.confirmed (until the box stops), Keep After Restarts runs
# AgentVM.main.box.sudo.keep.confirmed.

. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.main.sh"
# For the one-click-at-a-time mark (wizard_enter).
. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.wizard.sh"

window_uuid="$OMC_ACTIONUI_WINDOW_UUID"
[ -n "$window_uuid" ] || exit 0
name="$(ui_get box "$window_uuid")"
[ -n "$name" ] || exit 0
wizard_enter "$window_uuid" || exit 0
ui_set box_sudo "$window_uuid" ""
main_read_status "$window_uuid"
read_status=$?
main_paint "$window_uuid"
[ "$read_status" -eq 0 ] || exit 0
main_box_sudo_askable "$window_uuid" "$name" on || exit 0
ui_set box_sudo "$window_uuid" "$name"
"$dialog" "$window_uuid" omc_window omc_present_alert "Turn on sudo in box $name?" \
    "Every program in the box, an agent included, can then become root. Turn Off takes the rule away, but only Recreate makes the box clean again." \
    "Cancel:cancel:" "Keep After Restarts::AgentVM.main.box.sudo.keep.confirmed" "Turn On::AgentVM.main.box.sudo.on.confirmed"
