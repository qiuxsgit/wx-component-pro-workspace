# 公众号 AI 工作空间扣点实施计划

> **For agentic workers:** Use superpowers:executing-plans on the current develop worktrees. Steps use checkboxes.

**Goal.** 公众号编辑器按工作空间共享额度，按实际 Token 用量结算，平台管理员能够配置点值、调节额度和核对账单。

**Architecture.** 编辑器现有 SSE 上游客户端在计费请求中收集用量。现有模型定价为每步提供三项单价，扣点域事务维护余额、冻结、操作记录和价格快照。管理端沿用已有额度原型中的两处入口。

**Tech Stack.** Go、Gin、MySQL 8、Redis idgen、React、TanStack Query。

## 全局约束

- 业务基线为[原工作空间额度设计](../specs/2026-12-08-admin-ai-model-pricing-workspace-credits-design.md)及[较新的三档定价](../specs/2026-12-08-official-ai-price-windows-design.md)。价格版本与时段按每次上游调用发起时间选择，点值和倍率在操作开始时锁定，整次操作只向上取整一次。
- 首期平台管理员发放点数，可调减、核对待结算。平台开关默认关闭，初始点值、可用及冻结为 0。管理端明确启用时须有已选模型、有效报价及该模型的用量上限。初期不上充值和支付。
- 公众号服务端直连所选供应商的官方 Chat Completions API。按官方模型实际支持的参数配置输出上限，核对输入计费上限，并采集响应中的最终用量和请求编号。最终用量缺失时进入待结算。
- 账单仅持久化配置 ID、汇总分类用量、请求编号、快照价格、原因及归属信息。价格为人民币元 / 百万 Token，精度沿用八位小数。额度金额和 ID 在 JavaScript 侧按字符串表示。
- 继续当前 develop 工作树，不改动既有模型定价交付范围以外的代码。

## 任务 1 · 权威用量、单价快照和精确扣点

- [x] 先扩充 `wx-component-pro-server/internal/oaedit/client_test.go`，覆盖 OpenAI 缓存用量、DeepSeek 命中字段、缺失、断流、零用量和缓存数冲突。核验计费请求携带 `stream_options.include_usage` 和配置的上限参数，现有免费请求 payload 兼容。
- [x] 在 `internal/oaedit/client.go` 让 `Stream` 和计费调用共用 SSE 解析，增加 `StreamUsage(ctx, system, user, limits, emit) (UsageResult,error)`。记录响应请求编号，区分可以证明未发出的调用与其他未知结果，拒绝把缺失或不一致的 Token 视作零。对一致的使用量，明细缺失而输入输出总数完整时以未命中价保守结算。
- [x] 在 `internal/oaedit/price_repository.go` 提供 `PriceAt(ctx, modelID, at)` 和覆盖操作上限的模型价格版本范围读取；复用 `PriceWindow.Matches`，没有有效报价时禁止计费调用。
- [x] 新增 `internal/aicredit/cost.go`，保存逐步快照。用整数十进制缩放求和，计算 `ceil(Σ(用量 × 单价) × 模型倍率 / (1000000 × 点值))`，只在计算最终点数时取整。冻结按可能的最大价格、模型计费输入上限、明确传入的输出上限及全部预定步数计算；每次调用前检查快照费率是否仍被冻结覆盖。测试合并取整、不同档、倍率与超范围误差。

## 任务 2 · 工作空间钱包与工作台入口

- [x] 在 `sqls/develop/develop.sql` 追加配置、钱包和记录表。钱包以工作空间唯一，使用 `idgen` 和行锁。记录含稳定请求键、账户、操作、状态、冻结点数、实际点数和逐步快照。初次创建、发放或调减、开始、记录阶段、完成和人工结算事务化。
- [x] 在 `internal/aicredit/repository.go` 实现余额读取、流水分页、幂等调整、冻结、写入阶段、结算。余额不足拦截上游调用，已取得最终用量的阶段据实结算。缺少最终用量的阶段免扣点，结算或超时时释放剩余冻结。重复处理不改已入账结果。补真实 MySQL 并发、租户隔离、重复请求和人工补差用例。
- [x] 在 `internal/userapi/official_ai.go` 经现有权限校验后冻结，再交给流式 Agent。请求键由 `wx-component-pro-console/src/lib/officialAi.ts` 在一次操作创建，同请求键重试不得再次调用模型。扣点包装现有模型，每步发起请求前记快照，取消后用有上限的独立上下文保存最终状态。断流仍可审计，返回不足或服务暂不可用时使用现有错误协议。
- [x] `cmd/server/main.go`、`cmd/server/tenant_auth.go` 装配服务和仓库。为启用计费的已选模型保留 ID、名称、倍率和计费上限，与提示词读取独立。关闭开关时保留现有调用行为，启用后配置不全返回暂不可用。

## 任务 3 · 管理端与验收

- [x] 在 `internal/adminapi/official_ai_credits.go` 接到平台管理员及所有者权限，提供计费设置、工作空间钱包、调整和待结算处理，写操作审计记录目标及变更结果。
- [x] 在 `wx-component-pro-admin/src/features/platform/AICreditSettingsPage.tsx` 加入「平台设置 → AI 计费」。在 `src/features/customers/TenantDetailPage.tsx` 加入「AI 额度」页签，复用余额卡、分页表及居中弹窗。可发放、调减和提供逐步核实使用量及凭证。通过现有 types、queries、router 和 AppShell 接入。
- [x] 使用本地管理端验证开户、发放、调减、工作空间隔离与点值保存。使用 MySQL 和模拟上游验证冻结、扣点、价格变动、额度不足、取消、补录、过期和重试。运行三端检查并更新代码地图。
- [ ] 核对实际选定模型的可收费输入上限、输出上限参数，接入经过验证的启用配置。项目中当前可编辑点值，默认关闭开关。DeepSeek 官方接口已验证正常结束会返回用量，主动取消可能拿不到尾帧，缺最终用量时免扣点。

## 业务裁定

平台点值是统一的结算标尺。关掉开关只影响新任务，不影响已冻结的结算。启用时核对供应商用量上限和档位单价。缺少最终用量的调用成本由平台承担，可通过管理端调整模型加价倍率覆盖。

## 联合评审处理

- 保留编辑器取消上游的既定语义。已发出的调用缺少完整最终用量时免扣点，已确认的其他阶段仍据实结算。请求编号保留供审计。参考 [OpenAI Chat Completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create/) 和 [DeepSeek Chat Completions](https://api-docs.deepseek.com/api/create-chat-completion/)。
- 记录固定的运行截止时间。过期时按已记录的最终用量结算，释放剩余冻结。钱包与运行行锁固定为先钱包，后运行记录。
- 扣点用 `math/big.Int`，倍率、点值和单价按八位小数解析，缺失缓存明细时采用两项输入价较高的一项。人工核对按阶段填写命中、未命中及输出三项。
- 计算操作上限覆盖全部预定阶段及其运行超时内的适用价。价格变化且冻结覆盖不足时，停止新调用，已经确认用量的阶段据实结算。
- 请求键按工作空间唯一，绑定用户、公众号和请求摘要；同键异参冲突。读取整笔状态不返回生成的文本。

代码复审后补齐了用户发起新操作时的过期冻结回收，并用 HTTP 发送事件区分明确未发出与用量未知。钱包锁内的请求键检查走一致性读取，同一工作空间仍通过钱包行锁串行。进程中断前保存的平台发起请求编号通过 `X-Client-Request-Id` 送出，管理端同时显示上游编号。已核对后台仅在一次 draft 中顺序调用写文案、排版、审稿，没有内部重试。

验收使用本地 MySQL、模拟模型端和实际管理端。DeepSeek 官方接口已验证取消行为，计费启用配置待验证。
