#!/bin/bash
# ----------------------------------------------------------------------
# GENERATED FILE -- DO NOT EDIT.
# Built by bundle-scripts.py from scripts/rollback-to-zscaler.sh.
# Edit that file and re-run the bundler instead.
# ----------------------------------------------------------------------
# Policy script: "Roll back to Zscaler" — for Macs the migration already
# finished on.
#
# This is NOT switch-to-zscaler.sh. That one is the escape hatch for a Mac
# where both clients are installed and Zscaler just needs starting again. It
# refuses to run when Zscaler is absent, which is exactly the state migration
# script 579 leaves a Mac in: on success it runs Zscaler's uninstaller and
# deletes /Applications/Zscaler, /Library/Application Support/Zscaler,
# /var/log/zscaler, /usr/local/zscaler and the user's Zscaler preferences.
#
# So after a successful migration there is nothing to switch back to, and
# going back means a reinstall. That is this script.
#
# Jamf policy layout:
#   Packages          Zscaler .pkg, priority BEFORE
#   Scripts           this, priority After
#   Execution         Ongoing
#   Trigger           Self Service, or a smart group for a mass rollback
#   Scope             Macs to roll back
#
# ORDERING. Read this before scoping anything. Configuration profiles arrive
# on their own schedule, not this script's, so the profile work happens in
# Jamf one check-in BEFORE this policy runs:
#
#   1. Scope the Zscaler profiles back to the target Macs.
#   2. Scope profile 04 (System Extension - Removable) to them, if it is not
#      already there. Without it GlobalProtect's extension cannot be removed
#      cleanly and the uninstall leaves it behind.
#   3. Make sure profile 05 (Non-removable from UI) is NOT scoped. It is a
#      one-way door: it exists to stop users removing the extension, and it
#      stops this script removing it too.
#   4. Let the Macs check in and the profiles land. Verify, do not assume.
#   5. Then run this policy.
#
# It checks all of that before touching anything, and refuses rather than
# leaving a Mac with no working VPN client.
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
log "=== rollback-to-zscaler starting (user: $(console_user)) ==="

profile_present() { /usr/bin/profiles -P 2>/dev/null | /usr/bin/grep -qi "$1"; }

# --- Preconditions, checked before anything is changed ------------------

fatal=0

if ! zcc_installed; then
    log "ERROR: $ZCC_APP is not present. The Zscaler package step did not run"
    log "       or did not succeed. Add the Zscaler pkg to this policy with"
    log "       priority Before."
    fatal=1
fi

# Zscaler's own profiles must already be on the Mac. Installing the client
# without them means the user gets system extension prompts, and approving
# those by hand is what produces duplicate extension entries later.
if ! profile_present "zscaler"; then
    log "ERROR: no Zscaler configuration profile on this Mac. Scope the"
    log "       VPN | Zscaler | * profiles, let them land, then run this."
    fatal=1
fi

# The one-way door.
if profile_present "nonremovablesystemextension"; then
    log "ERROR: the Non-removable System Extension profile is on this Mac."
    log "       GlobalProtect's extension cannot be removed while it is"
    log "       scoped. Unscope it, let the change land, then run this."
    fatal=1
fi

if [ "$fatal" -ne 0 ]; then
    notify_user "Roll back to Zscaler" \
        "This Mac is not ready to roll back yet. Your current VPN is unchanged. IT has been notified."
    finish_recon
    exit 1
fi

if gp_installed && ! profile_present "removablesystemextension"; then
    log "WARNING: the Removable System Extension profile is not on this Mac."
    log "         GlobalProtect's extension will probably survive the"
    log "         uninstall and will need removing by hand."
fi

# --- Stop and remove GlobalProtect --------------------------------------

if gp_installed; then
    log "Stopping GlobalProtect"
    gp_stop

    uninstaller="/Applications/GlobalProtect.app/Contents/Resources/uninstall_gp.sh"
    if [ -f "$uninstaller" ]; then
        log "Running Palo Alto's uninstaller"
        /bin/bash "$uninstaller" >/dev/null 2>&1
        rc=$?
        log "Uninstaller exited with $rc"
    else
        log "WARNING: $uninstaller not found. Leaving the app in place rather"
        log "         than deleting it by hand; Palo Alto's uninstaller does"
        log "         more than remove the bundle."
    fi
    sleep 3
else
    log "GlobalProtect is not installed; nothing to remove"
fi

if /usr/bin/systemextensionsctl list 2>/dev/null \
    | /usr/bin/grep -q "com.paloaltonetworks.GlobalProtect.client.extension"; then
    log "WARNING: the GlobalProtect system extension is still registered."
    log "         Usually means profile 04 was missing. A restart often"
    log "         clears it once the profile is in place."
fi

# --- Bring Zscaler back --------------------------------------------------

log "Starting Zscaler"
zcc_start

if zcc_running; then
    log "Zscaler is running"
    notify_user "Rolled back to Zscaler" \
        "Zscaler is now your VPN client. Sign in from the Zscaler icon in your menu bar if prompted. GlobalProtect has been removed."
    status=0
else
    log "ERROR: Zscaler is installed but did not start"
    notify_user "Roll back to Zscaler" \
        "Zscaler was reinstalled but did not start. Please restart your Mac, then contact the service desk if it still does not connect."
    status=1
fi

finish_recon
log "=== rollback-to-zscaler done (status $status) ==="
exit $status
