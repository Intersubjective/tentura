#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DOC="$ROOT/docs/features/request-attention.md"

# Read the published rule, not implementation source. Join wrapped Markdown
# prose so the note can live in either the state rules or change control.
paragraphs="$(awk '
  /^## / { in_section = /^## (3|11)\.[[:space:]]/; print ""; next }
  in_section { print }
' "$DOC" | tr -d '*`' | awk -v RS='' '{$1 = $1; print}')"
if ! grep -Ei 'pending[- ]decision' <<<"$paragraphs" \
  | grep -Ei 'waiting for your answer' \
  | grep -Ei 'chevron' \
  | grep -Eiq '(no|without|never( (shows?|has|have|renders?|displays?))?)( an?| the)? (×|dismiss (action|button|control))'; then
  echo 'Request attention §3 or §11 must say a pending-decision Activity row shows “waiting for your answer” and a chevron, but no ×.' >&2
  exit 1
fi
