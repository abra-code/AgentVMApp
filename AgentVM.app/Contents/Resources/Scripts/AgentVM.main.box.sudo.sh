#!/bin/sh
# AgentVM.main.box.sudo.sh
# The switch of the box pane's Sudo row was clicked (`agent-vm box sudo <name> on|off`). Status is
# read first: a box whose sudo cannot be turned that way (any more), or that a job holds, is left
# alone, and the switch goes back to what status says.
#
# On asks first: the box asked about is kept as the window's pending sudo, and Turn On in the
# question runs AgentVM.main.box.sudo.on.confirmed (until the box stops), Keep After Restarts runs
# AgentVM.main.box.sudo.keep.confirmed, and Cancel AgentVM.main.box.sudo.canceled.
#
# Off does not ask: it only takes away, at once in a running box, at its next start in a stopped
# one. The row then says the box had root, which only Recreate undoes.

. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.main.sh"
# For the one-click-at-a-time mark (wizard_enter).
. "$OMC_APP_BUNDLE_PATH/Contents/Resources/Scripts/lib.agentvm.wizard.sh"

window_uuid="$OMC_ACTIONUI_WINDOW_UUID"
[ -n "$window_uuid" ] || exit 0
name="$(ui_get box "$window_uuid")"
[ -n "$name" ] || exit 0
eval "value=\"\${OMC_ACTIONUI_VIEW_${MAIN_BOX_SUDO_SWITCH_ID}_VALUE:-}\""
case "$value" in
    true)  way=on ;;
    false) way=off ;;
    *)     exit 0 ;;
esac
if ! wizard_enter "$window_uuid"; then
    main_paint_box_detail "$window_uuid"
    exit 0
fi
# Pending from here, not from the question: a repaint while status is read then leaves the switch on.
if [ "$way" = "on" ]; then
    ui_set box_sudo "$window_uuid" "$name"
else
    ui_set box_sudo "$window_uuid" ""
fi
main_read_status "$window_uuid"
read_status=$?
if [ "$read_status" -ne 0 ] || ! main_box_sudo_askable "$window_uuid" "$name" "$way"; then
    ui_set box_sudo "$window_uuid" ""
    main_paint "$window_uuid"
    exit 0
fi
if [ "$way" = "off" ]; then
    main_box_sudo "$window_uuid" "$name" off
    exit 0
fi
"$dialog" "$window_uuid" omc_window omc_present_alert "Turn on sudo in box $name?" \
    "Every program in the box, an agent included, can then become root. Turning it off later takes the rule away, but only recreating the box makes it clean again." \
    "Cancel:cancel:AgentVM.main.box.sudo.canceled" "Keep After Restarts::AgentVM.main.box.sudo.keep.confirmed" "Turn On::AgentVM.main.box.sudo.on.confirmed"
exit 0
