#!/usr/bin/env python3
"""
Produce standalone copies of the Self Service scripts for upload to Jamf Pro.

Jamf runs each script on its own with no filesystem alongside it, so
`source common.sh` cannot work there. The scripts in scripts/ keep the
include because it is the maintainable form; this script inlines it and
writes ready-to-paste copies into dist/.

Edit scripts/*.sh, never dist/*.sh, then re-run:

    python3 bundle-scripts.py

Upload the contents of dist/ to Settings > Computer Management > Scripts.
"""

import re
from pathlib import Path

HERE = Path(__file__).parent
SRC = HERE / "scripts"
DIST = HERE / "dist"

SOURCE_LINE = re.compile(r'^\s*source\s+"\$\(dirname\s+"\$0"\)/common\.sh"\s*$')

BANNER = (
    "# ----------------------------------------------------------------------\n"
    "# GENERATED FILE -- DO NOT EDIT.\n"
    "# Built by bundle-scripts.py from scripts/{name}.\n"
    "# Edit that file and re-run the bundler instead.\n"
    "# ----------------------------------------------------------------------\n"
)


def shared_body() -> str:
    """common.sh without its shebang and header comment."""
    lines = (SRC / "common.sh").read_text().splitlines()
    if lines and lines[0].startswith("#!"):
        lines = lines[1:]
    return "\n".join(lines).strip("\n")


def bundle(path: Path, shared: str) -> str:
    out, injected = [], False
    for line in path.read_text().splitlines():
        if SOURCE_LINE.match(line):
            out.append("# --- begin inlined common.sh ---")
            out.append(shared)
            out.append("# --- end inlined common.sh ---")
            injected = True
        else:
            out.append(line)
    if not injected:
        raise SystemExit(f"{path.name}: no `source .../common.sh` line found")
    # Put the banner just after the shebang.
    if out and out[0].startswith("#!"):
        out.insert(1, BANNER.format(name=path.name).rstrip("\n"))
    return "\n".join(out) + "\n"


def main():
    DIST.mkdir(exist_ok=True)
    shared = shared_body()
    count = 0
    for path in sorted(SRC.glob("*.sh")):
        if path.name == "common.sh":
            continue
        target = DIST / path.name
        target.write_text(bundle(path, shared))
        target.chmod(0o755)
        print(f"wrote {target}")
        count += 1
    if count == 0:
        raise SystemExit("no scripts found to bundle")
    print(f"\n{count} standalone script(s) in {DIST}/ -- upload these to Jamf.")


if __name__ == "__main__":
    main()
