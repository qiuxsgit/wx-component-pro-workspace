# ToAPIs 异步图片生成设计

> 状态：待用户审阅
> 日期：2026-12-11
> 范围：公众号文章 AI 生图、ToAPIs 异步任务、Webhook、ops 补偿、Agent SSE 与前端占位图

## 1. 背景与目标

当前公众号文章的封面图和正文配图使用 `official_image_job` 保存本地任务，服务端同步调用图片模型，取得 `b64_json` 后保存 GFS 资产并完成点数结算。

本次将 ToAPIs 接入为异步图片供应商。Agent 编写公众号文章时可以提交图片任务，服务端先持久化本地任务，再提交 ToAPIs。Agent SSE 向前端返回本地任务 ID，前端在原位置插入图片占位并轮询本地任务状态。ToAPIs 通过 Webhook 通知最终结果，服务端下载图片、保存公众号草稿资产并完成任务结算。Webhook 丢失时，外部 ops 调度入口通过 ToAPIs 任务查询接口补偿。

目标如下：

- 复用公众号文章现有图片任务、报价、点数冻结、资产和查询能力。
- 让 `official_image_job` 保持供应商无关，供应商专属字段放在扩展表。
- 通过 `official_image_job_toapis` 保存 ToAPIs 任务和计费快照。
- 支持 ToAPIs 至少一次 Webhook 投递、重复事件和回调与补偿并发。
- 支持 Agent SSE 返回本地图片任务 ID，SSE 断开后任务仍可恢复。
- 支持 HTTP 或 HTTPS 平台域名配置。ToAPIs 回调只在平台域名为 HTTPS 且配置了 Webhook 密钥时启用。
- 不在代码、默认配置、SQL 种子或文档中写入具体部署域名。

## 2. 范围与边界

本次覆盖服务端、管理端、微信工作台、数据库和部署文档中的必要变更。

覆盖内容：

- ToAPIs 图片异步提交和任务查询客户端。
- ToAPIs Webhook `POST /callback/toapis`。
- 图片任务公共请求、输入图片和执行尝试扩展表。
- `official_image_job_toapis` 供应商扩展表。
- Webhook 事件去重表。
- Agent SSE `image_job` 事件。
- 工作台图片占位图、任务轮询和断线恢复。
- 提供商平台类型和加密 Webhook 密钥配置。
- 平台域名配置和 ToAPIs 回调 URL 拼接。
- `/ops/official-image-jobs/reconcile` 补偿查询入口。

不在本次范围：

- ToAPIs 视频任务。
- Midjourney、Stability AI、Google Imagen 或其他原生图片协议。
- 多供应商自动路由和故障转移。
- 自动重提交已经创建但未取得上游任务 ID 的请求。
- 新增独立的 Agent 图片任务表。
- 将 ToAPIs 结果 URL直接暴露给浏览器。

## 3. 现有能力与复用边界

`official_image_job` 已用于公众号文章封面和正文配图，负责：

- 工作空间、公众号、草稿和篇目范围。
- `cover` 与 `body` 用途。
- 本地请求幂等。
- `running`、`settling`、`succeeded`、`failed` 生命周期。
- 点数冻结、结算和待核对状态。
- 生成资产关联。
- 图片任务列表和详情查询。

此次不在 `official_image_job` 增加 ToAPIs 字段。现有公众号图片任务查询入口继续以该表为主，并通过统一服务读取扩展信息后返回任务状态和稳定资产 ID。

现有同步图片供应商的行为继续保留。异步供应商通过执行策略选择 ToAPIs 客户端，统一结果处理服务负责把两种执行方式归一到同一任务状态和结算路径。

## 4. 数据模型

### 4.1 `official_image_job`

保留现有任务主表和字段语义：

- `tenant_id`
- `appid`
- `actor_id`
- `draft_id`
- `article_id`
- `purpose`
- `request_key`
- `fingerprint`
- `state`
- `asset_id`
- `credit_id`
- `frozen_points`
- `charged_points`
- `billing_pending`
- `failure`
- `deadline_at`
- `settlement`

`state` 对外使用：

- `running`
- `settling`
- `succeeded`
- `failed`

### 4.2 `official_image_job_request`

保存供应商无关的图片输入快照：

- `id`
- `image_job_id`
- `prompt`
- `width`
- `height`
- `quality`
- `created_at`

`image_job_id` 唯一。一条本地图片任务对应一份请求快照。

### 4.3 `official_image_job_input`

保存任务提交时引用的输入图片：

- `id`
- `image_job_id`
- `asset_id`
- `sort_order`
- `created_at`

一行对应一张输入图，按 `sort_order` 保留顺序。没有输入图片时不插入记录。

### 4.4 `official_image_job_attempt`

保存一次上游执行尝试的公共字段：

- `id`
- `image_job_id`
- `provider_id`
- `provider_name`
- `platform`
- `model`
- `model_name`
- `api_key_sha256`
- `status`
- `submitted_at`
- `last_polled_at`
- `next_poll_at`
- `finished_at`
- `failure_code`
- `failure_message`
- `created_at`
- `updated_at`

状态：

- `pending`：本地记录已创建，尚未完成上游提交。
- `submitted`：上游已返回任务 ID。
- `completed`：已取得最终成功结果并保存资产。
- `failed`：最终失败。
- `compensation_pending`：等待 ops 补偿查询。
- `unknown`：无法确认上游状态，需要后续查询或人工处理。

一个本地任务可以保留多次 attempt 历史，但同一时间只有一个当前执行尝试。模型名称、提供商名称、平台类型和 API Key 摘要是执行时快照，提供商后续修改不影响历史记录。

### 4.5 `official_image_job_toapis`

保存 ToAPIs 专属字段：

- `id`
- `attempt_id`
- `task_id`
- `callback_url`
- `toapis_status`
- `result_url`
- `billing_status`
- `billing_credits`
- `billing_cost_usd`
- `usage_json`
- `error_code`
- `error_message`
- `toapis_created_at`
- `toapis_finished_at`
- `toapis_completed_at`
- `toapis_expires_at`
- `download_status`
- `last_event_id`
- `created_at`
- `updated_at`

约束：

- `attempt_id` 唯一。
- `task_id` 建唯一索引，初始为空，写入后不可更换。
- `billing_credits` 和 `billing_cost_usd` 按字符串保存，避免金额精度丢失。
- `usage_json` 只保存 ToAPIs 的公开用量字段。
- `result_url` 作为下载来源和排障快照保留，浏览器不直接读取。
- `callback_url` 保存本次提交实际使用的回调地址，平台域名修改不影响历史任务。

### 4.6 `official_image_job_webhook_event`

保存 ToAPIs 回调事件幂等记录：

- `id`
- `platform`
- `event_id`
- `event_type`
- `task_id`
- `raw_body`
- `received_at`
- `verified_at`
- `processed_at`
- `process_status`
- `process_error`

唯一键为 `(platform, event_id)`。原始 body 设置大小上限，事件不保存凭据。

### 4.7 提供商配置

在现有 `oa_ai_provider` 增加：

- `platform`，默认空字符串。
- `webhook_secret_enc`，AES-256-GCM 密文，可为空。

平台值：

- `""`：普通 OpenAI 兼容提供商。
- `"toapis"`：ToAPIs 异步图片提供商。

管理端响应只返回：

- `platform`
- `webhook_secret_configured`

不返回密钥明文、密文或摘要。编辑时空输入默认沿用已有密钥，另提供明确的清除操作。

## 5. 平台域名与回调地址

新增平台级可编辑配置 `platform_base_url`，复用现有平台设置 KV能力。该配置属于平台运营配置，不写入服务商凭据专用的 `system_config`。

示例值：

```text
https://example.com
```

配置值允许 `http` 或 `https`，并在保存时校验：

- 协议只能是 `http` 或 `https`。
- 必须有有效主机名。
- 不允许 userinfo、查询参数和片段。
- 去除末尾 `/`。
- 不允许私网、回环、链路本地和保留地址。

ToAPIs 回调路径只在代码中保存为：

```text
/callback/toapis
```

任务提交时拼接：

```text
platform_base_url + "/callback/toapis"
```

平台域名是 HTTPS 且提供商配置了 Webhook 密钥时，ToAPIs 请求携带 `callback_url`。平台域名为 HTTP 时，不发送会被 ToAPIs 拒绝的 HTTP `callback_url`，任务仍可提交并由 ops 查询补偿。没有 Webhook 密钥时同样不启用回调处理，任务依赖 ops 查询。

开源项目代码、SQL 种子、`.env.example`、Docker Compose 默认值和文档不出现具体部署域名。ToAPIs 控制台的 Token 默认回调地址由部署者按自己的平台域名配置。

## 6. ToAPIs 客户端

ToAPIs 使用独立平台适配器，不改变现有 OpenAI Images 同步协议适配器。

### 6.1 提交

大陆默认 API 基础地址由使用者在提供商配置中填写，例如：

```text
https://api.toapis.cn/v1
```

服务端提交图片任务：

```http
POST {base_url}/images/generations
Authorization: Bearer {api_key}
Content-Type: application/json
```

请求包含模型、提示词、必要的输入图片引用和 ToAPIs 支持的异步参数。启用回调时追加服务端生成的 `callback_url`。不发送 ToAPIs 已验证会拒绝的 `size`、`output_format` 等不兼容字段，具体请求字段由 ToAPIs 适配器负责。

响应只解析并保存公开任务字段：

- `id`
- `status`
- `created_at`
- `object`
- `model`

提交成功后，将 `task_id` 写入 `official_image_job_toapis`，并把 attempt 更新为 `submitted`。

### 6.2 查询

补偿查询：

```http
GET {base_url}/images/generations/{task_id}
Authorization: Bearer {api_key}
```

查询结果与 Webhook 结果转换为同一内部结果结构，不把 ToAPIs 原始字段扩散到公众号内容层。

### 6.3 结果下载

成功结果使用 `result.data[0].url`。服务端下载后：

- 只接受 HTTPS 结果地址。
- 禁止跟随重定向。
- 限制响应大小。
- 校验内容为 JPEG 或 PNG。
- 下载成功后写入 GFS，生成 `official_draft_asset`。
- GFS 写入成功后才能把任务标记为 `succeeded`。

结果地址不直接返回浏览器。

## 7. 本地任务生命周期

服务端收到图片请求后，在本地事务内完成：

```text
校验文章范围、用途、提示词和输入图片
→ 读取当前图片模型、提供商和计费配置
→ 计算并冻结工作空间点数
→ 创建 official_image_job
→ 创建 official_image_job_request
→ 创建 official_image_job_input
→ 创建 official_image_job_attempt
→ 创建 official_image_job_toapis
→ 提交事务
```

事务提交后调用 ToAPIs，避免数据库事务覆盖外部网络请求。提交成功后写入 ToAPIs `task_id` 和提交状态，再通过 Agent SSE 返回本地 `image_job_id`。

如果外部提交失败：

- 保存安全的失败分类和消息。
- 不保存 API Key 或上游响应中的敏感字段。
- 本地任务进入 `failed` 或可重试的补偿状态。
- 释放或结算冻结点数。
- 已经发送到 SSE 的本地任务 ID仍可查询到最终状态。

如果进程在本地事务提交、外部提交和写回 `task_id` 之间退出，不自动盲目重提。ops 将其标记为 `unknown` 并保留人工处理入口，防止上游已创建任务但本地未保存 ID时产生重复扣费。

## 8. Webhook

新增公开路由：

```text
POST /callback/toapis
```

不使用管理员 Cookie、租户会话或 API Key，只使用 ToAPIs Webhook HMAC 验签。

### 8.1 验签

读取未经解析和重新序列化的原始请求体。签名原文为：

```text
X-ToAPIs-Webhook-Id + "." + X-ToAPIs-Webhook-Timestamp + "." + raw_body
```

使用 HMAC-SHA256，接受签名头中任一有效的 `v1=` 值。首次接收事件时，时间戳与服务器当前时间相差超过 5 分钟即拒绝。

服务端先从原始 body 解析 `data.task_id`，再查询 `official_image_job_toapis` 得到 provider ID，并读取该提供商密钥验证已知任务。未知任务无法通过 task ID 定位提供商时，按当前启用且配置了 Webhook 密钥的 ToAPIs 提供商逐个尝试验证。某个密钥验证成功后，记录未知任务事件并返回 2xx，不创建本地任务。全部候选密钥验证失败或没有可用密钥时返回 401。

平台域名为 HTTP 或提供商没有 Webhook 密钥时，不发送回调地址，也不处理该提供商的回调。该场景由 ops 查询补偿。

### 8.2 事件处理

支持：

- `generation.completed`
- `generation.failed`
- `endpoint.test`

处理顺序：

```text
读取原始 body
→ 验证事件 ID、时间戳和签名
→ 事务插入 official_image_job_webhook_event
→ 已存在事件直接返回 2xx
→ 解析事件
→ 更新 official_image_job_toapis
→ 调用统一最终结果处理
→ 标记 webhook event 已处理
→ 返回 2xx
```

事件 ID重复时不重复执行资产保存、状态更新或点数结算。未知任务的合法事件记录后返回 2xx，不创建本地任务。

## 9. 统一结果处理与结算

Webhook 和 ops 查询都调用同一个最终结果服务：

```text
按 task_id 定位 ToAPIs 扩展记录
→ 锁定当前 attempt 和本地任务
→ 判断任务是否已经终结
→ 保存 ToAPIs 状态、usage、billing 和时间
→ 成功时下载并校验图片
→ 写入 official_draft_asset
→ 更新 official_image_job.asset_id 和 state
→ 完成或释放点数结算
→ 更新 attempt 状态
```

成功条件：

- `task_type` 为 `image`。
- 状态为 `SUCCESS` 或查询接口对应的最终成功状态。
- 至少有一张公开结果图片。
- 图片下载、格式校验和 GFS 保存均成功。

失败事件使用安全的 ToAPIs错误码和脱敏消息。`billing.status=refunded` 时释放冻结点数。结算失败时保留 `billing_pending`，由现有恢复机制和 ops继续处理。

并发和重复保证：

- 已成功任务再次收到成功事件不重复下载、建资产或扣点。
- 已失败任务再次收到失败事件不重复结算。
- 成功和失败并发时只有一个路径完成状态转换。
- GFS 写入或本地更新失败时，不提前标记成功。

## 10. Ops 补偿

复用 `/ops` 的 `X-Ops-Token` 鉴权，增加：

```text
POST /ops/official-image-jobs/reconcile
```

请求：

```json
{
  "limit": 100
}
```

服务端扫描：

- 提交等待超时的 `pending` attempt。
- 已提交且达到 `next_poll_at` 的 attempt。
- Webhook 处理失败且允许重试的任务。

每条任务使用短期租约，避免多实例重复查询。调用 ToAPIs 任务查询接口后：

| 上游状态 | 本地动作 |
|---|---|
| `pending` / `running` | 更新最近查询时间并安排下一次查询 |
| `completed` | 进入统一成功处理 |
| `failed` | 进入统一失败处理 |
| `expired` 或超过截止时间 | 标记失败或待核对，避免无限冻结点数 |
| 暂时性查询失败 | 记录失败次数并安排退避重试 |

响应返回处理统计：

```json
{
  "processed": 23,
  "succeeded": 8,
  "failed": 3,
  "pending": 11,
  "skipped": 1
}
```

服务端不新增常驻定时器，外部 cron、Jenkins 或其他调度系统负责周期调用 ops 入口。

## 11. Agent SSE 与工作台前端

### 11.1 SSE 事件

Agent 图片任务创建成功后，现有公众号 AI SSE增加：

```json
{
  "type": "image_job",
  "stage": "image",
  "image_job_id": "123",
  "article_id": "article-1",
  "purpose": "body",
  "status": "running",
  "position": "optional-editor-position"
}
```

事件只返回本地字段，不返回 ToAPIs task ID、API Key 摘要、回调地址、结果 URL或完整提示词。

图片任务创建失败时发送常规 `error` 事件，文章文字生成流程继续输出。图片失败不让整篇文章失败。

### 11.2 前端行为

工作台收到 `image_job` 后：

1. 使用 `image_job_id` 创建占位节点。
2. 按 `position` 插入指定文章位置。
3. 将本地任务 ID保存在占位节点的非展示属性。
4. 轮询现有图片任务详情接口。
5. 任务成功后，通过稳定 `asset_id` 读取同源草稿资产并替换占位。
6. 任务失败后保留位置，显示常驻失败状态和重新生成操作。

轮询规则：

- `running` 每 2 秒查询一次。
- 成功或失败后停止轮询。
- 页面重新打开时从占位节点恢复未完成任务。
- SSE 断开不取消已经创建的任务。
- 查询失败显示页面内错误并保留手动重试入口。

### 11.3 文章保存与推送

任务成功后，前端将稳定资产 ID写入待保存文章。服务端继续验证：

- 成功任务必须关联有效的 `official_draft_asset`。
- 运行中或失败任务不能当作完成图片。
- 文章可以暂时保留占位图。
- 发布或推送时沿用现有文章校验规则决定是否允许未完成图片提交。

相关前端位置：

- `wx-component-pro-console/src/pages/officialContent/ImageGeneration.tsx`
- `wx-component-pro-console/src/pages/officialContent/imageJob.ts`
- `wx-component-pro-console/src/pages/officialContent/AiWriting.tsx`
- `wx-component-pro-console/src/lib/officialAi.ts`

相关服务端位置：

- `internal/userapi/official_ai.go`
- `internal/officialcontent/image_job.go`
- `internal/oaedit/image_client.go`
- `internal/officialcontent/draft_asset.go`

## 12. 管理端提供商配置

管理端「AI 提供商」表单增加平台选择：

- 普通 OpenAI 兼容。
- ToAPIs。

选择 ToAPIs 后显示可选 Webhook 签名密钥输入框，并提供清除操作。列表展示平台和 Webhook 密钥配置状态，不展示密钥。

平台域名配置放在现有平台设置页面，字段为 `platform_base_url`。页面允许输入 HTTP 或 HTTPS 地址，展示 ToAPIs 的 HTTPS 回调限制说明。

保存失败使用页面或弹窗内常驻错误，不使用自动消失 toast。API Key和 Webhook 密钥均不进入浏览器响应正文。

## 13. 错误与安全边界

- API Key 和 Webhook 密钥只在服务端解密使用。
- `api_key_sha256` 只保存摘要，不保存 API Key明文。
- 日志不输出 API Key、Webhook 密钥、完整 Authorization 头或敏感上游响应。
- Webhook 验签使用常量时间比较。
- Webhook 原始 body 有大小上限。
- 下载结果限制响应体大小，禁止跟随重定向并验证图片格式。
- ToAPIs 和回调地址校验防止私网、回环、链路本地和保留地址访问。
- ToAPIs 回调请求只在 HTTPS平台域名和已配置密钥同时满足时启用。
- 任务详情和素材读取使用现有工作空间、公众号和草稿范围检查。
- 任务幂等键、事件 ID和 ToAPIs task ID分别建立必要的唯一约束。

## 14. 测试与验收

服务端单元测试覆盖：

- ToAPIs提交请求字段和响应解析。
- ToAPIs异步查询状态映射。
- Webhook HMAC验签、时间窗口、多签名轮换和原始 body校验。
- 重复 Webhook事件。
- 未知任务和未配置 Webhook密钥。
- Webhook 与 ops 并发完成同一任务。
- 图片下载大小、重定向、格式和 GFS 保存失败。
- ToAPIs `per_request` 用量和 billing 结算快照。
- 平台域名 HTTP/HTTPS 校验与回调地址拼接。
- 提交超时后不自动重复提交。

服务端集成测试覆盖：

- 三张公共扩展表和 ToAPIs 扩展表的创建、查询、唯一约束和状态更新。
- 任务创建、点数冻结、提交成功、回调成功、资产保存和结算。
- 最终失败和退款释放冻结点数。
- 回调重复、回调与补偿并发以及重启恢复。

管理端测试覆盖：

- ToAPIs 平台选择。
- Webhook 密钥填写、沿用、清除和配置状态展示。
- 平台域名 HTTP/HTTPS 校验提示。

工作台测试覆盖：

- SSE `image_job` 事件解析。
- 占位图插入和本地任务 ID关联。
- 轮询成功、失败、请求错误和停止条件。
- 刷新页面后的未完成任务恢复。
- 成功任务替换原占位位置。

质量门控：

- 服务端 `gofmt -l .`、`go vet ./...`、`golangci-lint run` 和相关测试。
- 管理端 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。
- 工作台按其仓库现有质量命令执行。
- 工作区 `git diff --check`。

## 15. 部署和代码地图

Nginx需要单独反代：

```text
/callback/ → server
/ops/      → server
```

项目文档使用占位形式：

```text
https://<平台域名>/callback/toapis
```

不把任何真实部署域名写入源码、示例配置、SQL种子或开源文档。

本次实现完成后更新：

- `docs/code-map/server.md`：图片任务扩展、ToAPIs Webhook、ops 补偿、提供商平台配置和平台域名设置。
- `docs/code-map/admin.md`：提供商平台和 Webhook 密钥配置、平台域名设置。
- `docs/code-map/console.md`：Agent 图片 SSE、占位图和任务轮询。

## 16. 实施顺序

1. 扩展平台域名和提供商配置模型，加入加密 Webhook 密钥和管理端表单。
2. 增加公共图片请求、输入图片、执行尝试和 Webhook 事件表。
3. 增加 `official_image_job_toapis` 和 ToAPIs 客户端。
4. 抽取统一图片结果处理、资产保存和结算逻辑。
5. 增加 Webhook 路由、验签和事件幂等。
6. 增加 `/ops/official-image-jobs/reconcile` 补偿接口。
7. 接入图片任务创建与 Agent SSE `image_job` 事件。
8. 更新工作台占位图、轮询和断线恢复。
9. 更新 Nginx、部署文档和代码地图。
10. 执行三端质量门控和异步任务验收。
