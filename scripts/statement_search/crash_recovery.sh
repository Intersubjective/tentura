#!/usr/bin/env bash
# Crash the AOT server through its native encoder, and recover it with the
# operator command of the shipped executable. Needs Postgres and cc, no model.
set -euo pipefail
source "$(dirname "$0")/server_smoke.sh"

compile_server
compile_command
smoke crash_recovery_aot_smoke.dart
