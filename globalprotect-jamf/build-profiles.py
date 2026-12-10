#!/usr/bin/env python3
"""
Generate Jamf Pro configuration profiles (.mobileconfig) for the GlobalProtect
app on macOS.

Every identifier, designated requirement and UUID constant written by this
script is taken verbatim from Palo Alto Networks documentation. Sources are
listed in README.md; the two pages that carry the designated requirement are:

  Create a Single Configuration Profile for the GlobalProtect App for macOS
  Add a Configuration Profile for the GlobalProtect Enforcer by Using Jamf Pro 10.26.0

Both publish the identical string. Do not hand-edit the designated requirement:
a single wrong character makes the content filter fail to load silently.

Usage:
    python3 build-profiles.py --portal vpn.example.com --org "Example Corp"

Re-running regenerates every file. Payload UUIDs are derived deterministically
from the organisation name and payload identifier, so regenerating does not
produce a "new" profile from Jamf's point of view.
"""

import argparse
import plistlib
import uuid
from pathlib import Path

# --- Constants from Palo Alto Networks documentation ---------------------

TEAM_ID = "PXPZ95SK77"
APP_BUNDLE_ID = "com.paloaltonetworks.GlobalProtect.client"
EXTENSION_BUNDLE_ID = "com.paloaltonetworks.GlobalProtect.client.extension"

# Verbatim from Palo Alto's Jamf pages. Used for BOTH the socket filter and
# the network (packet) filter designated requirement.
DESIGNATED_REQUIREMENT = (
    'anchor apple generic and identifier '
    '"com.paloaltonetworks.GlobalProtect.client.extension" and '
    '(certificate leaf[field.1.2.840.113635.100.6.1.9] /* exists */ or '
    'certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and '
    'certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and '
    'certificate leaf[subject.OU] = PXPZ95SK77)'
)

# Fixed UUIDs that GlobalProtect itself looks for. These are not profile
# UUIDs and must not be regenerated.
SPLIT_DNS_UUID = "DE939D27-A83B-4636-A0AA-A2A0EBA0EF8F"
SPLIT_TUNNEL_APP_UUID = "B078FC83-11E5-4559-AA53-E24D2A63B0F9"
SPLIT_TUNNEL_DOMAIN_UUID = "0894A92D-70D2-475A-B5B6-FB07F2DEAA77"

# Cortex XDR extensions. Only add these if you actually run Cortex XDR.
CORTEX_EXTENSIONS = [
    "com.paloaltonetworks.traps.networkextension",
    "com.paloaltonetworks.traps.securityextension",
]

IDENTIFIER_PREFIX = "com.yabster.globalprotect"

# Display-name convention, matched to the existing Jamf instance. The Zscaler
# profiles there are named "VPN | Zscaler | Certificate", "VPN | ZScaler |
# Configuration", "VPN | Zscaler | System Extension - Content Filter", under a
# VPN category, so GlobalProtect's should read the same way. In an instance
# with 232 profiles, a profile that does not match the convention is a profile
# nobody can find.
NAME_PREFIX = "VPN | GlobalProtect | "
NAMESPACE = uuid.UUID("6ba7b810-9dad-11d1-80b4-00c04fd430c8")


def stable_uuid(*parts: str) -> str:
    """Derive a stable UUID so regeneration does not churn profile identity."""
    return str(uuid.uuid5(NAMESPACE, "|".join(parts))).upper()


def wrap(payload_content, *, identifier, display_name, description,
         org, scope="System", removal_disallowed=True):
    """Wrap payload dicts in a top-level configuration profile.

    display_name is the component part only; NAME_PREFIX is prepended so every
    profile matches the instance's existing convention.
    """
    display_name = f"{NAME_PREFIX}{display_name}"
    profile_uuid = stable_uuid(org, identifier, "profile")
    for index, payload in enumerate(payload_content):
        payload.setdefault("PayloadVersion", 1)
        payload.setdefault("PayloadEnabled", True)
        payload["PayloadIdentifier"] = f"{identifier}.payload{index}"
        payload["PayloadUUID"] = stable_uuid(org, identifier, f"payload{index}")
        payload.setdefault("PayloadOrganization", org)
    return {
        "PayloadType": "Configuration",
        "PayloadVersion": 1,
        "PayloadIdentifier": identifier,
        "PayloadUUID": profile_uuid,
        "PayloadDisplayName": display_name,
        "PayloadDescription": description,
        "PayloadOrganization": org,
        "PayloadScope": scope,
        "PayloadRemovalDisallowed": removal_disallowed,
        "PayloadContent": payload_content,
    }


# --- Individual profiles -------------------------------------------------

def system_extensions(org, include_cortex=False, allow_user_overrides=True):
    """Allowed System Extensions. Required for split tunnel, enforcer, split DNS.

    Suppresses the "system extension blocked" prompt users otherwise get after
    install or upgrade.
    """
    allowed = [EXTENSION_BUNDLE_ID]
    if include_cortex:
        allowed = allowed + CORTEX_EXTENSIONS
    payload = {
        "PayloadType": "com.apple.system-extension-policy",
        "PayloadDisplayName": "System Extensions (GlobalProtect)",
        "AllowUserOverrides": allow_user_overrides,
        "AllowedSystemExtensions": {TEAM_ID: allowed},
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.systemextensions",
        display_name="System Extension - Allowed",
        description=(
            "Loads the GlobalProtect system extension automatically and "
            "suppresses the approval prompt. Required for split tunnel, "
            "split DNS and the enforcer. Scope to all GlobalProtect machines."
        ),
        org=org,
    )


def content_filter(org):
    """Web Content Filter for the GlobalProtect enforcer.

    Only needed if 'Enforce GlobalProtect Connections for Network Access'
    is configured on the portal. Deploying it otherwise is harmless but
    pointless.
    """
    payload = {
        "PayloadType": "com.apple.webcontent-filter",
        "PayloadDisplayName": "Content Filter (GlobalProtect)",
        "FilterType": "Plugin",
        "UserDefinedName": "GlobalProtectEn",
        "PluginBundleID": APP_BUNDLE_ID,
        "FilterGrade": "inspector",
        "FilterBrowsers": False,
        "FilterSockets": True,
        "FilterDataProviderBundleIdentifier": EXTENSION_BUNDLE_ID,
        "FilterDataProviderDesignatedRequirement": DESIGNATED_REQUIREMENT,
        "FilterPackets": True,
        "FilterPacketProviderBundleIdentifier": EXTENSION_BUNDLE_ID,
        "FilterPacketProviderDesignatedRequirement": DESIGNATED_REQUIREMENT,
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.contentfilter",
        display_name="System Extension - Content Filter",
        description=(
            "Allows the GlobalProtect network extension and suppresses the "
            "Network Extensions Configuration prompt. Required only when the "
            "enforce-connection-for-network-access feature is in use."
        ),
        org=org,
    )


def app_settings(org, portal, connect_method="on-demand"):
    """App settings delivered through the managed preference domain.

    Mirrors /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist
    whose structure is: Palo Alto Networks > GlobalProtect > {PanSetup, Settings}
    """
    payload = {
        "PayloadType": "com.paloaltonetworks.GlobalProtect.settings",
        "PayloadDisplayName": "App Settings (GlobalProtect)",
        "Palo Alto Networks": {
            "GlobalProtect": {
                # Pre-deploys the portal so the user never types an address.
                "PanSetup": {
                    "Portal": portal,
                    "Prefered-default-gateway": "",
                },
                "Settings": {
                    # on-demand keeps GlobalProtect off the tunnel until the
                    # user clicks Connect, which is what lets Zscaler Client
                    # Connector carry traffic the rest of the time.
                    "connect-method": connect_method,
                    "can-change-portal": "no",
                    "can-save-password": "yes",
                    "enable-advanced-view": "yes",
                    "show-agent-icon": "yes",
                },
            }
        },
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.appsettings",
        display_name="Configuration",
        description=(
            f"Pre-deploys the portal ({portal}) and sets connect-method to "
            f"{connect_method}. Upload under Application & Custom Settings "
            "with preference domain com.paloaltonetworks.GlobalProtect.settings."
        ),
        org=org,
    )


def system_extensions_combined(org, include_cortex=False, allow_user_overrides=True):
    """Allowed AND Removable in a single payload.

    Use this INSTEAD OF profiles 01 and 04 if you prefer one profile, which
    is how the Ivanti Pulse Secure profile in this Jamf instance is laid out.

    Allowed + Removable is a legal combination: Apple's overlap restriction
    is between RemovableSystemExtensions and the two non-removable keys, not
    between Removable and Allowed. Jamf's editor shows its conflict banner
    on every System Extensions block regardless, so seeing the banner here
    does not mean this payload is wrong.

    Trade-off: one profile is tidier, but you lose the ability to scope
    "allowed" to the whole fleet and "removable" to a smaller uninstall
    group. During a migration the separate profiles are usually better.
    """
    allowed = [EXTENSION_BUNDLE_ID]
    if include_cortex:
        allowed = allowed + CORTEX_EXTENSIONS
    payload = {
        "PayloadType": "com.apple.system-extension-policy",
        "PayloadDisplayName": "System Extensions (GlobalProtect)",
        "AllowUserOverrides": allow_user_overrides,
        "AllowedSystemExtensions": {TEAM_ID: allowed},
        "RemovableSystemExtensions": {TEAM_ID: [EXTENSION_BUNDLE_ID]},
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.systemextensions.combined",
        display_name="System Extension - Allowed and Removable",
        description=(
            "Single-profile alternative to the separate Allowed and Removable "
            "profiles. Do not deploy alongside either of them."
        ),
        org=org,
    )


def pppc(org):
    """Privacy Preferences Policy Control - Full Disk Access.

    Palo Alto's Jamf pages never mention PPPC. Their *Intune* page does, and
    the requirement is the platform's, not the MDM's, so it applies equally
    to a Jamf fleet:

        Privacy > Privacy Preferences Policy Control
        Services > System Policy All Files
        Allowed: True
        Authorization: not required, so you can delete this field
        Code Requirement: <the string below>
        Identifier: PXPZ95SK77
        Identifier Type: bundle ID
        Static Code: False

    ONE DEVIATION, DELIBERATE. That page gives Identifier as PXPZ95SK77 with
    Identifier Type "bundle ID". PXPZ95SK77 is the *team* identifier, not a
    bundle identifier, and a PPPC entry only matches when Identifier and
    CodeRequirement describe the same binary. Taken literally it cannot
    match anything. We therefore use the bundle identifier named in Palo
    Alto's own code requirement on that same page:

        com.paloaltonetworks.GlobalProtect.client.extension

    If Palo Alto later corrects the page, re-check this. Verify on a real
    Mac with:

        codesign -dr - /Applications/GlobalProtect.app

    Note also that the page says "to grant full disk access to the
    GlobalProtect app" while its code requirement names the extension. The
    code requirement is the specific, repeated value, so the extension is
    what is granted. If HIP checks still fail after deploying this, add a
    second entry for com.paloaltonetworks.GlobalProtect.client and test.
    """
    entry = {
        "Identifier": EXTENSION_BUNDLE_ID,
        "IdentifierType": "bundleID",
        "CodeRequirement": DESIGNATED_REQUIREMENT,
        # Palo Alto specifies Allowed and says to drop Authorization.
        # macOS 11+ also accepts Authorization="Allow"; do not set both,
        # because Authorization wins and silently overrides Allowed.
        "Allowed": True,
        "StaticCode": False,
    }
    payload = {
        "PayloadType": "com.apple.TCC.configuration-profile-policy",
        "PayloadDisplayName": "Privacy Preferences Policy Control (GlobalProtect)",
        "Services": {"SystemPolicyAllFiles": [entry]},
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.pppc",
        display_name="Privacy Preferences - Full Disk Access",
        description=(
            "Grants Full Disk Access to the GlobalProtect network extension "
            "without a user prompt. Documented by Palo Alto on their Intune "
            "page; the requirement is macOS's, not Intune's."
        ),
        org=org,
    )


def removable_system_extension(org):
    """Lets the uninstall script remove the extension without an admin prompt.

    macOS 12 or later. Scope ONLY to machines you may need to remove
    GlobalProtect from -- see README for why this must not overlap the
    non-removable profile.
    """
    payload = {
        "PayloadType": "com.apple.system-extension-policy",
        "PayloadDisplayName": "Removable System Extensions (GlobalProtect)",
        "RemovableSystemExtensions": {TEAM_ID: [EXTENSION_BUNDLE_ID]},
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.removablesystemextension",
        display_name="System Extension - Removable",
        description=(
            "Allows GlobalProtect's system extension to be removed by a "
            "configuration profile, so uninstall_gp.sh does not prompt for "
            "local admin credentials. macOS 12+. Scope to the uninstall group."
        ),
        org=org,
    )


def nonremovable_system_extension(org):
    """Stops users disabling the extension from System Settings.

    Requires GlobalProtect 6.2.6+ and macOS 15 Sequoia or later.

    MUST NOT OVERLAP WITH THE REMOVABLE PROFILE. Apple's SystemExtensions
    payload reference states, for NonRemovableFromUISystemExtensions:

        "The set of system extensions between RemovableSystemExtensions and
         NonRemovableFromUISystemExtensions can't overlap."

    and for the stricter NonRemovableSystemExtensions key:

        "It's an error for the same mapping to appear in the dictionary
         values corresponding to RemovableSystemExtensions and
         NonRemovableSystemExtensions keys."

    Jamf's own profile editor shows a banner claiming the opposite -- that
    you MAY use the same extension in "Non-removable system extensions from
    UI" and "Removable system extensions", and that only the non-FromUI
    variant causes a payload to be rejected. That contradicts Apple's
    documented contract. The likely reconciliation is that Jamf describes
    which payloads are rejected at install time, not which combinations
    behave correctly afterwards. Follow Apple: keep the sets disjoint.

    Both non-removable keys are macOS 15+. RemovableSystemExtensions is
    macOS 12+.
    """
    payload = {
        "PayloadType": "com.apple.system-extension-policy",
        "PayloadDisplayName": "Non-removable System Extensions (GlobalProtect)",
        "NonRemovableFromUISystemExtensions": {TEAM_ID: [EXTENSION_BUNDLE_ID]},
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.nonremovablesystemextension",
        display_name="System Extension - Non-removable from UI",
        description=(
            "Prevents end users disabling the GlobalProtect system extension "
            "from System Settings. GlobalProtect 6.2.6+ and macOS 15+ only. "
            "Do not scope to the same machines as the removable profile."
        ),
        org=org,
    )


def dns_proxy(org):
    """Split DNS support. Only deploy if split DNS is configured on the portal."""
    payload = {
        "PayloadType": "com.apple.dnsProxy.managed",
        "PayloadDisplayName": "DNS Proxy (GlobalProtect)",
        "AppBundleIdentifier": APP_BUNDLE_ID,
        "ProviderBundleIdentifier": EXTENSION_BUNDLE_ID,
        "ProviderConfiguration": {"globalprotect-spdns-uuid": SPLIT_DNS_UUID},
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.dnsproxy",
        display_name="DNS Proxy - Split DNS",
        description=(
            "Enables the split DNS feature. Deploy only if split DNS is "
            "configured on the GlobalProtect portal."
        ),
        org=org,
    )


def split_tunnel_vpn(org, portal, kind):
    """Per-App VPN payload for application- or domain-based split tunnel.

    Only one VPN payload is allowed per configuration profile, so the app and
    domain variants are separate profiles by necessity, not by preference.

    NOTE: these are only required when GlobalProtect runs a SPLIT tunnel. The
    coexistence design in the companion doc assumes a FULL tunnel, in which
    case neither of these profiles is needed. See README.
    """
    if kind == "app":
        key, value, label = ("globalprotect-spapp-uuid", SPLIT_TUNNEL_APP_UUID,
                             "application")
    else:
        key, value, label = ("globalprotect-spdomain-uuid",
                             SPLIT_TUNNEL_DOMAIN_UUID, "domain")
    payload = {
        "PayloadType": "com.apple.vpn.managed.applayer",
        "PayloadDisplayName": f"VPN - split tunnel by {label} (GlobalProtect)",
        "UserDefinedName": f"GP_split_tunnel_{kind}",
        "VPNType": "VPN",
        "VPNSubType": APP_BUNDLE_ID,
        # Palo Alto's page specifies Connection Name, VPN Type, Per-App VPN
        # Connection Type, Identifier, Server, Custom Data and Provider Type,
        # and nothing else. Keys it does not document are deliberately left
        # out rather than guessed at.
        "VPN": {
            "RemoteAddress": portal,
            "ProviderType": "app-proxy",
            "ProviderBundleIdentifier": EXTENSION_BUNDLE_ID,
            "ProviderConfiguration": {key: value},
        },
        "VPNUUID": stable_uuid(org, f"vpn-{kind}"),
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.vpn.splittunnel.{kind}",
        display_name=f"VPN - Split Tunnel by {label.title()}",
        description=(
            f"Per-App VPN payload for split tunnel based on {label}. "
            "Only needed when GlobalProtect runs a split tunnel. One VPN "
            "payload per profile is a macOS limit."
        ),
        org=org,
    )


def managed_login_items(org):
    """Managed Login Items. macOS 13+.

    From Ventura on, an app that installs a background item makes macOS post
    "Background items added", and the user can then switch that item off in
    System Settings > General > Login Items. A user who switches GlobalProtect
    off there has disabled the VPN's background agent without uninstalling
    anything, and nothing in Jamf's inventory says so.

    This payload both suppresses the notification and removes the user's
    ability to disable the item.

    Apple, ServiceManagementManagedLoginItems: payload type
    com.apple.servicemanagement, Rules is a required array, RuleType is one of
    BundleIdentifier, BundleIdentifierPrefix, Label, LabelPrefix,
    TeamIdentifier, introduced 13.0.0, and the payload requires user-approved
    MDM.

    A TeamIdentifier rule covers every background item Palo Alto ships,
    including ones added by a future version, which is the point: a rule
    naming today's labels would silently stop covering them.
    """
    payload = {
        "PayloadType": "com.apple.servicemanagement",
        "PayloadDisplayName": "Managed Login Items (GlobalProtect)",
        "Rules": [{
            "RuleType": "TeamIdentifier",
            "RuleValue": TEAM_ID,
            "Comment": "Palo Alto Networks - GlobalProtect background items",
        }],
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.loginitems",
        display_name="Managed Login Items",
        description=(
            "Suppresses the 'Background items added' notification and stops "
            "users disabling GlobalProtect's background items in System "
            "Settings. macOS 13 and later; ignored below that."
        ),
        org=org,
    )


def notifications(org, bundle_ids=None):
    """Pre-approve GlobalProtect's notifications.

    Without this the user gets a '"GlobalProtect" would like to send you
    notifications' prompt and can decline it. Declining means the client's
    connection and disconnection alerts never appear, which on an on-demand
    connect method is the user missing the only prompt telling them they are
    not protected.

    Apple, Notifications: payload type com.apple.notificationsettings,
    NotificationSettings is a required array, AlertType 0 none / 1 temporary
    banner / 2 persistent banner. No user-approved MDM requirement.

    AlertType 1 is deliberate. 2 keeps the banner on screen until dismissed,
    which for a client that reports every reconnect is how users learn to
    ignore it.
    """
    if bundle_ids is None:
        bundle_ids = [APP_BUNDLE_ID]
    payload = {
        "PayloadType": "com.apple.notificationsettings",
        "PayloadDisplayName": "Notifications (GlobalProtect)",
        "NotificationSettings": [{
            "BundleIdentifier": b,
            "NotificationsEnabled": True,
            "AlertType": 1,
            "ShowInNotificationCenter": True,
            "ShowInLockScreen": False,
            "BadgesEnabled": False,
            "SoundsEnabled": False,
            "CriticalAlertEnabled": False,
        } for b in bundle_ids]
    }
    return wrap(
        [payload],
        identifier=f"{IDENTIFIER_PREFIX}.notifications",
        display_name="Notifications",
        description=(
            "Pre-approves GlobalProtect notifications so the user is never "
            "asked, and cannot decline the connection alerts. Banner, no "
            "sound, not on the lock screen."
        ),
        org=org,
    )


def single_profile(org, portal, connect_method="on-demand",
                   include_cortex=False, include_content_filter=True,
                   allow_user_overrides=True, include_dns_proxy=False,
                   include_vpn=None):
    """One profile carrying every payload, matching the sandbox layout.

    The existing "Global Protect" profile in the bnydev sandbox is laid out
    this way -- General, Content Filter, System Extensions, VPN in a single
    configuration profile -- which is Palo Alto's documented single-profile
    alternative to the multi-profile approach.

    This adds the two payloads that profile does not currently carry:
    PPPC (Full Disk Access) and Removable System Extension.

    By default the DNS Proxy and VPN payloads are NOT included, because both
    are conditional on portal-side features nobody can confirm yet, and
    including them blind would either duplicate or contradict whatever the
    sandbox profile's VPN payload already does.

    Palo Alto's documented single profile does carry both, so once the portal
    is known, --all-in-one-dns-proxy and --all-in-one-vpn add them, which
    makes this profile match their page exactly.

    One hard limit, stated twice on that page: there can be only one VPN
    payload per configuration profile. If the portal runs a split tunnel by
    BOTH application and domain, the second one has to be its own profile
    (07 or 08) whatever else is done here. A true single profile is not
    available in that case.
    """
    allowed = [EXTENSION_BUNDLE_ID]
    if include_cortex:
        allowed = allowed + CORTEX_EXTENSIONS

    payloads = [
        {
            "PayloadType": "com.apple.system-extension-policy",
            "PayloadDisplayName": "System Extensions",
            "AllowUserOverrides": allow_user_overrides,
            "AllowedSystemExtensions": {TEAM_ID: allowed},
            "RemovableSystemExtensions": {TEAM_ID: [EXTENSION_BUNDLE_ID]},
        },
        {
            "PayloadType": "com.apple.TCC.configuration-profile-policy",
            "PayloadDisplayName": "Privacy Preferences Policy Control",
            "Services": {"SystemPolicyAllFiles": [{
                "Identifier": EXTENSION_BUNDLE_ID,
                "IdentifierType": "bundleID",
                "CodeRequirement": DESIGNATED_REQUIREMENT,
                "Allowed": True,
                "StaticCode": False,
            }]},
        },
        {
            "PayloadType": "com.paloaltonetworks.GlobalProtect.settings",
            "PayloadDisplayName": "App Settings",
            "Palo Alto Networks": {"GlobalProtect": {
                "PanSetup": {"Portal": portal},
                "Settings": {
                    "connect-method": connect_method,
                    "can-change-portal": "no",
                },
            }},
        },
    ]
    if include_content_filter:
        payloads.insert(1, {
            "PayloadType": "com.apple.webcontent-filter",
            "PayloadDisplayName": "Content Filter",
            "FilterType": "Plugin",
            "UserDefinedName": "GlobalProtectEn",
            "PluginBundleID": APP_BUNDLE_ID,
            "FilterGrade": "inspector",
            "FilterSockets": True,
            "FilterDataProviderBundleIdentifier": EXTENSION_BUNDLE_ID,
            "FilterDataProviderDesignatedRequirement": DESIGNATED_REQUIREMENT,
            "FilterPackets": True,
            "FilterPacketProviderBundleIdentifier": EXTENSION_BUNDLE_ID,
            "FilterPacketProviderDesignatedRequirement": DESIGNATED_REQUIREMENT,
        })

    # Reuse the standalone builders' payloads rather than restating them, so
    # the all-in-one and the numbered profiles cannot drift apart.
    payloads.append(managed_login_items(org)["PayloadContent"][0])
    payloads.append(notifications(org)["PayloadContent"][0])
    if include_dns_proxy:
        payloads.append(dns_proxy(org)["PayloadContent"][0])
    if include_vpn:
        payloads.append(split_tunnel_vpn(org, portal, include_vpn)["PayloadContent"][0])

    return wrap(
        payloads,
        identifier=f"{IDENTIFIER_PREFIX}.single",
        display_name="All-in-one",
        description=(
            "Single configuration profile carrying system extensions "
            "(allowed + removable), content filter, PPPC full disk access "
            "and app settings, plus DNS proxy and one VPN payload if asked "
            "for. Use INSTEAD of the numbered profiles."
        ),
        org=org,
    )


# --- Entry point ---------------------------------------------------------

def main():
    global NAME_PREFIX
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--portal", default="GP_PORTAL_FQDN",
                        help="GlobalProtect portal FQDN, e.g. vpn.example.com")
    parser.add_argument("--org", default="Yabster",
                        help="Organisation name written into each payload")
    parser.add_argument("--connect-method", default="on-demand",
                        choices=["on-demand", "pre-logon", "user-logon"],
                        help="GlobalProtect connect method (default on-demand)")
    parser.add_argument("--include-cortex", action="store_true",
                        help="Also allow the Cortex XDR extensions")
    parser.add_argument("--name-prefix", default=None,
                        help='Display-name prefix (default: "VPN | GlobalProtect | ")')
    parser.add_argument("--no-user-overrides", dest="allow_user_overrides",
                        action="store_false", default=True,
                        help="Set AllowUserOverrides=false, so users cannot "
                             "approve system extensions the profiles do not "
                             "name. Default true, matching the sandbox "
                             "profile. Inventory every extension in the fleet "
                             "before using this in production: anything not "
                             "explicitly allowed will stop loading.")
    parser.add_argument("--all-in-one-dns-proxy", action="store_true",
                        help="Add the DNS Proxy payload to the all-in-one "
                             "profile. Only correct if split DNS is "
                             "configured on the portal.")
    parser.add_argument("--all-in-one-vpn", default=None,
                        choices=["app", "domain"],
                        help="Add one split-tunnel VPN payload to the "
                             "all-in-one profile. Only one VPN payload is "
                             "allowed per profile, so if the portal splits by "
                             "both application and domain, the other one must "
                             "stay a separate profile (07 or 08).")
    parser.add_argument("--set", dest="which", default="full",
                        choices=["basic", "full"],
                        help="basic = the 4 profiles needed to test; "
                             "full = everything (default)")
    parser.add_argument("--outdir", default=str(Path(__file__).parent / "profiles"))
    args = parser.parse_args()

    if args.name_prefix is not None:
        NAME_PREFIX = args.name_prefix

    out = Path(args.outdir)
    out.mkdir(parents=True, exist_ok=True)

    profiles = {
        "01-gp-system-extensions.mobileconfig":
            system_extensions(args.org, args.include_cortex, args.allow_user_overrides),
        "02-gp-content-filter.mobileconfig":
            content_filter(args.org),
        "03-gp-app-settings.mobileconfig":
            app_settings(args.org, args.portal, args.connect_method),
        "03a-gp-pppc-full-disk-access.mobileconfig":
            pppc(args.org),
        "04-gp-removable-system-extension.mobileconfig":
            removable_system_extension(args.org),
        "04a-gp-system-extensions-combined.mobileconfig":
            system_extensions_combined(args.org, args.include_cortex, args.allow_user_overrides),
        "05-gp-nonremovable-system-extension.mobileconfig":
            nonremovable_system_extension(args.org),
        "06-gp-dns-proxy.mobileconfig":
            dns_proxy(args.org),
        "07-gp-vpn-split-tunnel-app.mobileconfig":
            split_tunnel_vpn(args.org, args.portal, "app"),
        "08-gp-vpn-split-tunnel-domain.mobileconfig":
            split_tunnel_vpn(args.org, args.portal, "domain"),
        "09-gp-managed-login-items.mobileconfig":
            managed_login_items(args.org),
        "10-gp-notifications.mobileconfig":
            notifications(args.org),
        "00-gp-all-in-one.mobileconfig":
            single_profile(args.org, args.portal, args.connect_method,
                           args.include_cortex,
                           allow_user_overrides=args.allow_user_overrides,
                           include_dns_proxy=args.all_in_one_dns_proxy,
                           include_vpn=args.all_in_one_vpn),
    }

    # The minimum set that makes GlobalProtect testable. Everything omitted
    # here is either conditional on a portal feature (content filter, DNS
    # proxy, split-tunnel VPN), post-cutover (non-removable), or an
    # alternative layout (combined). Add them once the portal is known.
    BASIC = {
        "00-gp-all-in-one.mobileconfig",
        "01-gp-system-extensions.mobileconfig",
        "03-gp-app-settings.mobileconfig",
        "03a-gp-pppc-full-disk-access.mobileconfig",
        "09-gp-managed-login-items.mobileconfig",
        "10-gp-notifications.mobileconfig",
        "04-gp-removable-system-extension.mobileconfig",
    }
    if args.which == "basic":
        profiles = {k: v for k, v in profiles.items() if k in BASIC}

    for name, profile in profiles.items():
        path = out / name
        with path.open("wb") as handle:
            plistlib.dump(profile, handle)
        print(f"wrote {path}")

    if args.portal == "GP_PORTAL_FQDN":
        print("\nNOTE: no --portal given, so the portal address is the literal "
              "placeholder GP_PORTAL_FQDN. Re-run with --portal before import.")


if __name__ == "__main__":
    main()
