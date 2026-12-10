# Sandbox profile: what to change

Read against the existing **Global Protect** profile in the bnydev sandbox
(`OSXConfigurationProfiles.html?id=223`), as of 10 Dec 2026.

## What is already correct

Both payloads match Palo Alto's published values exactly. Nothing to change.

- **Content Filter** — `GlobalProtectEn`, identifier
  `com.paloaltonetworks.GlobalProtect.client`, socket and network filter
  bundle IDs both `com.paloaltonetworks.GlobalProtect.client.extension`, and
  both designated requirements character-for-character correct.
- **System Extensions** — display name `SystemExtension_GP`, type
  `Allowed system extensions`, team `PXPZ95SK77`, extension
  `com.paloaltonetworks.GlobalProtect.client.extension`.

Independent confirmation that the designated requirement in this kit is right.

## Add — blocking

### 1. App Settings

Sidebar shows **Application & Custom Settings: Not configured**, so
`connect-method` is unset and falls back to its default `user-logon`.

GlobalProtect will then take the tunnel at every login. Because macOS allows
only one packet-tunnel VPN at a time, Zscaler is sidelined permanently and
the coexistence design never engages. **This is the one gap that breaks the
migration rather than merely weakening it.**

Upload `profiles/03-gp-app-settings.mobileconfig`, or add the payload under
Application & Custom Settings with preference domain
`com.paloaltonetworks.GlobalProtect.settings`:

```
Palo Alto Networks > GlobalProtect > PanSetup  > Portal          = portal-dev.bny.com
Palo Alto Networks > GlobalProtect > Settings  > connect-method  = on-demand
```

### 2. Privacy Preferences Policy Control

Not present. Grants Full Disk Access to the extension without a user prompt.
Palo Alto documents this only on their Intune page, which is why it is easy
to miss when building from the Jamf pages.

`profiles/03a-gp-pppc-full-disk-access.mobileconfig`

### 3. Removable System Extension

Not present. Without it, uninstalling GlobalProtect prompts for local admin
credentials, so no Self Service removal can work and every removal becomes a
ticket.

`profiles/04-gp-removable-system-extension.mobileconfig`

## Decide

### VPN payload — recommend deleting it

The payload is `GP_split_tunnel_domain`, Palo Alto's split-tunnel-by-domain
example. As configured it does nothing, and parts of it are actively unhelpful:

| Field | State |
| --- | --- |
| Custom Data `globalprotect-spdomain-uuid` | `0894A92D-70D2-475A-B5B6-FB07F2DEAA77` — correct |
| Server | `portal-dev.bny.com` — correct |
| Provider Type | `App-proxy` — correct |
| Provider Bundle Identifier | **empty** |
| Provider Designated Requirement | **empty** |
| Safari / Safelisted / Blocklisted Domains | **all empty** |
| Automatically start Per-App VPN connection | **checked** |

Two problems.

With no domains listed, nothing triggers the per-app VPN, so the payload is
inert. And with **Automatically start** checked, populating those lists later
would make GlobalProtect connect on its own when matching traffic appears —
taking the tunnel and standing Zscaler down without the user choosing to,
which is the opposite of what `connect-method: on-demand` is for.

Palo Alto's single-profile page specifies only Connection Name, VPN Type,
Per-App VPN Connection Type, Identifier, Server, Custom Data and Provider
Type for this payload. It never mentions Provider Bundle Identifier or
Provider Designated Requirement. An App-proxy per-app VPN needs a provider
bundle to know which extension serves it, so those blanks look wrong — but
that is inference from how the payload works, not something Palo Alto
documents. Zscaler's equivalent documentation does specify both.

**If GlobalProtect runs a full tunnel, delete this payload.** It is
conditional on a feature not in use, it is incomplete, and the auto-start
flag turns it from dead weight into a risk. Keep it only if split tunnel by
domain is genuinely planned, and then fill the provider fields, populate the
domain lists, and reconcile auto-start against the coexistence design.

### Allow users to approve system extensions — checked

Correct for sandbox: if a profile misses an extension, this is what lets
someone approve it by hand instead of chasing a silent failure.

Wrong for production. It lets a user approve any system extension the
profiles do not name, and a network extension sees all traffic. Turning it
off needs an inventory of every extension across the fleet first — with
Zscaler, Pulse and GlobalProtect all in play, anything unnamed stops loading.
Generate production profiles with `--no-user-overrides` once that inventory
exists.

## Not needed yet

- **Content Filter** is only required when the portal has *Enforce
  GlobalProtect Connections for Network Access* (the enforcer) enabled.
  Harmless otherwise, just inert. Worth confirming, since the enforcer blocks
  traffic until GlobalProtect connects, which would break Zscaler-only users.
- **DNS Proxy** — split DNS only.
- **Non-removable system extension** — post-cutover, and must not overlap the
  removable profile.

## Naming

The sandbox profile is called `Global Protect`. Production convention is
`VPN | Zscaler | <Component>`, so match it before promoting: this kit
generates `VPN | GlobalProtect | <Component>`.
