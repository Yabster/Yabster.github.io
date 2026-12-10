#!/bin/bash
# ----------------------------------------------------------------------
# GENERATED FILE -- DO NOT EDIT.
# Built by bundle-scripts.py from scripts/verify-deployment.sh.
# Edit that file and re-run the bundler instead.
# ----------------------------------------------------------------------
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
# --- begin inlined common.sh ---
# Shared helpers for the GlobalProtect / Zscaler Self Service scripts.
#
# Source this from a policy script with:
#   source "$(dirname "$0")/common.sh"
# or paste its contents inline if you upload scripts individually to Jamf,
# which does not support includes.

LOG="/var/log/gp-zcc-switch.log"

GP_APP="/Applications/GlobalProtect.app"
GP_UNINSTALLER="/Applications/GlobalProtect.app/Contents/Resources/uninstall_gp.sh"
GP_DAEMON="/Library/LaunchDaemons/com.paloaltonetworks.gp.pangps.plist"
GP_AGENT="/Library/LaunchAgents/com.paloaltonetworks.gp.pangpa.plist"

ZCC_APP="/Applications/Zscaler/Zscaler.app"
ZCC_DAEMON_SERVICE="/Library/LaunchDaemons/com.zscaler.service.plist"
ZCC_DAEMON_TUNNEL="/Library/LaunchDaemons/com.zscaler.tunnel.plist"
ZCC_AGENT="/Library/LaunchAgents/com.zscaler.tray.plist"

log() {
    printf '%s  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" | tee -a "$LOG"
}

require_root() {
    if [ "$(id -u)" -ne 0 ]; then
        log "ERROR: must run as root. Jamf policies run as root; if you are"
        log "       testing by hand, use sudo."
        exit 1
    fi
}

# The console user, i.e. whoever is actually logged in at the GUI. Needed
# because LaunchAgents live in that user's session, not root's.
console_user() {
    /usr/bin/stat -f%Su /dev/console 2>/dev/null
}

console_uid() {
    local user
    user=$(console_user)
    if [ -n "$user" ] && [ "$user" != "root" ]; then
        /usr/bin/id -u "$user" 2>/dev/null
    fi
}

# Show a dialog to the logged-in user. Silently does nothing if nobody is
# logged in, which is the right behaviour for a policy run at check-in.
notify_user() {
    local title="$1" message="$2" uid
    uid=$(console_uid)
    [ -z "$uid" ] && return 0
    /bin/launchctl asuser "$uid" /usr/bin/osascript -e \
        "display dialog \"${message//\"/\\\"}\" with title \"${title//\"/\\\"}\" buttons {\"OK\"} default button \"OK\" with icon note" \
        >/dev/null 2>&1 &
}

gp_installed()  { [ -d "$GP_APP" ]; }
zcc_installed() { [ -d "$ZCC_APP" ]; }

gp_tunnel_up() {
    /sbin/ifconfig -l 2>/dev/null | /usr/bin/tr ' ' '\n' | /usr/bin/grep -q '^gpd'
}

# Stop the GlobalProtect service so the tunnel drops.
#
# Palo Alto publishes no supported CLI to disconnect the tunnel -- the
# supported gesture is the user clicking Disconnect in the menu bar. Stopping
# the LaunchDaemon is the pragmatic equivalent and is what the fallback
# policy needs, because a user reaching for "switch me back to Zscaler" has
# usually already failed to get the UI to behave.
gp_stop() {
    local uid
    uid=$(console_uid)
    if [ -n "$uid" ] && [ -f "$GP_AGENT" ]; then
        /bin/launchctl bootout "gui/$uid" "$GP_AGENT" 2>/dev/null
    fi
    if [ -f "$GP_DAEMON" ]; then
        /bin/launchctl bootout system "$GP_DAEMON" 2>/dev/null
    fi
    /usr/bin/pkill -x GlobalProtect 2>/dev/null
    sleep 3
}

gp_start() {
    local uid
    uid=$(console_uid)
    if [ -f "$GP_DAEMON" ]; then
        /bin/launchctl bootstrap system "$GP_DAEMON" 2>/dev/null
    fi
    if [ -n "$uid" ] && [ -f "$GP_AGENT" ]; then
        /bin/launchctl bootstrap "gui/$uid" "$GP_AGENT" 2>/dev/null
    fi
    if [ -n "$uid" ] && [ -d "$GP_APP" ]; then
        /bin/launchctl asuser "$uid" /usr/bin/open -a "$GP_APP" 2>/dev/null
    fi
    sleep 3
}

zcc_running() {
    /usr/bin/pgrep -x "Zscaler" >/dev/null 2>&1 || \
    /usr/bin/pgrep -f "ZscalerTunnel" >/dev/null 2>&1
}

zcc_start() {
    local uid
    uid=$(console_uid)
    for d in "$ZCC_DAEMON_SERVICE" "$ZCC_DAEMON_TUNNEL"; do
        [ -f "$d" ] && /bin/launchctl bootstrap system "$d" 2>/dev/null
    done
    if [ -n "$uid" ] && [ -f "$ZCC_AGENT" ]; then
        /bin/launchctl bootstrap "gui/$uid" "$ZCC_AGENT" 2>/dev/null
    fi
    if [ -n "$uid" ] && [ -d "$ZCC_APP" ]; then
        /bin/launchctl asuser "$uid" /usr/bin/open -a "$ZCC_APP" 2>/dev/null
    fi
    sleep 5
}

# Always finish a policy with this so the extension attributes update and the
# Self Service item flips within one check-in rather than at the next
# scheduled inventory.
finish_recon() {
    log "Submitting inventory"
    /usr/local/bin/jamf recon >/dev/null 2>&1
    log "Inventory submitted"
}
# --- end inlined common.sh ---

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
