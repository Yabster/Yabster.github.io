#!/bin/bash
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
source "$(dirname "$0")/common.sh"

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
