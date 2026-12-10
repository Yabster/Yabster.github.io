#!/bin/bash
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
source "$(dirname "$0")/common.sh"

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
