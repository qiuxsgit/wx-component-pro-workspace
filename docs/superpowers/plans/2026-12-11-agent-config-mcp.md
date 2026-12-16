# Agent 配置 MCP 实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为平台管理端增加可按权限读取、写入和删除 Agent 配置的 MCP 端点，并以项目内 Markdown/YAML 文档作为开发期提示词基线。

**Architecture:** 在 Go 服务端新增独立 `internal/mcp` 协议域和平台 MCP Token 管理，MCP 只负责认证、权限、参数和结果封装，配置业务复用 `oaedit` 的名称定位、版本控制、引用校验、提示词长度校验、模型解析、启用替换和运行快照。管理端增加 Token 管理页面。开发期文档位于 `docs/ai-agents/`，服务端运行时继续读取数据库，MCP 不记录 Git 来源。

**Tech Stack:** Go 1.25.7、Gin、MySQL 8、`database/sql`、Redis idgen、`github.com/modelcontextprotocol/go-sdk` v1.4.1、React 19、TypeScript、TanStack Query、Vitest、Tailwind 4、shadcn/ui。

## Global Constraints

- 使用当前 `develop` 分支和工作树，不创建 Git 分支或工作树。
- 父仓和四个子模块是独立 Git 仓库，子模块提交后必须回父仓只暂存对应子模块指针。
- 只修改本任务涉及的文件，不恢复、暂存或提交已有的并行改动。
- 下文提交步骤只在用户明确授权提交时执行。提交前完成对应仓库质量门控，只暂存本任务的具体文件，不按包目录批量暂存。每次子模块提交后立即同步父仓指针。未推送子模块时不推送父仓指针。提交包含会话要求的协作署名。
- 平台 MCP 与未来工作空间 MCP 使用独立端点、工具集合和权限模型。本计划不实现工作空间 MCP。
- 权限位固定为 `0` 无权限、`1` 读取 Agent 相关配置、`2` 写入 Agent 相关配置、`4` 删除未引用提示词资源。位之间完全独立，后续只增加新位。
- MCP 初始化按 Token 权限动态注册工具，执行调用时再次校验工具权限。未下发或未知工具均拒绝。
- MCP 不严格拒绝未知 JSON 字段，只检查当前操作必要字段。可选字段缺失时按既定保留或默认语义处理。
- 提示词资源和 Agent 都按名称 Upsert。已有对象通过 `expected_version` 保护并发，局部更新只合并请求中出现的字段。
- 提供商和模型目录只读，API 地址、API Key、价格和密文不经 MCP 返回或维护。
- Agent 当前角色只允许 `write`、`format`、`continue`、`review`，启用复用现有同角色替换、计费和提示词完整性校验。
- 管理端表单和确认使用居中 Modal，桌面布局，无新增窄屏布局。失败信息使用页面或弹窗内常驻错误，不使用自动消失 toast。
- 管理端 `src/lib/api.ts` 是唯一的 `fetch` 出口，服务端 BIGINT 在前端一律按字符串处理。
- SQL 使用有符号 `BIGINT`、Redis idgen、无外键和可重跑脚本。禁止 `ON DUPLICATE KEY UPDATE` 和用 `RowsAffected()==0` 判断 UPDATE 不存在。
- 服务端完成标准为 `gofmt -l .`、`go vet ./...`、`golangci-lint run` 和相关测试通过。管理端完成标准为 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build` 通过。

---

## 文件地图

### 工作区根目录

- Create: `docs/ai-agents/personas/*.md`、`works/*.md`、`rules/*.md`、`skills/*.md`、`agents/*.yaml` 初始基线。
- Create: `docs/superpowers/plans/2026-12-11-agent-config-mcp.md` 本计划。
- Modify: `docs/code-map/server.md` 登记 MCP 端点、Token 接口、调用记录和配置域变化。
- Modify: `docs/code-map/admin.md` 登记 Token 管理页面、路由、查询 hook 和类型。

### 服务端子模块

- Modify: `go.mod`、`go.sum`，加入 MCP Go SDK。
- Modify: `sqls/develop/develop.sql`，追加 MCP Token、调用记录、Agent 版本和名称唯一约束的可重跑 DDL。
- Modify: `internal/oaedit/agent_assets.go`，增加资源按名称查询、局部更新、版本和删除语义。
- Modify: `internal/oaedit/prompt_repository.go`，复用提示词版本序列，提供名称 Upsert 所需的事务内操作。
- Modify: `internal/oaedit/agent_repository.go`，增加 Agent 名称 Upsert、局部字段合并、版本校验和名称引用解析。
- Modify: `internal/oaedit/provider_repository.go`，复用现有模型目录并构造不含凭据的 MCP 选项。
- Create: `internal/mcp/model.go`，定义 Token 身份、权限位、工具审计、MCP 结果和业务端口。
- Create: `internal/mcp/token.go`、`internal/mcp/token_repository.go`、`internal/mcp/token_service.go`，实现 Token 摘要认证、权限校验、签发和吊销。
- Create: `internal/mcp/calls.go`，实现调用记录和事务审计回调。
- Create: `internal/mcp/server.go`、`handler.go`、`auth.go`、`tools.go`、`schema.go`，实现 Streamable HTTP、Bearer 认证、权限工具注册和结果包装。
- Create: `internal/mcp/ai_config_tools.go`，实现资源、Agent、提供商和模型工具。
- Create: `internal/mcp/*_test.go`，覆盖协议、权限、Token、工具和事务行为。
- Modify: `internal/adminapi/api.go`；Create: `internal/adminapi/mcp_tokens.go`，增加管理端 Token 接口。
- Modify: `internal/router/router.go`，注册 `/mcp` 独立端点。
- Modify: `cmd/server/main.go`，装配 Token、调用记录、MCP 端口依赖。
- Modify: `internal/httpx/subcode.go`、`internal/oplog/model.go`，增加 Token 管理和配置版本冲突映射。

### 管理端子模块

- Modify: `src/lib/types.ts`，增加 MCP Token 类型和权限标签。
- Modify: `src/lib/queries.ts`，增加 Token 查询、创建、吊销 hook 和 query key。
- Create: `src/features/platform/MCPTokenPage.tsx`，Token 列表、创建 Modal、一次性明文展示和吊销确认。
- Create: `src/features/platform/MCPTokenPage.test.tsx`，覆盖列表、创建、一次性 Token、权限位、吊销和错误保留。
- Modify: `src/app/router.tsx`、`src/app/AppShell.tsx`，增加平台设置下的 Token 路由和导航。

---

## Task 1: 建立项目文档基线并核对现有种子

**Files:**
- Create: `docs/ai-agents/personas/writer.md`
- Create: `docs/ai-agents/personas/formatter.md`
- Create: `docs/ai-agents/personas/continuer.md`
- Create: `docs/ai-agents/personas/reviewer.md`
- Create: `docs/ai-agents/works/writer.md`
- Create: `docs/ai-agents/works/formatter.md`
- Create: `docs/ai-agents/works/continuer.md`
- Create: `docs/ai-agents/works/reviewer.md`
- Create: `docs/ai-agents/rules/material-and-facts.md`
- Create: `docs/ai-agents/rules/chinese-expression.md`
- Create: `docs/ai-agents/skills/writing.md`
- Create: `docs/ai-agents/skills/formatting.md`
- Create: `docs/ai-agents/skills/continuing.md`
- Create: `docs/ai-agents/skills/reviewing.md`
- Create: `docs/ai-agents/agents/writer.yaml`
- Create: `docs/ai-agents/agents/formatter.yaml`
- Create: `docs/ai-agents/agents/continuer.yaml`
- Create: `docs/ai-agents/agents/reviewer.yaml`
- Modify: `wx-component-pro-server/sqls/develop/develop.sql`
- Test: `wx-component-pro-server/internal/oaedit/document_baseline_test.go`

**Interfaces:**
- Consumes: Existing role seed content in `sqls/develop/develop.sql`, role mapping in `internal/oaedit/agent_repository.go`, and existing provider/model seed semantics.
- Produces: A reviewable `docs/ai-agents/` baseline whose front matter names and YAML references match the seeded resources. No runtime code reads these files.

- [ ] **Step 1: Extract the current seeded content into Markdown files**

  Copy the current role-specific values from `develop.sql` IDs `-21` through `-54` into the corresponding Markdown files. Keep each file front matter as `name` and `kind`, with the exact seeded text after the front matter. Do not invent new prompt text during this task.

- [ ] **Step 2: Add Agent YAML baselines**

  Create one YAML template per current role with `name`, `role`, `provider_name`, `model`, `model_name`, `persona_name`, `work_name`, `rule_names`, `skill_names`, and `enabled`. Use `${AI_PROVIDER_NAME}` and `${AI_MODEL_ID}` for the two deployment-specific inputs. The assistant substitutes those fields from the target environment's MCP model directory before writing. The service never expands templates or reads Git. Leave existing runtime bindings unchanged when synchronizing prompt text only. Do not put database IDs, API keys, URLs, prices, or Git fields in YAML.

- [ ] **Step 3: Add a baseline comparison test**

  In workspace acceptance, parse Markdown front matter and compare each resource's name, kind and normalized body with the actual seed rows read from an isolated MySQL database, including the composite writer prompt. Resolve every YAML reference from the Markdown set and compare each ordered composition with the SQL migration fixture. Keep this cross-repository check separate from standalone server tests so standalone clones do not depend on the parent checkout.

- [ ] **Step 4: Make the SQL seed idempotent without overwriting MCP changes**

  Preserve existing IDs and the first-install role migration sentinel. Treat any bundled SQL seed body as a derived bootstrap artifact from Markdown, not a second editable source. Do not edit frozen SQL. Run the real SQL twice in isolated MySQL: between runs edit one baseline prompt and tombstone an unreferenced baseline prompt; assert neither is restored. Also verify upgrade preserves an existing custom Agent and its role pointer. Document the dev/test workflow as edit Markdown/YAML, commit the specific documents, read target versions and apply through MCP one resource at a time, then read back. Production requires no Git step.

- [ ] **Step 5: Run focused verification**

  Run `go test ./internal/oaedit -run 'Test(AIAgent|Prompt|DocumentBaseline)'` from `wx-component-pro-server`. Expected result is PASS. Run `git diff --check` from the workspace root.

- [ ] **Step 6: Commit the baseline**

  ```bash
  git -C wx-component-pro-server add sqls/develop/develop.sql internal/oaedit/document_baseline_test.go
  git add docs/ai-agents
  git -C wx-component-pro-server commit -m "feat: add agent prompt document baseline"
  ```

---

## Task 2: Extend `oaedit` resources with name-based versions and partial updates

**Files:**
- Modify: `wx-component-pro-server/internal/oaedit/agent_assets.go`
- Modify: `wx-component-pro-server/internal/oaedit/prompt_repository.go`
- Modify: `wx-component-pro-server/internal/oaedit/agent_repository.go`
- Modify: `wx-component-pro-server/internal/oaedit/model.go`
- Modify: `wx-component-pro-server/sqls/develop/develop.sql`
- Test: `wx-component-pro-server/internal/oaedit/mcp_config_repository_test.go`
- Test: `wx-component-pro-server/internal/oaedit/prompt_repository_integration_test.go`
- Test: `wx-component-pro-server/internal/oaedit/agent_repository_integration_test.go`

**Interfaces:**
- Consumes: Existing `AgentRepository`, `PromptRepository`, `aiWrite`, `oa_prompt_version`, `oa_ai_role`, provider model lookup, and current admin CRUD behavior.
- Produces: Service methods that later MCP tools can call without touching SQL directly.

  Define these service-level operations with field-presence inputs:

  ```go
  type AssetPatch struct {
      NamePresent    bool
      Name           string
      ContentPresent bool
      Content       string
  }

  type AssetUpsertResult struct {
      Asset   AgentAsset
      Version int
  }

  func (r *AgentRepository) UpsertAssetByName(ctx context.Context, kind string, patch AssetPatch, expected *int) (AssetUpsertResult, error)
  func (r *AgentRepository) DeleteAssetByName(ctx context.Context, kind, name string, expected int) error
  ```

  Define an Agent patch with pointer fields or explicit presence flags so omitted fields differ from empty values, then expose `UpsertAgentByName(ctx context.Context, patch AgentPatch, expected *int) (AgentSummary, error)`.

- [ ] **Step 1: Write failing integration tests for resources**

  Cover new resource version `1`, update with matching `expected_version`, conflict with stale version, preservation of omitted fields, explicit empty content rejection, explicit empty rule/skill arrays, same name in different kinds, deletion of unreferenced resources, and deletion rejection while referenced.

- [ ] **Step 2: Write failing integration tests for Agent name Upsert**

  Cover new Agent creation, lookup by name, partial provider/model change, partial prompt-reference change, omitted `enabled` preservation, explicit `enabled:false`, stale version conflict, unknown provider/model, missing named resource, role validation, prompt length validation, and same-role enable replacement.

- [ ] **Step 3: Add idempotent DDL and version columns**

  Add `uk_oa_prompt_kind_name` on `(kind,name)` and global `uk_oa_ai_agent_name` on `(name)`. Before migration, report colliding IDs under the actual MySQL column collation, including tombstones, and stop on duplicates without merging, renaming or deleting records automatically. Add `oa_ai_agent.version BIGINT NOT NULL DEFAULT 1` and `updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6)`. Add each column/index in its own rerunnable `ALTER TABLE`. Keep old negative seed IDs and do not add foreign keys.

- [ ] **Step 4: Implement resource name lookup and patch merge**

  Acquire the existing global `aiWrite` lock before the first read. For an absent name, require no `expected_version` and complete valid content. A nonempty expected version against a missing name must conflict rather than recreate it. For an existing live name, require `expected_version`, including concurrent create. Existing live rows with a missing or stale history pointer get a new history entry from `oa_prompt.content` with version `MAX(version)+1` per prompt, not a copy of stale history. Keep tombstones hidden, and on explicit recreation reuse the row but advance beyond all its historical versions, avoiding stale deletes after recreation. Normalize CRLF/CR to LF, trim outer whitespace, validate 1–4,000 Unicode characters, and append a new version with the current pointer and body updated together. Reuse `checkSharedAssetLength` under the lock.

- [ ] **Step 5: Implement Agent name lookup and patch merge**

  Under `aiWrite`, load by name, require no version for create and a matching version for update, then merge present fields and resolve names. Existing roles remain immutable. `[]` may clear rules but cannot clear required skills. A model change defaults `model_name` to the new model ID when omitted. Preserve existing ID-based order of assembled rules and skills. YAML must not imply order override. On explicit `enabled`, require the caller's observed role active ID, as a string or explicit `null`, not stored in YAML, and compare against the locked pointer before changing it. Validate final composition, connection and billing before changing the pointer, and advance versions of both Agent rows when replacing a different active Agent. Retain the already-bound provider/model during prompt-only edits without requiring a live catalog call. Perform necessary model catalog lookup outside the transaction and verify the same provider configuration is still current before writing.

- [ ] **Step 6: Keep existing admin routes behavior-compatible**

  Preserve ID-based routes and add `version` and `updated_at` to responses. Accept optional `expected_version` for older admin clients, and make the new admin edit forms submit the version captured when the modal opened. A stale save shows a persistent error and keeps the draft. All successful admin mutations advance the same version sequence as MCP. Test both directions of stale writes, including a role replacement invalidating the displaced Agent's version.

- [ ] **Step 7: Run focused integration verification**

  Run `go test -tags integration ./internal/oaedit -run 'Test(MCPConfig|PromptRepository|AgentRepository)'`. Expected result is PASS against the isolated MySQL database. Run `gofmt -w` only on changed Go files, then `gofmt -l` on the changed package.

- [ ] **Step 8: Commit the shared business layer**

  ```bash
  git -C wx-component-pro-server add internal/oaedit sqls/develop/develop.sql
  git -C wx-component-pro-server commit -m "feat: support name-based agent configuration updates"
  ```

---

## Task 3: Add platform MCP Token storage, management service, and admin API

**Files:**
- Modify: `wx-component-pro-server/sqls/develop/develop.sql`
- Create: `wx-component-pro-server/internal/mcp/model.go`
- Create: `wx-component-pro-server/internal/mcp/token.go`
- Create: `wx-component-pro-server/internal/mcp/token_repository.go`
- Create: `wx-component-pro-server/internal/mcp/token_service.go`
- Create: `wx-component-pro-server/internal/mcp/token_test.go`
- Create: `wx-component-pro-server/internal/mcp/token_repository_integration_test.go`
- Create: `wx-component-pro-server/internal/adminapi/mcp_tokens.go`
- Modify: `wx-component-pro-server/internal/adminapi/api.go`
- Modify: `wx-component-pro-server/internal/httpx/subcode.go`
- Modify: `wx-component-pro-server/internal/oplog/model.go`

**Interfaces:**
- Consumes: Existing admin session identity, `requireAIOperator`, `pkg/idgen`, database conventions, standard admin envelope, and `oplog` middleware.
- Produces:

  ```go
  const (
      MCPReadPermission  uint32 = 1
      MCPWritePermission uint32 = 2
      MCPDeletePermission uint32 = 4
  )

  type TokenIdentity struct {
      TokenID string
      OwnerID int64
      Permissions uint32
  }

  type TokenAuthenticator interface {
      Authenticate(context.Context, string) (TokenIdentity, error)
  }
  ```

  Admin endpoints `GET /platform/mcp-tokens`, `POST /platform/mcp-tokens`, and `POST /platform/mcp-tokens/:id/revoke` under the existing authenticated admin group.

- [ ] **Step 1: Write failing Token unit tests**

  Test permission validation for `0`, `1`, `2`, `4`, valid combinations, and rejection of unknown bits. Test generated secret prefix and length, SHA-256 storage input, expiry normalization, bearer parsing, and generic authentication failure behavior.

- [ ] **Step 2: Write failing Token integration tests**

  Test create returns plaintext once, list never returns plaintext, valid authentication returns owner and permissions, revoked/expired/disabled-owner tokens fail, last-used updates do not create false not-found behavior, and revoke uses the current version.

- [ ] **Step 3: Add Token and call schema**

  Add `mcp_tokens` and `mcp_call_logs` with signed BIGINT IDs. `mcp_tokens` stores `token_hash BINARY(32)` with a unique index, safe fingerprint, label, permissions, version, expiry, creator, last use, revocation and timestamps. `mcp_call_logs` stores only `token_id`, `actor_id`, tool name, result code, optional object ID, request ID, duration, and time, indexed by `(token_id, created_at)`. Never store plaintext secrets or request/response bodies.

- [ ] **Step 4: Implement Token service**

  Generate 32 random bytes with `crypto/rand`, prefix `wxcp_mcp_` to their unpadded URL-safe Base64 encoding and hash the entire resulting string with SHA-256. Use the first eight hex characters of the digest as the non-secret fingerprint. Validate the trimmed label at 1–80 Unicode characters, a supplied expiry strictly after now, and `permissions &^ 7 == 0`. Accept mask zero. `Authenticate` must check token status, expiry, the current owner status and role, and known permission bits on every request. External auth errors must not distinguish missing, revoked, expired or disabled-owner states.

- [ ] **Step 5: Implement admin Token routes**

  Add list/create/revoke handlers using `requireAIOperator` and the existing `write` audit middleware. IDs are JSON strings. The create response contains `secret` exactly once plus metadata. List and revoke responses contain metadata only. Revoke requires current `ver` and returns a conflict if another administrator changed the row.

- [ ] **Step 6: Run focused verification**

  Run `go test ./internal/mcp ./internal/adminapi -run 'Test(MCPToken|MCPTokenAdmin)'` and the integration tests. Expected result is PASS. Verify no test response contains the secret after creation.

- [ ] **Step 7: Commit Token management**

  ```bash
  git -C wx-component-pro-server add sqls/develop/develop.sql internal/mcp internal/adminapi/mcp_tokens.go internal/adminapi/api.go internal/httpx/subcode.go internal/oplog/model.go
  git -C wx-component-pro-server commit -m "feat: add platform MCP token management"
  ```

---

## Task 4: Implement MCP HTTP transport, dynamic permissions, and call audit

**Files:**
- Modify: `wx-component-pro-server/go.mod`
- Modify: `wx-component-pro-server/go.sum`
- Create: `wx-component-pro-server/internal/mcp/auth.go`
- Create: `wx-component-pro-server/internal/mcp/server.go`
- Create: `wx-component-pro-server/internal/mcp/handler.go`
- Create: `wx-component-pro-server/internal/mcp/schema.go`
- Create: `wx-component-pro-server/internal/mcp/tools.go`
- Create: `wx-component-pro-server/internal/mcp/calls.go`
- Create: `wx-component-pro-server/internal/mcp/transport_test.go`
- Create: `wx-component-pro-server/internal/mcp/permission_test.go`
- Modify: `wx-component-pro-server/internal/router/router.go`
- Modify: `wx-component-pro-server/cmd/server/main.go`

**Interfaces:**
- Consumes: `TokenAuthenticator`, MCP SDK v1.4.1, `oaedit` ports, database, idgen and logger.
- Produces: `NewServer(deps ToolsDependencies) http.Handler`, mounted at `/mcp`, with per-request Token authentication and permission-filtered tools.

- [ ] **Step 1: Add the MCP SDK dependency**

  Add `github.com/modelcontextprotocol/go-sdk v1.4.1` to `go.mod`, run `go mod tidy`, and confirm the module has no provider or unrelated SDK dependency.

- [ ] **Step 2: Write failing transport and permission tests**

  Test missing, duplicate and malformed Bearer headers, invalid Token, CORS OPTIONS, `Cache-Control: no-store`, permission combinations, and the tool list for permissions `0`, `1`, `2`, `4`, `3`, `5`, `6`, and `7`. Test a hand-crafted call to a tool that was not registered returns `FORBIDDEN` or the protocol-equivalent tool rejection without invoking the business port.

- [ ] **Step 3: Implement the Token middleware**

  Parse exactly one `Authorization: Bearer <secret>` header, call `TokenAuthenticator.Authenticate` for each request, attach `TokenIdentity` to context, and return an authentication failure without exposing internal lookup conditions. Do not use admin cookies for MCP authentication.

- [ ] **Step 4: Implement dynamic tool registration**

  Build one immutable SDK server per supported mask and select it using the current request's authenticated identity. Never mutate a shared tool registry per request. Derive registration and the execution guard from the same tool definitions. Handlers must still check `permissions & requiredBit != 0` before decoding or invoking the business port. Test concurrent read-only and write-only clients and a revoked Token on a subsequent request.

- [ ] **Step 5: Implement result and call-record helpers**

  Return success as `{code:"SUCCESS",data:...}`. Return business errors as `{code,message,data:null}` when the error is a safe known business rejection. Map infrastructure errors to `TEMPORARILY_UNAVAILABLE` without SQL, file paths, provider responses or credentials. Record tool name, token ID, owner ID, result code, object ID/name and duration. Do not record prompt bodies or complete Agent YAML.

- [ ] **Step 6: Add Streamable HTTP handler**

  Construct the SDK server, register the permission-aware tool set, wrap it with Bearer authentication, enable JSON responses and stateless operation as required by the SDK, and add the required CORS headers and OPTIONS response. Keep `/mcp` outside `/api/admin/v1` and outside admin Cookie middleware.

- [ ] **Step 7: Mount and assemble the MCP endpoint**

  Add an optional `MCP http.Handler` to `router.Deps`. In `main.go`, construct Token service, MCP dependencies and server after `oaedit` repositories exist, then mount `/mcp`. If MCP dependencies cannot be constructed, fail startup rather than exposing an unauthenticated endpoint.

- [ ] **Step 8: Run focused verification**

  Run `go test ./internal/mcp ./internal/router`, then `go vet ./internal/mcp ./internal/router`. Expected result is PASS with no unauthenticated MCP route and no permission bypass.

- [ ] **Step 9: Commit MCP transport**

  ```bash
  git -C wx-component-pro-server add go.mod go.sum internal/mcp internal/router/router.go cmd/server/main.go
  git -C wx-component-pro-server commit -m "feat: add permission-aware MCP transport"
  ```

---

## Task 5: Implement Agent configuration MCP tools

**Files:**
- Create: `wx-component-pro-server/internal/mcp/ai_config_tools.go`
- Create: `wx-component-pro-server/internal/mcp/ai_config_tools_test.go`
- Modify: `wx-component-pro-server/internal/mcp/server.go`
- Modify: `wx-component-pro-server/internal/oaedit/agent_assets.go`
- Modify: `wx-component-pro-server/internal/oaedit/agent_repository.go`
- Modify: `wx-component-pro-server/internal/oaedit/model_repository.go`

**Interfaces:**
- Consumes: Task 2 name/version patch services, Task 4 permission-aware registry, existing provider model lookup and `AgentRepository`.
- Produces these tools:

  Read bit `1`: `list_ai_personas`, `get_ai_persona`, `list_ai_works`, `get_ai_work`, `list_ai_rules`, `get_ai_rule`, `list_ai_skills`, `get_ai_skill`, `list_ai_agents`, `get_ai_agent`, `list_ai_providers`, `list_ai_models`.

  Write bit `2`: `upsert_ai_persona`, `upsert_ai_work`, `upsert_ai_rule`, `upsert_ai_skill`, `upsert_ai_agent`.

  Delete bit `4`: `delete_ai_persona`, `delete_ai_work`, `delete_ai_rule`, `delete_ai_skill`.

- [ ] **Step 1: Write failing tool tests**

  Test list/detail output excludes credentials and URLs, resource Upsert creates and updates by name, stale versions are rejected, omitted fields stay unchanged, explicit empty arrays are preserved, Agent Upsert resolves provider/model and prompt names, and delete rejects references. Use fake business ports for protocol tests and integration tests for SQL behavior.

- [ ] **Step 2: Implement resource read tools**

  Return resource metadata and full content by stable name. Include kind, name, current version, updated time, reference count and summary in lists. Details include complete content. Use string IDs only where existing responses expose IDs.

- [ ] **Step 3: Implement resource Upsert tools**

  Decode only required fields for the selected resource type. New resources require `name` and `content`. Existing resources require `name`, `expected_version` and at least one patch field. Call the shared `oaedit` operation with field-presence tracking and return the saved resource plus new version.

- [ ] **Step 4: Implement Agent read and Upsert tools**

  Read Agent list/detail with role, provider name, model, resource names, enabled state and version. The Upsert tool accepts `name`, optional `expected_version`, `role`, `provider_name`, `model`, `model_name`, `persona_name`, `work_name`, `rule_names`, `skill_names` and `enabled`. Resolve names in the business layer. Do not return API keys, endpoint URLs or pricing.

- [ ] **Step 5: Implement provider and model directory tools**

  Return only provider names, enabled/configured state where existing business data supports it, and upstream model IDs/display names. Never return encrypted keys, decrypted keys, base URLs or pricing data.

- [ ] **Step 6: Implement delete tools**

  Require `name` and `expected_version`, resolve by kind and name, call the shared reference-protected deletion service, and return success with null data. Do not register or implement an Agent delete tool.

- [ ] **Step 7: Add MCP audit transaction callbacks**

  For each successful write/delete, pass an audit callback into the `oaedit` transaction. If the call record insert fails, return an infrastructure error and roll back the configuration write. Ensure same-role replacement and any implicit Agent disable are part of the same audited transaction.

- [ ] **Step 8: Run focused verification**

  Run `go test ./internal/mcp ./internal/oaedit -run 'Test(AIConfig|MCP|Prompt|Agent)'` and the relevant integration tests. Expected result is PASS, including all permission combinations and no credential fields in any response.

- [ ] **Step 9: Commit Agent tools**

  ```bash
  git -C wx-component-pro-server add internal/mcp internal/oaedit
  git -C wx-component-pro-server commit -m "feat: add MCP tools for agent configuration"
  ```

---

## Task 6: Add admin Token page and frontend contract

**Files:**
- Modify: `wx-component-pro-admin/src/lib/types.ts`
- Modify: `wx-component-pro-admin/src/lib/queries.ts`
- Create: `wx-component-pro-admin/src/features/platform/MCPTokenPage.tsx`
- Create: `wx-component-pro-admin/src/features/platform/MCPTokenPage.test.tsx`
- Modify: `wx-component-pro-admin/src/app/router.tsx`
- Modify: `wx-component-pro-admin/src/app/AppShell.tsx`

**Interfaces:**
- Consumes: Server endpoints `/platform/mcp-tokens` and `/platform/mcp-tokens/:id/revoke`, existing `apiGet`, `apiPost`, `qk`, `Dialog`, `ErrorBanner`, `StatusPill`, `CopyButton`, `Mono` and desktop layout.
- Produces: Route `/platform/mcp-tokens`, navigation entry, typed hooks `useMCPTokens`, `useCreateMCPToken`, `useRevokeMCPToken`, and types with string IDs.

- [ ] **Step 1: Write failing frontend tests**

  Cover loading/error/list states, permission checkbox labels for read/write/delete, creation form validation, one-time secret display with copy affordance, list rows never displaying a secret, revoke confirmation Modal, revoke failure remaining visible, and query invalidation after create/revoke. Stub `fetch` only through the existing API layer.

- [ ] **Step 2: Add frontend types and query keys**

  Define `MCPToken`, `MCPTokenCreateInput`, `MCPTokenCreateResult`, and `MCPPermission` with string IDs, nullable times and numeric bitmask. Add `qk.mcpTokens` and hooks using `apiGet`, `apiPost`. Use `onSettled` invalidation for mutations.

- [ ] **Step 3: Implement the Token page**

  Add a desktop table whose first column is `序号`, then name, permission labels, status, expiry, created time and last used time. Add a centered create Modal with label, permission checkboxes and optional expiry. After successful creation, show the returned plaintext secret in a persistent result Modal with copy action and explicit one-time wording. Add a centered revoke confirmation Modal and inline/page-level errors.

- [ ] **Step 4: Register route and navigation**

  Add `/platform/mcp-tokens` under platform settings with the navigation label `Agent MCP`. The route remains behind `RequireSession`; the server enforces owner/admin access. Keep the issued secret out of persistent storage and the Query cache. Clear local dialog state and reset the mutation on dismissal. Preserve current navigation layout and theme tokens.

- [ ] **Step 5: Run focused frontend verification**

  From `wx-component-pro-admin`, run `npm run test -- --run src/features/platform/MCPTokenPage.test.tsx` and `npm run typecheck`. Expected result is PASS.

- [ ] **Step 6: Commit the frontend page**

  ```bash
  git -C wx-component-pro-admin add src/lib/types.ts src/lib/queries.ts src/features/platform/MCPTokenPage.tsx src/features/platform/MCPTokenPage.test.tsx src/app/router.tsx src/app/AppShell.tsx
  git -C wx-component-pro-admin commit -m "feat: add platform MCP token page"
  ```

---

## Task 7: Update code maps and parent submodule pointers

**Files:**
- Modify: `docs/code-map/server.md`
- Modify: `docs/code-map/admin.md`
- Modify: parent repository submodule entries `wx-component-pro-server` and `wx-component-pro-admin`

**Interfaces:**
- Consumes: Completed server and admin commits from Tasks 1–6.
- Produces: Navigation entries that point to existing MCP routes, Token routes, files, tools and admin page. Parent repository points to the exact committed submodule heads.

- [ ] **Step 1: Update the server map**

  Add `/mcp` as a Bearer-token Streamable HTTP endpoint, `/platform/mcp-tokens` management routes, MCP package files, Token/call tables and Agent name/version business interfaces. Keep the map limited to actual implemented paths and names.

- [ ] **Step 2: Update the admin map**

  Add `/platform/mcp-tokens`, `MCPTokenPage`, Token query hooks and types. Mention the one-time secret display and permission bit management only if present in code.

- [ ] **Step 3: Run map verification**

  Read `.claude/skills/code-map-update/SKILL.md`, apply its checks to the actual changes, and verify every newly listed file and route. Run `git diff --check` in the parent and both submodules.

- [ ] **Step 4: Sync parent pointers**

  From the parent repository, run `git add wx-component-pro-server wx-component-pro-admin docs/code-map/server.md docs/code-map/admin.md` and inspect the staged diff. Do not stage unrelated files. Commit with `chore:` and describe the submodule heads accurately. Push only if the corresponding submodule commits were pushed, which is not part of this plan.

---

## Task 8: Full verification and implementation review

**Files:**
- No new files. Inspect all files changed by Tasks 1–7.

**Interfaces:**
- Consumes: All implementation outputs and code-map entries.
- Produces: Verified local implementation report with any remaining limitations explicitly stated.

- [ ] **Step 1: Run server formatting and static checks**

  ```bash
  cd wx-component-pro-server
  gofmt -l .
  go vet ./...
  golangci-lint run
  go test ./...
  go test -tags integration ./...
  ```

  Expected result is no `gofmt` output and zero failures. If an unrelated existing file fails, record the exact file and keep the fix scoped.

- [ ] **Step 2: Run admin quality gates**

  ```bash
  cd wx-component-pro-admin
  nvm use
  npm run typecheck
  npm run lint
  npm run test
  npm run build
  ```

  Expected result is four successful commands.

- [ ] **Step 3: Run workspace consistency checks**

  ```bash
  cd /Users/qiuxs/codes/wx-component-pro-workspace
  git diff --check
  git status --short
  git submodule status
  ```

  Confirm the parent points to the intended committed submodule heads and no unrelated files were staged.

- [ ] **Step 4: Review security and behavior boundaries**

  Verify manually from tests and diff that MCP never returns API keys, provider URLs, pricing secrets, Git metadata or prompt bodies in call logs. Verify no MCP route is reachable without Bearer authentication, no tool bypasses the permission map, and no Agent delete tool exists.

- [ ] **Step 5: Run code review before completion**

  Use the project code-review workflow on the completed diff. Fix confirmed correctness findings, rerun the affected checks, and update the parent pointer only after the submodule fixes are committed.

- [ ] **Step 6: Report completion accurately**

  Report server and admin commits, parent pointer commit, verification commands and any blocked external validation. Do not claim production deployment, database migration execution or MCP Token issuance unless those actions were actually performed.
