#!/bin/bash
# ----------------------------------------------------------------------
# GENERATED FILE -- DO NOT EDIT.
# Built by bundle-scripts.py from scripts/uninstall-globalprotect.sh.
# Edit that file and re-run the bundler instead.
# ----------------------------------------------------------------------
# Self Service policy: "Remove GlobalProtect"
#
# Uses Palo Alto's own uninstaller, which is the only route that avoids
# prompting the user for local admin credentials -- and even that only works
# when all three of these hold:
#
#   * GlobalProtect 6.0.4 or later, or 6.1 or later
#   * macOS 12.2.1 or later
#   * the Removable System Extension profile is scoped to this Mac
#
# Uninstalling from the .pkg instead of this script always prompts for admin,
# regardless of profile. So does any uninstall on macOS earlier than Monterey.
#
# Jamf settings:
#   Execution frequency : Ongoing
#   Trigger             : Self Service only
#   Scope               : smart group "GlobalProtect Installed"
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
log "=== uninstall-globalprotect starting (user: $(console_user)) ==="

if ! gp_installed; then
    log "GlobalProtect is not installed; nothing to do"
    finish_recon
    exit 0
fi

# Warn loudly if the removable profile is missing, because the user is about
# to be asked for an admin password they almost certainly do not have.
if /usr/bin/profiles -P 2>/dev/null | /usr/bin/grep -qi "removablesystemextension"; then
    log "Removable System Extension profile is present"
else
    log "WARNING: Removable System Extension profile NOT found on this Mac."
    log "         The uninstall will likely prompt for admin credentials."
fi

if ! zcc_installed; then
    log "WARNING: Zscaler Client Connector is not installed either. Removing"
    log "         GlobalProtect will leave this Mac with no VPN client."
fi

if [ ! -x "$GP_UNINSTALLER" ]; then
    log "ERROR: uninstaller not found at $GP_UNINSTALLER"
    notify_user "Remove GlobalProtect" \
        "The GlobalProtect uninstaller is missing from this Mac. Please contact the service desk."
    finish_recon
    exit 1
fi

log "Running $GP_UNINSTALLER"
"$GP_UNINSTALLER" >>"$LOG" 2>&1
rc=$?
log "Uninstaller exited with $rc"

sleep 5

if gp_installed; then
    log "ERROR: $GP_APP is still present after the uninstall"
    notify_user "Remove GlobalProtect" \
        "GlobalProtect could not be fully removed. Please contact the service desk."
    status=1
else
    log "GlobalProtect removed"
    if zcc_installed && ! zcc_running; then
        log "Starting Zscaler Client Connector so the Mac is not left without a client"
        zcc_start
    fi
    notify_user "GlobalProtect removed" \
        "GlobalProtect has been removed from this Mac. Zscaler Client Connector is handling your traffic."
    status=0
fi

finish_recon
log "=== uninstall-globalprotect finished (status $status) ==="
exit $status
