#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DOC="$ROOT/docs/tentura-design-system.md"

principles="$(
  awk '
    /^## Principles[[:space:]]*$/ { in_principles = 1; next }
    in_principles && /^## / { exit }
    in_principles { printf "%s ", $0 }
  ' "$DOC" | sed -E 's/\]\([^)]*\)/]/g' | tr -d '*`[]'
)"

status=0
require() {
  local description="$1" pattern="$2"
  if ! grep -Eiq "$pattern" <<<"$principles"; then
    printf 'Card principle must describe %s\n' "$description" >&2
    status=1
  fi
}

require 'borderless tonal cards' '\bborderless[[:space:]]+tonal[[:space:]]+cards?\b'
require 'the card surface on bg' '\bcard\b[^.]{0,80}\b(on|over|against)\b[^.]{0,25}\bbg\b'
require '24 px card corners' '(radius|corners?)[^.;]{0,15}\b24\b|\b24[[:space:]-]*(px|dp)?[[:space:]-]*(radius|corners?)'
require 'TenturaInsetBox for nested content' 'nest(ed|ing)?[^.]{0,80}\bTenturaInsetBox\b|\bTenturaInsetBox\b[^.]{0,80}nest(ed|ing)?'

if grep -Eiq 'flat[[:space:]]+record[[:space:]]+cards?' "$DOC"; then
  echo 'Remove the legacy flat record card principle' >&2
  status=1
fi
if grep -Eiq 'nest[[:space:]]+one[[:space:]]+outlined[[:space:]]+TenturaTechCardStatic' <<<"$principles"; then
  echo 'Remove the outlined nested-card exception from the principles' >&2
  status=1
fi

exit "$status"
