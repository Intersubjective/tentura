#!/usr/bin/env bash
# Operator documentation contract; no database or vendor credentials needed.
set -euo pipefail

runbook="$(dirname "$0")/../docs/privacy-deletion-runbook.md"
command_pattern='erase_user\.dart[[:blank:]]+--user[[:blank:]]+USER_ID'

require_text() {
  if ! grep -Eq -- "$1" "$runbook"; then
    printf 'Missing from the privacy deletion runbook: %s\n' "$2" >&2
    return 1
  fi
}

require_text "$command_pattern"'([[:blank:]]+--dry-run)([[:space:]`]|$)' 'the account-erasure dry-run command'
require_text "$command_pattern"'([[:blank:]]+#[^`]*$|[[:blank:]]*(`|$))' 'the account-erasure execution command (without --dry-run)'
for vendor in Sentry Resend FCM; do
  require_text "^[[:blank:]]*([-+*]|[0-9]+[.)])[[:blank:]]+.*\\b$vendor\\b" "the $vendor manual cleanup step"
done
