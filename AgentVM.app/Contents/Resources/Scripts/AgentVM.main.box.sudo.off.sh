#!/bin/sh
# AgentVM.main.box.sudo.off.sh
# Turn Off, on the box pane's Sudo row: takes the selected Linux box's sudo away (`agent-vm box
# sudo <name> off`), at once in a running box, at its next start in a stopped one. No question:
# it only takes away. Status is read first: a box whose sudo is not its own, or that a job holds,
# is left alone. The row then says the box had root, which only Recreate undoes.

. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.main.sh"
# For the one-click-at-a-time mark (wizard_enter).
. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.wizard.sh"

window_uuid="$OMC_ACTIONUI_WINDOW_UUID"
[ -n "$window_uuid" ] || exit 0
name="$(ui_get box "$window_uuid")"
[ -n "$name" ] || exit 0
wizard_enter "$window_uuid" || exit 0
main_read_status "$window_uuid"
read_status=$?
main_paint "$window_uuid"
[ "$read_status" -eq 0 ] || exit 0
main_box_sudo_askable "$window_uuid" "$name" off || exit 0
main_box_sudo "$window_uuid" "$name" off
exit 0
