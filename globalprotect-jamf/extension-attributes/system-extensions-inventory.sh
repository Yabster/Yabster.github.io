#!/bin/bash
# Jamf Pro computer extension attribute
#   Display name : System Extensions Loaded
#   Data type    : String
#   Input type   : Script
#
# Lists every activated system extension on the Mac, one per line, as
# <teamID> <bundleID>.
#
# Two jobs, both needed before this migration widens:
#
# 1. FINDING MACHINES THAT APPROVED EXTENSIONS BY HAND. Palo Alto warns that
#    deploying the extension profiles to a Mac where the user already clicked
#    through the GlobalProtect prompts creates DUPLICATE network extension
#    entries. On a 4,000-machine fleet that is not a corner case. Search this
#    attribute for the GlobalProtect extension before scoping profiles, and
#    plan uninstall/reinstall for the machines that already have it.
#
# 2. BUILDING THE INVENTORY NEEDED TO TURN OFF AllowUserOverrides. Setting it
#    false stops any extension the profiles do not explicitly name from
#    loading. With Zscaler, Pulse Secure and GlobalProtect all in play, that
#    is not safe to flip until you know what is actually out there. This
#    attribute is how you find out.

out=$(/usr/bin/systemextensionsctl list 2>/dev/null \
    | /usr/bin/grep -E '^\s*(\*|\-)' \
    | /usr/bin/awk '{ for (i=1;i<=NF;i++) if ($i ~ /^[A-Z0-9]{10}$/) { team=$i; bundle=$(i+1); print team, bundle; break } }' \
    | /usr/bin/sort -u)

if [ -z "$out" ]; then
    echo "<result>None</result>"
else
    echo "<result>$out</result>"
fi
