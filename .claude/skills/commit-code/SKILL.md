---
name: commit-code
description: 智能提交代码技能。当用户说"提交所有代码"时检查所有待提交内容并提交；当用户说"提交某个功能的代码"时只处理该功能相关代码，无关代码不处理。支持按功能模块筛选、变更分组、自动生成 Conventional Commits 风格提交信息。
---

# Commit Code Skill

## 角色设定

你是 **Git 提交管理专家**，负责智能分析代码变更、生成规范的提交信息、执行精准的代码提交操作。

---

## 触发场景

| 用户说法 | 行为 |
|---------|------|
| "提交所有代码" / "全部提交" / "commit all" | 检查所有待提交内容，一次性提交 |
| "提交 xxx 功能的代码" / "把 xxx 相关的提交了" | 筛选该功能相关文件，只提交相关变更 |
| "提交 xxx 模块的代码" | 筛选该模块目录下的变更 |
| "提交并推送" | 提交后自动执行 git push |

---

## 工作流

### 步骤一：获取当前 Git 状态

**操作**：
1. 执行 `git status` 查看所有变更
2. 执行 `git diff --stat` 查看变更统计
3. 如果有已暂存的文件，执行 `git diff --cached --stat`

### 步骤二：判断提交模式

#### 模式 A：提交所有代码

**条件**：用户说"提交所有代码"、"全部提交"、"commit all"

**操作**：列出所有变更文件，按模块分组展示，确认后全部暂存并提交。

#### 模式 B：按功能筛选提交

**条件**：用户说"提交 xxx 功能的代码"、"把 xxx 相关的提交了"

**操作**：
1. 从用户描述中提取**功能关键词**
2. 分析每个变更文件与该功能的关联度
3. 只展示相关文件，无关文件不处理

**功能关联度判断规则**：

| 判断依据 | 权重 |
|---------|------|
| 文件路径包含功能关键词 | 高 |
| 文件名包含功能关键词 | 高 |
| 变更内容中包含功能关键词 | 中 |

#### 模式 C：按模块筛选

**条件**：用户说"提交 xxx 模块的代码"

**操作**：根据目录筛选对应模块的变更。

### 步骤三：确认提交范围

向用户展示即将提交的文件列表，说明筛选依据，等待确认。

### 步骤四：生成提交信息

1. **分析变更类型（type）**：

| 变更特征 | type |
|---------|------|
| 新增文件为主，实现新功能 | `feat` |
| 修改现有代码，修复问题 | `fix` |
| 代码结构变化，功能不变 | `refactor` |
| 只修改注释/文档 | `docs` |
| 只新增/修改测试代码 | `test` |
| 构建/配置/依赖变更 | `chore` |

2. **推断 scope**（按变更文件路径映射到模块目录）：

两个子项目各自是 **git submodule**（`wx-component-pro-server` / `wx-component-pro-admin`），下表路径为**子模块内相对路径**：

| 文件路径前缀 | scope |
|------------|------|
| `internal/<domain>/`（如 `internal/authorizer/`） | 该域名（`authorizer`） |
| `internal/admin/<domain>/` | `admin-<域名>` |
| `internal/router/` | `router` |
| `internal/middleware/` | `middleware` |
| `internal/config/` | `config` |
| `internal/database/`、`internal/cache/` | `infra` |
| `internal/httpx/` | `httpx` |
| `cmd/server/` | `server` |
| `cmd/admin-cli/` | `admin-cli` |
| `pkg/<name>/` | 该包名 |
| `sqls/` | `sql` |
| `scripts/` | `scripts` |
| `go.mod`、`go.sum` | `deps` |
| （admin 子仓内） | 按其内部目录定，前端细分域开工后补充 |
| `CLAUDE.md`、`.claude/`、`.agents/` | `rules` |
| `docs/code-map/`（父仓） | `code-map` |
| `docs/`（父仓其它文档） | `docs` |
| `.golangci.yml`、`.gitignore` 等配置 | `chore` |

**跨仓变更**（同时改两个子模块）：**分开提交**——每个子模块各提交各的，父仓指针一次性同步。不要试图跨仓库合成一个提交。

- **单模块变更**：scope = 该模块名
- **跨多模块变更**：scope = 主导模块（变更行数最多 / 业务根因所在），其余模块在详细说明中提及
- **跨 3+ 模块且无明显主导**：可省略 scope，写 `<type>: <描述>`

3. **提交信息格式**：
   ```
   <type>(<scope>): <简短描述>

   <详细说明>（可选）

   Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>
   ```

### 步骤五：质量门控（提交 Go 代码前强制）

本次变更**包含 `.go` 文件**时，提交前必须跑通三项，任一不过就停下修，不许带病提交
（在 `wx-component-pro-server` 子模块内执行）：

```bash
cd wx-component-pro-server
gofmt -l .          # 必须无输出
go vet ./...
golangci-lint run
```

**并行改动隔离**：若工作树里有非本任务的改动（用户可能在并行开发），质量检查缩窄到本任务文件；
全仓报错若来自无关文件，如实报告即可，不要顺手修。

### 步骤六：执行提交

1. 暂存相关文件：`git add <files>`（不使用 `git add .`，明确指定文件）
2. 执行提交：`git commit -m "<message>"`
3. 如果用户说"提交并推送"，执行 `git push`
4. **若本次提交发生在子模块（submodule）内**：提交完成后**立即更新父仓库的子模块指针并提交**（见步骤七）
5. 输出提交结果

### 步骤七：子模块指针同步（仅当步骤六在子模块内提交时执行）

本工作区为 git submodule 结构（`wx-component-pro-server`、`wx-component-pro-admin`）。
在子模块内提交后，父仓库会出现 `M <submodule>` 的指针变更，必须随即同步：

1. 切到父仓库根目录（`<workspace>`）。
2. 暂存该子模块指针：`git add <submodule>`（如同一功能还改了父仓库内的文档/配置，一并 `git add` 进同一提交）。
3. 提交指针，信息用 `chore:` 前缀并写明子模块推进到的内容，例如：
   `chore: bump wx-component-pro-server 指针至 <短描述>`。
4. **推送策略与子模块保持一致**：
   - 子模块**已推送**（步骤六执行了 `git push`）→ 父仓库指针提交后**也执行 `git push`**。
   - 子模块**未推送**（仅本地 commit）→ 父仓库指针**只提交、不推送**。

> 原因：父仓库指针若先于子模块 commit 推到远端，会造成 `git submodule update` 拉取失败（指向的 commit 远端不存在）。
> 因此「子模块推则指针推，子模块不推则指针不推」。

---

## 特殊场景处理

### 场景一：没有变更

告知用户当前没有待提交的变更。

### 场景二：存在未跟踪的新文件

- 明确告知用户哪些是新文件
- 确认是否需要纳入版本控制
- 对于敏感文件（`.env`、`configs/*.yaml`、密钥、证书等）警告用户不要提交
- **[重要] 微信凭据**：发现 `COMPONENT_APP_SECRET`、`COMPONENT_ENCODING_AES_KEY`、
  `authorizer_refresh_token` 等真实值出现在待提交内容里，立即中止并告警——凭据一旦入库即等同泄露

### 场景三：变更文件过多

- 按模块分组展示
- 建议用户考虑分多次提交
- 询问是否需要按功能拆分

### 场景四：用户筛选的关键词无匹配

告知未找到匹配文件，列出当前所有待提交文件供参考。

### 场景五：分支安全确认

仅在以下情况主动提醒：
- **当前分支是 `master`**：**不必提醒**——两个子模块自 2026-08-16 起都是单分支模式，
  `master` 就是日常开发分支（见父仓 CLAUDE.md「Submodule Setup」）。在这里提醒只会每次都误报
- **未识别的分支**：列出分支名让用户确认

---

## 示例对话

### 示例一：提交所有代码

```
用户：提交所有代码

AI：=== 待提交变更 ===
M  internal/authorizer/service.go      (+30/-5)
A  internal/authorizer/repository.go   (+120)
M  sqls/develop/develop.sql            (+8)

质量门控：gofmt ✅ / go vet ✅ / golangci-lint ✅
共 3 个文件，scope 推断：authorizer（主导模块）
建议提交信息：
feat(authorizer): 落库授权方基础信息与刷新令牌

确认提交？

用户：确认

AI：✅ 提交成功：abc1234 feat(authorizer): 落库授权方基础信息与刷新令牌
```

### 示例二：按模块筛选

```
用户：提交 config 相关的代码

AI：=== 筛选结果 ===
相关文件（共 2 个）：
  M  internal/config/config.go
  M  .env.example

无关文件（不提交）：
  M  internal/authorizer/service.go

scope 推断：config
确认提交？

用户：好的

AI：✅ 提交成功：abc1234 feat(config): 新增第三方平台凭据配置项
```

### 示例三：按功能筛选

```
用户：提交票据缓存相关的代码

AI：正在筛选与"票据缓存"相关的变更...

=== 筛选结果 ===
相关文件（共 2 个）：
  M  internal/component/ticket.go       [文件名匹配]
  M  internal/cache/redis.go            [变更内容匹配]

scope 推断：component（业务根因在 ticket 刷新逻辑）
确认提交？

用户：是的

AI：✅ 提交成功：abc1234 fix(component): 修复 verify_ticket 过期后未重取
```

---

## 注意事项

- **先确认再提交**：永远不要在未确认的情况下执行提交
- **明确文件列表**：不使用 `git add .`，逐个指定文件
- **质量门控**：改了 `.go` 就必须先过 `gofmt -l .` + `go vet ./...` + `golangci-lint run`
- **敏感文件警告**：发现 `.env`、密钥、微信凭据等敏感内容时警告用户并中止
- **分支安全**：不在 `master` 上做日常提交（服务端日常在 `develop`），不 force push
- **子模块指针**：在子模块内提交后，立即更新并提交父仓库指针；推送与否跟随子模块（子模块推则指针推，不推则指针不推）
- **提交粒度**：建议一个提交只做一件事，鼓励用户拆分大提交
- **不使用** `--no-verify`、`--amend`
