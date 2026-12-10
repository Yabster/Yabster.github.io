#!/bin/bash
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
source "$(dirname "$0")/common.sh"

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
