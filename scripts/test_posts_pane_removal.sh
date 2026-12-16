#!/usr/bin/env bash
# A single-column feed can render correctly while obsolete pane APIs remain.
set -euo pipefail
cd "$(dirname "$0")/.."

result=0
grep -rnE 'postPaneBuilder|_SelectedPostPruner|postsTabSelectConversation' \
  packages/client/lib packages/client/test packages/client/l10n || result=$?
# Only grep's no-match result passes; a missing directory must fail too.
[[ $result == 1 ]]
