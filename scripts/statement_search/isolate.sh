#!/usr/bin/env bash
# Run the AOT server with search by meaning off and nothing installed, then on
# with the mounted model. Needs Postgres.
set -euo pipefail
source "$(dirname "$0")/server_smoke.sh"

compile_server
disabled_smoke
require_encoder
build_encoder
enabled_smoke
