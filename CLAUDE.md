# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## P0 · 分支与工作树

默认在当前仓库的当前分支和工作树内工作。未经用户明确同意，禁止新建 Git 分支或工作树，包括通过工具建立的临时分支、临时工作树。确有需要时，先说明原因和基线，征得同意后再创建。用户已明确要求创建时，按其指定范围执行。

本规范适用于父仓和所有子模块。技能或工具推荐的隔离流程不能代替用户授权。

## Workspace Overview

本仓库是**微信开放平台第三方平台（服务商）**项目的工作区，含八个子项目：

| 目录 | 角色 | 状态 |
|------|------|------|
| `wx-component-pro-public/` | 公开站（面向客户的官网，Astro 6 + TS + Tailwind，纯静态） | 开发中 |
| `wx-component-pro-console/` | 客户控制台（客户登录和租户操作） | 已建仓 |
| `wx-component-pro-server/` | Go 服务端（Gin + database/sql 纯 SQL + MySQL + Redis） | 开发中 |
| `wx-component-pro-admin/` | 管理端前端（React 19 + TS + Vite + Tailwind + shadcn/ui） | 开发中 |
| `wx-component-pro-oa-server/` | 公众号专属服务端（WeChat Official Account） | 已初始化，待迁移 |
| `wx-component-pro-oa-web/` | 公众号管理前端 | 已初始化，待迁移 |
| `wx-component-pro-oa-h5/` | 公众号微信内网页（移动端 H5） | 已初始化 |
| `wx-component-pro-common/` | 服务商和公众号服务共用的 Go 库 | 访问密钥、凭据加密、主键取号 |

八个子项目都是 **git submodule**，各有独立的 git 历史。**提交或推送时进对应子目录操作**。

**项目定位**：提供微信服务商通道和租户管理入口，覆盖票据与令牌、授权链路、回调收验签解密和代小程序开发。
租户管理账号和会话由本服务管理。授权方终端用户体系、业务邀请关系、返利和业务会话归下游服务。

**公众号职责**：公众号和服务号的内容管理、自定义菜单、自动回复等专属业务归 `wx-component-pro-oa-server`，运营管理页面归 `wx-component-pro-oa-web`。面向微信用户的网页授权和公众号内置网页统一在 `wx-component-pro-oa-h5` 开发，按手机微信内置浏览器布局。服务商保留通用授权、令牌、回调和工作空间能力。迁移前，现有实现仍在服务端和微信工作台。先查 [公众号代码地图](docs/code-map/oa.md) 和目标子仓的 `CLAUDE.md`。

**服务互通**：两个后端通过 HTTP 直连，双向调用都用 `accessKey` 和 `accessSecret` 鉴权，不引入网关或重型中间件。工作台用户管理、登录、会话和成员权限统一由服务商提供，公众号服务凭会话凭证向服务商核验。详见[公众号服务协作约定](docs/oa-integration.md)。

**来源**：本工作区 fork 自简版工作区 `wx-component`（server `e6605bb`、admin `c82963b`），
不保留原仓库提交历史。相对简版的差异：仓库名 / Go module 路径 / 包名 / 部署目录统一改成 `pro`，库名 `wxcp`；
**pro 是全新部署，不对接 Java 老服务 `fast-wx-cms`**——老库导入（`admin-cli import-legacy`）与迁移相关逻辑已删除；
Redis key 前缀 `wxcp:`（含主键计数器 `wxcp:idseq:<表>`）、会话 Cookie `wxcp_admin_session` / `wxcp_setup_session`，
与简版刻意分开，同机或共用 Redis 时互不干扰。

## 能力基线与设计文档 — [重要] 动手前先查

| 文件 | 内容 |
|------|------|
| `docs/capability-inventory.md` | 微信服务商**能力全集与实施阶段**（要做什么、按什么顺序做） |
| `docs/code-map/README.md` | 代码导航与实现入口 |

`docs/superpowers/` 是可选的独立私有仓库，父仓忽略该目录，不登记为子模块。有本地副本时，按需查阅 `specs/` 设计文档和 `plans/` 实施计划。没有副本时，以公开能力清单、代码地图和 Issue 为准，子仓提及的设计资料同样适用。

设计稿放在 `designs/`，调研资料放在 `research/`，过程记录放在 `process/`，附件放在 `assets/`。从工作区根目录用 `git -C docs/superpowers` 单独管理这些文件。提交前确认该目录有自己的 `.git`，不要在父仓强制添加资料、写入私有远端地址或链接到私有文件。运行目录 `.superpowers/` 仅供本地使用。

核对小程序或公众号的微信权限时，先查本地调研资料中的《已授权给服务商的权限集》，按账号类型和权限集 ID 比对。已记录的权限无需重复询问。涉及具体账号时以该账号最新授权为准，清单未列出的权限不能直接判定为缺失。

## AI 提示词管理（强制）

- 所有发给模型的提示词都必须可在管理端编辑。公共指令、人设、工作内容、规则、技能、输出约定、工具和参数的自然语言说明、反问与场景补充指令均属提示词。前后端代码禁止写死、拼写或内置兜底提示词。
- 代码只按配置选择和组装提示词，传入用户原话及动态数据。工具签名、结构化字段、权限校验、执行与结果校验由代码负责。不得用默认用户消息或 Schema 描述绕过配置。
- 运行时只读取数据库中的配置。初始配置通过数据库种子提供，开发基线见 [Agent 配置工作流](docs/ai-agents/workflow.md)。缺少必需配置时停止对应调用并提示管理员补齐。验收时检查修改管理端配置后新任务生效且无需重新构建。

## 前端交互规范

默认不做浏览器模拟交互验证，用户明确要求时再执行。各子项目原有的类型检查、静态检查、测试和构建要求保持不变。

所有前端页面和交互原型默认不写辅助说明文案（Helper Text）。用标题、字段名和操作名表达用途。不要在控件旁、表单下方或弹窗底部常驻解释功能、用法或后果的文字，选中选项后也不追加这类说明。保留必要的校验错误和状态反馈。高风险操作只在确认时简述具体影响，避免重复提示。

需要用户手动排序时，优先使用拖拽排序。页面布局不适合拖拽时，先说明原因并请用户确认其他方案，再实施。

用户说「体验一下」微信工作台时，默认从工作区根目录或 `wx-component-pro-console/` 运行 `pnpm preview`。工作台子仓的 `.env.preview.local` 指向生产工作台，保存、推送和发布会影响线上数据。已有该预览在运行时直接复用。确认代理可用后，给出当前页面的 localhost 链接。除非另有要求，不使用模拟数据或启动本地后端。

管理端和客户控制台的表单、确认等模态弹出层默认使用居中弹窗（Modal）。只有设计明确要求侧边展示时才使用抽屉（Drawer）。

管理端和客户控制台均按桌面布局设计、开发和验收。窄窗口沿用桌面布局，无需额外设计窄屏页面、响应式断点或移动端布局。

表格型列表页的第一列统一为「序号」。无分页列表从 1 开始编号，分页列表按当前结果顺序跨页连续编号。

## 代码导航（Code Map）— [重要] 动手前先查

`docs/code-map/` 是工作区的**代码地图**。当用户要你**编写 / 修改 / 定位**任何代码时：

1. **先读** `docs/code-map/README.md`，再按场景读对应文件，用「域 → 文件 → 接口」表精确定位到目标文件，**然后**才去读那一两个文件。
2. **禁止**在未查地图的情况下用 grep/find 全仓翻找；地图没覆盖到再退回搜索。

| 文件 | 覆盖 |
|------|------|
| `docs/code-map/server.md` | Go 服务端：接口全表、业务域、基础设施 |
| `docs/code-map/admin.md` | 管理端前端：路由与门、引导三态、`lib/` 模块、组件、视觉令牌 |
| `docs/code-map/public.md` | 公开站：页面、布局与组件、`site.ts` 配置、部署 |
| `docs/code-map/console.md` | 微信工作台、工作空间与微信账号 |
| `docs/code-map/oa.md` | 公众号服务端、运营管理前端、微信内 H5 的职责及现有实现入口 |
| `docs/code-map/common.md` | 公共 Go 库的签名、凭据加密和取号接口 |

**[收尾必做]** 代码任务结束前检查本次是否有**结构性改动**（例如接口、业务域、包、核心类型、数据表或目录结构变化）。
若有，读取 [`code-map-update` 技能](.claude/skills/code-map-update/SKILL.md)，自动执行地图更新并核对结果，再结束任务。地图随本次任务的 Git 策略处理。

## 项目技能维护

Codex 和 Claude 共用的项目技能只在 `.agents/skills/<技能名>/` 维护一份正文和配套文件。`.claude/skills/<技能名>` 使用指向 `../../.agents/skills/<技能名>` 的相对软链接。新增或迁移共用技能后，核对两个入口的 `SKILL.md` 指向同一文件。

## 开发复盘

开发中收到用户纠正、发现上下文缺口或可复用规则时，以及每次开发任务收尾时，主动读取并执行 [`harness-update` 技能](.agents/skills/harness-update/SKILL.md)。用户明确要求记住或避免重犯的内容直接写入对应文档，其他发现只列建议。没有新内容时无需输出复盘。

## Submodule Setup

`.gitmodules` 的远端跟踪分支用于正式发布基线：

| Submodule | Branch |
|-----------|--------|
| `wx-component-pro-public` | `master` |
| `wx-component-pro-console` | `master` |
| `wx-component-pro-server` | `master` |
| `wx-component-pro-admin` | `master` |
| `wx-component-pro-oa-server` | `master` |
| `wx-component-pro-oa-web` | `master` |
| `wx-component-pro-oa-h5` | `master` |
| `wx-component-pro-common` | `master` |

**日常开发使用 `develop`。** 同步开发代码时，在目标子项目的 `develop` 上操作。`develop` 不触发部署，正式发布走 `master` 或对应发布标签。

**数据库变更**：禁止从本机直连远程数据库，包括只读核对。建表、升级和数据迁移脚本一律由对应环境的部署流水线执行，不手动执行。OA 流水线使用目标环境已授权所需 DDL 的 OA 数据库账号。先执行增量脚本，成功后再滚动部署，失败时保留旧版本。通过流水线日志和部署结果核验权限及执行情况。

公共库 `wx-component-pro-common` 通过 Go Module 引用，无需单独部署。修改前先读[公共库开发规范](wx-component-pro-common/CLAUDE.md)。

**服务端正式发布**：在 `master` 上运行 `bash scripts/server-release.sh` 查看计划，确认后加
`--execute`。发版命令归档本版 SQL、创建并推送 `vX.Y.Z-YYYYMMDD` 注解 tag。
Jenkins 通过 `RELEASE_TAG` 检出指定版本，构建后先执行本版增量 SQL，再部署服务。

**管理机批量操作**：用户在管理机通过 `s wxoaweb "ls"` 对两台公众号后端机器批量执行命令。为这组机器提供命令时沿用 `s wxoaweb "命令"` 格式，防火墙使用 `firewall-cmd`。由用户在管理机执行，不直接连接用户的云服务器。

```bash
git config submodule.recurse true
git config submodule.wx-component-pro-public.update merge
git config submodule.wx-component-pro-console.update merge
git config submodule.wx-component-pro-server.update merge
git config submodule.wx-component-pro-admin.update merge
git config submodule.wx-component-pro-oa-server.update merge
git config submodule.wx-component-pro-oa-web.update merge
git config submodule.wx-component-pro-oa-h5.update merge
git config submodule.wx-component-pro-common.update merge

# Pull everything (main repo + submodules)
git pull
# or explicitly:
git submodule update --remote --merge
```

若子模块落到 detached HEAD：`git -C <submodule> checkout <branch>`。

## 子模块指针同步

**[重要]** 在子模块内提交后，父仓库会出现 `M <submodule>` 的指针变更，必须随即同步提交：

1. 回父仓库根目录，`git add <submodule>` 暂存指针（同一功能若还改了父仓文档，一并进同一提交）。
2. 提交信息用 `chore:` 前缀并写明子模块推进到什么，例：`chore: bump wx-component-pro-server 指针至 <短描述>`。
3. **推送策略跟随子模块**：子模块推了 → 父仓指针也推；子模块只在本地提交 → 父仓指针**只提交不推送**。
   否则父仓指针会指向远端不存在的 commit，别人 `git submodule update` 直接失败。

## 并行改动隔离

**[重要]** 动手前先 `git status` 检查目标子仓库。工作树存在非本任务的未提交改动时（用户可能在并行开发）：

- 只 `git add` 本任务明确涉及的文件，禁止 `git add -A` / `git add .`
- 绝不恢复（checkout/restore）、暂存或提交并行改动
- 质量检查缩窄到本任务文件；全仓报错若来自无关文件，报告即可，不要修
- 父仓 `git add <子模块>` 更新指针时，会把该子模块分支上**他人并行已提交**的 commit 一并前移（指针只能指向分支 HEAD）。
  遇到并行提交：提交信息如实标注，且只 add 本任务确实推进过的子模块路径

## 文件操作安全

**[重要]** 执行任何删除操作前，必须先确认文件来源和用途：
- 遇到目录非空导致操作失败时，**禁止直接删除文件**，应先备份或询问用户
- 仅在用户明确授权后才可删除文件

## Backend (wx-component-pro-server)

Go 服务端。**完整的开发命令、架构、编码规范见 `wx-component-pro-server/CLAUDE.md`**。

**Stack**: Go 1.25.7 · Gin · `database/sql`（纯 SQL，无 ORM）· MySQL 8.0 · Redis · `log/slog`

**Key conventions**（细则在子仓 `.claude/rules/`）：
- 入口 `cmd/server/main.go`；业务域在 `internal/<domain>/{handler,service,repository,model}.go`
- 主键：**所有表**由 Redis idgen 在 INSERT 前取号，`BIGINT` **有符号**（负数预留特殊值），DDL 禁 `AUTO_INCREMENT`
- 三类端点信封不同：`/api` 标准信封 `code:200`、`/inner` 兼容契约 `code:0`（不可改）、`/wx` 回调**默认**返明文 `success`。
  **[重要] `/wx` 不再是「恒返 success」**（2026-08-17 起）：报文已解密、已识别、路由到处理器后**处理器返回错误**时回**空 body** 让微信重推，
  下游给了被动回复时回加密 XML 回包；其余一切（验签/解密失败、AppId 不符、幂等命中、无处理器、未配下推地址）仍返 `success`——那些重推多少次结果都一样
- 质量门控：`gofmt -l .` + `go vet ./...` + `golangci-lint run`，三项通过才算完成
- 微信凭据不打日志/不进 git；例外：`callback_event.payload` 有意落全量明文供审计与重放

## Frontend (wx-component-pro-admin)

管理端 SPA。**完整的开发命令、架构、编码规范见 `wx-component-pro-admin/CLAUDE.md`**。

**Stack**: Node 20 · React 19 · TypeScript 5.9 · Vite 7 · Tailwind CSS 4 · shadcn/ui（源码在仓内）
· TanStack Query · React Router · react-hook-form + zod · Vitest

**当前阶段**：管理端首页为平台数据看板，顶栏显示服务商状态。客户工作空间展示所属微信账号，
账号页提供概览、代小程序开发、权限集和事件下推等既有操作。平台区含代码模板库、回调流水、
令牌流水、对账及平台设置。

**Key conventions**（细则在子仓 `.claude/rules/frontend.md`）：
- 与 Go 服务**同源**部署（Nginx：`/` 静态、`/api/admin/v1` 反代）。Go 侧**不**托管静态文件、不用 `embed`
- 会话是服务端下发的 `HttpOnly`+`Secure` Cookie，前端不持有任何令牌；**管理端必须走 HTTPS**
- `src/lib/api.ts` 是**唯一**碰 `fetch` 的地方（ESLint 拦裸 `fetch`）；401 跳登录、403 跳初始化向导
- 状态语义色只有四种（绿/橙/红/灰），`--accent` 只表示可交互；颜色只走 `styles/tokens.css` 变量
- 服务端 `BIGINT` 主键在前端一律当**字符串**处理，禁止 `Number(id)`
- 失败信息**不用会自动消失的 toast** 承载
- 质量门控：`npm run typecheck` + `npm run lint` + `npm run test` + `npm run build`，四项通过才算完成

## Public Site (wx-component-pro-public)

面向客户的官网，纯静态多页站点。**完整的开发命令与规则见 `wx-component-pro-public/CLAUDE.md`**。

**Stack**: **Node 24**（与管理端的 Node 20 不同：Astro 6 要求 Node 22.12+）· Astro 6 · TypeScript 5.9 · Tailwind CSS 4

**Key conventions**：
- 只写服务端已实现的能力（以 `docs/capability-inventory.md` 为准），不放「即将上线」占位
- 品牌名 / ICP 备案号 / 联系方式只在 `src/config/site.ts` 定义，留空即不渲染；**ICP 备案号上线前必填**
- 质量门控：`npm run typecheck` + `npm run lint` + `npm run build`，三项通过才算完成

## 静态部署（admin 与 public）

两者都由 CI 调用各自的 `scripts/deploy.sh`（纯手动触发、无参数）rsync 到 Nginx 的静态目录；
目标机与路径由环境变量指定（admin: `wxc_admin_host` / `wxc_admin_path`；public: `wxc_public_host` / `wxc_public_path`）：

| 仓库 | 目标机示例 | 静态目录示例（即 Nginx root） | Node 版本 |
|------|--------|---------------------------|---------------------|
| `wx-component-pro-admin` | `root@nginx1` | `/web/deploy/wx-component-pro-admin` | `20` |
| `wx-component-pro-public` | `root@nginx1` | `/web/deploy/wx-component-pro-public` | `24` |

同步带 `--delete`，两个目录下都不要放别的东西。admin 是 SPA（未知路径回落 `index.html`），
public 是多页站（未知路径回 `404.html`），Nginx 写法不同，片段见各自 `README.md`。

三个子模块各自都带 `Dockerfile`，也可以用容器方式部署（server/admin/public 各一个镜像）；
工作区根目录的 `docker-compose.yml` + `.env.example` 是一键跑起 MySQL + Redis + 三端的本地体验环境，
用法见各自 `README.md`。

生产环境的真实域名、主机与流水线配置不在仓库里，见维护者本地记录。
