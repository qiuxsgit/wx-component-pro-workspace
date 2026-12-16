# ToAPIs Async Image Generation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让公众号 AI 成稿和手动配图共用本地图片任务，接入 ToAPIs 异步生图，通过 Webhook 和 ops 补偿交付 GFS 图片，在工作台原位置显示。

**Architecture:** `official_image_job` 保持不变；公共请求、输入、尝试及 ToAPIs 专属信息分表。ToAPIs 适配器只负责协议；持久化回调收件箱和主动查询共用结果处理，工作台只读本地状态。先交付可独立验收的手动生图，再接 Agent 和占位，最后验证部署。

**Tech Stack:** Go 1.25.7、Gin、MySQL 8、`database/sql`、Redis idgen、AES-256-GCM、GFS；管理端 Node 20.19.4 / React 19 / TanStack Query；工作台 Node 24 / React 19 / Tiptap / Vitest；Nginx。

## Global Constraints

- 设计基线：[ToAPIs 异步图片生成](../specs/2026-12-11-toapis-async-image-generation-design.md)。本计划不授权实施、提交、推送、部署或实际发起计费请求。
- 执行阶段也使用当前分支与工作树，先检查父仓及三个子仓 `git status --short`。不恢复或混入并行改动。每步的提交检查点仅在获得明确授权后执行；遵守子模块指针同步规则。
- DDL 只追加至 `sqls/develop/develop.sql`，可重跑。`BIGINT` 有符号，由 Redis idgen 取号；无外键、无 `AUTO_INCREMENT`、无 `ON DUPLICATE KEY UPDATE`。并发写用行锁或必增版本的条件更新。
- 数据库 ID 在 JSON 和 TypeScript 中为字符串；不把 API Key、Webhook 密钥、签名、上游媒体 URL 或上游错误原文暴露给浏览器或日志。
- 平台域名支持 HTTP/HTTPS，不写死部署域名。只有有效 HTTPS 平台域名和已配置签名密钥时才发送 ToAPIs `callback_url`；其他情形靠 ops。保留普通 OpenAI Images 和 Seedream 的既有行为。
- 不引入视频、自动故障转移、自动重提不确定的 POST 或通用 Agent 工具框架。公网回调不得触发未绑定任务的任何业务副作用。
- 所有测试使用 fake 或本地隔离设施；真实 ToAPIs 调用单独批准。计划不声称密钥或路由已经部署。

---

## 文件地图

下文用 `S/`、`A/`、`C/` 分别表示仓库相对路径 `wx-component-pro-server/`、`wx-component-pro-admin/`、`wx-component-pro-console/`；测试命令从对应子仓根执行。

| 交付 | 文件 | 职责 |
|---|---|---|
| 设置 | `S/internal/platformsetting/kv.go`、`S/internal/platformsetting/platform_origin.go`、`S/internal/oaedit/provider_repository.go`、`S/internal/adminapi/ai_agents.go`、`S/sqls/develop/develop.sql` | 运营 KV、平台类型、密钥生命周期、审计、迁移 |
| 管理端 | `A/src/lib/types.ts`、`A/src/features/platform/{AIProvidersPage.tsx,SystemSettingsPage.tsx,settingsSchema.ts}` | 平台域名及提供商配置，不增加路由 |
| 协议 | 新 `S/internal/oaedit/toapis_image.go`、`S/internal/oaedit/image_model.go` | 提交、查询、计费回执、图片获取、模型快照 |
| 任务与结算 | 新 `S/internal/officialcontent/{image_async_store.go,image_async.go,image_result.go,image_reconcile.go}`；更新 `S/internal/officialcontent/{image_job.go,draft_asset.go}`、`S/internal/aicredit/{image.go,repository.go}` | 任务事务、租约、结果归一、GFS、冻结与结算 |
| HTTP | 新 `S/internal/toapiswebhook/{verify.go,handler.go}`、`S/internal/opsapi/official_images.go`；更新 `S/internal/{opsapi/api.go,router/router.go,userapi/api.go,userapi/official_images.go}`、`S/cmd/server/{main.go,userapi.go}` | Webhook、ops、依赖装配、现有任务接口 |
| Agent | `S/internal/oaedit/{model.go,compose.go,prompts.go}`、`S/internal/userapi/official_ai.go` | 有界配图意图、预授权、SSE 事件 |
| 正文占位 | `C/src/lib/{officialAi.ts,officialContent.ts}`、`C/src/pages/officialContent/{AiWriting.tsx,DraftEditor.tsx,useAiEditing.ts,RichText.tsx,imageJob.ts,ImageGeneration.tsx,content.css}`；新 `C/src/pages/officialContent/{imagePlaceholder.ts,useImageJobPolling.ts}`；`S/internal/officialcontent/{platform_html.go,draft_push.go}` | 事件解析、占位往返、轮询、保护推送 |
| 部署 | `A/docker/nginx.conf.template`、`A/README.md`、`docs/deployment.md`、`docs/code-map/{server,admin,console}.md`、`docs/capability-inventory.md` | 仅公开指定回调路径，记录真实交付和测试结果 |

## Task 1: 平台域名与 ToAPIs 密钥配置

**Files:** `S/sqls/develop/develop.sql`、`S/internal/platformsetting/{kv.go,platform_origin.go,platform_origin_test.go}`、`S/internal/oaedit/{provider_repository.go,provider_repository_test.go}`、`S/internal/adminapi/ai_agents.go`、`A/src/lib/types.ts`、`A/src/features/platform/{AIProvidersPage.tsx,AIProvidersPage.test.tsx,SystemSettingsPage.tsx,settingsSchema.ts,settingsSchema.test.ts}`。

**Interfaces:** `(*platformsetting.Repository).PlatformBaseURL(context.Context) (string,error)`；`platformsetting.ToAPIsCallbackURL(origin string, webhookConfigured bool) string`；提供商输入新增 `platform?: '' | 'toapis'`、`webhook_secret?: string`、`clear_webhook_secret?: boolean`；响应新增 `platform`、`webhook_secret_configured`。旧客户端省略 `platform` 时保留当前值。

- [ ] **RED:** 添加表驱动测试：`http://example.com/ → http://example.com`、`https://example.com → https://example.com`、空值清除；拒绝路径、用户信息、查询、片段、非法端口、非公网地址。用可注入的 DNS resolver 测试公网/私网结果，不查真实 DNS。提供商测试断言在新增、留空保留、轮换、清除、切回普通平台后密钥状态正确；序列化响应不得含原值、旧值或密文。运行 `go test ./internal/platformsetting ./internal/oaedit -run 'PlatformOrigin|WebhookSecret'`，预期缺实现或断言失败。
- [ ] **迁移与读取:** 按现有 `system_config` KV 约定预置 `platform_base_url`（`singleton IS NULL`，由未占用的负 ID 预置，`INSERT ... SELECT ... WHERE NOT EXISTS`，不得覆盖已配置值）；切勿写入服务商行或兼容额度 API。`UpdateSetting` 在开事务前完成 DNS 检查。追加独立 DDL：

```sql
ALTER TABLE oa_ai_provider ADD COLUMN platform VARCHAR(24) NOT NULL DEFAULT '';
ALTER TABLE oa_ai_provider ADD COLUMN webhook_secret_enc TEXT NULL;
ALTER TABLE oa_ai_provider ADD COLUMN webhook_previous_secret_enc TEXT NULL;
ALTER TABLE oa_ai_provider ADD COLUMN webhook_previous_until DATETIME(3) NULL;
```

- [ ] **保存语义:** 在现有 `aiWrite` 锁内读取当前值；新密钥用 `Box.Seal`，轮换保留上一把 24 小时；清除或切回普通平台时同时清当前和上一把；拒绝同时清除与替换。验签使用控制台提供的字符串原字节，不自行 hex 解码密钥。管理端审计仅记录提供商 ID、平台和配置动作。回调路径单一常量：

```go
const ToAPIsCallbackPath = "/callback/toapis"

func ToAPIsCallbackURL(origin string, webhookConfigured bool) string {
    if !webhookConfigured || !strings.HasPrefix(origin, "https://") {
        return ""
    }
    return origin + ToAPIsCallbackPath // origin 已按系统设置规范化
}
```

- [ ] **界面及验证:** 用居中表单新增平台选择与 password 字段；保留与清除分别编码，不回显。`SystemSettingsPage` 复用现有入口，说明 HTTP 可配置、ToAPIs 回调只认 HTTPS；以服务端为最终校验。管理端用 stub fetch 断言新增和清除两种请求、回显为空、失败提示不消失。运行 `go test ./internal/platformsetting ./internal/oaedit ./internal/adminapi`、`npm run test -- src/features/platform/AIProvidersPage.test.tsx src/features/platform/settingsSchema.test.ts`、`npm run typecheck`，预期通过。授权提交检查点：`feat: configure ToAPIs providers and platform origin`。

## Task 2: ToAPIs 协议适配和结果下载

**Files:** 新 `S/internal/oaedit/{toapis_image.go,toapis_image_test.go}`；更新 `S/internal/oaedit/image_model.go`。

**Interfaces:** `(*ToAPIsImageClient).Submit(ctx context.Context, in ToAPIsImageRequest) (ToAPIsImageTask,error)`、`Query(ctx context.Context, taskID string) (ToAPIsImageTask,error)`、`Download(ctx context.Context, resultURL string) ([]byte,error)`。`SelectedImageModel` 增加 `Platform`、`BaseURL`、`WebhookConfigured`，只内部使用。提交错误区分明确拒绝与上游可能已接受。

- [ ] **RED:** `httptest` 检验 `POST /v1/images/generations` 与 `GET /v1/images/generations/{id}`、Bearer 仅随 API 调用、无重定向、响应体大小限制。核心提交响应固定为 `{"id":"tsk_img_test","object":"generation.task","status":"pending","model":"gpt-image-2","created_at":1796972559}`；查询完成 fixture 使用 `result.data[0].url`、`billing:{"status":"settled","credits":"3","cost_usd":"0.015"}`、`usage:{"charge_type":"per_request","requests":1}`。运行 `go test ./internal/oaedit -run ToAPIsImage`，预期失败。
- [ ] **实现协议:** 发送 `model`、`prompt`、`n:1`，仅当服务端计算出有效 HTTPS 回调地址时加入 `callback_url`，不用同步接口的 `size` 或 `output_format`。任务 ID 限定为 1–128 个 ASCII 字母、数字、下划线或连字符；查询时复核响应 ID 等于请求 ID，映射 `pending/running/completed/failed/expired`；不把未知状态当终态。对明确拒绝的结构化 4xx 记录安全错误分类；网络错误、5xx、无有效任务 ID 的 2xx 视为提交结果不明，不自动重发。

```go
type ToAPIsImageRequest struct {
    Model string `json:"model"`
    Prompt string `json:"prompt"`
    N int `json:"n"`
    CallbackURL string `json:"callback_url,omitempty"`
}
type ToAPIsImageTask struct {
    ID, Model, State, ResultURL, ErrorCode string
    BillingStatus, Credits, CostUSD string
    Usage json.RawMessage
    CreatedAt, FinishedAt, CompletedAt, ExpiresAt int64
}
```

- [ ] **上游契约门槛:** 当前实测只确认默认一张图的按次请求。执行时先从公开图片提交文档核对参考图入参、支持的模型、规格字段和 1K/2K/4K 取值，用官方结构做脱敏 fixture，再增加对应类型和序列化断言。只接受工作台提交并经服务端授权校验的草稿资产 ID，由服务端按上游已证实的格式转送，不接收任意参考图 URL。未确认的规格或参考图能力明确拒绝且不冻结点数、不发请求；不得默默忽略。无真实协议证据时交付默认单张，并将附加规格和参考图转送标为未验收，不猜字段。
- [ ] **实现下载及验证:** 结果走独立、无凭据的公网 HTTPS 客户端，限制 10 MiB + 1 字节判定、关闭重定向、复用 `publicnetwork.CheckSocket` 检查实际目标，拒绝 URL userinfo/fragment/非公网目标；格式和像素用草稿资产校验。测试 URL 只用本地 fake transport，不放宽生产策略。运行 `go test ./internal/oaedit -run 'ToAPIsImage|ImageGeneration'`，预期 ToAPIs 和同步回归均通过。授权提交检查点：`feat: add ToAPIs asynchronous image protocol`。

## Task 3: 本地任务事务与共享结算

**Files:** `S/sqls/develop/develop.sql`；新 `S/internal/officialcontent/{image_async_store.go,image_async.go,image_result.go,image_async_integration_test.go}`；更新 `S/internal/officialcontent/{image_job.go,draft_asset.go}`、`S/internal/aicredit/{image.go,repository.go}`、`S/internal/userapi/{api.go,official_images.go}`。

**Interfaces:** `(*ImageJobs).Start/Get/List/Quote` 对外签名不变；新增 `(*ImageJobs).ApplyToAPIsResult(ctx context.Context, attemptID int64, task oaedit.ToAPIsImageTask) error`；异步冻结提供 `(*aicredit.Service).BeginImageWith(ctx context.Context, in ImageBegin, write func(*sql.Tx, Entry) error) (Entry,error)`，冻结关闭也必须在事务内调用 `write`。现有同步调用以原接口接入同一种结果持久化过程。

- [ ] **RED:** 用隔离 MySQL 与 ToAPIs fake 从手动 `Start` 起测：提交回调在 fake POST 内查询数据库，断言主任务、请求、输入、attempt 和 ToAPIs 行已存在，`task_id IS NULL`；重复 `request_id` 只发一次 POST；插入扩展失败没有冻结；超时后未重发；Webhook 与查询并发只建立一个资产和完成一笔结算。运行 `go test -tags integration ./internal/officialcontent -run 'TestAsyncImage'`，预期失败。
- [ ] **DDL:** 逐表创建 `official_image_job_request`（`image_job_id` 唯一，存 prompt/尺寸/质量；另保存 Agent `run_key` 与锚点）、`official_image_job_input`（`(image_job_id,sort_order)` 唯一，存 `asset_id`）、`official_image_job_attempt`（存 provider/model 快照、Base URL、`BINARY(32)` Key 摘要、租约版本/到期、轮询字段；可空 `active_job_id` 唯一，另建 `(platform,status,next_poll_at,id)` 索引）、`official_image_job_toapis`（`attempt_id` 唯一，`task_id` 可 NULL 且唯一，存回调 URL、状态、结果 URL、账单、用量及 ToAPIs 时间）。使用大小写敏感的外部 ID 列；金额保留十进制字符串，时间遵守设计。不为这些供应商字段修改主表。
- [ ] **创建与提交:** 先从现有内容权限和保存的草稿读取受信 scope；按序校验输入资产（数量与格式使用 Task 2 已核实的限制）；指纹纳入输入顺序和规格。作用域唯一请求键命中时复用同一任务；相同键不同指纹返回冲突。抽取 wallet 事务允许同事务执行 `write`，勿在闭包里调用会自行提交的 `BeginImage`。持久化 `pending` 后才发送 POST，使用带时限且脱离 SSE取消的提交上下文，随后短事务写回 `task_id` 与 `submitted`。明确拒绝释放冻结；结果不明标记 `unknown`，保留核对信息，不执行第二次 POST。

```go
entry, err := credits.BeginImageWith(ctx, begin, func(tx *sql.Tx, entry aicredit.Entry) error {
    return store.insertAsyncImage(ctx, tx, job, request, inputs, attempt, toapis, entry)
})
// insertAsyncImage 按主任务、请求、输入、attempt、ToAPIs 顺序写；提交事务之前不发网络请求。
```

- [ ] **完成与计费:** 使用带版本的短期租约；先保存终态证据，提交事务后下载和上传 GFS；再在短事务内验证租约版本，原子写资产行及 `running → settling`。钱包结算按现有流水 ID 幂等，最后推进任务与 attempt；重复或过期租约不可再次关联资产或扣点。外部 GFS 对象写入遇进程崩溃不承诺恰好一次；保留已持久化的对象回执供重试，允许未关联的孤立对象，不重复建立业务资产。资产写入前复核持久化 scope 的当前归属，不读 webhook 声称的租户。
- [ ] **按次结算与回归:** 对 ToAPIs 固定单张使用图片按张的已确认价格快照：仅 `settled` + `per_request` + `requests=1` 或 `per_image` + `results=1` 且资产交付时，归一成一张；平台客户点数仍按原报价规则，保存 `cost_usd` / Credits 供审计，不把美元当人民币，不估造 Token。`refunded` 明确释放；没有账单/待结算或回执矛盾进入核对，不能把空用量按零结算。增长期 deadline 与同步任务超时分开；异步任务不走 `Get` 的同步超时退款分支，确保钱包过期也遵循异步核对规则。用假时钟测试晚到回执、失败退款、GFS 暂时失败后重入、计费关仍落用量。运行 `go test ./internal/officialcontent ./internal/aicredit ./internal/userapi` 和 `go test -tags integration ./internal/officialcontent ./internal/aicredit -run 'AsyncImage|ImageJob|ImageCredit'`，均预期通过。授权提交检查点：`feat: persist and settle asynchronous image jobs`。

## Task 4: Webhook 收件与 ops 补偿

**Files:** 新 `S/internal/toapiswebhook/{verify.go,handler.go,handler_test.go}`、`S/internal/officialcontent/{image_reconcile.go,image_reconcile_integration_test.go}`、`S/internal/opsapi/official_images.go`；更新 `S/sqls/develop/develop.sql`、`S/internal/opsapi/{api.go,api_test.go}`、`S/internal/router/{router.go,router_test.go}`、`S/cmd/server/{main.go,userapi.go}`。

**Interfaces:** `toapiswebhook.New(deps Deps) http.Handler`，`ImageJobs.Reconcile(ctx context.Context, limit int) (ImageReconcileStats,error)`；`POST /callback/toapis` 实际 HTTP 状态码；`POST /ops/official-image-jobs/reconcile` 复用标准信封及 `X-Ops-Token`。

- [ ] **RED:** 固定时钟和本地 HMAC fixture，覆盖原始空白、篡改 body、超过 ±300 秒、旧密钥仍有效、新旧双签、头和体事件 ID 不一致、真实 HTTP 状态。用并行本地测试模拟事件早于 task ID 写回、数据库提交失败导致重投、已确认事件重投、回调与 ops 并发。运行 `go test ./internal/toapiswebhook ./internal/router ./internal/opsapi -run 'ToAPIs|ImageReconcile'`，预期失败。
- [ ] **验签与接收:** 读原始 body（上限 256 KiB），只从受限 JSON 提取关联信息；事件 ID 必须与头一致。已知任务只验其提供商密钥，且本次任务回调已启用；未知任务与 `endpoint.test` 才尝试已配置的 ToAPIs 提供商密钥。拒绝非唯一的未知任务提供商匹配；不依据未验签字段更新业务。签名匹配核查如下：

```go
mac := hmac.New(sha256.New, []byte(secret))
_, _ = io.WriteString(mac, eventID+"."+timestamp+".") // hash 写入不返回错误
_, _ = mac.Write(rawBody)
received, err := hex.DecodeString(v1Value)
valid := err == nil && hmac.Equal(mac.Sum(nil), received)
```

- [ ] **收件箱:** 新建 `official_image_job_webhook_event`，`(platform,event_id)` 唯一，存已验证的 `provider_id`、task ID、原始快照及处理状态，为未处理记录建立可扫描索引。仅当事件或副作用前的持久化受理已提交才返回 `204`；重复已收件不再创建事件。处理未完成则重用既有收件箱记录，不因去重跳过失败重试。提前到达的有效回调留在待关联队列；按 provider + task ID 匹配后消费，无法匹配不得创建本地任务。`endpoint.test` 落库后不进入业务处理。无效签名 `401`、无效结构 `400`、过大 `413`、持久化异常 `5xx`。已受理事件使用短时限即时尝试处理，重活交给可恢复的 ops，不让 ToAPIs 等待下载。
- [ ] **Ops:** `limit` 必填、整数 1–100；响应 `processed/succeeded/failed/pending/skipped`。以到期时间扫描和短租约领任务；先恢复已落库事件及已确认未交付结果，再查询到期已提交任务；`pending` 缺上游 ID 超时进 `unknown`，不重提。首次查询不早于提交后 60 秒，暂时失败用 60/120/240/300 秒退避并遵守上游 `Retry-After`；每次处理受请求和批次预算约束。设备重启后租约过期可领回。核对 API Base URL 和 Key 摘要，发生变更且无法用原配置安全查询时进入人工核对，不把新密钥发往旧地址。没有 Webhook 也走这一入口。没有 `OPS_TOKEN` 不注册 `/ops`，且不给纯轮询方式开放新任务；不启动独立定时 goroutine。
- [ ] **接线与验证:** 在 `cmd/server` 让工作台、Webhook、ops 共用同一 `ImageJobs` 实例；回调不接微信 `/wx` 或管理端 Cookie 链。用 fake 验证 204 丢失后的重复回调、Webhook 禁用时的纯查询、超时或 429 后恢复，以及 ops 鉴权失败不访问任务库。运行 `go test ./internal/toapiswebhook ./internal/router ./internal/opsapi ./cmd/server` 和 `go test -tags integration ./internal/officialcontent -run 'ImageReconcile|AsyncImage'`，均预期通过。授权提交检查点：`feat: deliver ToAPIs webhook and image job reconciliation`。

## Task 5: Agent 请求图片与 SSE 契约

**Files:** `S/internal/oaedit/{model.go,compose.go,prompts.go,prompts_test.go}`、`S/internal/userapi/{official_ai.go,official_ai_test.go}`、`S/internal/officialcontent/{image_async.go,image_async_store.go}`。

**Interfaces:** 首期仅已保存平台稿的 `compose` 可选生一张正文图；输入 `image_generation:{draft_id,article_id,request_id,confirmed_points}`，ID 和点数是字符串。Agent 在已存在的首行 JSON 中可选返回 `image_request:{prompt,after_paragraph}`，段落序号从 1 开始；`image_hint` 仍仅是建议。其他操作、旧 SSE 客户端及 NDJSON 不启用。使用独立图片报价，文本结算不代扣未确认的图片费用。

- [ ] **RED:** 用 fake 聊天模型分片输出首行 JSON 和正文，验证没有显式同意、无草稿权限、提示词超长、锚点越界、报价变化时均不提交图片；有效意图只调用一次 `Start`；创建失败仍输出正文、布局和 `done`，不发致命 `error`。运行 `go test ./internal/oaedit ./internal/userapi -run 'ComposeImage|OfficialAIImage'`，预期失败。
- [ ] **实现:** `oaedit` 只解析意图，`userapi` 以经验证的草稿和权限建立任务，模型不能选择租户、任意 URL、供应商或成本。`compose` 只在正文非空、段落边界和布局已确认后发出内部图片意图；在服务端发送 `done` 前提交上游，不等生成完成。复用客户端 `request_id` 和 `X-AI-Run-ID` 标识恢复范围，持久化 run、锚点及篇目；单次运行最多一个任务，只在 ToAPIs 配置就绪时支持自动插图。专用非致命错误 `image_job_error` 修正文档中的“普通 `error` 仍继续”矛盾，普通错误现有客户端会立即终止，不能复用。

```json
{"type":"image_job","stage":"image","image_job_id":"9007199254740993","article_id":"article-1","purpose":"body","status":"running","position":2}
```

```json
{"type":"image_job_error","stage":"image","code":"image_unavailable","message":"配图未发起，正文不受影响。"}
```

- [ ] **恢复与验证:** 扩展现有任务列表可按同一草稿/篇目与 `run_id` 精确读取 Agent 任务，回传锚点；不泄露任何上游字段。不凭不相关的“最新任务”自动插图。断流前已提交的任务在受保护列表可查，包括成功终态；任务查询不调用 ToAPIs。响应仅对显式能力头 `X-AI-Image-Jobs: 1` 生效。运行 `go test ./internal/oaedit ./internal/userapi ./internal/officialcontent -run 'Compose|OfficialAI|ImageJob'`，预期图与文兼容用例通过。授权提交检查点：`feat: stream article image jobs from the writing agent`。

## Task 6: 工作台占位、轮询与发布保护

**Files:** `C/src/lib/{officialAi.ts,officialAi.test.ts,officialContent.ts}`；`C/src/pages/officialContent/{AiWriting.tsx,DraftEditor.tsx,useAiEditing.ts,RichText.tsx,imageJob.ts,ImageGeneration.tsx,content.css}`；新 `C/src/pages/officialContent/{imagePlaceholder.ts,imagePlaceholder.test.ts,useImageJobPolling.ts}`；`S/internal/officialcontent/{platform_html.go,draft_push.go,draft_push_test.go}`。

**Interfaces:** 占位是 Tiptap 原子块 `imageJobPlaceholder`，保存时只序列化 `<div data-image-job-id="9007199254740993"></div>`。成功替换为现有 `data-draft-asset` 图片节点；`pendingImageJob` 继续兼容 `queued` 并包含 `running`、`settling`。所有查询用 `api` 与 `draftAssetURL`。

- [ ] **RED:** 用 Vitest 验证示例 SSE，`image_job_error` 后仍收 `done`；在第二段后一张占位只插入一次、序列化重开能取回、成功只替换对应 ID、切篇后旧响应不写入新编辑器。使用假计时器验证前台 2 秒、隐藏 10 秒、终态停止和卸载取消。运行 `npm run test -- src/lib/officialAi.test.ts src/pages/officialContent/imagePlaceholder.test.ts`，预期失败。
- [ ] **实现 UI 与恢复:** 成稿弹窗增加默认不选中的「生成正文配图」，展示当前单张报价并由用户确认；仅有持久化草稿与篇目时可选。将运行 ID 按工作空间、公众号、草稿和篇目暂存，断流时精确查该次任务；若对应正文锚点不可恢复，不猜位置，展示任务让用户手动采用。收到事件后等成稿布局应用，再按最终段落位置插入；去重依据任务 ID。编辑器中的任务 ID 随草稿保存；页面重开从节点恢复。轮询失败显示常驻提示和刷新入口；生成失败保留节点，重新生成使用已有报价弹窗和新请求 ID，并绑定回原节点。自动替换尊重只读状态和编辑器生命周期，不因系统替换中断另一轮 AI 生成。

```ts
export function pendingImageJob(state?: ImageJob['state']): boolean {
  return state === 'queued' || state === 'running' || state === 'settling'
}
```

- [ ] **保存与推送:** 前后端 HTML 清理只接受约定的空占位、单一正整数属性，不加宽对任意 `data-*` 的允许范围；服务端保存时复核 ID 属于当前草稿及篇目。推送含未替换占位的文章时给出明确提示，用户可等待或移除占位，不把占位推给微信。已有同步图片弹窗和历史采用保持可用。运行 `npm run test -- src/lib/officialAi.test.ts src/pages/officialContent`、`npm run typecheck`、`go test ./internal/officialcontent -run 'Placeholder|DraftPush'`，预期通过。授权提交检查点：`feat: restore article image placeholders in the workspace`。

## Task 7: 部署说明与端到端验收

**Files:** `A/docker/nginx.conf.template`、`A/README.md`、`docs/deployment.md`、`docs/code-map/{server,admin,console}.md`、`docs/capability-inventory.md`。

**Interfaces:** 公网仅反代 `POST /callback/toapis`，`/ops/official-image-jobs/reconcile` 走受保护运维入口；应用注册与代理路径一致，不加真实域名。

- [ ] **代理与操作说明:** 文档给出 `https://example.com/callback/toapis`，以及精确路径代理：

```nginx
location = /callback/toapis {
    client_max_body_size 256k;
    proxy_pass http://${API_UPSTREAM};
}
```

  保持对普通管理端访问面的 `/ops/` 404；独立内网代理或运维入口仅允许调度来源，并要求 `X-Ops-Token`。记录 ToAPIs Token 默认回调须同协议、域名、端口；明确省略请求 `callback_url` 不代表关闭 Token 默认回调，纯轮询部署应在 ToAPIs 控制台禁用默认 Webhook，且必须配置 ops 调度。按项目已有规则写新版 DDL 先于服务滚动发布。
- [ ] **验证:** 在隔离环境重复执行 `develop.sql` 两次，确认不覆盖已有设置与数据；用 fake upstream 演练 Webhook 成功、失败退款、无回调由 ops 恢复、早到事件、重启、重复和带签名的控制台测试事件。验证工作台保存重开、跨租户不可查、终态停止轮询、未完成占位不推送。Nginx 用替换了测试 upstream 的配置运行 `nginx -t`；未经授权不配置实际域名或触发账单。
- [ ] **质量门控:** 服务端 `gofmt -l .`（无输出）、`go vet ./...`、`golangci-lint run`、`go test ./...`、`go test -tags integration ./...`（隔离 DSN 可用方算通过）。管理端 Node 20.19.4、工作台 Node 24 分别运行 `npm run typecheck && npm run lint && npm run test && npm run build`，预期零退出。记录实际未运行项目及原因，不将跳过当通过。
- [ ] **地图与交付:** 执行 `code-map-update`，仅登记实际新增的路由、表、依赖、管理端字段和工作台事件；能力清单区分模拟与真实验证。四个仓库分别运行 `git diff --check`，确认无密钥、真实部署域名或并行改动进入交付。授权后方可按各子仓提交，随即同步父仓指针，不自动推送。

## 自审索引

- 设计 §4–5、§12：Task 1、3、4；域名、密钥和数据迁移。
- 设计 §6–10、§13：Task 2–4；提交前落本地、Webhook 入箱、ops、幂等交付与结算。
- 设计 §11：Task 5–6；明确 Agent 预算、非致命事件及无 SSE 的恢复条件。
- 设计 §14–16：各任务 RED/GREEN，加上 Task 7 整体门控。
- 实测边界：已确认 ToAPIs 默认单张为按次计费、结果为异步 URL；参考图及非默认规格必须以供应商真实协议验收，不能仅凭截图或同步 OpenAI 请求推断。
