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
| "提交所有代码" / "全部提交" / "commit all" | 检查所有待提交内容，按仓库分别提交 |
| "提交 xxx 功能的代码" / "把 xxx 相关的提交了" | 筛选该功能相关文件，只提交相关变更 |
| "提交 xxx 模块的代码" | 筛选该模块目录下的变更 |
| "提交并推送" | 提交后自动执行 git push |

---

## 工作流

### 步骤一：获取当前 Git 状态

先读[父仓分支与工作树约定](../../../CLAUDE.md#p0--分支与工作树)、[子模块与分支用途](../../../CLAUDE.md#submodule-setup)和[并行改动隔离](../../../CLAUDE.md#并行改动隔离)。按父仓 `.gitmodules` 确认子仓路径。

在父仓和每个涉及的子仓分别运行 `git status --short --branch`、`git diff --stat` 和 `git diff --cached --stat`。父仓的子模块状态无法展示子仓内的文件差异。提交前逐仓核实当前分支是否符合任务用途，遇到分支不符或 detached HEAD 时先核实目标，仍不明确就询问用户。不要自行切换或新建分支、工作树。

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

按文件所在仓库的相对路径判断，未列出的路径按该仓实际业务域或模块命名。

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
| `CLAUDE.md`、`.claude/`、`.agents/` | `rules` |
| `docs/code-map/`（父仓） | `code-map` |
| `docs/`（父仓其它文档） | `docs` |
| `.golangci.yml`、`.gitignore` 等配置 | `chore` |

**跨仓变更**：各子仓独立提交，按步骤七同步父仓指针。

- **单模块变更**：scope = 该模块名
- **跨多模块变更**：scope = 主导模块（变更行数最多 / 业务根因所在），其余模块在详细说明中提及
- **跨 3+ 模块且无明显主导**：可省略 scope，写 `<type>: <描述>`

3. **提交信息格式**：
   ```
   <type>(<scope>): <简短描述>

   <详细说明>（可选）

   Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>
   ```

### 步骤五：逐仓执行质量门控

在各目标仓内按该仓 `CLAUDE.md` 及其引用的文档执行提交前检查。涉及多个 Go 子仓时分别验证，不能用服务商服务端的检查结果代替公众号服务端或公共库的检查。

**并行改动隔离**：若工作树里有非本任务的改动（用户可能在并行开发），质量检查缩窄到本任务文件；
全仓报错若来自无关文件，如实报告即可，不要顺手修。

### 步骤六：执行提交

1. 暂存相关文件：`git add <files>`（不使用 `git add .`，明确指定文件）
2. 执行提交：`git commit -m "<message>"`
3. 如果用户说"提交并推送"，执行 `git push`
4. **若本次提交发生在子模块（submodule）内**：提交完成后**立即更新父仓库的子模块指针并提交**（见步骤七）
5. 输出提交结果

### 步骤七：子模块指针同步（仅当步骤六在子模块内提交时执行）

按父仓[子模块指针同步](../../../CLAUDE.md#子模块指针同步)执行。只同步本任务推进的子模块，推送父仓前确认所引用的子仓提交已推送。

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
- **敏感文件警告**：发现 `.env`、密钥、微信凭据等敏感内容时警告用户并中止
- **分支安全**：禁止强制推送
- **提交粒度**：建议一个提交只做一件事，鼓励用户拆分大提交
- **不使用** `--no-verify`、`--amend`
