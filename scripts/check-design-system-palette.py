#!/usr/bin/env python3
"""Verify that the design-system colour table lists every palette role."""

import re
from pathlib import Path


root = Path(__file__).resolve().parents[1]
source = root / "packages/client/lib/design_system/tentura_colors.dart"
palette = source.read_text(encoding="utf-8").split("class TenturaColorPalette {", 1)[1]
palette = palette.split("\nextension ", 1)[0]
roles = set(re.findall(r"^  final .+ (\w+);$", palette, re.MULTILINE))
roles.update(re.findall(r"^  Color get (\w+) =>", palette, re.MULTILINE))

doc = (root / "docs/tentura-design-system.md").read_text(encoding="utf-8")
section = doc.split("## Colour system\n", 1)[1].split("\n### ", 1)[0]
documented = {
    name
    for row in section.splitlines()
    if row.startswith("|")
    for name in re.findall(r"`(\w+)`", row.split("|")[1])
}

missing = roles - documented
extra = documented - roles
if missing or extra:
    if missing:
        print("Undocumented palette roles:", ", ".join(sorted(missing)))
    if extra:
        print("Unknown palette roles:", ", ".join(sorted(extra)))
    raise SystemExit(1)

print(f"All {len(roles)} palette roles are documented.")
