# Running the Flutter web integration tests locally

**Audience:** an engineer or LLM who wants to run the real `integration_test`
suite (headless browser, live backend) against the local dev stack, and to
understand how it is wired so failures can be diagnosed.

**TL;DR:**

```bash
./scripts/run_client_integration_web_local.sh
```

That one command starts whatever local infra isn't already running, downloads a
matching chromedriver, and runs every top-level browser test file headless. It exits 0
on success, non-zero if any target fails (after reporting every target).

It has two modes (§ 10):

| Mode | Build | Browser opens | Caddy |
|---|---|---|---|
| default | dart2js, debug | `http://localhost:8888/` (flutter drive's dev server, which proxies the API) | not used |
| `TENTURA_WEB_E2E_WASM=1` | `--wasm` (skwasm, the renderer production ships) | `https://dev.lvh.me:9443/` | `Caddyfile.local` with `LOCAL_ROOT_SPLIT=off LOCAL_FLUTTER_UPSTREAM=localhost:8888`, started by the runner if not running |

For simultaneous realtime convergence and reconnect proof, run:

```bash
./scripts/run_realtime_multiclient_web_local.sh
```

That runner keeps an author session plus two independently authenticated
same-account helper sessions open against the HTTPS Caddy origin, executes five
consecutive positive journeys, records a p95 timing summary, then verifies the
same driver fails when live delivery and catch-up are each disabled through the
QA socket gate.

---

## 1. What these tests are

`packages/client/integration_test/*_test.dart` drive the **real Flutter web
app** in a **headless Chrome** against a **live local backend** (Postgres +
Hasura + Tentura API). They are not widget tests with mocks — they create real
beacons, forward them, offer/admit help, chat, and close/review, asserting on
real UI and real data.

Core lifecycle scenarios (each runs in its own `flutter drive` process; the runner also discovers navigation, cover, graph, attention, and witness tests):

| File | Scenario |
|---|---|
| `request_lifecycle_create_forward_inbox_test.dart` | create a request, publish, forward to a helper, confirm it reaches their inbox |
| `request_lifecycle_offer_admit_chat_test.dart` | offer help → admission → helper creates and publishes a child from the parent Discussion → parent link and Active card → helper closes child from My Work → Finished card while parent stays open → General chat → participation removal |
| `first_run_orientation_test.dart` | first-run orientation panel shown/hidden matrix: dismiss persistence, debug override, activation latch, per-user keys |
| `closure_episode_e2e_test.dart` | episode-closure journeys (author + three helpers on one published request); setup via QA closure-fixture helper |
| `fact_pin_edit_quote_test.dart` | two accounts: pin a message as a fact → other edits it → history sheet shows both versions → quote → "Changed since quoted" without reload |
| `request_lifecycle_beacon_cover_test.dart` | resolved request identity: capabilities, photo/symbol preference, canonical promotion, same identity in My Desk and Inbox |
| `request_detail_back_navigation_web_test.dart` | web: browser Back leaves the request instead of stepping through surfaces (own file — one `launchApp` per file) |
| `request_threads_navigation_test.dart` | request detail → General thread navigation (inferred from file name; no header comment) |
| `tab_attention_forced_background_test.dart` | forced-background tab-attention adapter: indicator persists after the tab becomes visible, only the unread count clears it |
| `post_leave_and_return_journey_test.dart` | Post participant leave/return (`room_access` 5 then 3) |
| `map_composer_remove_recipient_anchor_test.dart` | Constellation map composer: removing a recipient and its anchor |
| `constellation_pinning_test.dart` | Constellation person/request pinning (inferred from file name; no header comment) |
| `graph_navigation_hops_test.dart` | graph navigation hop expansion (inferred from file name; no header comment) |

Shared helpers: `integration_test/support/e2e_test_helpers.dart`.
Publish/forward checkpoints cover draft persistence, recipient selection, enabled submit, note confirmation, publication, delivery confirmation, and navigation. The shared helper uses `forwardRecipientCheckbox(userId)` and immediately asserts that the tap changed selection. An authenticated repository read verifies the UI-created Request is published. Confirmation must report delivery to the fixture helper; the lifecycle test then signs in as that helper and opens the Request from Inbox. Timeout diagnostics include draft ID, loading state, validation blocker, selected recipients, and delivery outcome.

The nested-request journey uses the existing Discussion child controls and composer. It preserves the offer, admission, General chat (including receipt by the parent author after hierarchy notices), and participation-removal checks; retired Ask/Promise/Blocker launchers are not part of this journey.

Test IDs used to find widgets: `packages/client/lib/ui/test_ids.dart`.

## 2. Architecture — how the app reaches the backend

```
 headless Chrome ──HTTP──> Flutter dev server (localhost:8888)
                                   │  proxies (web_dev_config.yaml):
                                   ├── /api/v2/*        → Tentura API  :2080
                                   ├── /api/v1/graphql  → Hasura       :8080
                                   └── /_qa/*           → Tentura API  :2080
```

**In the default mode Caddy is NOT in the loop.** (The wasm mode puts it in
front; see § 10.) The Flutter dev server
(`flutter drive -d web-server`) serves the app on `localhost:8888` and proxies
API calls to the backend itself (see `packages/client/web_dev_config.yaml`).
Only the docker-compose infra and the Tentura API server need to be running.

Because the app is served from `localhost:8888`, `SERVER_NAME` is set to
`http://localhost:8888` for the test build (`packages/client/env/integration-web.env`)
so the session cookie stays first-party and API calls dodge CORS. The dev
server can't proxy WebSockets, so `WS_SERVER_NAME` points straight at the API
(`http://localhost:2080`).

## 3. The two dart-defines that make it work

Both are passed by the runner script; you only need them if invoking
`flutter drive` by hand.

- **`QA_AUTH_TOKEN`** — read from repo-root `.env`; authorizes the
  `/_qa/integration/bootstrap` endpoint that seeds the two test users
  (author + helper) and befriends them.
- **`QA_INTEGRATION_TEST_MODE=true`** — a compile-time flag
  (`kQaIntegrationTestMode` in `consts.dart`) that:
  - suppresses web top-level navigations to the static landing (the
    unauthenticated bounce and the post-sign-out redirect) — those unload the
    page and would kill a running `integration_test`;
  - skips the startup `ensureSemantics()` call, whose SemanticsHandle is never
    disposed and would fail flutter_test's end-of-test verification.

## 4. Prerequisites

- **Local stack config** in repo-root `.env` (copy from `.env.example`) with:
  - `QA_AUTH_ENABLED=true` and a `QA_AUTH_TOKEN`
  - `QA_SIMPLE_LOGIN_MODE=true` (instant `POST /api/v2/auth/email/test-login`)
  - `ENVIRONMENT` not `prod` (QA routes are disabled in prod)
- **Google Chrome** installed (`google-chrome`). The script auto-downloads a
  matching `chromedriver` into `.local/chromedriver/` (gitignored).
- **docker compose** for the infra services.
- **Flutter** on PATH (channel/stable, the repo's pinned version).

The script fails fast with a clear message if any of these are missing.

## 5. Running

```bash
# all browser test files
./scripts/run_client_integration_web_local.sh

# a single test
./scripts/run_client_integration_web_local.sh \
  integration_test/request_lifecycle_offer_admit_chat_test.dart
```

The script is **idempotent about services**: it reuses a running
docker-compose infra / Tentura API / chromedriver if it finds them, and only
starts what's missing. Anything it starts itself, it stops on exit; anything
that was already up, it leaves running.

It requires port **8888** to be free (it's where `flutter drive` binds the app
dev server). If your interactive local dev server is on 8888, stop it first:
`fuser -k 8888/tcp`.

### Pre-push browser smoke

`scripts/prepush_browser_smoke.sh` runs a fixed list of journeys (the list is in
the script), one runner call per file, and prints one result and duration per
file. `scripts/prepush_ci_check.sh` calls it last, as `browser-smoke`; expect
about 25 minutes.

When it is red, do not push. Each file is reported as `PASS`, `FAIL` or
`timed out` (the runner's 15-minute limit). Fix the cause and rerun the red file
alone:

```bash
./scripts/run_client_integration_web_local.sh integration_test/<file>.dart
```

It refuses to start if anything already answers on :2080, because the runner
would reuse that server and test another checkout's code. It never stops that
server (it may be the owner's): push from the other x86 host.

---

## 6. Running a single test by hand (for debugging)

```bash
cd packages/client
QA_AUTH_TOKEN=$(grep '^QA_AUTH_TOKEN=' ../../.env | cut -d= -f2-)

# chromedriver must already be running on :4444, e.g.
#   ../../.local/chromedriver/chromedriver --port=4444 &

bash ../../scripts/with_web_compiler_tmp.sh flutter drive \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/request_lifecycle_create_forward_inbox_test.dart \
  -d web-server --browser-name=chrome \
  --dart-define-from-file=env/integration-web.env \
  --dart-define=QA_AUTH_TOKEN="$QA_AUTH_TOKEN" \
  --dart-define=QA_INTEGRATION_TEST_MODE=true
```

## 7. Debugging a failing test

`flutter drive -d web-server` reports the final verdict but **not** the app's
own console output. When a test times out or throws, the useful detail is in the
browser console. Two ways to capture it:

1. **CDP console stream (recommended).** chromedriver launches Chrome with a
   DevTools endpoint. `scripts/…` and the ad-hoc helper
   `cdp_console.py` (see below) attach to the page's WebSocket and stream
   `Runtime.consoleAPICalled` events to a file. The `[e2e]` breadcrumbs printed
   by the helpers (`loginAs`, `goToPath`, `tapAndSettle`, and a `TIMEOUT url=…
   texts:…` dump on every failed wait) tell you exactly which step hung and
   what was on screen.

2. **chrome_debug.log.** Each chromedriver Chrome writes a
   `/tmp/.org.chromium.Chromium.scoped_dir.*/chrome_debug.log` containing the
   same `INFO:CONSOLE` lines. Grep it for `[e2e]` / `EXCEPTION`.

A minimal CDP console streamer (Python, needs `websockets`):

```python
import glob, json, urllib.request, asyncio, websockets
d = sorted(glob.glob("/tmp/.org.chromium.Chromium.scoped_dir.*"))[-1]
port = open(f"{d}/DevToolsActivePort").read().split()[0]
t = next(t for t in json.load(urllib.request.urlopen(f"http://127.0.0.1:{port}/json"))
         if t["type"] == "page" and t["url"].startswith("http"))
async def main():
    async with websockets.connect(t["webSocketDebuggerUrl"], max_size=50_000_000) as ws:
        await ws.send(json.dumps({"id": 1, "method": "Runtime.enable"}))
        while True:
            m = json.loads(await ws.recv())
            if m.get("method") == "Runtime.consoleAPICalled":
                print(" ".join(str(a.get("value","")) for a in m["params"]["args"]))
asyncio.run(main())
```

### Common failure signatures

| Symptom | Cause |
|---|---|
| Test hangs forever, never fails | app boot overrode `FlutterError.onError`; `launchApp()` restores it — if you add a new test entrypoint, call `launchApp` |
| `Bad state: POST /_qa/integration/bootstrap failed (500)` | QA token / email-domain mismatch, or a server-side bug in `QaIntegrationController` |
| `ProviderNotFoundException: Provider<InboxCubit>` after sign-out | account-scoped provider torn down during in-place sign-out — kept alive by `_InboxScope` in `home_screen.dart` |
| `Looking up a deactivated widget's ancestor is unsafe` | a `late final AnimationController` initialized from `dispose()`; make it nullable/lazy |
| `A SemanticsHandle was active at the end of the test` | `QA_INTEGRATION_TEST_MODE` not set (semantics not skipped) |
| Timed out waiting on a nav that "should" have happened | `goToPath` uses `router.navigatePath(..., includePrefixMatches: true)` — a plain `pushPath` silently no-ops inside a tab shell |

## 8. What was fixed to make these pass (bugs, not test hacks)

These were real app/product bugs surfaced by the suite (see git log):

- `lifecycle_handler_web.dart`: `dispose()` was `async` and awaited before
  `super.dispose()` → framework "failed to call super.dispose" assert.
- `focus_flash_highlight.dart`: `late final AnimationController` lazily built
  from `dispose()` → deactivated-ancestor crash on teardown.
- `home_screen.dart`: `InboxCubit` provider was dropped the instant
  `currentAccountId` went empty during sign-out, crashing the still-mounted
  Inbox screen; now kept alive by `_InboxScope`.
- `QaIntegrationController` (server): contact name built from the runId could
  exceed the 32-char cap → 500 on bootstrap.

Test-only additions: `QA_INTEGRATION_TEST_MODE` redirect/semantics guards,
`env/integration-web.env`, and several widget `TestIds` (admission-reason
dialog, status-sheet rows, HUD author action).

## 9. Simultaneous realtime runner

`scripts/run_realtime_multiclient_web_local.sh` owns one Flutter profile web
server, ChromeDriver, and (when not already running) the local Caddy HTTPS
proxy. Its Dart WebDriver process creates three isolated browser sessions: one
author and two sessions for the helper account. When the runner starts the
server, it enables the final `REALTIME_ACTOR_ECHO_ENABLED=true` mode required
for same-account tab convergence.

The journey keeps the receiving projection mounted while another browser
mutates Inbox, People, Chat, My Work, and Profile state. It also uses the
QA-only `/_qa/integration/realtime-socket` route to close and temporarily deny
one user's socket, then proves authenticated reconnect catch-up without reloads
or duplicate content. The route accepts only users issued by that run's QA
bootstrap and is absent when QA auth is disabled.

The second helper session also reads Chat while the first helper session keeps
My Work mounted, proving `room_seen` clears the unread projection without
navigation or reload. Inbox consumes the same desk-relevant invalidation stream;
its focused Cubit contract proves that the same event refetches and clears the
Inbox unread count (an offered Request is no longer present in Inbox during the
browser journey).

Artifacts are written under a timestamped
`reports/realtime-multiclient/<session>/` directory:

- `timings-summary.json` contains all samples and nearest-rank p95 values;
- browser and network logs are retained for every run;
- failure page source and screenshots are retained only for failed runs;
- server, Flutter web, ChromeDriver, and locally started Caddy logs are kept at
  the session root.

For a quick positive-only iteration:

```bash
REALTIME_MULTICLIENT_RUNS=1 \
REALTIME_MULTICLIENT_NEGATIVE_PROOFS=false \
  ./scripts/run_realtime_multiclient_web_local.sh
```

The release gate is the default: five positive runs plus both expected-failure
proofs. Every connected transition must be at most 1.5 seconds, reconnect
catch-up at most 3 seconds, and no browser may log an uncaught Flutter error.

The server protocol suite separately instantiates two independent notification
services and WebSocket routers. A single published envelope must reach sessions
owned by both modeled workers, while recovery on one LISTEN connection must
send catch-up only to that worker's sessions. This is the deterministic
multi-worker topology proof; the QA suspension gate remains intentionally
isolate-local for the single-worker browser recovery journey.

## 10. Wasm mode (the production renderer)

Production ships `flutter build web --wasm`: multi-threaded skwasm, which only
runs when the page is cross-origin isolated (COOP/COEP, sent by the production
Caddyfile). The default mode tests the dart2js build instead — the fallback
that browsers without WasmGC get. To run the same journeys on the production
renderer:

```bash
TENTURA_WEB_E2E_WASM=1 ./scripts/run_client_integration_web_local.sh \
  integration_test/constellation_protocol_release_test.dart
```

What changes against the default mode:

```
 headless Chrome ──HTTPS──> Caddy (https://dev.lvh.me:9443, Caddyfile.local)
                              ├── /                  → page rendered from web/index.html
                              ├── /api/*, /_qa/*, ws → Tentura API :2080 / Hasura :8080
                              └── other app paths    → flutter drive --wasm dev server :8888
                              (COOP/COEP on app paths)
```

- `flutter drive` gets `--wasm --web-launch-url=https://dev.lvh.me:9443/` and
  `--dart-define-from-file=env/integration-web-caddy.env`, whose
  `SERVER_NAME` / `WS_SERVER_NAME` are `https://dev.lvh.me:9443` (everything
  else as in `integration-web.env`; `QA_AUTH_TOKEN` still comes from `.env`).
- If nothing listens on :9443 the runner starts
  `LOCAL_ROOT_SPLIT=off LOCAL_FLUTTER_UPSTREAM=localhost:8888 caddy run --config Caddyfile.local`
  (log: `/tmp/tentura-caddy-it.log`, override with `CADDY_LOG`) and stops it on
  exit. With the root split off, Caddy serves `/` itself from `LOCAL_APP_ROOT`,
  so the runner points that at a page it renders from `web/index.html` under
  `packages/client/build/integration-web-caddy/` (no dependency on a stale
  `build/web`). The runner also sets `LOCAL_TLS_INTERNAL_OPTIONS=sign_with_root`
  for `dev.lvh.me`: using the same trusted local root directly avoids a startup
  race with renewal of an expired Caddy intermediate. HTTPS still verifies
  certificate validity, hostname and trust.
- A Caddy that is already running is reused, but only if `/` serves the app page
  (not the landing) with COOP/COEP; start yours with the two variables above
  (`flutter drive` binds `localhost`, which may be `::1`, so the default
  `127.0.0.1:8888` upstream gives 502).
- Caddy's local CA must be trusted by this machine and Chrome
  (`./scripts/trust-caddy-local-ca.sh`, once). No `sudo` is needed: 9080/9443
  are unprivileged ports.
- Running `--wasm` on the plain dev server (no Caddy) does not work: the QA
  bootstrap `POST /_qa/integration/bootstrap` returns 404 there.

The Constellation profile benchmark (`scripts/run_client_profile_web_bench_local.sh`)
needs no backend or Caddy: it defaults to `--wasm` and gets COOP/COEP from
`web_dev_config.yaml`; `TENTURA_BENCH_JS=1` measures the dart2js/CanvasKit
build, `TENTURA_BENCH_HEADED=1` a headed Chrome.
