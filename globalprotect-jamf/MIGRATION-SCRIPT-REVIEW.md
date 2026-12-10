# Review: "Global Protect Migration" (dev Jamf, script id 579)

Reviewed from screenshots of lines 1–506. The right-hand end of several long
`--message` lines was off-screen, and a few lines around 171 and 390–400 were
cut, so anything in those is not covered here. Everything below is from what
was legible.

This is a better-engineered script than the Self Service switchers in this
kit. It has a deferral budget, active-user gating, caffeinate, a progress
dialog, three independent connection checks, and a rollback path. The notes
below are about the places it will bite, not about its shape.

Findings are ordered by what they cost you, and each is marked with how
certain it is: **confirmed** means it follows from the code as written,
**verify** means it needs one Mac to settle and the check is given.

---

## 1. The profile check is tied to a display name (confirmed)

Line 183, repeated at 193:

```bash
GP_PROFILE=$(profiles -C -v 2>/dev/null | grep -c "Global Protect")
```

This matches the sandbox profile, which is called `Global Protect`. It does
not match `GlobalProtect`, and it does not match anything in this kit, which
names profiles `VPN | GlobalProtect | <Component>` to sit alongside the
`VPN | Zscaler | <Component>` profiles already in prod. No space.

If the profile is ever renamed to match that convention, `GP_PROFILE` is 0 on
every Mac, Phase 2 waits five minutes, and `fail_migration` fires fleet-wide.
Nothing errors; the grep just stops matching. A rename in Jamf and a failure
in a script 180 lines later do not look connected when you are debugging it.

Match on the payload identifier instead, which no one renames:

```bash
GP_PROFILE=$(profiles -C -v 2>/dev/null | grep -c "com.yabster.globalprotect")
```

Pick whatever `IDENTIFIER_PREFIX` you settle on in `build-profiles.py` and use
that. `verify-deployment.sh` in this kit already matches on
`globalprotect.systemextensions` for the same reason.

## 2. The rollback does not restore the user's LaunchAgents (confirmed)

Teardown, line 275, targets the user's GUI domain correctly:

```bash
/bin/launchctl bootout gui/"$USER_UID"/"$LABEL" 2>/dev/null || /bin/launchctl unload "$PLIST" 2>/dev/null
```

Rollback, line 482, does not:

```bash
/bin/launchctl load "$PLIST" 2>/dev/null
```

The script runs as root. `launchctl load` on a LaunchAgent plist from root
loads it into root's domain, not the console user's. The daemons come back
(line 477 uses `bootstrap system`), the user's agents do not. So the rollback
half-restores Zscaler: the privileged side returns, the part that lives in the
user's session does not.

This is the path that runs when the migration has already failed, so it is the
path least likely to have been exercised and the one that matters most. Make
it the mirror of the teardown:

```bash
/bin/launchctl bootstrap gui/"$USER_UID" "$PLIST" 2>/dev/null || /bin/launchctl load "$PLIST" 2>/dev/null
```

## 3. Up to 30 minutes with no VPN at all (confirmed, by design)

Phase 5 tears Zscaler down. Phase 6 opens GlobalProtect and asks the user to
click the globe, click Connect and sign in. Phase 7 then waits up to
`VALIDATION_TIMEOUT=1800`.

Between those points the Mac has no Zscaler and no GlobalProtect. If the user
reads the dialog and walks to a meeting, that is half an hour of an unfiltered
endpoint before rollback starts. The active-user gating in Phase 0 reduces the
odds but does not remove them: it checks the user is present when the script
*starts*, not that they stay.

Two things shrink the window, and the second is the real fix:

- Cut `VALIDATION_TIMEOUT`. 1800 is generous for "click two buttons". 600
  still allows for a slow SAML round trip.
- **Settle the connect method.** The manual click exists because the client is
  set to `on-demand`. On `user-logon`, GlobalProtect connects by itself and
  Phase 6 and 7 collapse to a short automatic wait with no user action. This is
  the open portal question from `PORTAL-CHECKLIST.md`, and this script is the
  reason it matters: it is not a preference, it decides whether the migration
  has a human-shaped hole in the middle of it.

## 4. Zscaler surviving the kill is logged and ignored (confirmed)

Line 295:

```bash
ZS_COUNT=$(pgrep -fc "[Zz]scaler\|zstunnel\|UPMService" 2>/dev/null)
echo "$(date) [Migration] Zscaler processes remaining: $ZS_COUNT" >> "$LOG"
```

Counted, written to the log, never tested. The script proceeds to launch
GlobalProtect regardless. macOS runs one packet-tunnel VPN at a time, so a
surviving Zscaler tunnel process is a plausible reason for the GlobalProtect
connection that Phase 7 then spends thirty minutes failing to see — and the
log will say "Not connected" over and over without mentioning the cause, which
it recorded one phase earlier.

Make it a decision:

```bash
if [ "$ZS_COUNT" -gt 0 ]; then
    fail_migration "Zscaler could not be fully stopped. Your connection is unchanged. IT has been notified."
fi
```

## 5. Nothing checks the portal is configured before Zscaler is torn down (confirmed)

Phase 2 confirms the configuration *profile* is installed. Nothing confirms
the portal address actually reached the client. Those are different things,
and after the app-settings finding in README they may be very different
things: if the portal arrives via the plist, the profile can be present and
correct while the plist is empty.

A GlobalProtect with no portal opens to a prompt asking the user to type an
address they do not know. By then Zscaler is already gone.

Add it to Phase 2, before anything is torn down:

```bash
PORTAL=$(/usr/libexec/PlistBuddy -c "Print :Palo Alto Networks:GlobalProtect:PanSetup:Portal" \
    /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist 2>/dev/null)
if [ -z "$PORTAL" ]; then
    fail_migration "Global Protect is not configured yet. Your Zscaler connection is unaffected."
fi
```

This is cheap and it fails on the right side of the teardown.

## 6. `MAX_RETRIES` and `RETRY_INTERVAL` do not exist (confirmed)

Line 466:

```bash
echo "$(date) [Migration] GP NOT connected after $((MAX_RETRIES * RETRY_INTERVAL))s." >> "$LOG"
```

Neither is defined anywhere in the config block at lines 6–14, which has
`VALIDATION_TIMEOUT` and `CHECK_INTERVAL` instead. There is no `set -u`, so
both expand to empty, the arithmetic yields 0, and every failed migration logs
"GP NOT connected after 0s."

Harmless to the run, and it is the one line you will read first when
diagnosing a failure. It should be `$VALIDATION_TIMEOUT`. It also says the
script was refactored and this branch was not re-run afterwards, which is
worth knowing before trusting the rest of the rollback path.

## 7. Method 1 of the connection check is probably dead (verify)

Line 344:

```bash
TUNNEL_STATUS=$(/usr/libexec/PlistBuddy -c "Print :'Palo Alto Networks':GlobalProtect:DEM:tunnel-status" "$GP_PLIST" 2>/dev/null)
```

PlistBuddy splits an entry path on `:` and does no quote processing of its
own. The shell has already passed the whole `-c` string as one argument, so
the apostrophes are still there when PlistBuddy sees them, and it looks for a
key named `'Palo Alto Networks'` including the quote characters. Script 561
and Palo Alto's own documentation write this path unquoted.

`2>/dev/null` hides the error, `TUNNEL_STATUS` comes back empty, neither
branch matches, and the loop silently falls through to Methods 2 and 3. So the
check labelled Primary contributes nothing and the real primary is the log
grep, which is the least reliable of the three.

Ten seconds on any Mac with GlobalProtect settles it:

```bash
/usr/libexec/PlistBuddy -c "Print :'Palo Alto Networks':GlobalProtect" /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist
```

```bash
/usr/libexec/PlistBuddy -c "Print :Palo Alto Networks:GlobalProtect" /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist
```

If the first errors and the second prints a dictionary, drop the apostrophes.
While you are there, confirm `DEM:tunnel-status` exists at all and that
`connected-non-pa` is a value it really takes — neither is in Palo Alto's
documentation, and a status check that never matches is worse than no status
check, because it reads like coverage.

## 8. Method 2 may never match (verify)

```bash
GP_VPN_IF=$(/usr/sbin/scutil --nc list 2>/dev/null | grep -i "globalprotect" | grep -c "Connected")
```

`scutil --nc list` enumerates network configuration services. A
NetworkExtension packet tunnel does not always appear there, and when it does
the name comes from the VPN payload rather than from the app. Your sandbox has
a per-app VPN payload named `GP_split_tunnel_domain`, which contains no
"globalprotect" substring in any case.

Run `scutil --nc list` on a Mac with GlobalProtect connected and see what it
actually prints, then match on that. If it prints nothing useful, delete the
method rather than leave it looking like a check.

## 9. The deferral file is user-writable (confirmed)

`DEFER_FILE="/var/tmp/.bny_vpn_defer"`, holding the count on line 1 and the
expiry epoch on line 2. `/var/tmp` is world-writable, so the deferral budget
is advisory: `echo 0 > /var/tmp/.bny_vpn_defer` resets it, and a large second
line defers indefinitely.

If three deferrals is a number anyone will be asked about, put the file
somewhere only root can write, e.g.
`/Library/Application Support/BNY/vpn_defer`, created `700 root:wheel`.

## 10. The policy trigger contradicts the script's retry logic (confirmed)

Policy 1303 is set to **Custom** event `MigrateGP`, Ongoing. Recurring
Check-in, Login and Startup are all unchecked.

A custom event is not a schedule. The policy runs only when something calls
it by name — `sudo jamf policy -event MigrateGP` on the Mac, or another
policy or script invoking it. Nothing in Jamf fires it on its own.

The script is written for the opposite. Five of its exit paths assume it will
be run again without anyone doing anything:

- line 30, no console user: *"Will retry at next check-in."*
- line 36, screen locked: *"Will retry at next check-in."*
- line 42, user idle: *"Will retry at next check-in."*
- line 60, deferral active: exits until the deferral expires
- line 117, dialog timed out: *"Will retry at next check-in."*

With a custom-only trigger there is no next check-in. A user who clicks
**Defer 4h** is never asked again. A Mac at the login window when the policy
fires is simply skipped, permanently. The log line saying it will retry is
not true, which makes it worse than silence — the deferral counter, the
4-hour window and the 3-deferral budget are all machinery for a loop that
never comes round.

Ongoing is correct and worth keeping: "Once per computer" would spend the
single allowed run on the first deferral.

Two ways to make it work, and the first is the one the script was written
for:

1. **Also tick Recurring Check-in.** The policy then runs every check-in,
   Phase 0 gates it on the user being present, Phase 1 gates it on the
   deferral file, and it migrates when conditions are right. Keep the custom
   event as well — it costs nothing and gives you `jamf policy -event
   MigrateGP` for testing a single Mac on demand.
2. Keep custom-only and have something else call it on a schedule, which
   means a LaunchDaemon or a launcher policy. More parts, no benefit here.

Custom-only is a reasonable thing to have in a sandbox, where firing it by
hand is the point. It needs to change before the pilot, and the deferral
logic is the tell: none of it does anything until the policy can run itself.

### While you are in the policy

- **Package priority.** Lines 211–214 of the script say the pkg installs
  before the script runs. That requires the package's priority to be
  **Before** (default is 10, scripts default to After, but check rather than
  assume). If it is wrong the script reaches line 219 and fails the Mac.
- **Two scripts.** Whatever the second one is, check the priorities against
  each other. If it is the plist configuration script, it has to run *before*
  the migration script, or Phase 5 tears Zscaler down on a Mac whose
  GlobalProtect has no portal — see finding 5.

## 11. Smaller things

- **Line 14.** `CHECK_INTERVAL=5` with the comment `# check every 10 seconds`.
  The code is right and the comment is wrong; the loop polls every 5s, which
  is 360 iterations over the 1800s window.
- **Lines 211–214.** The install is commented out, with a note that the pkg
  must be a package payload set to priority Before. That dependency lives in
  the policy, not the script, so a policy built without it fails at line 219
  on every Mac. Worth a comment in the policy's own notes field too.
- **Line 455.** `wait $DIALOG_PID` on a dialog whose button is enabled but
  which has no timer. A user who never clicks Done leaves the policy running
  until Jamf's own timeout. Give the final dialog a `--timer`.
- **Lines 104–114.** The deferral confirmation dialog is backgrounded with `&`
  and the script then exits immediately. Whether the user sees it depends on
  whether the dialog survives its parent exiting under Jamf's process
  handling. Worth watching for during the pilot; if it flashes and vanishes,
  foreground it with a short `--timer`.
- **Policy settings.** Deferral and every Phase 0 bail-out `exit 0`, which
  Jamf records as success. The policy must be Ongoing on a recurring trigger,
  not Once per computer, or the first deferral consumes the only run.
- **Line 183 and 193** build the same `profiles -C -v` pipeline twice. If
  finding 1 is acted on, change both.
- **`profiles -C`** still works today but Apple has been narrowing the
  `profiles` verbs for several releases. Confirm on your highest macOS before
  the pilot, since this one call gates the whole migration.

---

## What this means for the kit

The script and this kit overlap in three places, and they should agree:

| Thing | Script 579 | This kit |
| --- | --- | --- |
| Finds the profile by | display name `Global Protect` | payload identifier |
| Stops Zscaler by | bootout daemons + agents, pkill, kill -9 | `zcc_stop` in `common.sh`, gentler |
| Restores Zscaler by | `bootstrap system` daemons, `load` agents | `bootstrap system` daemons, `bootstrap gui/$uid` agent |

That last row is finding 2. `zcc_start` in `scripts/common.sh` already does
it the right way:

```bash
/bin/launchctl bootstrap "gui/$uid" "$ZCC_AGENT" 2>/dev/null
```

so the fix for 579 is to copy that line, not to invent one.

`switch-to-zscaler.sh` here is the escape hatch for a user whose
GlobalProtect misbehaves *after* a successful migration; script 579 is the
migration itself. They are not duplicates and both should exist.
