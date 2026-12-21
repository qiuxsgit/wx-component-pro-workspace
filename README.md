# wx-component-pro

微信开放平台第三方平台（服务商）的开源实现，单服务商模式，Go + React。

[![License: AGPL-3.0-only](https://img.shields.io/badge/license-AGPL--3.0--only-blue.svg)](LICENSE)

中文 | [English](README.en.md)

## 项目范围

一个服务商可以管理多个客户工作空间。平台所有者和管理员通过管理端配置服务商、查看客户和排查回调。客户登录微信工作台，按成员权限管理微信账号、开发小程序，或从账号详情进入公众号工作台。

服务商管理平台和工作台会话。授权方自己的终端用户、业务会话、邀请关系、订单、返利和支付由下游业务服务负责。`code2session` 只返回微信身份和会话密钥。接入采用第三方平台授权模式。

## 仓库结构

父仓通过 Git 子模块固定八个子仓的版本。各子仓独立维护提交历史，点击目录名可查看对应 README。

| 目录 | 职责 | 技术栈 | 仓库链接 |
| --- | --- | --- | --- |
| [`wx-component-pro-server/`](wx-component-pro-server/README.md) | 服务商后端，管理工作空间、微信授权、回调与小程序 | Go 1.25.7 · Gin · MySQL 8 · Redis | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-server) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-server) |
| [`wx-component-pro-admin/`](wx-component-pro-admin/README.md) | 平台管理端，查看数据、管理客户和平台配置 | React 19 · Vite 7 · Tailwind CSS 4 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-admin) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-admin) |
| [`wx-component-pro-public/`](wx-component-pro-public/README.md) | 官网、接口文档与在线测试 | Astro 6 · TypeScript · Tailwind CSS 4 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-public) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-public) |
| [`wx-component-pro-console/`](wx-component-pro-console/README.md) | 微信工作台，管理成员、账号、项目和访问密钥 | React 19 · Vite 7 · Ant Design 6 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-console) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-console) |
| [`wx-component-pro-oa-server/`](wx-component-pro-oa-server/README.md) | 公众号后端，处理运营、网页授权和 JS-SDK 签名 | Go 1.25.7 · Gin · MySQL · Redis | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-server) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-server) |
| [`wx-component-pro-oa-web/`](wx-component-pro-oa-web/README.md) | 公众号工作台，管理图文、菜单、回复与开放接口密钥 | React 19 · Vite 7 · Ant Design 6 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-web) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-web) |
| [`wx-component-pro-oa-h5/`](wx-component-pro-oa-h5/README.md) | 微信内网页，接收公众号网页授权回跳 | TypeScript · Vite 7 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-oa-h5) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-oa-h5) |
| [`wx-component-pro-common/`](wx-component-pro-common/README.md) | 两个后端共用的签名、凭据加密和取号库 | Go 1.25.7 | [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-common) · [GitHub](https://github.com/qiuxsgit/wx-component-pro-common) |

根目录的 [docs/](docs/) 存放接入、部署和代码地图，[scripts/](scripts/) 包含数据库初始化、测试部署和服务端发布脚本。[package.json](package.json) 的 `pnpm preview` 启动[微信工作台本地预览](wx-component-pro-console/README.md#本地体验)。

## 能力清单

实施进度见[能力清单](docs/capability-inventory.md)，具体实现入口见[代码地图](docs/code-map/README.md)。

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
- 公众号服务可匹配自动回复。需要下推的事件按授权方配置签名转发，服务商将被动回复加密后返回微信。
- 处理失败时给微信回空 body，让微信重推。

**公众号与服务号**

- 运营人员在公众号工作台管理素材、图文草稿、发布任务、自定义菜单和自动回复。
- 业务服务使用公众号开放接口密钥接入网页授权、身份兑换和 JS-SDK 签名。微信用户通过 H5 落地页完成授权回跳。

**代小程序开发**

- 复用公众号主体注册小程序，管理服务类目和资质。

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

## 架构与调用关系

| 入口 | 接口 | 处理方 |
| --- | --- | --- |
| 平台管理端 | `/api/admin/v1/*` | 服务商校验管理员会话，普通成功响应为 `code: 200` |
| 官网与微信工作台 | `/api/public/v1/site`、`/api/v1/*` | 服务商提供品牌信息、登录、工作空间及账号操作 |
| 公众号工作台 | `/api/oa/v1/*` | 公众号服务向服务商核验会话、工作空间、AppID 和成员权限 |
| 微信内网页 | `/h5/oauth/callback` → `/oauth/wechat/complete` | H5 清除地址栏参数后提交给公众号服务，由后端确定业务回跳地址 |
| 微信回调 | `/wx/*` | 服务商验签解密，返回明文 `success`、加密 XML 或供微信重试的空响应 |
| 下游业务服务 | `/api/v1/integration/authorizer-access-token` 或内网 `/inner/*` | 前者使用工作空间访问密钥签名，后者无鉴权，成功为 `code: 0`，仅限受信内网 |
| MCP 客户端 | `/mcp`、`/api/v1/mcp` | 平台工具与工作空间项目工具分别使用平台令牌和个人令牌 |
| 运维任务 | `/ops/*`、`GET /health` | 服务商用 `X-Ops-Token` 校验运维请求，未配 `OPS_TOKEN` 时关闭运维路由。探活独立返回 HTTP 状态码 |

两个 Go 服务各自使用 MySQL 和 Redis，通过签名 HTTP 请求互通。服务商的 `/api/v1/internal/oa/*` 和公众号服务的 `/internal/oa/*` 仅供内网调用。共用库通过 Go Module 引入，无需部署。

## 获取代码

递归克隆会检出父仓记录的子模块版本。日常开发使用 `develop`，[.gitmodules](.gitmodules) 中的 `master` 是发布基线。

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

[Docker Compose](docker-compose.yml) 启动 MySQL、Redis、服务商后端、管理端、官网和微信工作台。公众号后端、公众号工作台和 H5 需[单独部署](docs/oa-deployment.md)。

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
| <http://localhost:8083> | 微信工作台 |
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
| [公众号服务协作](docs/oa-integration.md) | 服务边界、会话和双向调用 |
| [公众号网页授权](docs/oa-web-authorization.md) | 网页授权、身份兑换和 JS-SDK 签名 |
| [公众号部署](docs/oa-deployment.md) | 工作台域名、授权回跳和运营数据迁移 |
| [`docs/capability-inventory.md`](docs/capability-inventory.md) | 能力全集、对外契约与实施阶段 |
| [`docs/code-map/`](docs/code-map/) | 代码地图：接口、业务域、文件位置 |

## 参与贡献

欢迎提 Issue 和 PR。开发环境、分支与提交规范、质量门控见 [`CONTRIBUTING.md`](CONTRIBUTING.md)，社区行为准则见 [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md)。

安全问题请按 [`SECURITY.md`](SECURITY.md) 私下报告，不要发公开 Issue。

## 许可证

[AGPL-3.0-only](LICENSE)

本工作区及八个子项目采用 GNU Affero 通用公共许可证第 3 版，允许商用和自行部署。第三方组件保留各自的许可证。

如果你修改本软件并通过网络向用户提供交互服务，须按第 13 条在显著位置向这些用户提供免费获取所运行版本对应源码的方式。分发副本时请遵守第 4–6 条。此前已发布的版本仍适用各自原有的许可证。
