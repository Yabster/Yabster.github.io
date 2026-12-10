#!/bin/bash
# ----------------------------------------------------------------------
# GENERATED FILE -- DO NOT EDIT.
# Built by bundle-scripts.py from scripts/install-globalprotect.sh.
# Edit that file and re-run the bundler instead.
# ----------------------------------------------------------------------
# Self Service policy: "Install GlobalProtect"
#
# Runs AFTER the pkg in the same policy. Jamf installs the package itself;
# this script does the parts a package cannot: refuse to run where the
# prerequisites are missing, warn where installing will create a known mess,
# verify the result, and update inventory so Self Service refreshes.
#
# Jamf policy layout:
#   Packages          GlobalProtect .pkg
#   Scripts           this, priority After
#   Execution         Ongoing
#   Trigger           Self Service only
#   Scope             smart group "GlobalProtect Not Installed"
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

require_root
log "=== install-globalprotect starting (user: $(console_user)) ==="

os=$(/usr/bin/sw_vers -productVersion)
vge() { [ "$(printf '%s\n%s\n' "$2" "$1" | /usr/bin/sort -V | /usr/bin/tail -1)" = "$1" ]; }

# --- Preconditions -------------------------------------------------------

if ! vge "$os" "12.0"; then
    log "ERROR: macOS $os is below 12. RemovableSystemExtensions is "
    log "       unavailable, so this Mac cannot be cleanly uninstalled later."
    notify_user "Install GlobalProtect" \
        "This Mac runs macOS $os. GlobalProtect needs macOS 12 or later here. Please update macOS first."
    finish_recon
    exit 1
fi

# The duplicate-extension trap. Palo Alto: deploying the extension profiles
# to a Mac where the user already approved the extension by hand produces
# duplicate network extension entries. Catch it before installing rather than
# debugging it afterwards.
if /usr/bin/systemextensionsctl list 2>/dev/null \
    | /usr/bin/grep -q "com.paloaltonetworks.GlobalProtect.client.extension"; then
    log "WARNING: a GlobalProtect system extension is already registered on this"
    log "         Mac, though the app is absent or being reinstalled. Installing"
    log "         over it risks duplicate network extension entries."
    log "         Remove it first: see uninstall-globalprotect.sh."
fi

if ! /usr/bin/profiles -P 2>/dev/null | /usr/bin/grep -qi "globalprotect.systemextensions"; then
    log "WARNING: the Allowed System Extensions profile is not on this Mac yet."
    log "         The user will be prompted to approve the extension manually,"
    log "         which is exactly what creates duplicates later. Scope the"
    log "         profile first and let it land before installing."
fi

# --- Verify what the pkg did --------------------------------------------

if ! gp_installed; then
    log "ERROR: $GP_APP is not present. The package step did not succeed."
    notify_user "Install GlobalProtect" \
        "GlobalProtect could not be installed. Please contact the service desk."
    finish_recon
    exit 1
fi

version=$(/usr/bin/defaults read "$GP_APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)
log "GlobalProtect $version installed"

if ! vge "${version:-0}" "6.0.4"; then
    log "WARNING: GlobalProtect $version is below 6.0.4. Extension profiles and"
    log "         silent uninstall are unsupported on this version."
fi

if zcc_installed; then
    log "Zscaler Client Connector present - coexistence expected"
else
    log "NOTE: Zscaler Client Connector is not installed on this Mac"
fi

notify_user "GlobalProtect installed" \
    "GlobalProtect $version is installed.

Click the GlobalProtect icon in the menu bar and choose Connect when you need it. While it is connected, Zscaler steps aside automatically; disconnecting hands traffic back to Zscaler.

If GlobalProtect gives you trouble, use \"Switch back to Zscaler\" in Self Service."

finish_recon
log "=== install-globalprotect finished ==="
exit 0
