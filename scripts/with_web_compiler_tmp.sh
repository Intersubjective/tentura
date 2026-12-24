#!/usr/bin/env bash
# Run Flutter with scratch space that test cleanup can identify as live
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

# Use a private copy of the web engine: other builds may be using the shared
# Flutter cache. A launcher without an SDK next to it owns its own artifacts.
if [[ "${1##*/}" == flutter && ( "${2:-}" == drive || "${2:-}" == run ) ]]; then
  flutter=$(realpath "$(command -v "$1")")
  cache="$(dirname "$flutter")/cache"
  if [[ -f "$cache/flutter_web_sdk/libraries.json" ]]; then
    case "$(uname -s):$(uname -m)" in
      Linux:x86_64) host=linux-x64 ;;
      Linux:aarch64) host=linux-arm64 ;;
      Darwin:*) host=macos-x64 ;; # Flutter's local-web-sdk lookup on macOS.
      *) echo "Unsupported local Flutter web SDK host" >&2; exit 1 ;;
    esac
    src="$scratch/src"
    build="$src/out/tentura"
    prebuilts="$src/flutter/prebuilts/$host"
    mkdir -p "$build" "$prebuilts"
    cp -a "$cache/flutter_web_sdk" "$build/"
    ln -s "$cache/dart-sdk" "$build/dart-sdk"
    ln -s "$cache/dart-sdk" "$prebuilts/dart-sdk"
    bash "$(dirname "${BASH_SOURCE[0]}")/flutter_patches/rebuild-web-semantics.sh" "$build"
    shift
    set -- "$flutter" "--local-web-sdk=$build" "$@"
  fi
fi

# Keep terminal input available for hot reload. Reset the signals Bash ignores
# for async jobs, and use wait so the wrapper can relay signals sent to its PID.
env --default-signal=INT,QUIT "$@" <&0 &
wait "$!"
