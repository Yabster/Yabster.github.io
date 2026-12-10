# GlobalProtect on macOS with Jamf Pro

Deployment kit for the GlobalProtect app on managed Macs, built for a
migration off Zscaler Client Connector in which both clients run side by side
during the transition.

The design rationale — why both clients can coexist, and why the Zscaler
forwarding profile does the switching rather than the user — is in the
companion doc, **GlobalProtect and Zscaler Client Connector side by side on
macOS**. This README is the build: what to create in Jamf, in what order, and
with exactly which values.

---

## What is here

```
globalprotect-jamf/
├── build-profiles.py          generates the .mobileconfig files
├── bundle-scripts.py          inlines common.sh for Jamf upload
├── profiles/                  8 .mobileconfig payloads
├── extension-attributes/      3 EA scripts
├── build-jamf-objects.py      generates importable Jamf XML
├── profiles/                  .mobileconfig payloads
├── jamf-objects/              extension attributes + smart groups, as XML
├── extension-attributes/      EA scripts
├── scripts/                   source scripts (edit these)
└── dist/                      standalone scripts (upload these)
```

Two companion files:

- **SANDBOX-GAPS.md** — the existing sandbox profile read against this kit:
  what is already right, and the three things to add.
- **PORTAL-CHECKLIST.md** — everything that cannot be settled without portal
  access, what to look at, and what each answer changes.

`build-jamf-objects.py` writes Classic API XML for five extension attributes
and seven smart groups, so they do not have to be clicked together by hand.
Create the `1-ea-*` objects before the `2-group-*` ones. Nothing in it talks
to Jamf; it only writes files for you to review.

Regenerate the profiles with your own portal before importing anything:

```bash
python3 build-profiles.py --portal vpn.yourcompany.com --org "Your Company"
```

Without `--portal` the portal address is the literal string `GP_PORTAL_FQDN`,
which will not work and is meant to be obvious. The profiles committed here
were built with:

```bash
python3 build-profiles.py --org BNY --portal portal-dev.bny.com --connect-method on-demand
```

`--org` is not cosmetic. It seeds the stable payload UUIDs, so rebuilding with
a different `--org` rewrites every UUID in every profile. Use the same value
each time or Jamf sees new profiles rather than changed ones.

---

## Payloads Palo Alto does not mention

Two things users hit that are nowhere in Palo Alto's documentation, because
they are Apple's behaviour rather than GlobalProtect's. Both are verified
against Apple's device management reference.

### 09 — Managed Login Items (macOS 13+)

From Ventura on, installing an app with a background item makes macOS post
**"Background items added"**, and the user can then switch that item off in
System Settings > General > Login Items.

A user who does that has disabled the VPN's background agent without
uninstalling anything. The app is still in `/Applications`, so an extension
attribute that checks for the app says Installed, and nothing in Jamf
reports it. This payload suppresses the notification and removes the toggle.

The rule matches on **team identifier**, not on today's labels, so it keeps
covering background items that a future GlobalProtect version adds:

```xml
<key>Rules</key>
<array><dict>
    <key>RuleType</key><string>TeamIdentifier</string>
    <key>RuleValue</key><string>PXPZ95SK77</string>
</dict></array>
```

Apple: payload type `com.apple.servicemanagement`, `Rules` required,
`RuleType` one of `BundleIdentifier`, `BundleIdentifierPrefix`, `Label`,
`LabelPrefix`, `TeamIdentifier`, introduced 13.0.0, **requires user-approved
MDM**. Macs below 13 ignore it, so it is safe to scope fleet-wide.

### 10 — Notifications

Without this, the user gets *"GlobalProtect" would like to send you
notifications* and can decline. Declining means connect and disconnect
alerts never appear again — and on an `on-demand` connect method, that alert
is the only thing telling the user they are not currently protected.

Set to banner, no sound, not on the lock screen. `AlertType 1` (temporary
banner) rather than `2` (persistent) on purpose: a client that announces
every reconnect with a banner that must be dismissed is a client users learn
to ignore.

The bundle identifier is the app, `com.paloaltonetworks.GlobalProtect.client`.
Confirm on a test Mac that notifications actually come from that bundle and
not a helper, since this payload only covers what it names. Apple: payload
type `com.apple.notificationsettings`, `NotificationSettings` required, no
user-approved MDM requirement.

### PPPC is already complete

Palo Alto's PPPC guidance is one service and one only: **System Policy All
Files** (Full Disk Access), `Allowed: True`, with the designated requirement.
That is profile 03a. No Accessibility, Screen Recording or Apple Events
payload is called for, and adding ones nobody asked for grants access that
nothing needs.

The one departure from their page: it gives `Identifier: PXPZ95SK77` with
type bundle ID. That is a team identifier, and PPPC only matches when the
identifier and the code requirement describe the same binary, so 03a uses
`com.paloaltonetworks.GlobalProtect.client.extension`, which is what the
code requirement names.

---

## App settings: profile or script

**Read this before scoping profile 03.** There is a real chance it does
nothing, and the dev instance already has a script that does the job.

Palo Alto documents exactly one mechanism for the app settings (portal,
connect method, prelogon): edit
`/Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist`
directly, then run `killall cfprefsd`. Their words: *"Use Xcode or an
alternate plist editor to open the plist file"*, and *"Flush the settings
cache. This prevents the OS from using the cached preferences after making
changes to the plist."*

What they never document, anywhere in the Jamf pages or the app-settings
page, is an Application & Custom Settings payload for these keys. Searching
every page cached for this build returns no mention of managed preferences,
`/Library/Managed Preferences`, or a custom settings payload. **Profile 03 is
this kit's inference, not Palo Alto's instruction.** It delivers the same
keys under the same domain as a managed preference, which is how this would
normally be done on macOS and may well work — but it is not what the vendor
specifies, and Mac admin reports are split on whether GlobalProtect honours
managed preferences at all, with several reporting it does not and shipping
the plist to `/Library/Preferences` by script or package instead.

The `killall cfprefsd` instruction is the one piece of evidence pointing the
other way: a cache daemon only matters if the app reads through
CFPreferences, and if it does, a managed preference should win. That is an
inference too. It is cheap to settle on one Mac, and worth settling before
4,100:

```bash
# scope profile 03 to one test Mac, then on that Mac:
ls -l /Library/Managed\ Preferences/com.paloaltonetworks.GlobalProtect.settings.plist
defaults read /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings
```

Then quit GlobalProtect, delete the plist in `/Library/Preferences`, reopen
the app and see whether it picks the portal up from the managed preference
alone. If it does, profile 03 is sound and the script is redundant. If the
app prompts for a portal address, profile 03 is decoration and the script is
the mechanism.

### The existing script

Dev Jamf has a script `Global Protect Config` (Settings, Computer
Management, Scripts, id 561) that writes the plist directly. It is the right
idea. Four things in it are worth changing, and
`scripts/configure-gp-plist.sh` here is that script with the changes made:

1. **It seeds rather than enforces.** It skips any Mac where the plist
   already exists. Palo Alto: *"When a user connects to the GlobalProtect
   gateway for the first time, the GlobalProtect app downloads the
   configuration file and stores app settings in a GlobalProtect macOS
   property file (plist)."* So the file exists on every Mac that has ever
   connected, and the script is a permanent no-op there. The day the portal
   changes, it will silently skip every machine already in service. Pass
   `seed` as parameter 7 to keep the old behaviour deliberately.
2. **It overwrites the whole file.** Fine while it only ever runs on a Mac
   with no plist; fatal the moment it enforces, because it would discard
   everything GlobalProtect downloaded from the gateway. The replacement uses
   PlistBuddy to set three keys and leaves the rest of the file alone —
   tested against a plist carrying unrelated sibling keys, which survive.
3. **Its exit status is always 0.** It ends `echo $?` then `exit $?`, so it
   exits on the status of an echo. The policy can never report a failure, and
   a write that failed would look like a success in the policy log.
4. **The portal is hardcoded,** so dev and prod need two copies of the
   script. The replacement takes portal, connect method and prelogon as Jamf
   parameters 4, 5 and 6.

Two smaller things: `active_user` is computed on line 8 and never used, and
the settings it writes do not include `can-change-portal`, which profile 03
does set. Decide whether you want that key; it stops users pointing the
client at a different portal.

Whichever mechanism wins, **run one, not both.** Two sources of truth for the
same three keys is a bad afternoon when they disagree.

---

## One profile or several

Palo Alto documents both and prefers neither. The single-profile page opens by
pointing at the multi-profile page as an equal alternative, and the
multi-profile page points back. So this is an operational choice, not a
correctness one — with three exceptions that are not choices at all.

**What forces separate profiles**

1. **One VPN payload per configuration profile.** Palo Alto states this twice
   on the single-profile page: *"There can only be one VPN payload per
   configuration profile. If you need more than one VPN payload, you must
   create a separate configuration profile with the additional payload."* If
   the portal runs a split tunnel by **both** application and domain, a single
   profile is impossible. One of the two has to be its own profile.
2. **Removable and non-removable system extensions must not overlap.** Apple:
   *"The set of system extensions between RemovableSystemExtensions and
   NonRemovableFromUISystemExtensions can't overlap."* These are opposite
   intentions for the same extension, so they are separate profiles and only
   one is ever scoped at a time. Profiles 04 and 05 here.
3. **App settings are not in Palo Alto's single profile at all.** Their
   app-settings page documents the plist on disk and never mentions a Jamf
   payload, so delivering it as Application & Custom Settings is this kit's
   decision. It can legally live in the same profile; their documented single
   profile does not contain it.

**What a single profile can legally hold:** System Extensions (allowed and
removable together, one payload), Content Filter, DNS Proxy, PPPC, one VPN
payload, and Application & Custom Settings. That is `00-gp-all-in-one`.

**What this kit ships by default.** Separate profiles, for four reasons that
matter at 4,100 Macs mid-migration:

- **Scoping diverges.** The content filter only applies if the enforcer is on.
  The DNS proxy only if split DNS is on. Non-removable only after cutover is
  irreversible. Removable needs to land fleet-wide *before* any uninstall. In
  one profile these all share one scope, so the narrowest requirement wins and
  the rest go out early or late.
- **Any change redeploys the whole profile.** Editing `connect-method` on a
  single profile re-pushes the system extension and content filter payloads
  alongside it. Changing one of eleven separate profiles touches one payload.
- **Rollback granularity.** Unscoping a profile is the fastest rollback in
  Jamf. With one profile there is nothing to unscope but everything.
- **It matches the Zscaler estate already in the instance,** which is laid out
  as `VPN | Zscaler | <Component>`, one component per profile. Same naming,
  same shape, so the two read side by side during the migration.

The all-in-one is kept for the sandbox, which is already built that way, and
because it is a faster thing to hand someone for a single test Mac. By default
it carries four payloads — system extensions, content filter, PPPC, app
settings — and omits DNS Proxy and VPN, because both depend on portal features
not yet confirmed. Once they are known:

```bash
python3 build-profiles.py --org BNY --portal portal-dev.bny.com \
  --all-in-one-dns-proxy --all-in-one-vpn domain
```

which makes it match Palo Alto's documented single profile exactly. If the
portal splits by both application and domain, add the other as profile 07 or
08 regardless — see constraint 1.

---

## Version floors

Check these against your fleet before you start. Several of them bite only
after rollout, on the subset of machines that are behind.

| Capability | Needs |
| --- | --- |
| System and network extensions via Jamf | GlobalProtect 6.0.4+ or 6.1+ |
| `RemovableSystemExtensions` | macOS 12+ |
| Silent uninstall, no admin prompt | GlobalProtect 6.0.4+/6.1+ **and** macOS 12.2.1+ |
| Non-removable system extensions from UI | GlobalProtect 6.2.6+ **and** macOS 15 (Sequoia)+ |
| Single configuration profile approach | GlobalProtect 6.0.4+ or 6.1+ |

One trap worth knowing before you deploy anything: if users have **already
approved the network extension manually** from the GlobalProtect prompt,
pushing these profiles afterwards creates **duplicate network extension
entries** on those Macs. Palo Alto documents this explicitly. Deploy to a
clean pilot group first, and if you have machines where users already clicked
through the prompts, plan to uninstall and reinstall GlobalProtect on them
rather than layering profiles on top.

---

## Naming and categories

Profile display names follow the convention already in this Jamf instance,
where the Zscaler profiles read `VPN | Zscaler | Certificate`,
`VPN | ZScaler | Configuration` and
`VPN | Zscaler | System Extension - Content Filter`:

```
VPN | GlobalProtect | System Extension - Allowed
VPN | GlobalProtect | System Extension - Content Filter
VPN | GlobalProtect | Configuration
VPN | GlobalProtect | Privacy Preferences - Full Disk Access
VPN | GlobalProtect | System Extension - Removable
VPN | GlobalProtect | System Extension - Non-removable from UI
```

Override with `--name-prefix` if you want something else. In an instance with
232 configuration profiles, a profile that does not match the convention is a
profile nobody will find when it matters.

Categories, following the same instance: start pilot profiles in
**Pilot & Testing**, move them to **VPN** at rollout, and use
**z_Not Enabled** for anything retired rather than deleting it.

One thing worth not copying. The Zscaler profile list currently carries
several near-duplicates with zero installs — `Certificate test`,
`Certificate |` (a trailing-pipe typo), `Content Filter Original`,
`Content Filter Test`, `Content Filter | Eliza Robot`. That is ordinary
working residue, but at ten profiles per client it compounds quickly. Put
experiments in **Pilot & Testing** with a date in the name, and move them to
**z_Not Enabled** when done.

## Scale

The Zscaler Configuration and Content Filter profiles each report roughly
**4,100 installs**, so plan for a fleet of that order rather than a pilot.
Two consequences:

- The duplicate-network-extension trap below is not a corner case. On a fleet
  this size, a meaningful number of users will already have clicked through
  the GlobalProtect extension prompts by hand before any profile reaches them.
  Identify those machines before you widen scope, not after.
- The Zscaler Certificate profile shows **10 pending** against 3,864
  completed, and Configuration shows 4 pending against 4,102. A small pending
  tail is normal — machines that are off, or have not checked in. Take a
  reading of the normal tail *before* you start, so you can tell routine
  stragglers from machines your change has broken.

## Build order

Create these in order. Each step says why it exists, because a profile whose
purpose you cannot state is a profile nobody will dare remove later.

### 1. Smart computer group — deployment target

**Why:** everything else scopes to this. Build it first so each profile has
somewhere to go.

Computers → Smart Computer Groups → New. Name it `GlobalProtect — Pilot` to
begin with, and point it at a handful of machines you control. Widen the
criteria only once the pilot passes the checks at the end of this file.

### 2. Allowed System Extensions

**Why:** without it, every user gets a "system extension blocked" prompt after
install or upgrade, and the split tunnel, split DNS and enforcer features do
not work at all. This is the one profile no GlobalProtect Mac can do without.

File: `profiles/01-gp-system-extensions.mobileconfig`

Computers → Configuration Profiles → Upload. Or build by hand:

| Field | Value |
| --- | --- |
| Payload | System Extensions |
| System Extension Types | `Allowed System Extensions` |
| Team Identifier | `PXPZ95SK77` |
| Allowed System Extensions | `com.paloaltonetworks.GlobalProtect.client.extension` |

Add `com.paloaltonetworks.traps.networkextension` and
`com.paloaltonetworks.traps.securityextension` **only** if you run Cortex XDR.
The generator does this with `--include-cortex`.

Scope: the deployment group.

### 3. Content Filter

**Why:** required only if the portal is configured with *Enforce GlobalProtect
Connections for Network Access* (the enforcer). It allows the network
extension and suppresses the Network Extensions Configuration prompt.

If you are not using the enforcer, skip this profile. In the coexistence
design you probably are not — the enforcer blocks traffic until GlobalProtect
connects, which would break every Zscaler-only user.

File: `profiles/02-gp-content-filter.mobileconfig`

| Field | Value |
| --- | --- |
| Filter Name | `GlobalProtectEn` |
| Identifier | `com.paloaltonetworks.GlobalProtect.client` |
| Socket Filter Bundle Identifier | `com.paloaltonetworks.GlobalProtect.client.extension` |
| Network Filter Bundle Identifier | `com.paloaltonetworks.GlobalProtect.client.extension` |

Both designated requirements are the same string:

```
anchor apple generic and identifier "com.paloaltonetworks.GlobalProtect.client.extension" and (certificate leaf[field.1.2.840.113635.100.6.1.9] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = PXPZ95SK77)
```

Copy it exactly. A single wrong character makes the filter fail to load, and
it fails quietly — the profile installs, the extension does not filter, and
nothing in the Jamf log says why. The string above is reproduced verbatim from
two separate Palo Alto pages that publish it identically.

### 4. App Settings

**Why:** pre-deploys the portal address so users never type one, and sets
`connect-method` to `on-demand`, which is the setting the entire coexistence
design rests on. Leave it at the default `user-logon` and GlobalProtect grabs
the tunnel at every login, permanently sidelining Zscaler.

File: `profiles/03-gp-app-settings.mobileconfig`

Computers → Configuration Profiles → Application & Custom Settings → Upload,
preference domain `com.paloaltonetworks.GlobalProtect.settings`.

The plist structure mirrors
`/Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist`:

```
Palo Alto Networks
└── GlobalProtect
    ├── PanSetup
    │   └── Portal           → your portal FQDN
    └── Settings
        ├── connect-method   → on-demand
        ├── can-change-portal → no
        └── ...
```

`connect-method` accepts `on-demand`, `pre-logon` or `user-logon`; the default
is `user-logon`.

### 4a. Privacy Preferences Policy Control — Full Disk Access

**Why:** grants the GlobalProtect network extension Full Disk Access without
prompting the user. Without it the user gets a TCC prompt they may decline,
and HIP checks that read protected locations fail.

**Palo Alto's Jamf pages never mention this.** Their Intune page does, and the
requirement comes from macOS rather than from the MDM, so it applies to a Jamf
fleet identically. This is a gap in their Jamf documentation, not an optional
extra.

File: `profiles/03a-gp-pppc-full-disk-access.mobileconfig`

| Field | Value |
| --- | --- |
| Service | `SystemPolicyAllFiles` |
| Identifier | `com.paloaltonetworks.GlobalProtect.client.extension` |
| Identifier Type | Bundle ID |
| Access | Allow |
| Static Code | False |
| Code Requirement | the same designated requirement as step 3 |

**One deliberate deviation from the published page.** Palo Alto gives
`Identifier: PXPZ95SK77` with Identifier Type "bundle ID". `PXPZ95SK77` is the
*team* identifier, not a bundle identifier, and a PPPC entry only matches when
Identifier and Code Requirement describe the same binary — so taken literally
that entry matches nothing. This kit uses the bundle identifier named in Palo
Alto's own code requirement on that same page. If they correct the page,
re-check it. Confirm against a real Mac with:

```bash
codesign -dr - /Applications/GlobalProtect.app
```

Their page also says "grant full disk access to the GlobalProtect app" while
the code requirement names the *extension*. The code requirement is the
specific value and is repeated, so the extension is what gets granted. If HIP
checks still fail after this is deployed, add a second entry for
`com.paloaltonetworks.GlobalProtect.client` and retest.

Note on Allowed vs Authorization: Palo Alto specifies `Allowed: True` and says
to delete the Authorization field. macOS 11+ also accepts
`Authorization: Allow`. Do not set both — Authorization wins and silently
overrides Allowed.

### 5. Removable System Extension

**Why:** this is what makes a self-service uninstall possible. Without it, the
uninstaller prompts for a local admin username and password, which ordinary
users do not have, so the Self Service item fails in a way that generates a
ticket.

File: `profiles/04-gp-removable-system-extension.mobileconfig`

| Field | Value |
| --- | --- |
| System Extension Types | `Removable System Extensions` |
| Team Identifier | `PXPZ95SK77` |
| Removable System Extensions | `com.paloaltonetworks.GlobalProtect.client.extension` |

Scope: **only** machines you may need to remove GlobalProtect from — during a
migration, realistically all pilot machines.

### 6. Non-removable System Extension — optional, and mutually exclusive

**Why:** stops users disabling the GlobalProtect extension from System
Settings. Useful once the migration is finished and GlobalProtect is the only
client.

File: `profiles/05-gp-nonremovable-system-extension.mobileconfig`

**Do not scope this to the same Macs as step 5.** Apple's SystemExtensions
payload reference is explicit:

> `NonRemovableFromUISystemExtensions` — "The set of system extensions between
> `RemovableSystemExtensions` and `NonRemovableFromUISystemExtensions` can't
> overlap."

> `NonRemovableSystemExtensions` — "It's an error for the same mapping to
> appear in the dictionary values corresponding to `RemovableSystemExtensions`
> and `NonRemovableSystemExtensions` keys."

**Jamf's profile editor says otherwise, and it is worth knowing why.** The
editor shows a banner reading:

> "A System Extension payload containing both 'Non-removable system
> extensions' and 'Removable system extension' types will be rejected by the
> computers in scope. You can use the same system extension when choosing
> 'Non-removable system extensions from UI' and 'Removable system
> extensions'."

That second sentence contradicts Apple. The likely reconciliation is that
Jamf is describing which payloads get **rejected at install time**, not which
combinations **behave correctly afterwards** — a payload can install and still
be in a state Apple calls invalid. Follow Apple and keep the sets disjoint.
`verify-deployment.sh` flags a Mac holding both.

Both non-removable keys need macOS 15+. `RemovableSystemExtensions` is
macOS 12+.

During migration: removable everywhere. After cutover: swap.

### 5a. One-profile alternative

`profiles/04a-gp-system-extensions-combined.mobileconfig` puts **Allowed** and
**Removable** in a single payload — the layout the Ivanti Pulse Secure profile
in this Jamf instance uses. That combination is legal: Apple's overlap rule
is between Removable and the non-removable keys, not between Removable and
Allowed. Jamf shows its conflict banner on every System Extensions block
regardless, so seeing it there does not mean the payload is wrong.

Use it **instead of** profiles 01 and 04, never alongside them. The trade-off
is scoping: with one profile you cannot allow the extension fleet-wide while
making it removable only on a smaller uninstall group. During a migration the
separate profiles are usually the better choice.

### 7. DNS Proxy and split-tunnel VPN payloads — only if applicable

Files: `profiles/06-gp-dns-proxy.mobileconfig`,
`profiles/07-…-app.mobileconfig`, `profiles/08-…-domain.mobileconfig`

Deploy the DNS proxy only if split DNS is configured on the portal, and the
VPN payloads only if GlobalProtect runs a **split** tunnel.

The coexistence design assumes a **full** tunnel — whichever client is active
carries everything — so in that design none of these three are needed. If you
later move GlobalProtect to a split tunnel, revisit the Zscaler forwarding
profile at the same time: with a split tunnel, setting ZIA to `None` on
VPN-Trusted Network would leave internet traffic uninspected, and a user could
sidestep Zscaler policy simply by connecting GlobalProtect.

macOS allows one VPN payload per configuration profile, which is why the app
and domain variants are separate files.

---

## Extension attributes and smart groups

Settings → Computer Management → Extension Attributes → New, one per script in
`extension-attributes/`, data type String, input type Script.

| Attribute | Reports |
| --- | --- |
| GlobalProtect Installed | `Installed (version)` / `Not Installed` |
| Zscaler Client Connector Installed | same shape |
| GlobalProtect Tunnel State | `Connected` / `Running, Not Connected` / … |

Then four smart groups:

| Group | Criterion |
| --- | --- |
| GlobalProtect Installed | GlobalProtect Installed **like** `Installed` |
| GlobalProtect Not Installed | GlobalProtect Installed **is** `Not Installed` |
| Zscaler Installed | Zscaler Client Connector Installed **like** `Installed` |
| Zscaler Not Installed | Zscaler Client Connector Installed **is** `Not Installed` |

Use **like** `Installed` rather than **is**, because the value carries the
version in brackets.

Tunnel State is for reporting only. It is a point-in-time reading taken during
inventory, so it can be hours stale — do not scope anything to it that needs
to react quickly.

---

## Self Service policies

This is the switching mechanism. The trick is that **scoping does the
conditional display**: a policy is either in scope or it is not, so each item
appears only on machines where it makes sense, with no logic inside the
policy.

| Policy | Script | Scope | Appears when |
| --- | --- | --- | --- |
| Install GlobalProtect | your pkg policy | GlobalProtect Not Installed | GP absent |
| Switch to GlobalProtect | `switch-to-globalprotect.sh` | GlobalProtect Installed | GP present |
| Having trouble? Switch back to Zscaler | `switch-to-zscaler.sh` | GlobalProtect Installed | GP present |
| Remove GlobalProtect | `uninstall-globalprotect.sh` | GlobalProtect Installed | GP present |

For every one of them: Execution Frequency **Ongoing**, trigger **Self Service
only**.

Upload the scripts from `dist/`, not `scripts/` — the `dist/` copies have the
shared helpers inlined, because Jamf gives a script no neighbouring files to
source.

### Day-to-day switching needs no policy at all

Worth being clear about, because it shapes how you write the Self Service
descriptions: in normal use the user switches by **connecting or
disconnecting GlobalProtect from the menu bar**. Zscaler detects the
GlobalProtect tunnel as a VPN-Trusted Network and stands down on its own, then
takes traffic back when the tunnel drops.

The Self Service items exist for the cases that gesture does not cover:

- **Switch back to Zscaler** — for when GlobalProtect is misbehaving badly
  enough that the menu bar is not responding. It stops the GlobalProtect
  service outright and confirms Zscaler came back. It does **not** uninstall
  GlobalProtect; one bad connection is not a reason to undo the migration.
- **Switch to GlobalProtect** — starts the service and tells the user to click
  Connect. It deliberately does not force a connection, because forcing one
  would defeat `on-demand`.
- **Remove GlobalProtect** — for machines being taken off the pilot.

### The lag users will notice

A Self Service item does not disappear the instant its policy runs. Every
script ends with `jamf recon` so inventory updates immediately rather than at
the next scheduled run, but expect a few seconds and a Self Service refresh,
not instant. This is the standard mitigation, not a workaround for a bug.

---

## Migration sequence

1. Deploy profiles 1–5 and the extension attributes to the pilot group.
2. Deploy the GlobalProtect pkg to the same group, leaving Zscaler installed
   and logged in.
3. Set the Zscaler forwarding profile so VPN-Trusted Network is `None` for
   both ZIA and ZPA, and add the GlobalProtect portal and gateway FQDNs and
   IPs to **VPN Gateway Bypass** in the Zscaler app profile. Zscaler states
   this bypass must be used when a VPN client runs alongside their app.
4. Run `dist/verify-deployment.sh` on a pilot Mac. Fix anything it flags.
5. Test the handover **both ways**: connect GlobalProtect with Zscaler
   running, confirm Zscaler shows VPN-Trusted Network and that both ZIA and
   ZPA have stood down; then disconnect and confirm Zscaler takes traffic
   back **without a restart**.
6. Widen the smart group a wave at a time.
7. Only after the fleet is stable: swap the removable profile for the
   non-removable one, and retire Zscaler.

---

## Rollback

Unscoping the Allowed System Extensions profile deactivates the extension —
Apple's documented behaviour when a payload allowing an extension is removed.
That alone will break GlobalProtect on those machines, which is a blunt but
effective kill switch if a wave goes wrong.

For a single user, the Self Service **Switch back to Zscaler** item is the
first response. Uninstalling is the second, and only if the machine needs to
leave the pilot.

---

## Verification

```bash
sudo ./dist/verify-deployment.sh
```

Read-only. Checks both apps, all four profiles, the system extension's
activation state, the removable/non-removable conflict, and current tunnel
state. Exits non-zero when something required is missing, so it can run as a
Jamf policy and show up in policy logs.

---

## Sources

All identifiers, designated requirements and version floors in this kit come
from these pages, read directly rather than from memory:

- [Create a Single Configuration Profile for the GlobalProtect App for macOS](https://docs.paloaltonetworks.com/globalprotect/administration/globalprotect-apps/deploy-the-globalprotect-app-on-mobiles/manage-the-globalprotect-app-using-jamf/manage-the-globalprotect-app-for-macos-using-jamf-pro/create-a-single-configuration-profile-for-the-globalprotect-app-for-macos)
- [Add a Configuration Profile for the GlobalProtect Enforcer by Using Jamf Pro 10.26.0](https://docs.paloaltonetworks.com/globalprotect/administration/globalprotect-apps/deploy-the-globalprotect-app-on-mobiles/manage-the-globalprotect-app-using-jamf/manage-the-globalprotect-app-for-macos-using-jamf-pro/enable-system-and-network-extentions-on-macos-endpoints-using-jamf-pro/add-a-configuration-profile-for-enforcer-on-jamf-pro-10-26-0)
- [Enable System and Network Extensions on macOS Endpoints Using Multiple Configuration Profiles](https://docs.paloaltonetworks.com/globalprotect/administration/globalprotect-apps/deploy-the-globalprotect-app-on-mobiles/manage-the-globalprotect-app-using-jamf/manage-the-globalprotect-app-for-macos-using-jamf-pro/enable-system-and-network-extentions-on-macos-endpoints-using-jamf-pro)
- [Remove System Extensions on macOS Monterey Endpoints Using Jamf Pro](https://docs.paloaltonetworks.com/globalprotect/administration/globalprotect-apps/deploy-the-globalprotect-app-on-mobiles/manage-the-globalprotect-app-using-jamf/manage-the-globalprotect-app-for-macos-using-jamf-pro/enable-system-and-network-extentions-on-macos-endpoints-using-jamf-pro/remove-system-extensions-on-macos-monterey-endpoints-using-jamf-pro)
- [Non-Removable System Extensions on macOS Sequoia Endpoints Using Jamf Pro](https://docs.paloaltonetworks.com/globalprotect/administration/globalprotect-apps/deploy-the-globalprotect-app-on-mobiles/manage-the-globalprotect-app-using-jamf/manage-the-globalprotect-app-for-macos-using-jamf-pro/enable-system-and-network-extentions-on-macos-endpoints-using-jamf-pro/non-removable-system-extensions-on-macos-sequoia-endpoints-using-jamf-pro)
- [Deploy App Settings to Mac Endpoints](https://docs.paloaltonetworks.com/content/techdocs/en_US/globalprotect/administration/globalprotect-apps/deploy-app-settings-transparently/deploy-app-settings-to-mac-endpoints.html)
- [Customizable GlobalProtect App Settings](https://docs.paloaltonetworks.com/content/techdocs/en_US/globalprotect/administration/globalprotect-apps/deploy-app-settings-transparently/customizable-globalprotect-app-settings.html)
- [Create a Smart Computer Group for GlobalProtect App Deployment](https://docs.paloaltonetworks.com/globalprotect/administration/globalprotect-apps/deploy-the-globalprotect-app-on-mobiles/manage-the-globalprotect-app-using-jamf/manage-the-globalprotect-app-for-macos-using-jamf-pro/create-a-smart-computer-group-for-globalprotect-app-deployment)

Zscaler-side sources are listed in the companion doc.
