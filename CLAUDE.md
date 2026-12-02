# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## P0 · 分支与工作树

默认在当前仓库的当前分支和工作树内工作。未经用户明确同意，禁止新建 Git 分支或工作树，包括通过工具建立的临时分支、临时工作树。确有需要时，先说明原因和基线，征得同意后再创建。用户已明确要求创建时，按其指定范围执行。

本规范适用于父仓和所有子模块。技能或工具推荐的隔离流程不能代替用户授权。

## Workspace Overview

本仓库是**微信开放平台第三方平台（服务商）**项目的工作区，含三个子项目：

| 目录 | 角色 | 状态 |
|------|------|------|
| `wx-component-pro-public/` | 公开站（面向客户的官网，Astro 6 + TS + Tailwind，纯静态） | 开发中 |
| `wx-component-pro-server/` | Go 服务端（Gin + database/sql 纯 SQL + MySQL + Redis） | 开发中 |
| `wx-component-pro-admin/` | 管理端前端（React 19 + TS + Vite + Tailwind + shadcn/ui） | 开发中 |

三者都是 **git submodule**，各有独立的 git 历史。**提交或推送时进对应子目录操作**。

**项目定位**：只做微信服务商通道——票据与令牌、授权链路、回调收验签解密、代小程序开发。
用户体系、邀请关系、返利业务、会话签发全部归下游业务服务。

**来源**：本工作区 fork 自简版工作区 `wx-component`（server `e6605bb`、admin `c82963b`），
不保留原仓库提交历史。相对简版的差异：仓库名 / Go module 路径 / 包名 / 部署目录统一改成 `pro`，库名 `wxcp`；
**pro 是全新部署，不对接 Java 老服务 `fast-wx-cms`**——老库导入（`admin-cli import-legacy`）与迁移相关逻辑已删除；
Redis key 前缀 `wxcp:`（含主键计数器 `wxcp:idseq:<表>`）、会话 Cookie `wxcp_admin_session` / `wxcp_setup_session`、
服务端部署机 `web1` / `web2`，与简版刻意分开，同机或共用 Redis 时互不干扰。

## 能力基线与设计文档 — [重要] 动手前先查

| 文件 | 内容 |
|------|------|
| `docs/capability-inventory.md` | 微信服务商**能力全集与实施阶段**（要做什么、按什么顺序做） |
| `docs/superpowers/specs/` | 各阶段设计文档（怎么做、为什么这么定） |
| `docs/superpowers/plans/` | 实施计划（逐任务、逐步骤） |

## 代码导航（Code Map）— [重要] 动手前先查

`docs/code-map/` 是工作区的**代码地图**。当用户要你**编写 / 修改 / 定位**任何代码时：

1. **先读** `docs/code-map/README.md`，再按场景读对应文件，用「域 → 文件 → 接口」表精确定位到目标文件，**然后**才去读那一两个文件。
2. **禁止**在未查地图的情况下用 grep/find 全仓翻找；地图没覆盖到再退回搜索。

| 文件 | 覆盖 |
|------|------|
| `docs/code-map/server.md` | Go 服务端：接口全表、业务域、基础设施 |
| `docs/code-map/admin.md` | 管理端前端：路由与门、引导三态、`lib/` 模块、组件、视觉令牌 |
| `docs/code-map/public.md` | 公开站：页面、布局与组件、`site.ts` 配置、部署 |

**[收尾必做]** 每个需求完成时，自检本次是否有**结构性改动**（新增/删除/重命名 接口、业务域、pkg、核心类型，或目录结构调整）。
若有，**提示用户运行 `/code-map-update`**（不要擅自跳过；仅改函数内部实现/文案则无需提示）。

## Submodule Setup

各子模块跟踪分支：

| Submodule | Branch |
|-----------|--------|
| `wx-component-pro-public` | `master` |
| `wx-component-pro-server` | `master` |
| `wx-component-pro-admin` | `master` |

**[注意] 服务端的日常开发分支 2026-08-16 起改为 `master`**（原为 `develop`）。
改的原因是实际提交早已落在 `master` 上，而 `.gitmodules` 还写着 `develop`——
两者不一致时 `git submodule update --remote` 会把子模块**回退**到落后的 `develop`。
远端 `develop` 分支**仍然存在但已停滞**（pro 各仓的 `develop` 停在 Gitee 建仓时的 Initial commit）。
**单分支模式已于 2026-09-13 定案**：不再合并分支、不打 tag，流水线固定发 master 的 HEAD
（`wx-component-pro-server/Jenkinsfile` 已去掉 `RELEASE_TAG` 参数）。原先那个既冻结 SQL
又合并打 tag 的 `/server-release` 技能已按此收窄并改名为 **`/sql-archive`**——只归档 SQL，
不碰代码。远端 `develop` 就让它停在那儿，不要再往上合。

```bash
git config submodule.recurse true
git config submodule.wx-component-pro-public.update merge
git config submodule.wx-component-pro-server.update merge
git config submodule.wx-component-pro-admin.update merge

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

**当前阶段**：计划 B + C 完成 —— 平台区五页（服务商状态 / 授权新账号 / 代码模板库 / 回调流水 / 对账）、
账号区小程序五页（概览 / 版本与发布 / 审核记录 / 域名与隐私 / 权限集）、公众号两页，
外加**不按类型分的「事件下推」页**（2026-08-17）。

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

两者都由各自的 `Jenkinsfile`（纯手动、无参数）→ `scripts/deploy.sh` rsync 到同一台 Nginx 机：

| 仓库 | 目标机 | 静态目录（即 Nginx root） | Jenkins NodeJS 工具 |
|------|--------|---------------------------|---------------------|
| `wx-component-pro-admin` | `root@nginx1` | `/web/deploy/wx-component-pro-admin` | `node-v20.19.4` |
| `wx-component-pro-public` | `root@nginx1` | `/web/deploy/wx-component-pro-public` | `node-v24.22.1` |

**域名**（nginx，配置中心 应用 `nginx`）：管理端 `wxcp.example.com`、公开站 `www.example.com`，
均为 **example.com 备案期间的临时域名**。正式域名 `wxcp.example.com` / `www.example.com` 已加载、证书就绪（`/etc/nginx/cert/_.example.com.*`），
但每个 server 里一行 `return 444;` 挡住所有访问；**备案通过后删掉那行**并删掉 example.com 那两份。
管理端域名同时承载 `/wx`（微信回调）与 `/inner`（只放行 `10.0.0.0/8`），后端 upstream `wx_component_pro`（两台 `:8097`）。

同步带 `--delete`，两个目录下都不要放别的东西。admin 是 SPA（未知路径回落 `index.html`），
public 是多页站（未知路径回 `404.html`），Nginx 写法不同，片段见各自 `README.md`。
