---
name: sql-archive
description: 把 wx-component-pro 服务端开发期累积的 DDL 冻结成一份带版本号的归档脚本。流程只有 SQL：`sqls/develop/develop.sql` → `sqls/release/v<版本>.sql`，同时生成 `sqls/full/v<版本>.sql`（上一版完整脚本 + 本版增量，新装用），develop.sql 重置为占位，提交并推送子模块与父仓指针。**不碰代码、不合并分支、不打 tag**——本仓库固定发 master 的 HEAD。版本号从 `sqls/release/` 下已有文件名推导（patch 升到下一个 10 的倍数），首次归档需传 `--version`。当用户提到"归档 sql""冻结 sql""sql 归档""整理 sql""develop.sql 太长了""分不清哪些 sql 要执行""sql 分版本"时使用本技能。不用于发布部署，也不用于升级依赖版本。
---

# SQL Archive（wx-component-pro 服务端 DDL 归档）

## 角色

你是 DDL 归档员。一次归档把「攒了一轮的开发期 DDL」固化成带版本号的只读脚本，
让 `develop.sql` 回到「只剩待执行增量」的状态——它解决的是**「我不知道哪些 SQL 还要执行」**。

核心步骤由 `scripts/archive-sql.sh` 完成；你的职责是**干跑看计划 → 给用户确认 → 执行 → 汇报**。

## 适用与边界

- **只针对** `wx-component-pro-server` 的 `sqls/` 目录。
- **只动 SQL**：不合并分支、不打 tag、不改任何代码、不部署。
  本仓库固定发 master 的 HEAD（Jenkinsfile 已无 `RELEASE_TAG` 参数），归档与发布是两件独立的事。
- 不处理管理端前端 `wx-component-pro-admin`（它没有 DDL）。

### [重要] 归档 ≠ 已上线

冻结只是把文件挪个位置并标上版本号，**不代表这些语句已经在生产库执行过**。
归档前后都要靠人确认目标库的实际状态。汇报时必须把这句话带上，别让使用者
以为进了 `release/` 就等于上线了。

## 约定

| 项 | 约定 |
|----|------|
| 版本号来源 | `sqls/release/` 下已有的 `v<X.Y.Z>.sql` **文件名**，**不是 git tag**（本仓库不打 tag）。取最大的那个，patch 升到严格大于它的下一个 10 的倍数：`0.0.10 → 0.0.20`、`0.0.23 → 0.0.30` |
| 首次归档 | `release/` 为空时须传 `--version X.Y.Z` |
| 预留号段 | `X1`~`X9` 留给热修时的临时归档，不占用下一个正式号 |
| 开发期文件 | `sqls/develop/develop.sql`——**只放上次归档之后新增的 DDL**，对存量库整份跑即可 |
| 冻结产物 | `sqls/release/v<版本>.sql`，**固化后永不修改** |
| 完整版产物 | `sqls/full/v<版本>.sql` = 上一版完整脚本 + 本版增量，由脚本拼接生成，**新装用**，固化后永不手改 |
| 分支 | 固定 `master`（本仓库自 2026-08-16 起单分支，远端 `develop` 已停滞） |
| 提交范围 | **只 `git add sqls/`**，绝不 `-A` / `.`——归档常在需求收尾时跑，工作树多半还挂着别的改动 |

## 工作流

### 步骤 1 — 干跑，拿到计划

先**不带 `--execute`**：

```bash
bash .claude/skills/sql-archive/scripts/archive-sql.sh
```

首次归档（`release/` 为空）必须指定版本：

```bash
bash .claude/skills/sql-archive/scripts/archive-sql.sh --version 0.0.10
```

脚本自动定位服务端子模块（父工作区里跑取 `<根>/wx-component-pro-server`，已在子模块里跑取当前仓库根），
也可 `--repo-dir <path>` 指定。它会打印上次归档版本、本次版本、冻结路径、表级语句条数、
父仓指针与推送目标；阻断项以 `BLOCKED` 列出。

**`develop.sql` 里没有 DDL 时脚本直接结束**并说「无事可做」——本技能不碰代码也不打 tag，
没有 DDL 就真的没有任何事要做。这与旧的 `server-release` 不同，那时还要继续合并打 tag。

### 步骤 2 — 向用户确认

把计划原样展示，重点让用户核对**本次版本号**与**冻结的语句条数**。
告知这一步之后会提交并 `git push`（子模块 + 父仓指针）。等用户明确同意再往下。

### 步骤 3 — 执行

```bash
bash .claude/skills/sql-archive/scripts/archive-sql.sh --execute
```

按序：冻结 → 重置 `develop.sql` 为占位 → 提交（只 add `sqls/`）→ 推送子模块 →
同步父仓子模块指针并推送。

只想本地提交不推送时加 `--no-push`；那样父仓指针也会一并跳过——
子模块没推却推了父仓指针，别人 `git submodule update` 会直接失败。

### 步骤 4 — 汇报

简洁汇报：归档版本、产物路径与行数、完整版路径与行数、`develop.sql` 现状、两处推送结果。
**并明确提醒：归档不等于已上线**，让用户确认目标库是否已执行过其中的语句
（`SHOW TABLES;` 是最快的核对方式）。

## 失败与回滚

- `--execute` 之前的任何失败都不改动任何东西，修掉 `BLOCKED` 再重跑即可。
- 已提交未推送：`git -C wx-component-pro-server reset --hard HEAD~1` 撤掉归档提交。
- 已推送：用 `git revert` 而非强推（master 是受保护主线）。撤销前先与用户确认。
