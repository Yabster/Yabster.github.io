#!/bin/bash
# Read-only preflight / troubleshooting check. Run it on a pilot Mac before
# rollout, or when a user reports that GlobalProtect "does not work".
#
# Changes nothing. Prints a report and exits non-zero if something required
# is missing, so it can also be used as a Jamf policy whose failure is
# visible in policy logs.
#
# Run by hand:  sudo ./verify-deployment.sh
#
set -uo pipefail
source "$(dirname "$0")/common.sh"

problems=0
note()  { printf '  [ ok ] %s\n' "$1"; }
bad()   { printf '  [FAIL] %s\n' "$1"; problems=$((problems+1)); }
warn()  { printf '  [warn] %s\n' "$1"; }

echo "GlobalProtect / Zscaler deployment check -- $(date '+%Y-%m-%d %H:%M:%S')"
echo "Host: $(/usr/sbin/scutil --get ComputerName 2>/dev/null)  macOS: $(/usr/bin/sw_vers -productVersion)"
echo

echo "Applications"
if gp_installed; then
    note "GlobalProtect $(/usr/bin/defaults read "$GP_APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)"
else
    bad "GlobalProtect is not installed"
fi
if zcc_installed; then
    note "Zscaler Client Connector $(/usr/bin/defaults read "$ZCC_APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)"
else
    warn "Zscaler Client Connector is not installed (expected during late migration)"
fi
echo

echo "Configuration profiles"
installed_profiles=$(/usr/bin/profiles -P 2>/dev/null)
for want in systemextensions contentfilter appsettings pppc; do
    if echo "$installed_profiles" | /usr/bin/grep -qi "globalprotect.$want"; then
        note "profile present: $want"
    else
        bad "profile MISSING: $want"
    fi
done
if echo "$installed_profiles" | /usr/bin/grep -qi "globalprotect.removablesystemextension"; then
    note "profile present: removablesystemextension (uninstall will be silent)"
else
    warn "removablesystemextension not scoped here; uninstall will prompt for admin"
fi
# Both at once is a real misconfiguration. Apple states the set of extensions
# between RemovableSystemExtensions and NonRemovableFromUISystemExtensions
# "can't overlap". Jamf's editor claims this pairing is fine; Apple's payload
# reference says it is not. Trust Apple.
if echo "$installed_profiles" | /usr/bin/grep -qi "globalprotect.removablesystemextension" && \
   echo "$installed_profiles" | /usr/bin/grep -qi "globalprotect.nonremovablesystemextension"; then
    bad "BOTH removable and non-removable profiles installed -- Apple says these sets cannot overlap"
fi
echo

echo "System extension"
sysext=$(/usr/bin/systemextensionsctl list 2>/dev/null)
if echo "$sysext" | /usr/bin/grep -q "com.paloaltonetworks.GlobalProtect.client.extension"; then
    state=$(echo "$sysext" | /usr/bin/grep "com.paloaltonetworks.GlobalProtect.client.extension" | head -1)
    if echo "$state" | /usr/bin/grep -q "activated enabled"; then
        note "extension activated and enabled"
    else
        bad "extension present but not activated/enabled: $state"
    fi
else
    bad "GlobalProtect system extension not loaded"
fi
echo

echo "Full Disk Access (TCC)"
tcc_db="/Library/Application Support/com.apple.TCC/TCC.db"
if [ -r "$tcc_db" ]; then
    if /usr/bin/sqlite3 "$tcc_db" \
        "select client from access where service='kTCCServiceSystemPolicyAllFiles';" 2>/dev/null \
        | /usr/bin/grep -q "com.paloaltonetworks"; then
        note "GlobalProtect has a SystemPolicyAllFiles grant"
    else
        warn "no SystemPolicyAllFiles grant recorded for GlobalProtect yet"
        warn "(a freshly pushed PPPC profile may not appear until the extension runs)"
    fi
else
    warn "TCC database not readable; run this script with sudo for the FDA check"
fi
echo

echo "Current state"
if gp_tunnel_up; then
    note "GlobalProtect tunnel is UP (Zscaler should be standing down)"
else
    note "GlobalProtect tunnel is down (Zscaler should be carrying traffic)"
fi
if zcc_running; then note "Zscaler processes running"; else warn "Zscaler not running"; fi
echo

if [ "$problems" -eq 0 ]; then
    echo "RESULT: no blocking problems found."
else
    echo "RESULT: $problems blocking problem(s) found."
fi
exit $(( problems > 0 ? 1 : 0 ))
