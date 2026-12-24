#!/usr/bin/env bash
# Input: RobotoFlex variable TTF from Google Fonts, ofl/robotoflex at
# ea38d571f5afd617cab890d5e86377c75ced3e99.
# Reproduced with fontTools 4.61.1. The input is supplied locally.
set -euo pipefail

if [[ $# != 1 ]]; then
  echo "Usage: $0 path/to/upstream-roboto-flex.ttf" >&2
  exit 2
fi

font_dir="$(cd "$(dirname "$0")/../packages/client/fonts" && pwd)"
subset="$(mktemp "$font_dir/.RobotoFlex.XXXXXX")"
trap 'rm -f -- "$subset"' EXIT

# Add punctuation used by the app and the Cyrillic numero sign.
pyftsubset "$1" \
  --unicodes='U+0000-00FF,U+0100-017F,U+0400-04FF,U+2000-206F,U+2116' \
  --layout-features='*' \
  --no-recalc-timestamp \
  --output-file="$subset"
chmod 644 "$subset"
mv -f -- "$subset" "$font_dir/RobotoFlex.ttf"
