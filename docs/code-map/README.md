# 代码导航（Code Map）

> **给 AI 的使用约定（最重要）**
> 当用户要你**编写 / 修改 / 定位**任何代码时，**先读本目录对应的导航文件**，按「域 → 文件 → 接口」表精确定位到目标文件，**再去读那一两个文件**；
> **禁止**在不查导航的情况下用 grep/find 全仓翻找。导航没覆盖到再退回搜索，并在收尾时按 [更新约定](#维护与更新) 补登。

本目录是 `wx-component-pro`（微信服务商 monorepo）的**代码地图**，目的是让 AI 在动手前一步精确知道「这件事的代码在哪个文件」。

## 文件结构

| 文件 | 覆盖范围 | 何时查 |
|------|---------|--------|
| [`server.md`](server.md) | `wx-component-pro-server/`（Go 服务端）：HTTP 接口全表、业务域、中间件与基础设施、`pkg/`、装配顺序 | 改任何后端逻辑 / 加接口 / 找某接口实现 |
| [`admin.md`](admin.md) | `wx-component-pro-admin/`（管理端前端）：路由与门、引导三态、`lib/` 模块、组件、视觉令牌 | 改任何前端页面 / 加路由 / 找某页面数据来源 |
| [`public.md`](public.md) | `wx-component-pro-public/`（公开站，Astro 静态站）：页面、布局与组件、`site.ts` 配置、部署 | 改公开站页面 / 品牌与备案信息 / 部署 |
| [`console.md`](console.md) | `wx-component-pro-console/`（微信工作台）：会话、工作空间、微信账号和同源部署 | 改工作台页面或租户接口调用 |
| [`oa.md`](oa.md) | `wx-component-pro-oa-server/`、`wx-component-pro-oa-web/`、`wx-component-pro-oa-h5/`（公众号服务端、运营管理和微信内网页） | 查 OA 运营、开放接口、H5 和未迁移业务入口 |
| [`common.md`](common.md) | `wx-component-pro-common/`（公共 Go 库） | 查访问密钥、凭据加密、取号和服务商调用入口 |

> 若两端出现跨端接口契约，再按需加 `api-contract.md`。


## 相关但不在这里的文档

| 文档 | 内容 |
|------|------|
| `../capability-inventory.md` | 微信服务商**能力清单与实施基线**（要做什么、按什么顺序做） |
| `../../CLAUDE.md` | 父仓：工作区总览、子模块设置与指针同步 |
| `../../wx-component-pro-server/CLAUDE.md` | 服务端约定（分层、信封、凭据安全、质量门控） |
| `../../wx-component-pro-server/.claude/rules/` | 编码规范细则（Go / 数据库 / 配置） |

## 工作区根目录（不属于任何子模块）

可选的 `docs/superpowers/` 由独立仓库管理，父仓忽略该目录。公开文档中的实现说明和链接应指向本仓文档或源码。

| 文件 | 职责 |
|------|------|
| `package.json` | `pnpm preview` 转到微信工作台子模块，启动连接生产工作台的本地前端 |
| `docker-compose.yml` / `.env.example` | 一键体验环境：MySQL 8、Redis、服务端、管理端、公开站和微信工作台。管理端 `127.0.0.1:8081`、公开站 `127.0.0.1:8082`、工作台 `127.0.0.1:8083`、服务端 `127.0.0.1:8080`。`CONFIG_ENCRYPTION_KEY` 缺失时 compose 直接报错 |
| `scripts/docker/mysql-init.sh` | 首次建库时执行 `sqls/full/` 下版本号最大的完整脚本，再执行 `sqls/develop/develop.sql`；数据卷已有数据时不再跑 |
| `scripts/server-release.sh` | 服务端发版命令。默认预览，`--execute` 按本版归档 SQL、创建并推送注解 tag，再同步父仓指针 |
| [`.agents/skills/wxcp-cleanup/SKILL.md`](../../.agents/skills/wxcp-cleanup/SKILL.md) | 工作区历史内容盘点与清理。技能内的 [`scripts/check_workspace.py`](../../.agents/skills/wxcp-cleanup/scripts/check_workspace.py) 只读核对仓库版本、子模块指针和发布文件 |
| `.mcp.json.example` | MCP 配置示例；复制为 `.mcp.json`（已 gitignore）后按需修改 |
| `README.md` / `CONTRIBUTING.md` / `SECURITY.md` / `CODE_OF_CONDUCT.md` | 开源入口与社区文件 |
| `docs/deployment.md` / `docs/wechat-platform-setup.md` / `docs/integration.md` | 面向使用者：生产部署、微信开放平台配置、下游接入（`/inner` 契约与事件下推） |
| `.gitee/` / `.github/` | PR 与 Issue 模板（四个仓库各一套，内容一致，质量门控那行按仓库区分） |

代码地图回答「代码在哪」，能力清单回答「要做什么」，rules 回答「怎么写」——三者不要互相搬内容。

## 约定标记

- 路径为仓库内相对路径（如 `internal/authorizer/handler.go`）。
- 接口路径省略 `/api/v1`（应用）/`/api/admin/v1`（管理）公共前缀；`/inner`、`/wx` 为顶层组，写全。
- 🔒 = 受保护路由 · 🌐 = 公开路由 · 🔑 = 内网接口，**当前无鉴权、靠网络隔离**（不对公网暴露）· 📡 = 流式/非信封响应。

## 维护与更新

代码地图**必须随代码演进同步更新**，否则失准后 AI 会被误导。

- **自动更新**：代码任务收尾发现结构性改动时，执行 [`code-map-update`](../../.claude/skills/code-map-update/SKILL.md)，核对地图后再结束任务。
- **结构性改动**（需更新）：新增、删除或重命名接口、业务域、包、中间件、admin-cli 子命令、核心类型、数据表，或调整装配和目录结构。
- **非结构性改动**（无需更新）：仅改函数内部实现、日志文案、SQL 微调，文件清单与接口签名不变。
- **手动入口**：需要单独补登时也可运行 `/code-map-update`。
