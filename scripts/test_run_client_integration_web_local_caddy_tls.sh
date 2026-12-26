#!/usr/bin/env bash
# Exercise the runner's verified HTTPS preflight with real Caddy and curl.
# Only the backend and Flutter drive are stubbed; no ports, certificates or
# trust stores from a developer's stack are used.
set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export T REAL_CADDY REAL_CURL REAL_SS TEST_PORT
REAL_CADDY=$(command -v caddy)
REAL_CURL=$(command -v curl)
REAL_SS=$(command -v ss)
TEST_PORT=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
export XDG_DATA_HOME="$T/data" XDG_CONFIG_HOME="$T/config"
CA="$XDG_DATA_HOME/caddy/pki/authorities/local"
mkdir -p "$CA" "$T/bin" "$T/scripts" "$T/hasura" "$T/.local/chromedriver" "$T/packages/client/"{web,env}

# Keep the issuer expired throughout the test to reproduce the startup state
# before Caddy's background intermediate renewal, without a timing race.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -subj '/CN=Test root' -days 1 -addext 'basicConstraints=critical,CA:TRUE' \
  -keyout "$CA/root.key" -out "$CA/root.crt" 2>"$T/openssl.log"
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -subj '/CN=Expired intermediate' -keyout "$T/intermediate.key" \
  -out "$T/intermediate.csr" 2>>"$T/openssl.log"
: >"$T/index"
printf '01\n' >"$T/serial"
cat >"$T/ca.cnf" <<CONF
[ca]
default_ca = test_ca
[test_ca]
database = $T/index
serial = $T/serial
new_certs_dir = $T
policy = test_policy
default_md = sha256
x509_extensions = intermediate
[test_policy]
commonName = supplied
[intermediate]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
CONF
openssl ca -batch -notext -config "$T/ca.cnf" -cert "$CA/root.crt" -keyfile "$CA/root.key" \
  -startdate 20000101000000Z -enddate 20000102000000Z -in "$T/intermediate.csr" \
  -out "$T/intermediate.crt" >>"$T/openssl.log" 2>&1

# Pin the fixture's expired intermediate and disable writes to system trust.
# Keep the site's TLS, app route and headers unchanged.
awk -v ca="$T" '{print} /^\{$/ && !done++ {
  print " default_bind 127.0.0.1\n skip_install_trust\n pki {\n  ca local {\n   intermediate {"
  print "    cert " ca "/intermediate.crt\n    key " ca "/intermediate.key\n   }\n  }\n }"
}' "$REPO/Caddyfile.local" >"$T/Caddyfile.local"
cp "$REPO/scripts/run_client_integration_web_local.sh" "$T/scripts/"
cp "$REPO/packages/client/web/index.html" "$T/packages/client/web/"
touch "$T/packages/client/env/integration-web-caddy.env"
printf 'QA_AUTH_ENABLED=true\nQA_SIMPLE_LOGIN_MODE=true\nQA_AUTH_TOKEN=fake\n' >"$T/.env"
printf '#!/usr/bin/env bash\nexit 0\n' >"$T/scripts/hasura_apply_metadata.sh"

cat >"$T/bin/caddy" <<'STUB'
#!/usr/bin/env bash
# Disable the unused HTTP listener's fixed port by binding port 0.
LOCAL_HOST=dev.lvh.me LOCAL_HTTPS_PORT="$TEST_PORT" LOCAL_HTTP_PORT=0 exec "$REAL_CADDY" "$@"
STUB
cat >"$T/bin/ss" <<'STUB'
#!/usr/bin/env bash
# Report only the fixture's listener at the port the runner expects.
"$REAL_SS" -H -tln "sport = :$TEST_PORT" | sed "s/:$TEST_PORT /:9443 /g"
STUB
cat >"$T/bin/curl" <<'STUB'
#!/usr/bin/env bash
case " $* " in
  *' https://dev.lvh.me:9443/ '*)
    exec "$REAL_CURL" --noproxy '*' --connect-to "dev.lvh.me:9443:127.0.0.1:$TEST_PORT" "$@" ;;
  *' http://127.0.0.1:2080/api/v2/graphql '*)
    echo '{"data":{"__type":{"name":"ConstellationAnchorOpInput"},"post":{"name":"ConstellationPost","fields":[{"name":"coverThumb"}]},"peer":{"name":"ConstellationPeer","fields":[{"name":"autoTagKinds"}]}}}' ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "Google Chrome 143.0.0.0"\n' >"$T/bin/google-chrome"
printf '#!/usr/bin/env bash\necho "ChromeDriver 143.0.0.0"\n' >"$T/.local/chromedriver/chromedriver"
printf '#!/usr/bin/env bash\nexit 1\n' >"$T/bin/pgrep"
chmod +x "$T/bin/"* "$T/.local/chromedriver/chromedriver"
cat >"$T/scripts/with_web_compiler_tmp.sh" <<'STUB'
[[ $1 == flutter && $2 == drive && " $* " == *' --wasm --web-launch-url=https://dev.lvh.me:9443/ '* ]]
STUB

if ! env -u LOCAL_TLS_INTERNAL_OPTIONS PATH="$T/bin:$PATH" \
  TENTURA_WEB_E2E_WASM=1 CADDY_LOG="$T/caddy.log" \
  timeout --kill-after=5s 45s bash "$T/scripts/run_client_integration_web_local.sh" \
  integration_test/caddy_preflight_test.dart >"$T/runner.log" 2>&1; then
  cat "$T/runner.log" "$T/caddy.log" >&2
  exit 1
fi
grep -F 'Caddy OK (https://dev.lvh.me:9443, app at /, COOP/COEP)' "$T/runner.log"
grep -F 'PASS: integration_test/caddy_preflight_test.dart' "$T/runner.log"
