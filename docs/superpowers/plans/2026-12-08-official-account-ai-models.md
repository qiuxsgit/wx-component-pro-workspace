# 公众号 AI 模型配置实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans or superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 上线「平台设置 → AI 模型」，支持管理连接配置、输入输出成本、加价倍率和公众号当前模型。配置保存或切换后供新任务使用。

**Architecture:** 在现有 `oaedit` 域增加模型存储和运行时选择，复用 `secretbox.Box` 与现有 SSE 模型客户端。每次公众号 AI 请求只解析一个生效模型，草稿各阶段沿用它。计价字段供后续按 Token 结算使用，此任务交付模型配置和实际切换。

**Tech Stack:** Go、Gin、Redis idgen、MySQL、React、TanStack Query。

## 全局约束

- 复用确认过的[管理端设计](../specs/2026-12-08-admin-ai-model-pricing-workspace-credits-design.md)。保持当前 develop 工作树，相关子模块提交后同步父仓指针。本次补齐后部署测试环境。
- 金额单位为人民币元 / 百万 Token，输入输出价格允许显式零值，模型倍率不少于 1。字符串 API、DECIMAL 持久化。当前可用模型从服务端返回。
- 环境变量的旧模型作为兼容配置，在后台首次选定模型前继续运行。生效模型读取出错时返回暂不可用。

## 任务 1 · 模型存储、凭据和管理接口

涉及服务端 `sqls/develop/develop.sql`、新增 `internal/oaedit/model_repository.go`、`internal/oaedit/model_endpoint.go`、新增 `internal/adminapi/official_ai_models.go` 和调整 `internal/adminapi/api.go`。数据库建表和单行初始绑定支持流水线重放。

- [x] 针对先读旧模型、保存多个不同价格模型、切换、保持旧客户端、旧密钥留空续用、改地址重输密钥、明文未落库和倍率下限先做 MySQL 集成测试。为允许的 URL 和公网出站限制写快速测试。
- [x] 新建 `oa_model(id,name,endpoint,model,key_enc,input_cost,output_cost,markup)`，成本及倍率 `DECIMAL(18,8)`。以十进制字符串保存，拒绝空串、指数、负数、非数字、超过十位整数或八位小数以及小于 1 的倍率。新建 `oa_model_selection(id,model_id)`，种子 ID 为 -1，尚未选择时模型 ID 为 NULL。迁移用条件插入保留当前选择。编辑及切换事务先锁模型行，确认连接配置、密钥和价格齐全。连接地址变化要提供新密钥，原地址可以留空沿用，密钥复用 AES-256-GCM。读取响应只含 `key_configured`。
- [x] 表单提交并保存完整的 OpenAI 兼容 Chat Completions URL。拒绝用户信息、参数或片段。仅与现有部署明确配置的 `OFFICIAL_AI_ENDPOINT` 协议、主机、端口均相同的接口可使用内网或 HTTP，余下必须走公网 HTTPS。复用现有租户下推的 IP 判定逻辑，公网连接在保存、切换时验证 DNS 结果并在实际拨号时再次验证，拒绝私网、共享地址和特殊地址。公网关闭环境代理，所有模型连接禁止重定向。TLS 继续校验原始域名。
- [x] 注册 `GET /platform/ai-models`、`POST /platform/ai-models`、`PUT /platform/ai-models/:id`、`PUT /platform/ai-models/active`。沿用 Agent 页面对应的 owner/admin 权限。列表输出 `{items,active_id,current_model}`，ID 字符串。录入字段为 `name,endpoint,model,api_key,input_cost,output_cost,markup`，切换字段为 `id`。修改审计只携带配置项 ID。

## 任务 2 · 接入公众号执行和管理端

涉及服务端 `cmd/server/{main,tenant_auth}.go`、`internal/userapi/{api,official_ai,official_content}.go`、`internal/adminapi/official_ai_prompts.go`，以及管理端 `src/app/{AppShell,router}.tsx`、`src/lib/{queries,types}.ts`、新增 `src/features/platform/AIModelsPage.tsx` 和其回归测试。

- [x] 工作台入口在权限校验后每次读取已选模型，创建当前任务的客户端。当前模型选择结果同时用于能力判断及 Agent 管理页的模型名称。做切换到新模型后无需重启的测试，并验证单个任务沿用启动时的客户端。
- [x] 页面路径 `/platform/ai-models`，表格显示当前状态、输入成本、输出成本和倍率。新增和编辑用居中弹窗，价格保留小数文本，实际计价单价用十进制整数缩放乘法预览，最多显示 16 位小数并去除其余尾零。密钥空白沿用提示、错误留在弹窗、切换前确认。Agent 页提供通向 AI 模型页的链接。
- [x] 管理端测试新增字段、密钥输入不回显、两档倍率和价格预览、当前模型切换刷新。运行管理端 typecheck、lint、test、build，服务端 gofmt、go vet、golangci-lint、go test 及 MySQL 集成用例。核对迁移重跑保留现有模型和当前选择。
- [x] 本地浏览器验收管理界面，更新服务端和管理端代码地图。测试部署先让服务端迁移并完成滚动更新，再部署管理端。

## 评审与验证

Claude 复审确认出站地址、密钥保护、十进制精度与选择完整性均无阻塞。独立代码评审核对模型切换和迁移重放，已修正无效密钥的表单错误映射。验证使用本地 MySQL、模拟管理员会话和示例上游。
