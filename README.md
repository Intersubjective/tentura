Tentura is licensed under the GNU AGPL-3.0 for new material; legacy components stay under GPL-3.0-or-later. See [Licensing and provenance](#licensing-and-provenance).

## Installation

1. Copy `.env.example` → `.env` and set **all secrets** (JWT, Postgres, Hasura admin, S3, OAuth, Resend, Firebase, HMAC signing secrets, etc.). `compose.prod.yaml` passes variable names through from `.env`.
2. **VPS / staging only:** copy `examples/compose.override.example.yaml` → `compose.override.yaml` and adjust **non-secret** per-host settings (dev Hasura console, image tag, postgres tuning, pgAdmin). Never put secrets in the override file.
3. **Local dev (infra in Docker, Tentura API on the host):** `docker compose up -d` (includes `compose.dev.yaml`) — then run the server from `packages/server`. **Production / VPS:** `docker compose -f compose.prod.yaml up -d` (auto-merges `compose.override.yaml` when present), or `./deploy.sh`.
4. After changing `.env`, recreate affected containers: `docker compose up -d --force-recreate tentura hasura` (env is baked in at container create time).
5. The schema (tables, Hasura-facing views/functions, MeritRank-related triggers) is applied automatically: `tentura-server` runs the ordered Drift migrations in `packages/server/lib/data/database/migration/` (`migrateDbSchema`) on startup. There is no hand-applied `schema.sql`.
6. Apply Hasura metadata: `./scripts/hasura_apply_metadata.sh` (with compose dev Hasura on `http://127.0.0.1:8080`), or upload `hasura/metadata.json` in the Hasura console

### Compose layout (VPS)

| File | Role |
|------|------|
| `compose.prod.yaml` | Committed stack definition; lists env var names |
| `compose.override.yaml` | Per-host, gitignored; dev flags, extra services, tuning |
| `.env` | Gitignored secrets and host-specific values |

### Generate secrets and etc

  `openssl genpkey -algorithm ed25519 -out jwt_private.pem`

  `openssl pkey -in jwt_private.pem -pubout -out jwt_public.pem`

  `openssl rand -base64 32` — use for `UNSUBSCRIBE_SIGNING_SECRET` and `GENEALOGY_NODE_KEY_SECRET` (separate values recommended)

## Development

The reverse proxy uses Caddy (official `caddy:alpine` image). For local dev, Caddy uses its automatic internal TLS for `localhost`. No proxy image build or certificate scripts are required.

### Architecture & code guidelines

- `**DEV_GUIDELINES.md`** — includes **layer boundaries** (server ports, client use cases / cubits, `tentura_lints`, CI analyze).
- `**.cursor/rules/`** — `AGENTS.md` (always-on index + invariants) routes to scoped rules: `architecture.mdc`, `codegen.mdc`, `tentura-design-system.mdc`, `search-tools.mdc`, `versioning.mdc`.

## Backup and restore data

backup schema:
`docker exec -t postgres pg_dump -U postgres --schema-only --schema public > schema.sql`

backup data:
`docker exec -t postgres pg_dump --inserts -U postgres --data-only --schema public > data.sql`

backup schema and data:
`docker exec -t postgres pg_dump --inserts -U postgres --schema public > dump_all.sql`

restore:
`cat dump_all.sql | docker exec -i postgres psql -U postgres`

## Licensing and provenance

The `LICENSE` file at the repository root is the unmodified text of the GNU
Affero General Public License, version 3 (AGPL-3.0), the license for new
material. It sits there so that tools and GitHub can recognise the project's
current license. It does **not** relicense the project's historical GPL
material: that material stays under the GNU General Public License, version 3
or later (full text in `LICENSES/GPL-3.0-or-later.txt`), and Vadim Bulavintsev's
historical contributions remain available under it as well. The licensing
notice below, which used to be the `LICENSE` file, records that boundary and
controls how the texts apply. The project-provenance notice is in `NOTICE`.

### Licensing notice

**Effective date: 19 July 2026**

Tentura contains material under more than one compatible GNU copyleft
license. This section records the applicable licensing boundary; it does not
transfer anybody's copyright or authorship.

If a file or component carries its own license notice, SPDX identifier, or
third-party license, that specific notice controls. Otherwise, the following
rules apply.

#### 1. Legacy GPL material

Copyrightable material owned by Alexander Postnikov, Dmitrii Sosnin, Angelina
Ermakova, or another contributor other than Vadim Bulavintsev remains licensed
under the GNU General Public License, version 3 or (at the recipient's option)
any later version (GPL-3.0-or-later), to the extent that material was governed
by the repository's previous GPL notice. Nothing in this transition purports
to relicense that material.

#### 2. Vadim Bulavintsev's historical contributions

All copyrightable contributions owned by Vadim Bulavintsev that were already
publicly released in the original history through commit
1c9a87bb61593494024810a450571f791374b05f are additionally offered under the
GNU Affero General Public License, version 3 (AGPL-3.0-only).

Those historical contributions remain available under GPL-3.0-or-later to
recipients of the earlier releases. No earlier license is revoked. A recipient
of historical material may therefore have rights under either license,
depending on the copy and licensing offer on which that recipient relies.

#### 3. New maintainer contributions

Copyrightable contributions owned by Vadim Bulavintsev and first published
after this transition—not present in the original history through the commit
identified above—are licensed under AGPL-3.0-only unless a specific file notice
expressly says otherwise. They are not offered under GPL-3.0-or-later merely
because legacy GPL material remains in the repository.

This grant covers protectable human-authored expression and any copyrights or
related rights Vadim Bulavintsev owns in AI-assisted material. It does not
assert copyright over material that applicable law does not protect, and it
does not claim an AI system as an author or copyright holder.

#### 4. New third-party contributions

Contributions accepted after this transition are licensed under
AGPL-3.0-only and are subject to CONTRIBUTING.md and CLA.md. Their actual
authors retain authorship and, unless separately assigned in writing,
copyright ownership.

#### 5. Combined GPLv3/AGPLv3 work

Section 13 of GPLv3 permits GPLv3-covered work to be linked or combined with
AGPLv3-covered work. GPLv3 continues to govern the GPL-covered part, while the
special source-offer requirement in section 13 of AGPLv3 applies to the
combination as such when users interact with a modified version remotely over
a computer network.

The complete license texts are in:

- `LICENSES/GPL-3.0-or-later.txt`
- `LICENSES/AGPL-3.0-only.txt`

#### 6. Additional terms and permissions

The reasonable project-provenance notice specified under section 7(b) of
GPLv3 and AGPLv3 is recorded in NOTICE.

The Apple Platforms and App Store Distribution Exception is in
LICENSES/LicenseRef-Apple-App-Store-Exception.txt. It preserves the historical
GPL permission verbatim and adds a section 7 permission for material owned by
Vadim Bulavintsev and for contributions accepted under CLA version 1.1, or a
later CLA version that expressly grants it. The exception permits
Apple-platform linking and App Store distribution without converting new
AGPL-covered source or executables to a proprietary licence. Its
source-availability and notice conditions remain mandatory.

Each copyright holder grants the exception only for material that holder owns
or is authorized to license. A distributor relying on it for a combined app
must ensure that every copyrightable part requiring an exception is covered by
the historical grant, the new grant, or another express grant from its holder.

#### 7. Third-party material

Vendored packages, fonts, images, generated notices, and dependencies may be
under different licenses. Their own notices control. In particular, nothing
in this section relicenses material in a directory that contains a more
specific LICENSE file.
