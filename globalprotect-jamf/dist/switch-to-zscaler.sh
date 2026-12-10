#!/bin/bash
# ----------------------------------------------------------------------
# GENERATED FILE -- DO NOT EDIT.
# Built by bundle-scripts.py from scripts/switch-to-zscaler.sh.
# Edit that file and re-run the bundler instead.
# ----------------------------------------------------------------------
# Self Service policy: "Having trouble with GlobalProtect? Switch back to Zscaler"
#
# This is the escape hatch. A user whose GlobalProtect connection is failing
# clicks this and gets back onto Zscaler Client Connector without waiting for
# the service desk.
#
# What it does NOT do: uninstall GlobalProtect. The migration is not abandoned
# because one connection failed, and reinstalling is slow. It stops the
# GlobalProtect service so the tunnel drops, then makes sure Zscaler is up.
#
# Why stopping GP is enough: macOS allows only one packet-tunnel VPN to hold
# the tunnel at a time, and the Zscaler forwarding profile treats a live
# GlobalProtect tunnel as a VPN-Trusted Network and stands ZIA and ZPA down.
# Drop the GlobalProtect tunnel and Zscaler returns to its off-trusted action
# and picks the traffic back up on its own.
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
log "=== switch-to-zscaler starting (user: $(console_user)) ==="

if ! zcc_installed; then
    log "ERROR: Zscaler Client Connector is not installed. Nothing to fall back to."
    notify_user "Switch to Zscaler" \
        "Zscaler Client Connector is not installed on this Mac, so there is nothing to switch back to. Please contact the service desk."
    finish_recon
    exit 1
fi

if gp_installed; then
    if gp_tunnel_up; then
        log "GlobalProtect tunnel is up; stopping the service to drop it"
    else
        log "GlobalProtect installed but no tunnel; stopping the service anyway"
    fi
    gp_stop
    if gp_tunnel_up; then
        log "WARNING: a gpd interface is still present after stopping the service"
    else
        log "GlobalProtect tunnel is down"
    fi
else
    log "GlobalProtect is not installed; nothing to stop"
fi

if zcc_running; then
    log "Zscaler Client Connector is already running"
else
    log "Starting Zscaler Client Connector"
    zcc_start
fi

if zcc_running; then
    log "Zscaler Client Connector is running"
    notify_user "Switched to Zscaler" \
        "GlobalProtect has been disconnected and Zscaler Client Connector is running. Your traffic is going through Zscaler again.

If a page still will not load, wait about 30 seconds and try again. If that does not help, contact the service desk."
    status=0
else
    log "ERROR: Zscaler Client Connector did not come up"
    notify_user "Switch to Zscaler" \
        "GlobalProtect has been disconnected, but Zscaler Client Connector did not start. Please restart this Mac. If that does not help, contact the service desk."
    status=1
fi

finish_recon
log "=== switch-to-zscaler finished (status $status) ==="
exit $status
