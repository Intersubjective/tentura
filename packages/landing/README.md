# @tentura/landing

Static invite/auth landing on the **same public origin** as the WASM app
(**tentura.io**, **dev.tentura.io**, local **dev.lvh.me:9443**). **Plain static
HTML/CSS/JS, served as-is — no npm, no `node_modules`, no bundler, no build
step.** Deps-light: the only external script is the Sentry browser SDK loaded
from its CDN.

It exists so an invite click renders instantly (300–800ms TTI) in in-app
webviews, instead of waiting 3–6s+ for the Flutter WASM app to boot. It fetches
the JSON preview from the Dart server and renders one of five states.

On load, the landing also starts **background WASM asset warmup** (service worker
registration + Cache Storage population) so the app boots faster when the user
opens it — gated off in in-app webviews, Save-Data mode, and slow links.

## Files (all served directly)

| File                 | Role                                                        |
|----------------------|-------------------------------------------------------------|
| `index.html`         | markup; loads Sentry CDN, `config.js`, optional `config.local.js`, `main.js` |
| `config.js`          | runtime config template (`apiBase`, `googleEnabled`, `telegramEnabled`, `sentryDsn`, `sentryEnvironment`, `sentryRelease`) |
| `config.local.js`    | no-op stub by default; `./scripts/sync-landing-local-config.sh` sets `googleEnabled` and `telegramEnabled` locally |
| `main.js`            | entry ES module; renders invite states + signed-out `/` + post-signup dispatch |
| `beacon_overlay.js`  | shared-request card helpers (snippet expand / collapse)              |
| `onboarding.js`      | post-signup name step + 3-page onboarding pager (`?signed_in=1&new=1`); also the EN/RU copy table (`t()`, locale from `?lang=` or `navigator.languages`, sets `<html lang>`) |
| `app_preload.js`     | background app asset warmup (manifest + SW + cache)        |
| `browser_compatibility.js` | Flutter loader–aligned wasm vs js path detection   |
| `invite_entry.js`    | manual invite link/code parsing for signed-out `/`            |
| `preview.js`  | fetches `GET /api/v2/invite/:code/preview`                  |
| `webview.js`  | in-app-webview detection / Android `intent://`              |
| `analytics.js`| funnel events via the CDN Sentry global                     |
| `auth.js`     | `startEmailMagicLink` → `POST /api/v2/auth/email/start`     |
| `styles.css`  | styling                                                     |

The browser resolves the relative ES-module imports (`main.js` → `./preview.js`
etc.) natively — nothing is bundled.

## Runtime config (`config.js` + optional `config.local.js`, no build step)

```js
window.TENTURA = {
  sentryDsn: '',
  sentryEnvironment: '',
  sentryRelease: '',
  apiBase: '',
  googleEnabled: false,
  telegramEnabled: false,
};
```

| Key                  | Meaning                                          | Default  |
|----------------------|--------------------------------------------------|----------|
| `sentryDsn`          | Sentry DSN; empty = analytics no-op              | `''`     |
| `sentryEnvironment`  | Sentry environment tag (CI injects deploy target)  | `''`     |
| `sentryRelease`      | Sentry release (CI injects `landing@<semver>`)   | `''`     |
| `apiBase`            | Origin for the preview API; empty = same origin  | `''`     |
| `googleEnabled`      | Show Google OAuth when not in-app (needs server `GOOGLE_*`)  | `false`  |
| `telegramEnabled`    | Show Telegram sign-in when not in-app (needs server `TELEGRAM_LOGIN_*`) | `false`  |

**CI/deploy:** set GitHub Environment variable `LANDING_GOOGLE_ENABLED=true` when
server Google OAuth is configured, and `LANDING_TELEGRAM_ENABLED=true` when
Telegram sign-in is; the pipeline injects both into `config.js`.
Local dev: `./scripts/sync-landing-local-config.sh` sets `googleEnabled` from
`GOOGLE_CLIENT_ID` and `telegramEnabled` from `TELEGRAM_LOGIN_CLIENT_ID` in
repo-root `.env`.

**Local dev:** copy repo-root `.env.example` → `.env`, then:

```bash
./scripts/sync-landing-local-config.sh   # writes config.local.js (googleEnabled, telegramEnabled)
./scripts/resolve_local_web_config.sh --check-only
```

See also `config.local.example.js` for a manual template.

## Local preview

No toolchain needed — serve the directory with any static server, e.g.:

```bash
python3 -m http.server -d packages/landing 8080
```

## Deploy

CICD just **tars the static files** into `landing-*.tar.gz`; `deploy.sh`
extracts them to `./landing`, which `compose.prod.yaml` mounts at `/srv/landing`
(Caddy `{$LANDING_ROOT}`). No Node/npm in the pipeline.

## Legal pages

Caddy serves `/privacy` and `/terms/ai-assistants` from this archive. Before
publishing, confirm release clearance and the actual effective date in
[`docs/legal`](../../docs/legal/), then run `python3 scripts/render_legal.py`
from the repository root and include the regenerated HTML. After deploying to
dev, run `TENTURA_CHECK_DEV_DEPLOYMENT=1 python3 -m unittest scripts.test_dev_legal_pages`.

## Routes / states

- **Signed-out `/`:** `renderNoInvite()` — invite-only explanation, manual invite
  entry (paste link/code → `/invite/:code`) and expanded sign-in. Google and
  Telegram (if enabled) or the in-app browser escape precede email and QA
  forms. With `?signed_in=1`, also shows **Open Tentura**.
- **Invite URL:** `/invite/:code` (e.g. `https://dev.tentura.io/invite/I…`).
  Same provider order; **“I already have an account”** reveals seed recovery
  outside in-app browsers. **“Have an invite link?”** restores invite mode.
- Renders 5 preview states from `suggestedAction`: invalid · is-inviter ·
  already-friends · existing-user (befriend) · anonymous (email/Google/Telegram/recover).
- **Beacon overlay** shown above the CTA in every state when `beacon` is present.
  Long descriptions stay collapsed to `snippet` with **Show more / Show less**
  (full `description` from the same preview JSON).
- **Post-signup (`?signed_in=1&new=1`):** brand-new accounts get the **name
  step** (display name via cookie-auth `GET/PATCH /api/v2/accounts/me/profile`
  with `credentials: 'include'` — **landing JS never touches JWTs**) followed by
  a 3-page onboarding pager, then **Open Tentura**. One-shot
  `sessionStorage` guard; without a session cookie the flow falls back to the
  normal render. WASM keeps warming in the background the whole time.
- Landing error capture starts before WASM boots. App asset warmup starts
  independently in the background (see `app_preload.js`).

## Error reporting

When `sentryDsn` is set, `analytics.js` uses the error-only SDK. Landing Session
Replay, tracing, logs and SDK session tracking are disabled. `track()` records
fixed step names as breadcrumbs attached to errors, not standalone events.
Expected validation failures add a breadcrumb without opening a Sentry issue.

The error report contains technical metadata, fixed step names and stack
locations in public landing scripts, not the original error text, inputs,
request URLs, or account, visit or sign-in attempt IDs. Google, Telegram and seed recovery
still pass the attempt ID to the server or app as before (ADR 0009).

The SDK sends no IP field and asks Sentry not to infer the IP; also enable
**Prevent Storing of IP Addresses** in the landing Sentry project. Direct HTTPS
connections to the SDK CDN and ingest still expose network addresses to those
endpoints; the browser is not anonymous to them.

## App background warmup

`app_preload.js` runs on every landing visit (fire-and-forget from `main.js`):

- Registers `/tentura-app-cache-sw.js` and fetches `/wasm-preload-manifest.json`.
- Warms **path-specific** assets via `browser_compatibility.js` (mirrors Flutter
  loader: Chrome/Edge → `wasmPreload` + shared; Firefox/Safari → `jsPreload` +
  shared). Does not eagerly download both compile targets or renderer blobs.
- Populates `tentura-app-assets-<version>` in Cache Storage (same contract as the
  OAuth warmup interstitial when `OAUTH_PRELOAD_ENABLED=true`, and the app's SW).
- Uses low-priority / idle scheduling so the invite preview JSON is not delayed.
- **Skipped** when: Tier-2 in-app webview (`env.inApp`), Save-Data is on, or
  `navigator.connection.effectiveType` is `slow-2g` / `2g`.

## Auth

- **Email magic link (Tier 1 + 2):** `startEmailMagicLink({ email, code })` →
  `POST /api/v2/auth/email/start` with optional `inviteCode`. Verify sets
  `__Host-tentura_session`, accepts the invite when appropriate, and redirects to
  `/invite/:code?signed_in=1` (+`&new=1` for brand-new accounts). Requires
  server `RESEND_*` env (or dev-only `EMAIL_DEBUG_SINK_DIR`, which writes the
  magic link to disk instead of sending).
- **Google and Telegram sign-in (Tier 1 only):** `ctaProviderSignIn(slug, …)` when
  `googleEnabled` / `telegramEnabled` and not `env.inApp` →
  `/api/auth/<slug>/start?invite=…&returnTo=…`. Sets session cookie on callback
  and returns to the invite page.
- **Seed recovery (returning users):** `appRecoverUrl(code)` →
  `/recover?invite=<code>#/recover-seed`. Seed is entered **inside WASM only**;
  after sign-in the app navigates to `#/accept-invite/<code>`. Not offered in
  Tier-2 webviews (use browser escape first).
- **Tier-2 escape:** Android `intent://`, iOS copy-link + Safari coaching.
- **Deferred:** passkey/Apple; install-after-click server tracking; iOS Universal Links.

Device-seed **signup on the landing** and `#th=` URL handoff were removed; see
[`docs/invite-signup-landing-flow.md`](../../docs/invite-signup-landing-flow.md) (current flow).

## Sign-in layout regression

Run `scripts/run_with_test_cleanup.sh -- node --test packages/landing/test/*.mjs`
from the repo root. `sign_in_layout_test.mjs` always checks the rendered control
order. Its offline RU/EN viewport checks also run when `playwright-core` is
available (e.g. via `scripts/e2e_mention` or `NODE_PATH`) and either its Chromium
is installed or `CHROME_EXECUTABLE_PATH` points to Chrome. No live login needed.
