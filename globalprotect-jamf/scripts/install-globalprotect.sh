#!/bin/bash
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
source "$(dirname "$0")/common.sh"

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
