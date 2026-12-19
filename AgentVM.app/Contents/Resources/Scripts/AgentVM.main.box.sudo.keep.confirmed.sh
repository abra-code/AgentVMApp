#!/bin/sh
# AgentVM.main.box.sudo.keep.confirmed.sh
# Keep After Restarts, in the question AgentVM.main.box.sudo asked: gives the box asked about
# sudo that stays when it starts again, whatever the selection is by then, if it still runs
# without sudo and no job holds it.

. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.main.sh"
# For the one-click-at-a-time mark (wizard_enter).
. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.wizard.sh"

window_uuid="$OMC_ACTIONUI_WINDOW_UUID"
[ -n "$window_uuid" ] || exit 0
name="$(ui_get box_sudo "$window_uuid")"
# Painted below only when nothing is turned: the switch, which shows the answer, then goes back.
if [ -z "$name" ] || ! agentvm_valid_name "$name" || ! wizard_enter "$window_uuid"; then
    ui_set box_sudo "$window_uuid" ""
    main_paint_box_detail "$window_uuid"
    exit 0
fi
main_read_status "$window_uuid"
read_status=$?
# Used once: a second confirmation, or one without a question, changes nothing. Forgotten only
# after the reading, so that a repaint meanwhile leaves the switch on; wizard_enter drops a second
# confirmation until then.
ui_set box_sudo "$window_uuid" ""
if [ "$read_status" -ne 0 ] || ! main_box_sudo_askable "$window_uuid" "$name" on; then
    main_paint "$window_uuid"
    exit 0
fi
main_box_sudo "$window_uuid" "$name" keep
exit 0
