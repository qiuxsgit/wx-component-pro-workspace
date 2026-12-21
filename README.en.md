# wx-component-pro

An open-source implementation of a WeChat Open Platform third-party platform (服务商), single-provider mode, Go + React.

[![License: AGPL-3.0-only](https://img.shields.io/badge/license-AGPL--3.0--only-blue.svg)](LICENSE)

[中文](README.md) | English

> Detailed docs are in Chinese. The links below point to the Chinese documents.

## What it does and what it doesn't

This project covers only the WeChat third-party platform channel:

- **Tickets and tokens**: receives `component_verify_ticket`, issues and refreshes `component_access_token` and `authorizer_access_token` ahead of expiry.
- **Authorization flow**: builds authorization page links, handles the authorization redirect, and processes the authorize, update-authorization and unauthorize events.
- **Callbacks**: verifies signatures, decrypts, de-duplicates and records every callback; forwards authorizer business messages to your downstream service and encrypts the downstream reply back to WeChat.
- **Mini program development on behalf of authorizers**: code template library, trial version upload, audit submission, release, rollback, server domains, privacy settings.

Downstream business services use it in two ways: call the `/inner/*` intranet API for tokens and account info, and receive authorizer messages and events forwarded to an endpoint configured per authorizer in the admin console.

Out of scope (belongs to downstream business services):

- User accounts, invitations, rebates, orders, wallets, withdrawals.
- Issuing sessions to end users. `code2session` only returns `openid`, `unionid` and `session_key`; it creates no users and issues no tokens.
- WeChat Pay and e-commerce channel integration.
- Multiple providers and multi-tenancy. The admin console has a single operator account.
- Business scheduled jobs such as order pulling or mass template messages.
- Direct mode for official accounts and mini programs (appid + secret without a third-party platform).

## Capabilities

The full inventory and phases are in [`docs/capability-inventory.md`](docs/capability-inventory.md); each sub-repository keeps an itemized `FEATURES.md`.

**Provider foundation**

- Provider configuration through the first-run `/setup` wizard. AppSecret, Token and EncodingAESKey are stored encrypted with AES-256-GCM.
- Receives and persists `component_verify_ticket` (pushed by WeChat every 10 minutes).
- Issues, caches and refreshes `component_access_token` early; a distributed lock with double-check makes sure only one instance fetches from WeChat.
- Refreshes `authorizer_access_token` with the `refresh_token`.
- Callback signature verification (`msg_signature` only) and AES encryption/decryption.

**Authorization**

- Pre-authorization codes.
- Authorization page links for PC (QR scan) and mobile, with `auth_type` 1 official accounts, 2 mini programs, 3 both.
- Exchanges the authorization code for tokens and permission sets and stores them.
- Fetches authorizer account info: nickname, avatar, principal, verification type, permission set, raw snapshot.
- Handles the `authorized`, `updateauthorized` and `unauthorized` events.
- Reconciles against WeChat's list of authorized accounts (`admin-cli sync-authorizers` and the admin "Reconcile" page).

**Callbacks and event dispatch**

- Two callback endpoints: provider-wide `/wx/isv/callback` and per-authorizer `/wx/isv/app/$APPID$/callback`.
- Two layers of de-duplication (Redis and a database unique key); every callback is recorded and can be inspected and replayed in the admin console.
- Code audit results (`weapp_audit_success`, `weapp_audit_fail`, `weapp_audit_delay`) are handled by this service.
- All other authorizer messages and events are forwarded synchronously to the endpoint configured for that authorizer, signed with HMAC-SHA256. A passive reply from downstream is encrypted and returned to WeChat.
- When a handler fails, the service returns an empty body so that WeChat retries.

**Mini program development**

- Draft list; add, list and delete code templates.
- Mini program login via `code2session`.
- Upload code as a trial version; trial version QR code.
- Submit for audit, withdraw an audit, query audit status.
- Release an approved version; roll back and list versions available for rollback.
- User phone number; user encryption key.
- Set and get privacy settings.
- Modify server domains; query effective server domains.

**Operations**

- Token request audit: who requested which account's token and when. Viewable on the admin "Token log" page and pruned with `POST /ops/token-audit/prune`.
- The admin console can invalidate the provider token or an authorizer token and fetch a new one immediately.

**Not implemented yet**

- Operating official accounts and service accounts: menus, users, materials, drafts, template messages (inventory §1.5).
- Web authorization (OAuth) on behalf of official accounts (inventory §1.6).
- Authorizer option read/write, and further mini program APIs such as registration, verification and categories. See each sub-repository's `FEATURES.md`.

## Architecture

```
 WeChat servers        Browser             Cron job          Downstream services
       |                  |                   |                 |            ^
       | HTTPS            | HTTPS             | HTTPS           | intranet   | event dispatch
       v                  v                   v                 |            | (HTTP POST)
 +--------------------------------------------------------+     |            |
 | Nginx                                                  |     |            |
 |   /wx/*   /api/admin/v1/*   /ops/*   / (admin static)  |     |            |
 +--------------------------------------------------------+     |            |
       |                  |                   |                 |            |
       v                  v                   v                 v            |
 +--------------------------------------------------------------------+      |
 | wx-component-pro-server (Go)                                       |------+
 |   /wx/*        /api/admin/v1/*        /ops/*        /inner/*       |
 +--------------------------------------------------------------------+
                  |                                  |
                  v                                  v
              MySQL 8.0                            Redis
```

- **WeChat servers** push tickets, authorization events and authorizer messages to `/wx/*`.
- **Browsers** load the admin static files through Nginx; the admin SPA calls `/api/admin/v1/*` on the same origin. The session is an `HttpOnly` + `Secure` cookie.
- **Downstream services** call `/inner/*` on the intranet and receive forwarded authorizer messages (event dispatch).
- **Cron jobs** call `/ops/*` for data cleanup, authenticated by the `X-Ops-Token` header.
- The server depends on **MySQL 8.0** and **Redis**. Primary keys for every table come from a Redis counter, so Redis is required.

The four endpoint groups use different response formats:

| Endpoint | Caller | Response format |
|----------|--------|-----------------|
| `/wx/*` | WeChat | No envelope. Plain `success`; an empty body when a handler fails so WeChat retries; encrypted XML when there is a passive reply |
| `/inner/*` | Downstream services | `{"code":0,"msg":"","data":...}`; any non-zero `code` is a failure. No authentication, intranet only |
| `/api/admin/v1/*` | Admin console | HTTP status is always 200. Success `{"code":200,"data":...}`, failure `{"code":4xx/5xx,"message":...,"requestId":...}` |
| `/ops/*` | Cron jobs | Same envelope as the admin API. The whole group is not registered when `OPS_TOKEN` is empty |

`GET /health` is for liveness probes and returns a real HTTP status code.

## Repository layout

This is the workspace repository. The eight sub-projects are git submodules, each with its own history:

| Directory | Repositories | Role | Stack |
|-----------|--------------|------|-------|
| `wx-component-pro-server` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-server) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-server) | Server | Go 1.25.7 · Gin · `database/sql` (plain SQL) · MySQL 8.0 · Redis |
| `wx-component-pro-admin` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-admin) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-admin) | Admin SPA | React 19 · TypeScript · Vite 7 · Tailwind CSS 4 · shadcn/ui |
| `wx-component-pro-public` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-public) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-public) | Public website (static) | Astro 6 · TypeScript · Tailwind CSS 4 |
| `wx-component-pro-console` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-console) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-console) | WeChat workspace | React 19 · TypeScript · Vite · Ant Design 6 |
| `wx-component-pro-oa-server` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-server) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-server) | WeChat Official Account backend | Documentation only |
| `wx-component-pro-oa-web` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-web) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-web) | WeChat Official Account management UI | Documentation only |
| `wx-component-pro-oa-h5` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-h5) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-h5) | In-WeChat pages and user authorization for Official Accounts | Documentation only |
| `wx-component-pro-common` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-common) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-common) | Shared Go library for the platform and Official Account services | Go 1.25.7 · Request signing, credential encryption and ID generation |

Existing Official Account management features still run in the server and console. See the [migration map](docs/code-map/oa.md) and [service integration design](docs/oa-integration.md).

The workspace root also holds `docker-compose.yml` (local trial environment) and `docs/`.

Clone with submodules:

```bash
git clone --recursive https://gitee.com/qiuxsgit/wx-component-pro-workspace.git
cd wx-component-pro-workspace
```

If you already cloned and the submodule directories are empty:

```bash
git submodule update --init
```

Gitee hosts the primary repositories; the GitHub repositories of the same name are mirrors.

## Quick start (5 minutes)

You need Docker (with the Compose plugin) and `openssl`. Run these commands in the workspace root.

1. Copy the config and write a freshly generated encryption key into `.env`:

   ```bash
   cp .env.example .env
   sed -i.bak "s/^CONFIG_ENCRYPTION_KEY=.*/CONFIG_ENCRYPTION_KEY=$(openssl rand -hex 32)/" .env && rm .env.bak
   ```

2. Start MySQL and Redis, run the platform settings migration manually, then start the apps.

   ```bash
   docker compose up -d --wait mysql redis
   docker compose build server
   docker compose run --rm --no-deps --entrypoint /app/bin/admin-cli server migrate-platform-settings
   docker compose up -d --build
   ```

   MySQL creates the tables on first start. When upgrading an existing volume, apply the release DDL before the manual migration. Check `docker compose ps` and continue once `server` is `healthy`.

3. Read the one-time setup token:

   ```bash
   docker compose exec server cat /app/data/initial-setup-token; echo
   ```

4. Open <http://localhost:8081/setup> and follow the wizard: unlock, create the admin account, enter the provider credentials.

Addresses after startup:

| Address | What |
|---------|------|
| <http://localhost:8081> | Admin console (also proxies `/api/admin/v1/*` and `/wx/*`) |
| <http://localhost:8082> | Public site |
| `http://127.0.0.1:8080` | Server directly, for trying `/inner/*`, e.g. `curl -s http://127.0.0.1:8080/inner/component-access-token` |

Notes:

- Use Chrome or Firefox locally. The session cookie is `Secure`; these two browsers treat `localhost` as a secure context. Safari does not, so unlocking appears to succeed and the next step returns 401.
- The local environment cannot receive WeChat pushes, so no ticket ever arrives and the token endpoints keep returning `1001`. Connecting to real WeChat needs a public HTTPS domain; see [`docs/deployment.md`](docs/deployment.md).
- Encrypted values in the database depend on `CONFIG_ENCRYPTION_KEY` in `.env`. Do not change it while the data volumes exist, or an initialized server will fail to start.
- The schema scripts only run when the MySQL volume is created. Stop with `docker compose down`; remove the data as well with `docker compose down -v`.

## Documentation

| Document | Content |
|----------|---------|
| [`docs/deployment.md`](docs/deployment.md) | Production deployment: database, configuration, binary and container routes, Nginx, first-run setup, operations |
| [`docs/wechat-platform-setup.md`](docs/wechat-platform-setup.md) | Creating the third-party platform on WeChat Open Platform and filling in its development settings |
| [`docs/integration.md`](docs/integration.md) | Downstream integration: `/inner` API, error codes, event dispatch and passive replies |
| [`docs/capability-inventory.md`](docs/capability-inventory.md) | Capability inventory, external contracts and phases |
| [`docs/code-map/`](docs/code-map/) | Code map: endpoints, domains, file locations |

## Contributing

Issues and pull requests are welcome. See [`CONTRIBUTING.md`](CONTRIBUTING.md) for the development environment, branch and commit conventions, and quality gates, and [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) for the code of conduct.

Report security issues privately as described in [`SECURITY.md`](SECURITY.md). Do not open a public issue.

## License

[AGPL-3.0-only](LICENSE)

This workspace and its eight subprojects use the GNU Affero General Public License v3.0 only. Commercial use and self-hosting are permitted. Third-party components retain their respective licenses.

If you modify the software and let users interact with it over a network, you must prominently offer those users access to the corresponding source of the running version at no charge, as specified in section 13. When distributing copies, follow sections 4–6. Earlier releases retain their original licenses.
