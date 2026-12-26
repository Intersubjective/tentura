# ADR 0016: Telegram sign-in

## Status

Accepted — 2026-12-26 ([#1640](https://github.com/Intersubjective/tentura/issues/1640))

## Context

People reach Tentura through messengers, and many have Telegram but no Google
account. Telegram is offered as a second OIDC provider beside Google. Unlike
Google, it asserts no email or other contact, so it can never be matched to an
existing account.

## Decision

Sign-in uses [Telegram OpenID Connect](https://core.telegram.org/bots/telegram-login):
Authorization Code + PKCE with a server redirect. It reuses the Google code,
parameterized by `OidcProviderId`: the routes `/api/auth/telegram/{start,
link/intent, link/start, callback}`, the state cookie (bound to its provider),
the ID token verifier and strict linking
([ADR 0003](0003-settings-credential-linking.md)).

Telegram is on only when `TELEGRAM_LOGIN_CLIENT_ID` and
`TELEGRAM_LOGIN_CLIENT_SECRET` are set. Without them the routes answer 503 and
no entry point is shown.

### Nonce rule

A nonce is always sent. An ID token **without** one is accepted; a token with a
**different** one is rejected. Telegram documents `nonce` for its JS library but
not for the redirect flow, where state, PKCE and the single-use code protect the
exchange. Google still requires the nonce. The token must also be signed (RS256
or ES256, matching its published key) and recently issued (`iat`).

### `sub`, not `id`

The `account_credential` identifier is `sub`. The `id` claim (the numeric
Telegram user id) is a different number; it is kept only as credential public
data and is never used to find an account. `@username`, when present, is the
label shown in Settings. A username can change hands, so it identifies nobody.

### Confirmation step

Because Telegram asserts no contact, an unknown `sub` may belong to a person who
already has a profile. Before creating an account (only when one may be created:
invites not required, or an invite is carried) the callback shows a page:
**Create a new profile** or **I already have a profile**. Nothing is written
until the person chooses to create: no account, session or used invite. The
verified identity waits in a signed cookie for 10 minutes, and the answer is
`POST /api/auth/telegram/confirm` with a form token. An unknown person who may
not create an account gets the invite-required page instead.

### In-app browser rule

Inside an in-app browser (including Telegram's own) the landing shows no provider
buttons, neither Google nor Telegram; it offers email and "open in browser".
Linking Telegram in Settings is offered on web only.

## Rejected options

- **Telegram JS library, the old Login Widget, Mini App data:** third-party
  script or a second, non-OIDC verification path.
- **Creating the account without asking:** an existing member signing in with
  Telegram for the first time would silently get a second, empty profile.
- **Matching an account by username, name or phone:** none is a proven,
  stable contact; matching would allow account takeover.
- **`id` as the identity key:** `sub` is the OIDC subject.
- **Requiring the nonce:** would break sign-in if Telegram omits it in this flow.
- **A Telegram copy of the Google controller and pages:** two places for every
  auth decision.

## Consequences

- A member who already has a profile links Telegram from Settings; there is no
  merge of two accounts.
- Removing Telegram ends the sessions it signed in. That identity is then
  unknown again.
- The client secret, authorization codes, ID tokens and Telegram names,
  usernames and ids are never logged.
