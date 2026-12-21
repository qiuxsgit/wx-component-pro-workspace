# wx-component-pro

微信开放平台第三方平台（服务商）的开源实现，单服务商模式，Go + React。

[![License: AGPL-3.0-only](https://img.shields.io/badge/license-AGPL--3.0--only-blue.svg)](LICENSE)

中文 | [English](README.en.md)

## 它做什么，不做什么

本项目只做微信服务商通道：

- **票据与令牌**：接收 `component_verify_ticket`，签发并提前续期 `component_access_token` 与 `authorizer_access_token`。
- **授权链路**：生成授权页链接，处理授权回调，以及授权、更新授权、取消授权三类事件。
- **回调接收**：验签、解密、幂等、落流水；把授权方的业务消息转发给下游，再把下游的回复加密回给微信。
- **代小程序开发**：代码模板库、上传体验版、提审、发布、回退、服务器域名、隐私协议。

下游业务服务通过两条路径使用本服务：调用 `/inner/*` 内网接口取令牌和账号信息；在管理端为授权方配置接收地址，接收本服务转发的消息与事件。

以下内容不在本项目范围内，归下游业务服务：

- 用户体系、邀请关系、返利、订单、钱包、提现等业务。
- 给终端用户签发会话。`code2session` 只返回 `openid`、`unionid`、`session_key`，不建用户、不发 token。
- 微信支付、电商渠道对接。
- 多服务商与多租户。管理端只有一个运维账号。
- 业务定时任务，例如订单拉取、模板消息群发。
- 公众号、小程序的直连模式（直接用 appid + secret）。

## 能力清单

完整清单与实施阶段见 [`docs/capability-inventory.md`](docs/capability-inventory.md)，各子仓的逐项记录见各自的 `FEATURES.md`。

**服务商基础**

- 服务商配置：首次启动走 `/setup` 向导填写，AppSecret、Token、EncodingAESKey 以 AES-256-GCM 加密存库。
- 接收并持久化 `component_verify_ticket`（微信每 10 分钟推送一次）。
- `component_access_token` 签发、缓存、提前续期，多实例下用分布式锁加双检，只有一台去向微信取号。
- `authorizer_access_token` 用 `refresh_token` 续期。
- 回调消息验签（只认 `msg_signature`）与 AES 加解密。

**授权管理**

- 生成预授权码。
- 构建授权页链接：PC 扫码与移动端两种，`auth_type` 支持 1 公众号、2 小程序、3 全部。
- 用授权码换取授权信息并落库（令牌与权限集）。
- 拉取授权方账号信息：昵称、头像、主体、认证类型、权限集、原文快照。
- 处理 `authorized`、`updateauthorized`、`unauthorized` 三类授权事件。
- 与微信侧已授权账号列表对账（`admin-cli sync-authorizers` 与管理端「对账」页）。

**回调接收与事件下推**

- 两个回调入口：服务商全局 `/wx/isv/callback`，授权方 `/wx/isv/app/$APPID$/callback`。
- Redis 与数据库唯一键两道幂等；每条回调落流水，管理端可查看与重放。
- 代码审核结果（`weapp_audit_success`、`weapp_audit_fail`、`weapp_audit_delay`）由本服务处理。
- 其余授权方消息与事件同步转发给该授权方配置的接收地址，请求带 HMAC-SHA256 签名；下游的被动回复由本服务加密后回给微信。
- 处理失败时给微信回空 body，让微信重推。

**代小程序开发**

- 草稿箱列表；代码模板库的添加、列表、删除。
- 小程序登录 `code2session`。
- 上传代码生成体验版；获取体验版二维码。
- 提交审核、撤回审核、查询审核状态。
- 发布已审核通过的版本；版本回退与可回退版本查询。
- 获取用户手机号；获取用户加密密钥。
- 设置与获取隐私协议。
- 修改服务器域名；查询生效的服务器域名。

**运维**

- 令牌申请审计：记录谁在什么时候申请了哪个账号的令牌，管理端「令牌流水」页可查，`POST /ops/token-audit/prune` 定期清理。
- 管理端可人工作废服务商令牌或某个授权方令牌并立即重新取号。

**尚未实现**

- 代公众号与服务号运营：自定义菜单、用户管理、素材、草稿箱、模板消息（能力清单 §1.5）。
- 网页授权：服务商代公众号网页授权换 token（能力清单 §1.6）。
- 授权方选项读写，以及小程序注册、认证、类目等更多接口。计划见各子仓 `FEATURES.md`。

## 架构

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

- **微信服务器**把 ticket、授权事件、授权方消息推到 `/wx/*`。
- **浏览器**经 Nginx 打开管理端静态文件，管理端调用同域名下的 `/api/admin/v1/*`。前后端同源部署，会话是 `HttpOnly` + `Secure` Cookie。
- **下游业务服务**在内网调用 `/inner/*`，并接收本服务转发的授权方消息（事件下推）。
- **定时任务**调用 `/ops/*` 做数据清理，靠 `X-Ops-Token` 请求头鉴权。
- 服务端依赖 **MySQL 8.0** 与 **Redis**。所有表的主键由 Redis 计数器生成，所以 Redis 是必需组件。

四类端点的响应格式各不相同：

| 端点 | 调用方 | 响应格式 |
|------|--------|----------|
| `/wx/*` | 微信 | 无信封。明文 `success`；处理器出错时回空 body 让微信重推；有被动回复时回加密 XML |
| `/inner/*` | 下游业务服务 | `{"code":0,"msg":"","data":...}`，`code` 非 0 即失败。无鉴权，只能放在内网 |
| `/api/admin/v1/*` | 管理端 | HTTP 恒 200。成功 `{"code":200,"data":...}`，失败 `{"code":4xx/5xx,"message":...,"requestId":...}` |
| `/ops/*` | 定时任务 | 与管理端相同的信封。`OPS_TOKEN` 未配置时整组不注册 |

另有 `GET /health` 供探活，返回真实 HTTP 状态码。

## 仓库结构

本仓库是工作区，八个子项目以 git submodule 引入，各有独立的提交历史：

| 目录 | 仓库链接 | 角色 | 技术栈 |
|------|----------|------|--------|
| `wx-component-pro-server` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-server) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-server) | 服务端 | Go 1.25.7 · Gin · `database/sql`（纯 SQL）· MySQL 8.0 · Redis |
| `wx-component-pro-admin` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-admin) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-admin) | 管理端 SPA | React 19 · TypeScript · Vite 7 · Tailwind CSS 4 · shadcn/ui |
| `wx-component-pro-public` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-public) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-public) | 公开站（面向客户的官网，纯静态） | Astro 6 · TypeScript · Tailwind CSS 4 |
| `wx-component-pro-console` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-console) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-console) | 微信工作台 | React 19 · TypeScript · Vite · Ant Design 6 |
| `wx-component-pro-oa-server` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-server) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-server) | 公众号专属服务端 | 仅初始化文档 |
| `wx-component-pro-oa-web` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-web) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-web) | 公众号管理前端 | 仅初始化文档 |
| `wx-component-pro-oa-h5` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-h5) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-h5) | 公众号微信内网页与用户网页授权 | 仅初始化文档 |
| `wx-component-pro-common` | [GitHub](https://github.com/qiuxsgit/wx-component-pro-common) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-common) | 服务商与公众号服务的公共库 | Go 1.25.7 · 访问密钥、凭据加密、主键取号 |

现有公众号运营功能仍由服务端和微信工作台提供。参见[公众号代码地图](docs/code-map/oa.md)和[服务协作约定](docs/oa-integration.md)。

工作区根目录还有 `docker-compose.yml`（本地体验环境）和 `docs/`（文档）。

克隆时带上子模块：

```bash
git clone --recursive https://gitee.com/qiuxsgit/wx-component-pro-workspace.git
cd wx-component-pro-workspace
```

已经克隆、但子模块目录是空的：

```bash
git submodule update --init
```

Gitee 是主仓库，GitHub 上的同名仓库是镜像。

## 快速上手（5 分钟）

需要 Docker（含 Compose 插件）和 `openssl`。以下命令在工作区根目录执行。

1. 复制配置，并生成凭据加密主密钥写进 `.env`：

   ```bash
   cp .env.example .env
   sed -i.bak "s/^CONFIG_ENCRYPTION_KEY=.*/CONFIG_ENCRYPTION_KEY=$(openssl rand -hex 32)/" .env && rm .env.bak
   ```

2. 启动 MySQL 和 Redis，手动迁移平台设置，再启动应用。

   ```bash
   docker compose up -d --wait mysql redis
   docker compose build server
   docker compose run --rm --no-deps --entrypoint /app/bin/admin-cli server migrate-platform-settings
   docker compose up -d --build
   ```

   首次启动时 MySQL 会自动建表。已有数据卷升级时，在手动迁移前先执行本版 DDL。用 `docker compose ps` 查看状态，`server` 显示 `healthy` 即可继续。[部署文档](docs/deployment.md#平台设置数据迁移)

3. 取初始化用的一次性 token：

   ```bash
   docker compose exec server cat /app/data/initial-setup-token; echo
   ```

4. 用浏览器打开 <http://localhost:8081/setup>，按向导解锁、创建管理员、填写服务商凭据。

启动后的地址：

| 地址 | 内容 |
|------|------|
| <http://localhost:8081> | 管理端（同时反代 `/api/admin/v1/*` 与 `/wx/*`） |
| <http://localhost:8082> | 公开站 |
| `http://127.0.0.1:8080` | 服务端直连，可以试 `/inner/*`，例如 `curl -s http://127.0.0.1:8080/inner/component-access-token` |

注意：

- 本地请用 Chrome 或 Firefox。会话 Cookie 带 `Secure`，这两个浏览器把 `localhost` 视为安全上下文；Safari 不放行，表现为解锁看着成功、下一步却回 401。
- 本地环境收不到微信推送，ticket 永远不会到，取令牌接口会一直返回 `1001`。接真实微信需要公网 HTTPS 域名，见 [`docs/deployment.md`](docs/deployment.md)。
- 数据库里的密文依赖 `.env` 中的 `CONFIG_ENCRYPTION_KEY`。数据卷还在时不要改它，否则初始化过的服务端会启动失败。
- 建表脚本只在 MySQL 数据卷首次创建时执行。停止用 `docker compose down`；连数据一起清掉用 `docker compose down -v`。

## 文档

| 文档 | 内容 |
|------|------|
| [`docs/deployment.md`](docs/deployment.md) | 生产部署：建库、配置、二进制与容器两条路线、Nginx、首次初始化、运维 |
| [`docs/wechat-platform-setup.md`](docs/wechat-platform-setup.md) | 在微信开放平台创建第三方平台，开发资料各字段怎么填 |
| [`docs/integration.md`](docs/integration.md) | 下游业务服务接入：`/inner` 接口、错误码、事件下推与被动回复 |
| [`docs/capability-inventory.md`](docs/capability-inventory.md) | 能力全集、对外契约与实施阶段 |
| [`docs/code-map/`](docs/code-map/) | 代码地图：接口、业务域、文件位置 |

## 参与贡献

欢迎提 Issue 和 PR。开发环境、分支与提交规范、质量门控见 [`CONTRIBUTING.md`](CONTRIBUTING.md)，社区行为准则见 [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md)。

安全问题请按 [`SECURITY.md`](SECURITY.md) 私下报告，不要发公开 Issue。

## 许可证

[AGPL-3.0-only](LICENSE)

本工作区及八个子项目采用 GNU Affero 通用公共许可证第 3 版，允许商用和自行部署。第三方组件保留各自的许可证。

如果你修改本软件并通过网络向用户提供交互服务，须按第 13 条在显著位置向这些用户提供免费获取所运行版本对应源码的方式。分发副本时请遵守第 4–6 条。此前已发布的版本仍适用各自原有的许可证。
