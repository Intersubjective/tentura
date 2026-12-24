#!/usr/bin/env bash
# Run against the pre-change revision, before recording the attribution patch.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
base=${1:-$(git log -1 --format=%H --grep='^tentura-')}
dir=packages/server/lib/data/database/migration

# Include new files even when the working tree has not been staged yet.
{
  git diff --name-status --no-renames "$base" -- "$dir/"
  git ls-files --others --exclude-standard -- "$dir/" | sed 's/^/A\t/'
} | awk -F '\t' -v dir="$dir" '
  { print }
  $1 == "M" && $2 == dir "/_migrations.dart" { registry++; next }
  $1 == "A" && $2 ~ ("^" dir "/m[0-9][0-9][0-9][0-9][.]dart$") {
    version = substr($2, length(dir) + 3, 4)
    if (version + 0 > 396) added++
  }
  END {
    if (NR != 2 || registry != 1 || added != 1) {
      print "Expected only a modified _migrations.dart and one new migration above 0396" > "/dev/stderr"
      exit 1
    }
  }
'
