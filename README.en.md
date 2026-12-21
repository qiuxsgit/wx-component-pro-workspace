# wx-component-pro

An open-source implementation of a WeChat Open Platform third-party platform (服务商), single-provider mode, Go + React.

[![License: AGPL-3.0-only](https://img.shields.io/badge/license-AGPL--3.0--only-blue.svg)](LICENSE)

[中文](README.md) | English

> Detailed docs are in Chinese. The links below point to the Chinese documents.

## Scope

One provider can host multiple customer workspaces. Platform owners and administrators configure the provider, manage customers and investigate callbacks. Members use the WeChat Workbench to manage authorized accounts, develop Mini Programs and open the Official Account Workbench.

The provider manages administrator and workspace sessions. Downstream applications own their end users, business sessions, referrals, orders, rebates and payments. `code2session` returns WeChat identifiers and a session key. Accounts connect through third-party authorization.

## Repository layout

The workspace pins eight Git submodules. Each has its own history. Select a directory to open its README.

| Directory | Role | Stack | Repositories |
| --- | --- | --- | --- |
| [`wx-component-pro-server/`](wx-component-pro-server/README.en.md) | Provider backend for workspaces, authorization, callbacks and Mini Programs | Go 1.25.7 · Gin · MySQL 8 · Redis | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-server) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-server) |
| [`wx-component-pro-admin/`](wx-component-pro-admin/README.en.md) | Platform administration, customer management and settings | React 19 · Vite 7 · Tailwind CSS 4 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-admin) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-admin) |
| [`wx-component-pro-public/`](wx-component-pro-public/README.en.md) | Public website, API docs and live tests | Astro 6 · TypeScript · Tailwind CSS 4 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-public) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-public) |
| [`wx-component-pro-console/`](wx-component-pro-console/README.en.md) | WeChat Workbench for members, accounts, projects and access keys | React 19 · Vite 7 · Ant Design 6 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-console) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-console) |
| [`wx-component-pro-oa-server/`](wx-component-pro-oa-server/README.md) | Official Account operations, OAuth and JS-SDK signing | Go 1.25.7 · Gin · MySQL · Redis | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-server) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-server) |
| [`wx-component-pro-oa-web/`](wx-component-pro-oa-web/README.md) | Official Account Workbench for articles, menus, replies and API keys | React 19 · Vite 7 · Ant Design 6 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-web) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-web) |
| [`wx-component-pro-oa-h5/`](wx-component-pro-oa-h5/README.md) | In-WeChat landing page for OAuth callbacks | TypeScript · Vite 7 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-h5) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-h5) |
| [`wx-component-pro-common/`](wx-component-pro-common/README.md) | Shared request signing, credential encryption and ID generation | Go 1.25.7 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-common) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-common) |

The root [docs/](docs/) directory covers integration, deployment and code navigation. [scripts/](scripts/) contains database initialization, test deployment and release scripts. Run `pnpm preview` from the root to [preview the WeChat Workbench](wx-component-pro-console/README.en.md#local-preview).

## Capabilities

See the [capability inventory](docs/capability-inventory.md) for progress and the [code map](docs/code-map/README.md) for implementation details.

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
- The Official Account service can match automatic replies. The provider signs events for configured downstream endpoints and encrypts passive replies for WeChat.
- When a handler fails, the service returns an empty body so that WeChat retries.

**Official Accounts**

- Operators manage media, drafts, publishing jobs, custom menus and automatic replies in the Official Account Workbench.
- Applications use account-specific keys for OAuth, identity exchange and JS-SDK signing. The H5 page handles the redirect inside WeChat.

**Mini program development**

- Register a Mini Program using an Official Account’s registered entity and manage service categories and supporting documents.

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

## Architecture

| Entry point | Path | Handler |
| --- | --- | --- |
| Admin console | `/api/admin/v1/*` | The provider checks administrator sessions. Standard success responses use `code: 200`. |
| Website and WeChat Workbench | `/api/public/v1/site`, `/api/v1/*` | The provider serves branding, sign-in, workspace and account operations. |
| Official Account Workbench | `/api/oa/v1/*` | The Official Account service checks the session, workspace, AppID and permissions with the provider. |
| In-WeChat browser | `/h5/oauth/callback` → `/oauth/wechat/complete` | H5 clears the query string and submits the result to the Official Account service for redirection. |
| WeChat callbacks | `/wx/*` | The provider verifies and decrypts messages, then returns `success`, encrypted XML or an empty response for retry. |
| Downstream services | `/api/v1/integration/authorizer-access-token` or intranet `/inner/*` | Sign token requests with a workspace key. The unauthenticated intranet API uses `code: 0` for success. |
| MCP clients | `/mcp`, `/api/v1/mcp` | Platform tools and workspace project tools use separate bearer tokens. |
| Operations | `/ops/*`, `GET /health` | The provider checks `X-Ops-Token` and disables operations routes when `OPS_TOKEN` is empty. Health probes use HTTP status codes independently. |

Both Go services use MySQL and Redis and exchange signed HTTP requests. Keep the provider’s `/api/v1/internal/oa/*` and the Official Account service’s `/internal/oa/*` private. The shared Go module requires no deployment.

## Getting the code

Clone with submodules to check out the revisions recorded by the workspace. Daily development uses `develop`. The release baseline in [.gitmodules](.gitmodules) is `master`.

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

[Docker Compose](docker-compose.yml) starts MySQL, Redis, the provider backend, admin console, public website and WeChat Workbench. [Deploy the Official Account backend, Workbench and H5 separately](docs/oa-deployment.md).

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
| <http://localhost:8083> | WeChat Workbench |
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
| [Official Account integration](docs/oa-integration.md) | Service responsibilities, sessions and signed requests |
| [Web authorization](docs/oa-web-authorization.md) | OAuth, identity exchange and JS-SDK signing |
| [Official Account deployment](docs/oa-deployment.md) | Workbench domains, redirects and data migration |
| [`docs/capability-inventory.md`](docs/capability-inventory.md) | Capability inventory, external contracts and phases |
| [`docs/code-map/`](docs/code-map/) | Code map: endpoints, domains, file locations |

## Contributing

Issues and pull requests are welcome. See [`CONTRIBUTING.md`](CONTRIBUTING.md) for the development environment, branch and commit conventions, and quality gates, and [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) for the code of conduct.

Report security issues privately as described in [`SECURITY.md`](SECURITY.md). Do not open a public issue.

## License

[AGPL-3.0-only](LICENSE)

This workspace and its eight subprojects use the GNU Affero General Public License v3.0 only. Commercial use and self-hosting are permitted. Third-party components retain their respective licenses.

If you modify the software and let users interact with it over a network, you must prominently offer those users access to the corresponding source of the running version at no charge, as specified in section 13. When distributing copies, follow sections 4–6. Earlier releases retain their original licenses.
