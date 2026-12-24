#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DOC="$ROOT/docs/features/request-attention.md"

indicators="$(awk '
  /^## 6\.[[:space:]]/ { in_section = 1; next }
  in_section && /^## / { exit }
  in_section { print }
' "$DOC")"

# Join wrapped prose within each paragraph, so Markdown line wrapping does
# not change whether the header rule is documented.
paragraphs="$(awk -v RS='' '{$1 = $1; print}' <<<"$indicators" | tr -d '*`')"
status=0
if ! grep -Eiq 'for you section header counts visible pinned entries[^.]*collapsed setup row counts once' <<<"$paragraphs"; then
  echo 'Request attention §6 must say that the For you section header counts visible pinned entries and a collapsed setup row counts once.' >&2
  status=1
fi
if ! grep -Eq '^for you\.count[[:space:]]*=[[:space:]]*never[[:space:]]*$' <<<"$indicators"; then
  echo 'Request attention §6 must retain the dot-only tab rule: for you.count = never.' >&2
  status=1
fi
exit "$status"
