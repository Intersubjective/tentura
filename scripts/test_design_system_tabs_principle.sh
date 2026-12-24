#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DOC="$ROOT/docs/tentura-design-system.md"

# Limit the search to the Tabs principle, including its indented paragraphs.
tabs="$(
  awk '
    /^[[:digit:]]+\.[[:space:]]+\*\*Tabs\*\*/ { tabs = 1 }
    tabs && !/^[[:digit:]]+\.[[:space:]]+\*\*Tabs\*\*/ &&
      /^[[:digit:]]+\.[[:space:]]|^#/ { exit }
    tabs { printf "%s ", $0 }
  ' "$DOC" | tr -d '*`'
)"
if [[ -z "$tabs" ]]; then
  echo "Missing Tabs principle in $DOC" >&2
  exit 1
fi

status=0
require() {
  local description="$1" pattern="$2"
  if ! grep -Eiq "$pattern" <<<"$tabs"; then
    printf 'Tabs principle must describe %s\n' "$description" >&2
    status=1
  fi
}

require '48 px tab height' '(tabs?[[:space:]]+(row[[:space:]]+)?height[^.;]{0,20}\b48[[:space:]]*(px|dp)|\b48[[:space:]]*(px|dp)[ -]+(tabs?|tall|high|height))'
require '14 px labels' '(labels?[^.;]{0,45}\b14[[:space:]]*px|\b14[[:space:]]*px[^.;]{0,45}labels?)'
require 'a 3 px underline or indicator' '((underline|indicator)[^.;]{0,65}\b3[[:space:]]*px|\b3[[:space:]]*px[^.;]{0,65}(underline|indicator))'
require 'rounded corners and primary color on the indicator' '(rounded[^.;]*primary|primary[^.;]*rounded)'
require 'an indicator as wide as the label' '(label[- ]width|width (of|as) (the )?label|as wide as (the )?label|width[[:space:]]*=[[:space:]]*(the )?label|label[^[:space:]]* width)'
require 'a 1 px divider' '(divider[^.;]{0,45}\b1[[:space:]]*px|\b1[[:space:]]*px[^.;]{0,45}divider)'
require 'counts rendered with TenturaCountBadge' '(counts?.{0,80}TenturaCountBadge|TenturaCountBadge.{0,80}counts?)'
require 'neutral as the default badge' '(neutral[^;]{0,45}default|default[^;]{0,45}neutral)'
require 'attention badges as opt-in' '(attention[^;]{0,55}(opt[- ]in|explicit)|((opt[- ]in(to)?|explicit)[^;]{0,55}attention))'

if grep -Eiq '\b13[[:space:]]*px|\b2[[:space:]]*px[[:space:]]+((sky|active|primary)[[:space:]]+)*(underline|indicator)|(underline|indicator)[[:space:]]+(is[[:space:]]+)?2[[:space:]]*px' <<<"$tabs"; then
  echo 'Tabs principle still lists legacy 13 px labels or a 2 px indicator' >&2
  status=1
fi
exit "$status"
