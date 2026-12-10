#!/bin/bash
# Jamf Pro computer extension attribute
#   Display name : GlobalProtect Installed
#   Data type    : String
#   Input type   : Script
#
# Reports whether the GlobalProtect app is present, and its version when it is.
# Drives the "GP installed" / "GP not installed" smart groups that scope the
# Self Service install and remove policies.

APP="/Applications/GlobalProtect.app"

if [ -d "$APP" ]; then
    version=$(/usr/bin/defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)
    if [ -z "$version" ]; then
        version="unknown"
    fi
    echo "<result>Installed ($version)</result>"
else
    echo "<result>Not Installed</result>"
fi
