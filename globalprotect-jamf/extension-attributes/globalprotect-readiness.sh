#!/bin/bash
# Jamf Pro computer extension attribute
#   Display name : GlobalProtect Readiness
#   Data type    : String
#   Input type   : Script
#
# Reports whether this Mac meets the version floors the deployment needs, so
# the gaps can be found from a smart group instead of discovered during a
# rollout wave.
#
# Floors, all from Palo Alto and Apple documentation:
#   GlobalProtect 6.0.4+ or 6.1+   system/network extensions via Jamf
#   macOS 12+                      RemovableSystemExtensions
#   macOS 12.2.1+ and GP 6.0.4+    silent uninstall, no admin prompt
#   macOS 15+ and GP 6.2.6+        non-removable system extensions from UI
#
# Reports the WEAKEST capability the Mac qualifies for, so sorting the
# attribute in Jamf sorts by readiness.

os=$(/usr/bin/sw_vers -productVersion)

# Compare dotted versions without assuming field count.
vge() { [ "$(printf '%s\n%s\n' "$2" "$1" | /usr/bin/sort -V | /usr/bin/tail -1)" = "$1" ]; }

gp_app="/Applications/GlobalProtect.app"
if [ -d "$gp_app" ]; then
    gp=$(/usr/bin/defaults read "$gp_app/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)
fi

if [ -z "${gp:-}" ]; then
    if vge "$os" "15.0"; then
        echo "<result>No GlobalProtect - macOS $os ready for all features</result>"
    elif vge "$os" "12.2.1"; then
        echo "<result>No GlobalProtect - macOS $os ready except non-removable</result>"
    else
        echo "<result>No GlobalProtect - macOS $os below 12.2.1</result>"
    fi
    exit 0
fi

if vge "$gp" "6.2.6" && vge "$os" "15.0"; then
    echo "<result>Full - GP $gp macOS $os</result>"
elif vge "$gp" "6.0.4" && vge "$os" "12.2.1"; then
    echo "<result>Silent uninstall OK, no non-removable - GP $gp macOS $os</result>"
elif vge "$gp" "6.0.4" && vge "$os" "12.0"; then
    echo "<result>Removable OK, uninstall prompts for admin - GP $gp macOS $os</result>"
elif vge "$gp" "6.0.4"; then
    echo "<result>Extensions OK, macOS $os below 12 - GP $gp</result>"
else
    echo "<result>GP $gp below 6.0.4 - upgrade required - macOS $os</result>"
fi
