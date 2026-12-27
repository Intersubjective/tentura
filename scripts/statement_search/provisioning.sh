#!/usr/bin/env bash
# Deploy small synthetic model bundles with the real deploy.sh on a disposable
# host: cold, corrupt, reused, interrupted, model-only swap and disabled.
# Docker and curl are doubles; only `docker compose config` is real. Offline.
#
# Usage: provisioning.sh [root]
#   root  an existing directory holding the file .tentura-provisioning-test;
#         without it the probe makes a temporary one.
# Exit codes: 0 every case passed, 1 a case failed, 2 refused.
set -euo pipefail

refuse() { echo "refused: $*" >&2; exit 2; }
sentinel=.tentura-provisioning-test
repo=$(realpath "$(dirname "${BASH_SOURCE[0]}")/../..")
own_root=
[[ $# -le 1 ]] || refuse 'usage: provisioning.sh [root]'
if [[ $# -eq 0 ]]; then
  own_root=$(mktemp -d)
  touch "$own_root/$sentinel"
fi
root=$(realpath -m -- "${1-$own_root}")
[[ "$root/" != /opt/tentura/* ]] || refuse "$root is the live deployment"
[[ -f "$root/$sentinel" ]] || refuse "$root has no $sentinel"
real_docker=$(command -v docker) || refuse 'the Docker CLI is required'

work=$(mktemp -d "$root/run.XXXXXX")
trap 'chmod -R u+rwX "$work"; rm -rf "$work" ${own_root:+"$own_root"}' EXIT
commit=0123456789abcdef0123456789abcdef01234567

# Every deploy finds these first on its PATH.
mkdir "$work/bin"
for name in docker curl; do
  printf '#!/bin/bash\nexec python3 -B %q %s "$@"\n' \
    "$repo/scripts/test_support/provisioning_commands_stub.py" "$name" > "$work/bin/$name"
done
chmod +x "$work/bin/"*
mkdir -p "$work/web/app-assets/new"
echo '<script src="flutter_bootstrap.js?v=new"></script>' > "$work/web/index.html"
echo '"/app-assets/new/"' > "$work/web/flutter_bootstrap.js"
tar -czf "$work/web.tar.gz" -C "$work/web" .

fail() { echo "failed: $*" >&2; exit 1; }

# Each case runs in a subshell with a host of its own.
new_host() {
  host="$work/$1" vps="$work/$1/vps"
  mkdir -p "$vps"/{hasura,scripts,web,landing} "$host"/{source,tmp}
  touch "$host/$sentinel" "$host/trace.jsonl"
  cp "$repo/deploy.sh" "$repo/compose.prod.yaml" "$repo/Caddyfile" "$vps/"
  cp "$repo/scripts/hasura_apply_metadata.sh" "$vps/scripts/"
  echo '{"metadata":{}}' > "$vps/hasura/metadata.json"
  echo 'HASURA_GRAPHQL_ADMIN_SECRET=fixture-only' > "$vps/.env"
  echo 'previous deployment record' > "$vps/deploy.log"
}

# pin <name>: publish the bundle <name> and make it the pinned one.
pin() {
  source="$host/source/$1" url="https://models.fixture.invalid/$1"
  mkdir -p "$source/onnx"
  echo "graph of $1" > "$source/onnx/model.onnx"
  printf "weights of $1 %s\n" {1..2000} > "$source/onnx/model.onnx_data"
  echo "{\"tokenizer\":\"$1\"}" > "$source/tokenizer.json"
  python3 - "$source" > "$vps/encoder-manifest.json" <<'PY'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
print(json.dumps({'version': 1, 'encoderVersion': root.name, 'files': [
    {'path': str(path.relative_to(root)), 'size': path.stat().st_size,
     'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}
    for path in sorted(root.rglob('*')) if path.is_file()]}))
PY
  read_digest
}
read_digest() {
  digest=$(sha256sum < "$vps/encoder-manifest.json")
  digest=${digest%% *}
  bundle="$vps/models/$digest"
}

# exec_deploy [NAME=value...]: replaces the shell, so call it in a subshell.
exec_deploy() {
  cp "$work/web.tar.gz" "$host/input.tar.gz"
  cd "$vps"
  exec env -i PATH="$work/bin:$PATH" HOME="${HOME:-$host}" TMPDIR="$host/tmp" LC_ALL=C \
    DEPLOY_DIR="$vps" LANDING_ARCHIVE="$host/no-landing.tar.gz" \
    PROVISIONING_ROOT="$host" PROVISIONING_REAL_DOCKER="$real_docker" \
    SEMANTIC_SEARCH_ENABLED=true ENCODER_SOURCE_URL="${url-}" "$@" \
    bash "$vps/deploy.sh" "$host/input.tar.gz" "$commit" > "$host/output" 2>&1
}
succeeds() { (exec_deploy "$@") || { cat "$host/output" >&2; fail "$what: the deploy failed"; }; }
rejects() {
  if (exec_deploy "$@"); then fail "$what: the deploy succeeded"; fi
}
expect_output() { grep -Fq -- "$1" "$host/output" || fail "$what: the output does not name $1"; }

# The model directory mounted by the only running server; `none` without one.
mounted() {
  python3 - "$host/containers.json" <<'PY'
import json, sys
servers = [item for key, item in json.load(open(sys.argv[1])).items()
           if key.endswith('/tentura') and item['status'] == 'running']
assert len(servers) == 1, f'{len(servers)} servers are running'
mounts = [mount for mount in servers[0]['config'].get('volumes') or []
          if mount['target'] == '/models/encoder']
assert all(mount.get('read_only') for mount in mounts), 'the mount is writable'
print(*[mount['source'] for mount in mounts] or ['none'])
PY
}
expect_mounted() {
  local actual
  actual=$(mounted)
  [[ "$actual" == "$1" ]] || fail "$what: the server mounts $actual, not $1"
}
events() { grep -c "\"event\": \"$1\"$2" "$host/trace.jsonl" || true; }
expect_no_fetch() { [[ $(events fetch '') == 0 ]] || fail "$what: something was fetched"; }
expect_verified() {
  # Compared with what was published, which the manifest describes.
  local difference
  [[ -d "$2" ]] || fail "$what: $2 is missing"
  difference=$(diff -r "$1" "$2" | grep -v "^Only in $2" || true)
  [[ -z "$difference" ]] || fail "$what: $difference"
}
damage() {
  chmod u+w "$1"
  printf X | dd of="$1" bs=1 seek=3 conv=notrunc status=none
}

case_cold_and_reused() {
  what='cold install'
  new_host cold
  pin a
  (umask 077; exec_deploy) || { cat "$host/output" >&2; fail "$what: the deploy failed"; }
  expect_verified "$source" "$bundle"
  expect_mounted "$bundle"
  [[ -z $(find "$bundle" \( -type d ! -perm -005 \) -o \( -type f ! -perm -004 \) -o -perm /022) ]] ||
    fail "$what: wrong permissions for the web user"
  [[ $(tail -n 1 "$vps/deploy.log") == *" model_sha256=$digest" ]] ||
    fail "$what: deploy.log does not name the model"

  what='offline reuse'
  : > "$host/trace.jsonl"
  succeeds PROVISIONING_FETCH=offline
  expect_no_fetch
  expect_mounted "$bundle"

  what='damaged cache'
  damage "$bundle/onnx/model.onnx_data"
  before=$(< "$vps/.deploy-active")
  rejects PROVISIONING_FETCH=offline
  [[ $(< "$vps/.deploy-active") == "$before" ]] || fail "$what: the release was replaced"
  succeeds
  expect_verified "$source" "$bundle"
}

case_corrupt() {
  what='release without a model'
  new_host corrupt
  succeeds SEMANTIC_SEARCH_ENABLED=false
  record=$(< "$vps/deploy.log")
  : > "$host/trace.jsonl"
  unchanged() {
    [[ $(events up '.*"service": "tentura"') == 0 ]] || fail "$what: the candidate was started"
    [[ ! -e "$bundle" ]] || fail "$what: the bundle was published"
    [[ $(< "$vps/deploy.log") == "$record" ]] || fail "$what: deploy.log changed"
    expect_mounted none
  }
  pin a
  what='wrong checksum'
  damage "$source/onnx/model.onnx_data"
  rejects
  expect_output onnx/model.onnx_data
  unchanged
  what='wrong size'
  pin a
  # The checksum still matches: only the size is off by one.
  python3 - "$vps/encoder-manifest.json" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
manifest = json.loads(path.read_text())
manifest['files'][-1]['size'] += 1
path.write_text(json.dumps(manifest))
PY
  read_digest
  rejects
  expect_output tokenizer.json
  unchanged
  what='source offline'
  rejects PROVISIONING_FETCH=offline
  unchanged
  what='no source URL'
  rejects ENCODER_SOURCE_URL=
  expect_output ENCODER_SOURCE_URL
  unchanged
  what='no manifest'
  rm "$vps/encoder-manifest.json"
  rejects
  expect_output encoder-manifest.json
  unchanged
}

case_interrupted() {
  what='release without a model'
  new_host interrupted
  succeeds SEMANTIC_SEARCH_ENABLED=false
  pin a
  what='interrupted download'
  (exec_deploy PROVISIONING_FETCH=block PROVISIONING_BLOCK_PATH=onnx/model.onnx_data) &
  local deploy=$!
  for ((i = 0; i < 400; i++)); do
    [[ ! -e "$host/fetch-blocked" ]] || break
    kill -0 "$deploy" 2>/dev/null || break
    sleep 0.05
  done
  [[ -e "$host/fetch-blocked" ]] || fail "$what: no download started"
  kill -TERM "$deploy"
  # Bash may first wait for its child, so let the download go on.
  sleep 0.5
  touch "$host/fetch-release"
  if wait "$deploy"; then fail "$what: the deploy succeeded"; fi
  [[ ! -e "$bundle" ]] || fail "$what: the bundle was published"
  expect_mounted none
  succeeds
  expect_verified "$source" "$bundle"
  expect_mounted "$bundle"
  [[ $(find "$vps" -name model.onnx_data | wc -l) == 1 ]] || fail "$what: staged files were left"
}

case_model_swap() {
  what='first model'
  new_host swap
  pin a
  local a=$bundle a_source=$source
  succeeds
  pin b
  local b=$bundle b_source=$source
  what='unhealthy candidate'
  rejects PROVISIONING_HEALTH=fail
  expect_mounted "$a"
  expect_verified "$a_source" "$a"
  what='model-only swap'
  succeeds
  expect_mounted "$b"
  what='offline rollback'
  pin a
  succeeds PROVISIONING_FETCH=offline
  expect_mounted "$a"
  what='retention'
  pin c
  succeeds
  expect_mounted "$bundle"
  expect_verified "$source" "$bundle"
  expect_verified "$a_source" "$a"
  [[ ! -e "$b" ]] || fail "$what: an unused bundle was kept"
}

case_disabled() {
  what='disabled'
  new_host disabled
  succeeds SEMANTIC_SEARCH_ENABLED=false
  expect_no_fetch
  expect_mounted none
  [[ ! -e "$vps/models" ]] || fail "$what: a models directory was created"
  [[ $(tail -n 1 "$vps/deploy.log") != *model_sha256* ]] || fail "$what: deploy.log names a model"
}

cases=(cold_and_reused corrupt interrupted model_swap disabled)
declare -A pids
for name in "${cases[@]}"; do
  (
    set -E
    trap 'echo "failed: $what: line $LINENO: $BASH_COMMAND" >&2' ERR
    "case_$name"
  ) > "$work/$name.log" 2>&1 &
  pids[$name]=$!
done
failures=0
for name in "${cases[@]}"; do
  if wait "${pids[$name]}"; then
    echo "ok: $name"
  else
    echo "FAILED: $name" >&2
    cat "$work/$name.log" >&2
    failures=$((failures + 1))
  fi
done
echo "${#cases[@]} cases, $failures failed"
[[ "$failures" == 0 ]]
