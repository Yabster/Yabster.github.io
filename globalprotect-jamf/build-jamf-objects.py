#!/usr/bin/env python3
"""
Generate Jamf Pro Classic API XML for the extension attributes and smart
groups this deployment needs.

Clicking these together by hand is slow and easy to get subtly wrong -- the
"like" versus "is" distinction on the install attributes below is the usual
casualty, and it fails silently by matching nothing.

    python3 build-jamf-objects.py

Writes to jamf-objects/. Import with the Classic API, creating with id 0:

    curl -sS -X POST "https://bnydev.jamfcloud.com/JSSResource/computerextensionattributes/id/0" \\
         -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/xml" \\
         -d @jamf-objects/ea-globalprotect-installed.xml

Extension attributes must exist before the smart groups that reference them,
so create them in that order. The files are numbered accordingly.

Nothing here talks to Jamf. It only writes XML for you to review first.
"""

import html
from pathlib import Path

OUT = Path(__file__).parent / "jamf-objects"

EA_DIR = Path(__file__).parent / "extension-attributes"

# (filename stem, Jamf display name, script filename, description)
EXTENSION_ATTRIBUTES = [
    ("globalprotect-installed", "GlobalProtect Installed",
     "globalprotect-installed.sh",
     "Reports whether the GlobalProtect app is present, with its version. "
     "Drives the install and remove Self Service scoping."),
    ("zscaler-installed", "Zscaler Client Connector Installed",
     "zscaler-installed.sh",
     "Reports whether Zscaler Client Connector is present, with its version."),
    ("globalprotect-tunnel-state", "GlobalProtect Tunnel State",
     "globalprotect-tunnel-state.sh",
     "Point-in-time tunnel reading taken during inventory. Reporting only -- "
     "it can be hours stale, so do not scope anything time-sensitive to it."),
    ("globalprotect-readiness", "GlobalProtect Readiness",
     "globalprotect-readiness.sh",
     "Weakest capability this Mac qualifies for, against the GlobalProtect "
     "and macOS version floors."),
    ("system-extensions-inventory", "System Extensions Loaded",
     "system-extensions-inventory.sh",
     "Every activated system extension as <teamID> <bundleID>. Used to find "
     "Macs that approved extensions by hand, and to build the inventory "
     "needed before turning AllowUserOverrides off."),
]

# (filename stem, group name, [(ea name, search_type, value, and_or)])
SMART_GROUPS = [
    ("gp-installed", "GlobalProtect Installed",
     [("GlobalProtect Installed", "like", "Installed", "and")]),
    ("gp-not-installed", "GlobalProtect Not Installed",
     [("GlobalProtect Installed", "is", "Not Installed", "and")]),
    ("zcc-installed", "Zscaler Client Connector Installed",
     [("Zscaler Client Connector Installed", "like", "Installed", "and")]),
    ("zcc-not-installed", "Zscaler Client Connector Not Installed",
     [("Zscaler Client Connector Installed", "is", "Not Installed", "and")]),
    # Both clients present: the coexistence state the migration passes through.
    ("both-installed", "GlobalProtect and Zscaler Both Installed",
     [("GlobalProtect Installed", "like", "Installed", "and"),
      ("Zscaler Client Connector Installed", "like", "Installed", "and")]),
    # Machines that cannot take the full build yet.
    ("gp-needs-upgrade", "GlobalProtect Needs Upgrade",
     [("GlobalProtect Readiness", "like", "upgrade required", "and")]),
    # Already approved the extension by hand: install here risks duplicates.
    ("gp-extension-preapproved", "GlobalProtect Extension Approved Manually",
     [("System Extensions Loaded", "like",
       "com.paloaltonetworks.GlobalProtect.client.extension", "and"),
      ("GlobalProtect Installed", "is", "Not Installed", "and")]),
]


def esc(text):
    return html.escape(text, quote=False)


def ea_xml(name, script_path, description):
    script = script_path.read_text()
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<computer_extension_attribute>
  <name>{esc(name)}</name>
  <enabled>true</enabled>
  <description>{esc(description)}</description>
  <data_type>String</data_type>
  <input_type>
    <type>script</type>
    <platform>Mac</platform>
    <script>{esc(script)}</script>
  </input_type>
  <inventory_display>Extension Attributes</inventory_display>
</computer_extension_attribute>
"""


def group_xml(name, criteria):
    rows = []
    for index, (ea, search_type, value, and_or) in enumerate(criteria):
        rows.append(f"""    <criterion>
      <name>{esc(ea)}</name>
      <priority>{index}</priority>
      <and_or>{and_or}</and_or>
      <search_type>{esc(search_type)}</search_type>
      <value>{esc(value)}</value>
      <opening_paren>false</opening_paren>
      <closing_paren>false</closing_paren>
    </criterion>""")
    joined = "\n".join(rows)
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<computer_group>
  <name>{esc(name)}</name>
  <is_smart>true</is_smart>
  <criteria>
    <size>{len(criteria)}</size>
{joined}
  </criteria>
</computer_group>
"""


def main():
    OUT.mkdir(exist_ok=True)
    written = []

    for stem, name, script_name, description in EXTENSION_ATTRIBUTES:
        path = EA_DIR / script_name
        if not path.exists():
            raise SystemExit(f"missing script: {path}")
        target = OUT / f"1-ea-{stem}.xml"
        target.write_text(ea_xml(name, path, description))
        written.append(target)

    for stem, name, criteria in SMART_GROUPS:
        target = OUT / f"2-group-{stem}.xml"
        target.write_text(group_xml(name, criteria))
        written.append(target)

    for path in written:
        print(f"wrote {path}")
    print(f"\n{len(written)} files. Create the 1-ea-* objects before the "
          f"2-group-* ones: a smart group naming an attribute that does not "
          f"exist yet is rejected.")


if __name__ == "__main__":
    main()
