# 工作空间项目资料库与写作助手 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 成员可在工作台和个人 MCP 维护项目，写作助手在已授权范围内查阅、反问、插入真实图片。

**Architecture:** 复用现有 Agent 资源和模型调用、计费与 SSE。项目领域提供工作台、个人 MCP 和助手共用的授权与文件服务。Redis 临时保存反问进度，MySQL 保存文本和权限，GFS 存放图片。

**Tech Stack:** Go / Gin / database/sql、MySQL 8、Redis、React 19、Ant Design 6、Tiptap、Vitest。

## Global Constraints

- [设计契约](../specs/2026-12-17-project-library-design.md) 为各任务的验收依据。先读代码地图，遵守各仓 CLAUDE.md。当前 develop 和工作树，不推送、不发布、不做浏览器模拟。
- 所有模型自然语言指令由管理端配置，运行时无硬编码兜底。保持现有工作台输入和流式事件限制。
- 所有主键由 Redis idgen 取号，数据库 BIGINT 有符号，前端 ID 始终为字符串。令牌、资料正文和提示词不进操作日志。
- 子仓按任务提交，父仓立即同步指针。每个任务先跑失败用例，再实现、复测、检查 diff 和审核。文件相对所属子仓，S 表示服务端，C 表示工作台，A 表示管理端。

---

### Task 1: Agent 配置与现有硬编码迁移

**Files** S `internal/oaedit/{prompts,agent,agent_repository,prompt_repository,guided}.go`、`internal/mcp/ai_config_tools.go`、`internal/adminapi` 中 Agent 接口、`sqls/develop/develop.sql`，A `src/features/platform/{AIAgentAssetPage,AIAgentPage}.tsx` 及路由、类型，C `src/pages/officialContent/{AiWriting.tsx,aiLayout.ts}` 和相关指令入口，父仓 `docs/ai-agents`。覆盖设计「先决条件」全部要求。

- [ ] 在 S `internal/oaedit/prompts_test.go` 构造修改后的配置，断言替换生效且缺项阻止运行。C 测试无默认指令，A 测试新配置可编辑。先跑 `go test ./internal/oaedit -run Prompt` 和两端 `npm test -- --run` 的相关文件，预期新测试失败。
- [ ] 扩展 PromptSnapshot，使用可配置的公共、操作输出、附图、引导、自动排版等片段。保留现有方法 `func (p PromptSnapshot) systemPrompt(stage string) string`，从数据库读取并校验。为后续反问和工具留出可配置说明的同一读取途径。组装与测试核心如下。
```go
if !strings.Contains(snapshot.systemPrompt("chat"), changed) { t.Fatal("配置未生效") }
return strings.Join(parts, "\n\n")
```
- [ ] 增量 SQL 可重复运行，已有 Agent 无需重建，旧人设规则不覆盖。新资源管理端及平台 MCP 可编辑。清理所有默认消息和模型指令，保留用户输入及操作标识。跑 `go test ./internal/oaedit ./internal/mcp ./internal/adminapi ./internal/userapi`、两端 `npm run typecheck` 和相关 Vitest，预期全绿。
- [ ] 审查实际发往模型的内容。按明确路径提交 `git commit -m 'feat: 由管理端配置写作助手指令与输出约定'`。

### Task 2: 项目与文件服务

**Files** S `internal/project/{project,files}.go`、`internal/project/project_test.go`、`internal/userapi/{api,projects}.go`、`internal/tenantperm/perm.go`、`cmd/server/tenant_auth.go`、`sqls/develop/develop.sql`。

- [ ] 新建测试，`go test ./internal/project` 先验证缺失实现。目录外的节点不允许读取，移动后重新计算。
```go
if Within([]Node{{ID:2,ParentID:1},{ID:3}}, 1, 3) { t.Fatal("越界") }
```
- [ ] 为项目、成员分配、账号关联和节点增加表。共用 `Within(nodes []Node, root, id int64) bool` 逐级检查父节点。写操作锁定项目行，检查版本、同级名称、循环、成员和账号归属。接入 GFS 原图及本人审计。项目权限为 project.read、project.edit、project.create、project.assign。
- [ ] 注册租户下 GET/POST projects、PUT projects/:pid、GET/POST projects/:pid/nodes、GET/PUT/DELETE nodes/:nid。列表返回元数据，详情按需返回正文或图片。实测 `go test ./internal/project ./internal/userapi ./internal/tenantperm`，含权限矩阵。提交 `feat: 工作空间项目和资料服务`。

### Task 3: 个人 MCP 和项目工具

**Files** S `internal/project/tokens.go`、`internal/userapi/project_tokens.go`、`internal/projectmcp/server.go`、`cmd/server` 装配、`sqls/develop/develop.sql`，测试 `internal/project/tokens_test.go`、`internal/projectmcp/server_test.go`。

- [ ] 先跑 `go test ./internal/project ./internal/projectmcp`，验证只读不能写、指定范围不能越权。再实现范围判断。
```go
func (t Token) Allows(id int64, write bool) bool {
    return (!write || t.Write) && (t.All || slices.Contains(t.ProjectIDs, id))
}
```
- [ ] 令牌摘要查询后实时校验用户和成员，租户下 GET/POST mcp-tokens、PUT mcp-tokens/:id、POST mcp-tokens/:id/revoke 均绑定登录用户。单独 HTTP 入口，用 Task 2 服务处理读取、搜索、下载原图、写入、移动和删除。审计记录用户、令牌、来源及目标。
- [ ] 重跑上述测试和 `go test ./cmd/server ./internal/userapi`，检查跨用户查询、禁用、撤权和过期写入。提交 `feat: 个人 MCP 令牌和资料工具`。

### Task 4: 工作台项目与个人令牌

**Files** C `src/{main,workspace}.tsx`、`src/lib/projects.ts`、`src/pages/projects/`、`src/pages/Team.tsx`、`src/pages/Profile.tsx`、`src/pages/projects/projects.test.tsx`。完整实现设计第一、二节的前端。

- [ ] 先跑 `npm test -- src/pages/projects`，用大 ID 和中文目录测试路径构造、树移动与令牌权限。最小断言和引用形式如下。
```ts
expect(['@下单前', '需求文档', '登录改造.md'].join('/')).toBe('@下单前/需求文档/登录改造.md')
```
- [ ] 对接 Task 2、3 HTTP，导出项目、节点和列表读取函数供引用选择器复用。项目入口、编辑分配、拖拽文件树、Markdown 安全预览与编辑、TXT、JPG/PNG 上传粘贴、搜索、引用、下载、版本冲突和删除确认。个人设置管理本人令牌，明文只展示一次。权限与数据库一致。
- [ ] 跑 `npm run typecheck && npm run lint && npm test && npm run build`，通过后提交 `feat: 工作台项目资料和个人 MCP 管理`。

### Task 5: 结构化反问和授权查阅服务

**Files** S `internal/oaedit/{model,chat,agent}.go`、`internal/userapi/{official_ai,assistant}.go`、`internal/userapi/assistant_test.go`、`internal/project/files.go`、`sqls/develop/develop.sql` 和提示词基线。

- [ ] 先跑 `go test ./internal/userapi -run Assistant`，构造单文件授权、目录外搜索、拒绝授权、跨用户恢复、重复回答、撤销与图片越界用例。授权判断对每次查阅重新读取项目成员及节点。
```go
if ref.ProjectID == projectID && (ref.NodeID == 0 || project.Within(nodes, ref.NodeID, id)) { return true }
```
- [ ] 沿用 /content/ai 接口和既有分轮计费。反问组、授权申请和查阅进度走 SSE，模型只在服务端指定的只读工具中选择。Redis 保存用户、空间、账号、文章、版本和对话约束的任务快照，原子消费，授权不从模型输出解析。保留书面设计三、四节的重试及取消语义。图片由校验过的 ID 定位。
- [ ] 跑 `go test ./internal/userapi ./internal/oaedit ./internal/aicredit ./internal/project`，检查流关闭、结算、超限和失效，提交 `feat: 写作助手反问和授权资料查阅`。

### Task 6: 引用、反问与真实配图交互

**Files** C `src/lib/officialAi.ts`、`src/pages/officialContent/{AiChatInput,AiWriting}.tsx`、`src/pages/officialContent/{aiChat,writingImages,useAiEditing}.ts`、`src/QuestionCard.tsx`、`src/QuestionCard.test.tsx` 及引用测试。

- [ ] 先跑 `npm test -- QuestionCard AiChatInput AiWriting`。测试多引用、路径不授予权限、自由回答、选项切换以及提交前无默认授权。
```ts
expect(document.querySelector('input[type=radio]:checked')).toBeNull()
```
- [ ] Tiptap 行内标签保存稳定 ID，对话累计范围可撤销，切换、清空或关闭时重置。接入 Task 5 事件，逐题选择和回答，折叠记录和资料清单。复用真实原图插入、平台草稿资产和微信上传流程，失效保护与撤销。普通对话和手选技能均可反问。
- [ ] 跑 `npm run typecheck && npm run lint && npm test && npm run build`，预期全绿。提交 `feat: 写作助手引用项目资料和结构化回答`。

## 交付检查

- [ ] S 运行 `gofmt -l .`、`go vet ./...`、`golangci-lint run` 和 `go test ./...`。A 和 C 分别运行 typecheck、lint、test、build。记录实际通过和未验证范围。
- [ ] 更新代码地图、能力清单和接入文档，核对从 MCP 写入到选图的链路与无项目回归。按父仓约定提交指针和文档，检查四个工作树及 Git 差异。
