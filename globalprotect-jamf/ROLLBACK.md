# Going back to Zscaler

There are three different situations people mean by "go back", and they need
different things. Telling them apart matters, because only one of them is
cheap.

| When | State of the Mac | What it takes |
| --- | --- | --- |
| **A.** Migration fails mid-run | Zscaler stopped, not removed | Script 579 does it automatically |
| **B.** GlobalProtect misbehaves, Zscaler still installed | Both present | `switch-to-zscaler.sh`, Self Service, seconds |
| **C.** Migration already succeeded | Zscaler **deleted** | Reinstall. Profiles first. Not fast. |

The thing to understand about C is that it is a different operation from B,
and the kit as it stood only handled B.

---

## Why C is hard

On success, script 579 does not merely stop Zscaler. It runs Zscaler's own
uninstaller and then deletes:

```
/Applications/Zscaler
/Library/Application Support/Zscaler
/var/log/zscaler
/usr/local/zscaler
~/Library/Application Support/Zscaler
~/Library/Preferences/com.zscaler*.plist
```

plus every `com.zscaler*` LaunchDaemon and LaunchAgent. After that there is
nothing left to start. `switch-to-zscaler.sh` checks for the app and exits
with "nothing to fall back to", which is correct but unhelpful: the Self
Service escape hatch is dead on exactly the Macs that completed the
migration.

So the safety net only covers Macs mid-migration. Worth knowing before the
pilot, not after.

`scripts/rollback-to-zscaler.sh` covers C. It needs the Zscaler package in
the policy, and it needs the profile work done first.

---

## The profiles are the hard part, and the ordering is not optional

Configuration profiles arrive on Jamf's schedule, not a script's. A scope
change needs a check-in to land. So any rollback is at least two passes: fix
the profiles, let them land, verify, then run the policy. It cannot be one
policy, and attempting it as one is how Macs end up with no working client.

### Order to put things back

1. **Scope the Zscaler profiles back** — `VPN | Zscaler | *`: System
   Extension, Content Filter, Certificate, Configuration.

   These must be on the Mac *before* the Zscaler client installs. Install it
   without them and the user gets system extension approval prompts. If they
   click through those by hand, you hit the duplicate-extension trap Palo Alto
   documents, from the other direction — approving an extension manually and
   then delivering a profile for it later creates duplicate entries.

2. **Make sure profile 04 (System Extension - Removable) is scoped.**
   `RemovableSystemExtensions` is what lets GlobalProtect's extension be
   removed at all. Without it the uninstaller runs, the app goes, and the
   extension stays registered.

3. **Make sure profile 05 (Non-removable from UI) is NOT scoped.** This is
   the one-way door. Its entire purpose is to stop the extension being
   removed, and it does not distinguish between a user removing it and you
   removing it. **Do not scope 05 until the migration is a decision you are
   willing not to reverse.** It is the single thing in this kit that makes
   rollback meaningfully harder, which is why it is a separate profile and
   last in the build order.

4. **Let the Macs check in. Verify the profiles actually landed** — do not
   assume. `profiles -P` on the Mac, or the Jamf profile's install count.

5. **Then run the rollback policy** (Zscaler pkg priority Before, script
   priority After).

`rollback-to-zscaler.sh` re-checks 1, 2 and 3 on the Mac itself and refuses
if any is wrong, rather than removing a working VPN client and finding out
afterwards. The refusal path leaves the Mac exactly as it was.

### What to do with the GlobalProtect profiles

Unscope them **after** the rollback policy has run, not before. The removable
profile has to be present at the moment of uninstall; unscoping it first is
the most likely way to strand an extension. The GP profiles are inert once the
app is gone, so there is no rush.

---

## Scenario A: what 579 already does, and its gap

If Phase 7 times out, 579 rolls back on its own: it re-bootstraps the Zscaler
daemons, reloads the agents, reopens the app. Zscaler was never uninstalled at
that point, so this works.

One caveat, from `MIGRATION-SCRIPT-REVIEW.md` finding 2: it restores the
user's LaunchAgents with a bare `launchctl load`, which as root loads them
into root's domain rather than the user's session. The daemons come back, the
user-session part may not. Fix that before relying on this path — it is the
path that only ever runs when something has already gone wrong.

## Scenario B: the Self Service hatch

`switch-to-zscaler.sh` stops the GlobalProtect service and brings Zscaler back
up. It deliberately does not uninstall anything, so it is reversible with
`switch-to-globalprotect.sh`. This is the right tool while both clients are on
the Mac.

Which means: **the longer you leave Zscaler installed after a successful
migration, the longer scenario B keeps working.** 579 removes it in the same
run that installs GlobalProtect. Splitting those — migrate, then uninstall
Zscaler a fortnight later via a separate policy scoped to a smart group of
confirmed-good Macs — keeps the cheap rollback available through the period
where problems actually surface. The extension attributes and groups in
`jamf-objects/` already describe that population: `GlobalProtect and Zscaler
Both Installed` is the group to hold.

That is a change to 579's Phase 8, not to this kit, and it is the single
highest-value change available: it converts most future rollbacks from
scenario C into scenario B.

---

## Mass rollback

Same sequence, scoped to a smart group instead of Self Service. The limit is
step 4: every Mac needs a check-in for the profiles to land before the policy
can safely run. On a 4,100-Mac fleet plan for that to take a day, and stage it
— the policy refusing on a Mac whose profiles have not arrived is the system
working, not a failure to chase.
