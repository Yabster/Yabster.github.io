# What to check once you have portal access

Everything in this kit that cannot be settled without the GlobalProtect
portal, in the order it matters. Each item says what to look at, and what
changes in the build depending on the answer.

Portal: `portal-dev.bny.com` (dev). Production portal still unknown.

---

## 1. Tunnel mode — full or split

**Where:** Network > GlobalProtect > Gateways > *gateway* > Agent > Client
Settings > *config* > Split Tunnel

**Why it matters most:** the whole coexistence design assumes a **full**
tunnel, where whichever client is active carries everything. The Zscaler
forwarding profile sets Internet & SaaS to `None` on VPN-Trusted Network on
that basis.

If GlobalProtect split-tunnels, `None` leaves internet traffic uninspected
whenever GlobalProtect is connected, and a user could sidestep Zscaler policy
simply by connecting. **That is a security hole, not a tuning choice.**

| Answer | Changes |
| --- | --- |
| Full tunnel | Nothing. Delete the sandbox VPN payload. |
| Split by domain | Keep VPN payload, fill its blanks, populate domain lists, set Zscaler ZIA to Tunnel with Local Proxy rather than None on VPN-Trusted Network |
| Split by app | Same, using profile 07 instead of 08 |

## 2. Enforcer

**Where:** Portal > Agent > *config* > App > Enforce GlobalProtect Connection
for Network Access

**Why:** decides whether the Content Filter payload is needed at all.

Note that `Yes` is probably wrong during coexistence: it blocks all traffic
until GlobalProtect connects, which breaks every user still on Zscaler only.

| Answer | Changes |
| --- | --- |
| No | Content Filter payload is inert. Harmless, but can be dropped. |
| Yes | Content Filter required, and reconsider whether coexistence can work at all |

## 3. Authentication method

**Where:** Portal > Authentication, and Gateway > Authentication

**Why:** confirmed there is no ADCS, so no client certificate and no SCEP
payload. That leaves SAML or LDAP, and the answer decides whether anything
else is needed on the Mac.

| Answer | Changes |
| --- | --- |
| SAML to Entra | Nothing on the Mac. Check interaction with Platform SSO. |
| LDAP against AD | Nothing on the Mac, but depends on AD binding, which is brittle on current macOS and being replaced by PSSO |
| Kerberos | Depends on binding; same caveat |

## 4. SSL decryption

**Where:** Policies > Decryption, and Device > Certificate Management >
Certificates (forward trust certificate)

**Why:** if the firewall decrypts, its forward-trust CA has to be in the Mac
trust store or TLS breaks everywhere. Zscaler's equivalent is already
deployed as `VPN | Zscaler | Certificate`, on 3,864 Macs, so there is a
precedent to copy.

| Answer | Changes |
| --- | --- |
| No decryption | Nothing |
| Decryption on | Add a Certificate payload carrying the forward-trust CA. Not currently in this kit. |

## 5. Connect method as configured on the portal

**Where:** Portal > Agent > *config* > App > Connect Method

**Why:** the portal and the plist both set this. The plist pre-deploys it for
first launch; the portal config wins once the app has pulled its config.
If the portal says `user-logon` and the plist says `on-demand`, the portal
wins after first connection and the coexistence design quietly stops working
a day after it looked fine.

**Set the portal to `on-demand` as well.** This is the single easiest way for
this migration to fail in a way that looks like it worked.

## 6. Portal and gateway addresses for the Zscaler bypass

**Where:** Portal > Agent > *config*, and the gateway list

**Why:** every portal and gateway FQDN and IP has to go in Zscaler's **VPN
Gateway Bypass**. Zscaler states this bypass must be used when a VPN client
runs alongside their app, so the tunnel to the portal is never captured by
Zscaler itself.

Collect: portal FQDN, every gateway FQDN, and their resolved IPs.

## 7. HIP checks

**Where:** Portal > Agent > *config* > Data Collection

**Why:** HIP reads protected locations, which is what the PPPC Full Disk
Access payload is for. If HIP is on and reports are failing after PPPC is
deployed, add a second PPPC entry for
`com.paloaltonetworks.GlobalProtect.client` alongside the extension entry.

## 8. GlobalProtect app version to deploy

**Where:** the pkg you upload to Jamf

**Why:** version floors.

| Need | Minimum |
| --- | --- |
| Extensions via Jamf | 6.0.4 or 6.1 |
| Silent uninstall | 6.0.4 + macOS 12.2.1 |
| Non-removable from UI | 6.2.6 + macOS 15 |

The `GlobalProtect Readiness` extension attribute reports where each Mac
sits once it is deployed.

---

## Things that do not need the portal

Already known, already built, and worth doing before access arrives:

- Deploy the five extension attributes and seven smart groups from
  `jamf-objects/`.
- Let inventory run, then read **GlobalProtect Extension Approved Manually**.
  Those Macs will produce duplicate network extension entries if profiles are
  scoped to them, and they need uninstall/reinstall instead.
- Read **System Extensions Loaded** across the fleet to build the inventory
  needed before `AllowUserOverrides` can ever be turned off.
- Read **GlobalProtect Readiness** to size the macOS and app upgrade work.
- Record the normal pending tail on the existing Zscaler profiles, so
  stragglers can be told from breakage later.
