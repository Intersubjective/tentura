#!/usr/bin/env bash
# Run a web compiler with scratch space that test cleanup can identify as live
# even when it cannot see the compiler's PID.
set -euo pipefail

scratch_parent="$(cd -- "${TMPDIR:-/tmp}" && pwd -P)"
staging="$(mktemp -d -- "$scratch_parent/.flutter_tools.tentura-web.XXXXXXXXXXXX")"
trap 'rmdir -- "$staging"' EXIT
scratch="$scratch_parent/${staging##*/.}"

# Lock the directory inode before publishing it under the sweep's glob.
# The compiler inherits the lock so a killed wrapper can't expose live work.
exec {scratch_fd}<"$staging"
flock --exclusive "$scratch_fd"
mv --no-clobber --no-target-directory -- "$staging" "$scratch"
[[ ! -e "$staging" ]]
trap 'rm -rf -- "$scratch"' EXIT
export TMPDIR="$scratch"

stop_compiler() {
  local signal="$1" status="$2" child="${!:-}"
  if [[ -n "$child" ]]; then
    kill -s "$signal" "$child" 2>/dev/null || true
    wait "$child" || true
  fi
  exit "$status"
}
trap 'stop_compiler HUP 129' HUP
trap 'stop_compiler INT 130' INT
trap 'stop_compiler TERM 143' TERM

# Keep terminal input available for hot reload. Reset the signals Bash ignores
# for async jobs, and use wait so the wrapper can relay signals sent to its PID.
env --default-signal=INT,QUIT "$@" <&0 &
wait "$!"
