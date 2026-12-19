#!/bin/sh
# AgentVM.main.box.sudo.canceled.sh
# Cancel, in the question AgentVM.main.box.sudo asked: nothing is turned on, the box asked about is
# forgotten, and the switch, which shows the click, goes back.

. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.main.sh"

window_uuid="$OMC_ACTIONUI_WINDOW_UUID"
[ -n "$window_uuid" ] || exit 0
ui_set box_sudo "$window_uuid" ""
main_paint_box_detail "$window_uuid"
exit 0
