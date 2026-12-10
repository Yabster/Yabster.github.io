#!/bin/bash
# Self Service policy: "Switch to GlobalProtect"
#
# The forward path. Starts GlobalProtect and leaves the user to click Connect.
#
# It deliberately does not force a connection: connect-method is on-demand by
# design, so that Zscaler carries traffic whenever GlobalProtect is not
# actively in use. Forcing a connect here would undo that.
#
# Jamf settings:
#   Execution frequency : Ongoing
#   Trigger             : Self Service only
#   Scope               : smart group "GlobalProtect Installed"
#
set -uo pipefail
source "$(dirname "$0")/common.sh"

require_root
log "=== switch-to-globalprotect starting (user: $(console_user)) ==="

if ! gp_installed; then
    log "ERROR: GlobalProtect is not installed"
    notify_user "Switch to GlobalProtect" \
        "GlobalProtect is not installed on this Mac. Use the Install GlobalProtect item in Self Service first."
    finish_recon
    exit 1
fi

log "Starting the GlobalProtect service and app"
gp_start

if /usr/bin/pgrep -x PanGPS >/dev/null 2>&1; then
    log "PanGPS is running"
    notify_user "GlobalProtect is ready" \
        "GlobalProtect has been started. Click the GlobalProtect icon in the menu bar and choose Connect.

While GlobalProtect is connected, Zscaler steps aside automatically. Disconnecting GlobalProtect hands traffic back to Zscaler."
    status=0
else
    log "ERROR: PanGPS did not start"
    notify_user "Switch to GlobalProtect" \
        "GlobalProtect could not be started. Please restart this Mac, or use the Switch back to Zscaler item in Self Service."
    status=1
fi

finish_recon
log "=== switch-to-globalprotect finished (status $status) ==="
exit $status
