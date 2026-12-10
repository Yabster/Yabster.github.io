#!/bin/bash
# ----------------------------------------------------------------------
# GENERATED FILE -- DO NOT EDIT.
# Built by bundle-scripts.py from scripts/configure-gp-plist.sh.
# Edit that file and re-run the bundler instead.
# ----------------------------------------------------------------------
# Policy script: write GlobalProtect app settings to the global plist.
#
# This is Palo Alto's documented mechanism, and the only one they document.
# Their app-settings page tells you to edit
# /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist
# directly and then run `killall cfprefsd`. Nowhere in their Jamf
# documentation is there an Application & Custom Settings payload for these
# keys. Profile 03 in this kit delivers them as a managed preference, which
# is an inference, not something Palo Alto specifies. Until that profile is
# shown to work on your build, this script is the mechanism that is known to.
#
# Replaces the hand-written "Global Protect Config" script (dev id 561),
# which this is based on. Four differences, each deliberate:
#
#   1. It enforces instead of seeding. The original skipped any Mac where
#      the plist already existed. Palo Alto: "When a user connects to the
#      GlobalProtect gateway for the first time, the GlobalProtect app
#      downloads the configuration file and stores app settings in a
#      GlobalProtect macOS property file (plist)." So the file exists on
#      every Mac that has ever connected, and the original is a no-op there
#      forever after. Changing the portal fleet-wide would silently skip
#      every machine already in service.
#
#   2. It sets keys instead of overwriting the file. Enforcing with the
#      original's `echo '<plist>...' > $gPrefs` would destroy the settings
#      GlobalProtect downloaded from the gateway. PlistBuddy touches only
#      the three keys named here.
#
#   3. Its exit status is real. The original ended `echo $?` then `exit $?`,
#      so it exited on the status of an echo: always 0, and the policy could
#      never report a failure.
#
#   4. Portal and connect method are Jamf script parameters, so one script
#      serves dev and prod rather than being cloned per portal.
#
# Jamf script parameters:
#   $4  portal FQDN                  (required, e.g. portal-dev.bny.com)
#   $5  connect method               (optional, default on-demand)
#   $6  prelogon, 0 or 1             (optional, default 0)
#   $7  "seed" to restore the old behaviour and skip Macs that already have
#       the file. Leave empty to enforce.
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

# Both are overridable so this script can be exercised against a stub before
# it is let near a fleet. Jamf sets neither, so the defaults are what runs.
PLIST="${GP_PLIST:-/Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist}"
PB="${GP_PLISTBUDDY:-/usr/libexec/PlistBuddy}"

portal="${4:-}"
connect_method="${5:-on-demand}"
prelogon="${6:-0}"
mode="${7:-}"

require_root
log "=== configure-gp-plist starting ==="

if [ -z "$portal" ]; then
    log "ERROR: no portal given. Set parameter 4 of the Jamf policy to the"
    log "       portal FQDN, e.g. portal-dev.bny.com."
    exit 1
fi

case "$connect_method" in
    on-demand|pre-logon|user-logon) ;;
    *)  log "ERROR: connect method '$connect_method' is not one of"
        log "       on-demand, pre-logon, user-logon."
        exit 1 ;;
esac

if [ "$mode" = "seed" ] && [ -e "$PLIST" ]; then
    log "Plist already present and mode is seed. Leaving it alone."
    exit 0
fi

# PlistBuddy needs the file to exist before it will set anything into it.
if [ ! -e "$PLIST" ]; then
    log "No plist yet. Creating $PLIST"
    "$PB" -c "Save" "$PLIST" || { log "ERROR: could not create $PLIST"; exit 1; }
fi

# The dictionary path Palo Alto specifies. The space in "Palo Alto Networks"
# is theirs; PlistBuddy takes it literally inside the quoted entry path.
GP=":Palo Alto Networks:GlobalProtect"

ensure_dict() {
    "$PB" -c "Print $1" "$PLIST" >/dev/null 2>&1 || \
        "$PB" -c "Add $1 dict" "$PLIST" >/dev/null 2>&1
}

set_string() {
    local path="$1" want="$2" have
    have=$("$PB" -c "Print $path" "$PLIST" 2>/dev/null)
    if [ "$have" = "$want" ]; then
        log "  $path already '$want'"
        return 0
    fi
    if [ -n "$have" ]; then
        log "  $path '$have' -> '$want'"
        "$PB" -c "Set $path $want" "$PLIST" || return 1
    else
        log "  $path unset -> '$want'"
        "$PB" -c "Add $path string $want" "$PLIST" || return 1
    fi
    changed=1
}

changed=0
ensure_dict ":Palo Alto Networks"
ensure_dict "$GP"
ensure_dict "$GP:PanSetup"
ensure_dict "$GP:Settings"

set_string "$GP:PanSetup:Portal"          "$portal"         || exit 1
set_string "$GP:PanSetup:Prelogon"        "$prelogon"       || exit 1
set_string "$GP:Settings:connect-method"  "$connect_method" || exit 1

if [ "$changed" -eq 0 ]; then
    log "Nothing to change."
    exit 0
fi

/bin/chmod 644 "$PLIST"
/usr/sbin/chown root:wheel "$PLIST"

# Palo Alto: "Flush the settings cache. This prevents the OS from using the
# cached preferences after making changes to the plist." Without this the
# app can keep serving the old values from cfprefsd.
log "Flushing the preferences cache."
/usr/bin/killall cfprefsd 2>/dev/null || true

# Prove the file is still valid rather than assuming it.
if ! /usr/bin/plutil -lint "$PLIST" >/dev/null 2>&1; then
    log "ERROR: $PLIST is not a valid plist after editing."
    exit 1
fi

log "Portal        : $("$PB" -c "Print $GP:PanSetup:Portal" "$PLIST" 2>/dev/null)"
log "Connect method: $("$PB" -c "Print $GP:Settings:connect-method" "$PLIST" 2>/dev/null)"
log "=== configure-gp-plist done ==="
exit 0
