#!/bin/sh
# AgentVM.main.box.sudo.keep.confirmed.sh
# Keep After Restarts, in the question AgentVM.main.box.sudo.on asked: gives the box asked about
# sudo that stays when it starts again, whatever the selection is by then, if it still runs
# without sudo and no job holds it.

. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.main.sh"
# For the one-click-at-a-time mark (wizard_enter).
. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.wizard.sh"

window_uuid="$OMC_ACTIONUI_WINDOW_UUID"
[ -n "$window_uuid" ] || exit 0
name="$(ui_get box_sudo "$window_uuid")"
# Read once: a second confirmation, or one without a question, changes nothing.
ui_set box_sudo "$window_uuid" ""
[ -n "$name" ] && agentvm_valid_name "$name" || exit 0
wizard_enter "$window_uuid" || exit 0
main_read_status "$window_uuid"
read_status=$?
main_paint "$window_uuid"
[ "$read_status" -eq 0 ] || exit 0
main_box_sudo_askable "$window_uuid" "$name" on || exit 0
main_box_sudo "$window_uuid" "$name" keep
exit 0
