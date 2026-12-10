#!/bin/bash
# Jamf Pro computer extension attribute
#   Display name : Zscaler Client Connector Installed
#   Data type    : String
#   Input type   : Script
#
# Mirror of the GlobalProtect attribute, for the Zscaler side of the migration.

APP="/Applications/Zscaler/Zscaler.app"

if [ -d "$APP" ]; then
    version=$(/usr/bin/defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)
    if [ -z "$version" ]; then
        version="unknown"
    fi
    echo "<result>Installed ($version)</result>"
else
    echo "<result>Not Installed</result>"
fi
