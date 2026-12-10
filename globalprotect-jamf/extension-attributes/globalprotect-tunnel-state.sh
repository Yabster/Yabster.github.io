#!/bin/bash
# Jamf Pro computer extension attribute
#   Display name : GlobalProtect Tunnel State
#   Data type    : String
#   Input type   : Script
#
# Reports whether a GlobalProtect tunnel is up at the moment of inventory.
#
# CAVEAT: this is a point-in-time reading taken during recon, not a live
# status. Do not scope anything that must react quickly to it -- inventory
# may be hours stale. It is here for reporting and for spotting machines
# that never connect, not for policy logic.
#
# GlobalProtect brings up a gpd interface on macOS. PanGPS is the service
# daemon and runs whether or not the tunnel is established, so the interface
# is the signal and the process is only context.

if /sbin/ifconfig -l 2>/dev/null | /usr/bin/tr ' ' '\n' | /usr/bin/grep -q '^gpd'; then
    echo "<result>Connected</result>"
elif /usr/bin/pgrep -x PanGPS >/dev/null 2>&1; then
    echo "<result>Running, Not Connected</result>"
elif [ -d "/Applications/GlobalProtect.app" ]; then
    echo "<result>Installed, Service Not Running</result>"
else
    echo "<result>Not Installed</result>"
fi
