# 公众号编辑 Agent 提示词实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 管理员可独立编辑公众号 Agent 的人设、工作内容、规则和技能，无需重新发版。稳定提示词位于模型请求前缀，以便复用模型供应商的上下文缓存。

**Architecture:** `oaedit` 使用一次性读取的提示词快照。管理端维护每项内容及版本，业务提示词与运行时输出约束在 Agent 里按固定顺序组合。Token 用量和价格仍由模型计费任务负责，双方在运行入口接入。

**Tech Stack:** Go、Gin、MySQL、React、TanStack Query、现有 OpenAI 兼容 SSE。

## 全局约束

- 使用现有分支和工作树。子仓的提交同步更新父仓指针，工作树存在并行改动时仅暂存本任务路径。
- 设计见 [管理端 AI 模型计价、Agent 提示词与工作空间额度](../specs/2026-12-08-admin-ai-model-pricing-workspace-credits-design.md)。现有公众号编辑权限、NDJSON 事件、输出校验和草稿三阶段保留。
- 系统提示从稳定到易变一次构造。运行或计价元数据留在服务端，文章内容和请求要求留在末尾的 `user` 消息。

## 任务 1 · 确定模型调用提示词

**文件** `wx-component-pro-server/internal/oaedit/{agent,model}.go`、新增 `prompts.go`、新增 `prompts_test.go`，保留 `agent_test.go` 和 `client_test.go` 的既有用例。

**接口** `PromptSnapshot` 含 `Persona string`、`Work string`、`Rules []string`、`Skills map[string]string` 与 `Versions []PromptRef`。`PromptRef` 含 `PromptID, VersionID int64`。映射仅按当前步骤键读取。规则按数据库稳定 ID 升序加载。默认内容覆盖现行业务规则。新增 `NewAgentWithPrompts(model Model, prompts PromptSnapshot) *Agent`。现有 `NewAgent(model Model) *Agent` 提供默认快照供既有测试调用。生产入口在提示词读取失败时返回错误。

- [x] 先在 `prompts_test.go` 使用已有 `modelFunc` 记录 `Agent.Run` 传给模型的 system/user，固定相同配置和操作分别续写文章甲乙，断言两次 system 完全相等、user 随正文和要求变化。覆盖四种操作在输出约定前逐字节相等、只更新续写技能时其他操作的 system 不变。以 `go test ./internal/oaedit -run 'TestPrompt'` 确认新断言在旧组装上失败。
- [x] 把现有提示词拆成通用系统约束、默认业务内容及步骤输出契约。系统约束继续声明文章正文是资料。保留续写一段、写作纯文本、排版及审稿的 JSON 格式要求。Agent 在构造时取得独立的快照，避免正在处理请求时读取可变全局数据。实际模型调用顺序为

  ```go
  system := strings.Join([]string{
      baseSystemRules,
      "## 人设\n" + snapshot.Persona,
      "## 工作内容\n" + snapshot.Work,
      "## 规则\n" + strings.Join(snapshot.Rules, "\n\n"),
      "## 输出约定\n" + contract,
      "## 技能\n" + snapshot.Skills[stage],
  }, "\n\n")
  input, err := json.Marshal(req)
  // Keep the existing error path before calling the model.
  return model.Stream(ctx, system, string(input), accept)
  ```

  `model.go` 中的 `Request` 按 `Operation,Title,Blocks,Selection,ContextHeading,Direction,Instruction` 声明字段，使用户提示中标题和正文在前、本次方向和要求在尾，同时保留已有 JSON 字段名。元数据留在 handler 的上下文，保持 `Request` 只包含编辑器输入。`client.go` 继续按 `messages:[{role:"system",…},{role:"user",…}]` 发送。测试中用同一篇文章修改要求，验证 system 不变，user 的文章部分也保持字节一致。使用 `httptest.Server` 核对实际发送的消息与字段顺序。
- [x] 运行 `go test ./internal/oaedit`，原有输出解析和新增缓存前缀用例均通过。

## 任务 2 · 提示词配置、历史和运行快照

**文件** `wx-component-pro-server/sqls/develop/develop.sql`、新增 `internal/oaedit/prompt_repository.go` 和 `prompt_repository_integration_test.go`、新增 `internal/adminapi/official_ai_prompts.go`、修改 `internal/adminapi/api.go`、`internal/userapi/{api,official_ai}.go` 和 `cmd/server/{main,tenant_auth}.go`。

**接口** 存储实现 `Snapshot(ctx context.Context) (oaedit.PromptSnapshot, error)`。管理端使用 `GET /platform/ai-agent/prompts`、`POST /platform/ai-agent/prompts/rules`、`PUT /platform/ai-agent/prompts/:id`、`GET /platform/ai-agent/prompts/:id/versions`、`POST /platform/ai-agent/prompts/:id/restore`。列表项字段为 `id`、`kind`、`name`、`stage`、`content`、`version`、`updated_at`。版本列表另包含 `version_id` 和 `operator_id`。创建规则提交 `name,content`，更新提交 `content,expected_version`，恢复提交 `version_id,expected_version`。所有 BIGINT ID 在 JSON 中用字符串。重复或失效版本返回 409 并保留编辑内容。

- [x] 先写真实 MySQL 集成用例。更新续写技能后新快照读取新版，已获取的快照不变。两个管理员从同一版本并发更新只接受一个。恢复旧内容追加新版本，历史版本归原配置项。缺少必需项和读取失败都返回错误。验证规则稳定排序、并发追加规则触及整段上限及管理员会话门控。样例断言 `if got.Skills["continue"] != "新要求" || old.Skills["continue"] == "新要求" { t.Fatal("prompt snapshot changed incorrectly") }`。
- [x] 新增 `oa_prompt(id,kind,stage,name,current_version_id)` 与 `oa_prompt_version(id,prompt_id,version,content,operator_id,created_at)`。固定项和初始规则及其初始版本使用负数种子 ID，初始版本的 `operator_id` 为 NULL，管理端显示「系统预置」。新增规则和版本用现有 idgen。历史唯一键 `(prompt_id,version)`。每次配置变更在事务中先锁人设行 ID `-1`，串行校验全部操作的提示词上限，再校验当前项的预期版本、插入版本并更新指针。运行时用单个查询读取一致快照。

  ```sql
  SELECT p.id, p.kind, p.stage, v.id, v.content
  FROM oa_prompt p
  JOIN oa_prompt_version v ON v.id = p.current_version_id
  ORDER BY p.id;
  ```

  `kind` 值为 `persona`、`work`、`rule`、`skill`。保存时将换行规范化为 LF、去除首尾空白并校验 1–4,000 字符。任一操作组装后的 system 上限为 16,000 Unicode 字符，包括固定约束和该操作的技能。新增、编辑及恢复都用实际组装函数校验。超限返回「此修改会使 Agent 提示词超过总长度限制，请精简后保存」。

  后台路由与系统设置使用同一个 `auth` 路由组和 `adminsession.Require`。现有平台角色 `owner` 和 `admin` 均可访问。测试拒绝无角色会话和仅有工作台会话的请求。使用标准信封和操作日志，只记录配置及版本 ID。运行入口验证公众号权限和请求后一次读取快照，确认人设、工作内容和四项技能齐全，在启动流前构造本次执行。读取或校验失败在发模型请求前按标准错误返回。
- [x] 运行 `go test ./internal/oaedit ./internal/adminapi ./internal/userapi` 以及仓库已有 MySQL 集成测试命令，核对无重启热更新、并发编辑和现有流的行为。

## 任务 3 · 管理端四类配置

**文件** `wx-component-pro-admin/src/app/{AppShell,router}.tsx`、`src/lib/{types,queries}.ts`、新增 `src/features/platform/AIAgentPage.tsx` 及 `AIAgentPage.test.tsx`。

- [x] 先用现有 Vitest 页面测试模式验证「工作内容」独立编辑，成功后仅该项版本更新。覆盖续写技能编辑、旧版恢复及 409 保留正文。运行 `npm run test -- --run src/features/platform/AIAgentPage.test.tsx`。
- [x] 在「平台设置」增加 `/platform/ai-agent`，把现有 Tabs、Dialog、ErrorBanner 与查询层串接到原型。前端在 `lib/queries.ts` 使用

  ```ts
  const promptPath = '/platform/ai-agent/prompts'
  const aiAgentPromptKey = ['platform', 'ai-agent', 'prompts'] as const
  ```

  人设和工作内容显示当前正文、版本及编辑按钮。规则页支持新增及逐条编辑。技能页列出写文案、续写、排版、审稿。每项编辑后用「保存并生效」提交，版本详情的「恢复此版本」提交当前版本与选中的历史版本。失败在弹窗内保留输入，成功后刷新列表。当前模型复用 AI 模型页的查询与绑定。
- [x] 运行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。在实际管理端 1120 和 1440 CSS 像素桌面宽度执行逐项保存、恢复版本和 Esc 关闭。按工作区要求更新服务端与管理端代码地图。

## 与模型计费的联调约定

Agent 提示词任务保持 `Model.Stream` 的 system/user 参数边界。集成后，运行入口一次读取的同一个 `PromptSnapshot` 供 Agent 和费用预留共用，预留按未命中成本估算。结算依据上游输入与输出总量。模型计费任务在流式请求启用供应商支持的 `stream_options.include_usage`，读到正文后的用量帧并归一化为可选的 `cached_input_tokens`。支持 `usage.prompt_tokens_details.cached_tokens` 或 `usage.prompt_cache_hit_tokens`，避免重复计数。字段缺失是未知，明确的 0 是零命中。

- [ ] 联调时由模型计费任务用已获授权的测试模型发送共享前缀、动态正文不同的请求。记录模型、公共前缀 Token 数、总输入及实际命中 Token，并验证缓存 Token 已计入输入总量。模型不返回缓存字段时仍验证传输顺序及逐字节前缀一致。没有授权测试模型时报告仅完成模拟验证。

## 评审记录

2026-12-08 Claude 复审确认提示词前缀、配置版本和缓存验收均无实施阻塞。按复审建议使选区和光标上下文的字段顺序与设计一致。

## 实施记录

使用当前 develop 工作树完成 Agent 配置。当前模型来自已有服务端配置，模型管理和 Token 计费留待已约定的独立工作。浏览器联调使用本地 MySQL、测试管理员会话和示例模型名称。供应商缓存命中量在真实模型联调时验证。
