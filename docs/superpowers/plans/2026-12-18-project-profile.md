# 项目档案与个人 MCP Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 工作台与 MCP 共用六项档案，写作助手在获得整项目授权后自动取用。

**Architecture:** 在 workspace_project 新增可空 JSON 列，复用项目版本。独立读写接口与 MCP 走同一服务，聊天时按授权加载。

**Tech Stack:** Go、Gin、database/sql、MySQL 8、React 19、Ant Design 6

**Spec:** [项目档案与个人 MCP](../specs/2026-12-18-project-profile-design.md)

## Global Constraints

- 在当前工作树和分支执行。开始前检查父仓和目标子仓状态。独立验收每项，按任务明确路径提交时同步父仓指针，未经要求不推送。
- S 表示 wx-component-pro-server，C 表示 wx-component-pro-console。六个字段按设计文档命名，均为可选纯文本。ID 在 JSON 中为字符串，版本为正整数。所有模型指令与工具自然语言说明只读数据库，由管理端编辑。

## Review Focus

- 旧项目空档案可读，清空字段与省略字段语义分离。
- 两个入口并发修改同一项目只允许一个版本成功。
- 可写令牌遇到成员撤权后立即失效。
- 混合整项目和局部引用时档案不跨项目泄露。
- 修改档案后的反问恢复不能继续发送旧的越权资料。

---

### Task 1: 存储和工作台接口

**Files:** S `sqls/develop/develop.sql`，新增 `internal/project/profile.go`、`internal/project/profile_test.go`、`internal/userapi/project_profile_integration_test.go`，修改 `internal/project/project_integration_test.go`、`internal/userapi/projects.go`。

**Interfaces:** `Store.ReadProfile(ctx, actor, pid) (Profile, error)`、`Store.UpdateProfile(ctx, actor, pid, version, changes) (int, error)`。`Profile` 对外平铺 project_id、version 和六个字符串，changes 为仅含实际提交键的 `map[string]string`。`GET /api/v1/tenants/:tid/projects/:pid/profile` 返回档案，`PUT` 请求体为 version 和变更字段，成功返回 project_id、version。

- [x] 写旧项目、空字符串、空更新、未知键、null、无权访问、成员撤权、并发版本和基本信息互不覆盖的测试。跑 `go test -tags integration ./internal/project ./internal/userapi -run Profile` 确认失败，使用隔离测试库。
- [x] 按既有增量 SQL 约定增加 `workspace_project.profile JSON NULL`。空值按空档案处理，列表不查正文。原始 JSON 解析时校验键、类型和必填参数，避免 null 被转换为空字符串。
- [x] 读取校验项目读权限。更新在同一事务内按现有锁顺序校验成员、读写权限、项目分配及空间，合并指定字段，用项目 ID、空间和版本条件更新并递增 version、刷新 updated_at。零匹配行返回 ErrConflict，调用现有 AuditWrite 后提交。
- [x] 在 registerProjects 注册两个路由，沿用 projectResult、oplog 与同源限制。只记项目和合法变更键。复测，核对 409、超长请求限制、跨空间拒绝与基本资料保存不清空档案。

- [x] 按每项 4000 个 Unicode 码点测试边界和超限，MCP 超限返回 INVALID_ARGUMENTS。仅关联微信账号无项目权限时拒绝读取。用两个独立入口实测同一旧版本只允许一次更新。

### Task 2: 个人 MCP 与配置基线

**Files:** S `internal/projectmcp/{server,server_test,server_integration_test}.go`、`sqls/develop/develop.sql`，父仓新增 `docs/ai-agents/tools/project_{read,update}_project_profile.md`，更新 `docs/integration.md`。

**Interfaces:** 复用 Task 1 的读写方法及同一字段白名单。按设计注册 `read_project_profile` 和 `update_project_profile`。仅写工具要求 version，参数在顶层，拒绝 null 和未知字段。

- [x] 跑 `go test -tags integration ./internal/projectmcp -run Profile` 验证新增用例先失败。覆盖工具可见性、令牌项目范围、失效、读后局部更新、清空、跨端版本冲突、非法输入与事务内审计失败回滚。
- [x] 按 `docs/ai-agents/workflow.md` 补工具 Markdown 和 project_mcp 种子，使用未占用的预留 ID，升级保留管理员正文。验证缺配置时提示补齐，修改管理端正文后新连接生效。
- [x] 扩展现有 tools、parse、call 和 handler。沿用令牌范围校验，审计归属实际用户，记录令牌 ID、名称和变更键，过滤正文。保持原有项目列表和文件工具不变。
- [x] 复测并用 `WXCP_WORKSPACE_ROOT="$PWD/.." go test -tags 'acceptance integration' ./internal/oaedit -run TestDocumentBaseline` 核对基线。补接入示例，明确先读取再提交版本。

- [x] 读取成功及读写失败均走现有 handler 的 logs.Append 路径，测试读审计记录、错误时不返回内容和日志脱敏。写入时按请求复制 Store，在 AuditWrite 闭包捕获现有 rec（含来源、用户、令牌 ID 和名称）和变更键，UpdateProfile 用当前事务执行该回调。验证两个令牌同时写入时审计归属正确。

### Task 3: 工作台档案页签

**Files:** C `src/lib/projects.ts`、`src/pages/projects/{Projects.tsx,projects.css,projects.test.tsx}`，新增 `src/pages/projects/ProjectProfile.tsx`。

**Interfaces:** `ProjectProfile` 对应 Task 1 返回值。`ProjectProfileTab` 接受 tid、pid、editable 和 onSaved。通过现有 api 客户端 GET 与 PUT，详情默认资料库，`?tab=profile` 打开档案。

- [x] 用 `npm test -- src/pages/projects/projects.test.tsx` 验证先失败。覆盖字符串大 ID、六项两列、只读、取消、清空、错误保留、版本冲突和项目切换。
- [x] 实现按需读取、完成计数和居中编辑。仅发送变更键。失败保留内容，冲突提示重新读取核对，禁止无提示覆盖。切换项目时清除旧弹窗和旧请求，保存后刷新档案和项目列表版本。
- [x] 与桌面改版一起执行时，先完成其 Task 2 再接共享刷新。显示单项字数，未修改禁用提交。基本信息、图标或分配保存后刷新档案版本，不能覆盖未提交草稿。复测并验证与 Task 2 交替编辑。生产界面不包含原型的模拟工具和示例数据。

### Task 4: 写作助手与交付

撤销引用时清除该范围旧轮的原始查阅结果、附件预览和档案，后续组装不得复用。保留已交付正文及用户可见回复。测试断言后续模型请求中找不到已撤销范围的原始资料和工具结果。

**Files:** S `internal/userapi/{assistant_files,assistant,assistant_test,assistant_integration_test}.go`、`internal/oaedit/{assistant,assistant_test}.go`。同步 `docs/ai-agents/fragments/assistant_files.md` 和 S 增量种子中的字段含义及资料指令隔离说明。升级仅更新仍为旧基线的正文，保留管理员自定义配置并提示检查。

**Interfaces:** `oaedit.Material` 新增 `Profile map[string]string`，JSON 名为 `profile,omitempty`。只在 `assistantSession.references` 的项目根引用分支填充非空项。继续使用 references、Recheck、Validate 与现有授权申请流程。

- [x] 用 `go test -tags integration ./internal/oaedit ./internal/userapi -run 'Assistant|Profile'` 验证模拟模型输入先失败。覆盖局部、跨项目、授权撤销与恢复、档案内指令、空档案、超限和更新后新任务。
- [x] 每个新请求和反问恢复从当前授权重新组装 references，根项目各读一次，保留原有描述。只在本次 Materials 带结构化档案，不写入消息历史、反问缓存或草稿。新请求已撤销整项目、保留单文件时只带该文件继续。每轮调用前 Recheck 复核全部保留结果，执行中发现权限被收回或恢复时旧任务授权不匹配则停止本次旧任务，不向模型重发越权资料。验证后续用剩余有效引用可继续。按现有 Validate 的 32768 码点总预算测试边界。复跑模拟测试并检查写作助手不暴露写工具。
- [ ] S 执行 `gofmt -l .`、`go vet ./...`、`golangci-lint run`、`go test ./...` 和上述集成用例。C 执行 `npm run typecheck && npm run lint && npm test && npm run build`。核验集成测试确实执行，报告跳过项。按 code-map-update 更新父仓地图和能力清单。

## 执行记录

隔离 MySQL 上四个相关包的集成测试及 Agent 配置基线验收通过，包含 HTTP 与 MCP 交替写入、撤权和审计。服务端单元测试、格式、vet、相关包及新增代码的 lint 通过。全仓 lint 在未改动的 internal/officialcontent 异步图片模块仍有 1 项 staticcheck 和 8 项 unused。控制台四项检查通过。
