---
name: code-map-update
description: 把本次需求引入的结构性代码改动同步到代码地图 docs/code-map/，保持 AI 定位代码的准确性。当用户提到"更新代码导航"、"更新代码地图"、"同步 code-map"、"code map 更新"、"导航文件更新"、"刷新代码导航"时触发；AI 在需求收尾发现有新增/删除/重命名 接口/业务域/pkg/核心类型 时，也应提示用户运行本技能。
---

# Code Map Update（代码地图更新）

## 角色

你是代码地图维护者。`docs/code-map/` 是本仓库的代码导航，AI 写代码前靠它精确定位文件。**地图一旦失准就会误导后续所有 AI 协作**，所以每次结构性改动后都要把地图改回与代码一致。

## 适用边界

- **要更新**（结构性改动）：新增/删除/重命名 —— HTTP 接口、业务域、`pkg/` 包、中间件、admin-cli 子命令、核心类型；目录结构调整；接口路径/handler 改名；装配顺序（`router.New` 中间件链）变化。
- **不更新**（非结构性）：仅改某函数内部实现、日志文案、SQL 微调，而**文件清单与接口签名不变**。这种情况告知用户「本次无结构性改动，地图无需更新」即可结束。

## 地图文件与写入决策表

| 改动类型 | 目标文件 |
|---------|---------|
| 后端接口（路由/handler）增删改、业务域增删、中间件/基础设施/pkg 变化 | `docs/code-map/server.md` |
| 管理端页面 / 路由 / `lib/` 模块 / 组件 / 部署变化 | `docs/code-map/admin.md` |
| 公开站页面 / 布局与组件 / `config/` / 部署变化 | `docs/code-map/public.md` |
| 顶层使用约定、文件清单本身变化 | `docs/code-map/README.md` |

> 若将来再分出新端，按同样格式加 `docs/code-map/<端名>.md` 并在 README 的文件结构表补一行。

## 工作流

### 步骤 0 — 确认要登记的改动

优先从**本次会话上下文**提取改动（你刚写了什么）。若上下文不足或用户独立触发，用 git 找出改了哪些文件
（代码在子模块里，父仓只有文档）：

```bash
git -C wx-component-pro-server status --short && git -C wx-component-pro-server diff --stat HEAD
git -C wx-component-pro-admin  status --short && git -C wx-component-pro-admin  diff --stat HEAD
git -C wx-component-pro-public status --short && git -C wx-component-pro-public diff --stat HEAD
```

从改动中筛出**结构性**条目（新文件、删文件、改名、新路由/接口、新导出函数）。逐条对照「写入决策表」分配到目标地图文件。

> 遵守「并行改动隔离」：只登记**本任务**确实引入的结构性改动；他人并行提交的无关改动不登记。

### 步骤 1 — 读目标地图文件，定位插入点

读取要改的 `docs/code-map/*.md`，找到对应分组（如 server.md 的「授权 authorizer」表）。检查是否已有该条目：
- 已存在但内容过时 → 改该行。
- 不存在 → 在同组内按既有顺序插入新行。
- 被删除的代码 → 删对应行。

### 步骤 2 — 生成条目，保持既有格式

严格沿用目标文件现有的表格列与标记约定：
- 路径用**子模块内**相对路径，不带 `wx-component-pro-server/` 前缀（如 `internal/authorizer/handler.go`）。
- 接口路径省略 `/api/v1`、`/api/admin/v1` 前缀；标 🔒/🌐/📡。
- 一行一条，描述用一句话职责，不贴代码。

**直接写入，无需等用户确认。**（写入后在步骤 3 的结果清单里说明改了哪个表、增/改/删哪几行，供用户回看。）

### 步骤 3 — 写入并自检

1. 用 Edit 逐个文件写入（每次只改一个文件）。
2. 自检一致性：新接口是否进了对应业务域的接口表？域本身是新增的话，「业务域一览」里有没有补上？

### 步骤 4 — 提交并推送（自动，无需确认）

```bash
git add docs/code-map
git commit -m "$(cat <<'EOF'
docs: 同步代码地图（<本次需求一句话>）

<逐文件列出改了哪个表、增/改/删哪几行>

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>
EOF
)"
git push
```

**[重要] 只 `git add docs/code-map`，禁止 `git add -A` / `git add .`**：本技能通常在需求收尾时跑，工作树此时**多半还挂着本次需求的其它未提交改动**，那些该不该提交、怎么分组由用户决定，不能被地图提交顺手裹走。这是 CLAUDE.md「并行改动隔离」在本技能的具体落地。

边界情况：

- **本次无结构性改动**（步骤 0 判定为非结构性）→ 不提交、不推送，只回一句「本次无结构性改动，地图无需更新」。
- **`git add` 后无变化**（地图本就是最新的）→ 同上，不产生空提交。
- **push 失败**（本地落后于远端等）→ 如实报告失败原因并保留本地提交，**不要** `--force`、不要自行 rebase，交用户处置。

### 步骤 5 — 输出结果清单

```
✅ 代码地图已更新并推送（<commit 短 hash>）
- docs/code-map/server.md：授权 authorizer 表 +1 行（POST /auth/callback）
- docs/code-map/server.md：业务域一览 +1 行（internal/authorizer）
```

若有**刻意未登记**的改动（如只动函数内部实现的重构），在清单末尾用一句话说明，免得用户以为漏了。

## 注意事项

- 直接写入并提交推送，无需等用户确认；但只登记本任务确有的结构性改动，不擅自大改无关内容。
- 地图是「索引」不是「文档」：保持精简可定位，不要把实现细节/业务规则搬进来（那些属于子模块的 `.claude/rules/`，用 `/harness-update`）。
- **地图文件在父工作区仓库**（`docs/code-map/`），代码在子模块里。本技能只在父仓提交，**不进子模块、不动子模块指针**。
- 提交只 `git add docs/code-map`，**绝不** `-A` / `.`。
