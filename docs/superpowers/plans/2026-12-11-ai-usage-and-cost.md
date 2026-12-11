# AI 消耗预估、点数结算与成本分析开发计划

> 按任务执行。使用 `superpowers:executing-plans` 或 `superpowers:subagent-driven-development`，每项先写能覆盖行为的失败用例，再实施及验证。

**目标** 公众号 AI 运行中显示预计消耗，结束时结算一笔。运营可控制平台计费、查询逐轮消耗并按日和业务维度分析成本。

**架构** 逐轮采集保存于 `oa_ai_usage`，点数交易继续由现有钱包和 `oa_credit_entry` 维护。服务端复用价格版本、报价和用量解析。工作台沿用现有流式编辑通道，管理端沿用现有 AI 管理权限和 ECharts。

**约束** 在父仓及三个子模块的当前 `develop` 工作树执行。MySQL 使用 `database/sql`，新表主键从 Redis idgen 取号，DDL 进入 `sqls/develop/develop.sql`。金额采用准确的十进制计算，API 中金额和 BIGINT 以字符串传递。沿用已有同源 API、主题令牌、桌面布局及居中弹窗。

**设计依据** [业务和界面设计](../specs/2026-12-11-ai-usage-and-cost-design.md)。本地视觉伴侣为 `.superpowers/brainstorm/76231-1796963566/content/ai-usage-and-cost-v5.html`。

## 任务 1 · 计费设置

修改 `wx-component-pro-server/internal/aicredit/repository.go`、`internal/adminapi/official_ai_credits.go`，以及 `wx-component-pro-admin/src/features/platform/AICreditSettingsPage.tsx`、`src/lib/queries.ts`。

- [ ] 先覆盖关闭与开启的更新、有效点值校验和旧 JSON 仅包含 `point_value` 时保留开关。管理端覆盖服务端返回初值、修改开关、保存请求和状态刷新。
- [ ] `PUT /platform/ai-credit-settings` 接受 `point_value` 与 `*bool` 表示的可选 `enabled`。在事务内读旧值和原子更新，校验正数点值，操作审计记变更前后。开启前校验活动文本 Agent 的价格和用量上限。管理端提供同一表单提交两项，错误保留在页面。
- [ ] 运行 `go test ./internal/adminapi ./internal/aicredit` 与 `npm run test -- AICreditSettings`，核对启停操作仍经现有 AI 管理权限。

## 任务 2 · 用量解析、估算及持久化

修改后端 `internal/oaedit/{client,usage,online_pricing,agent_repository,image_model}.go`、`internal/aicredit/{cost,service,model,repository}.go`、`sqls/develop/develop.sql`，增加 `internal/aicredit/usage.go` 与 `usage_repository.go`。

- [ ] 覆盖无上限采集用量、SSE 正常结束与中断、官方回执优先、缓存字段和思考 Token 有值、缺失及明确为零。覆盖输出估算的字节边界、最低可达输出单价、官方与估算混合只取整一次。
- [ ] 保留文本快照中 Agent ID 和名称、提供商以及上游模型。采集调用与现有计费包装共用客户端。未启用时沿用原模型请求参数，读取主动返回的回执。有效最终回执优先，缺失时按输出估算。
- [ ] `oa_ai_usage` 写入调用归属、开始时间、结束时间、操作与轮次、可空输入/输出/命中与思考用量、来源、可空的 `DECIMAL(34,14)` 人民币成本、价格快照、上游请求编号和可空点数流水关联。以工作空间、发起用户、公众号、请求键和轮次唯一，相关列非空。调用开始留痕，完成时更新。人工核对以账务快照为准，同事务同步已核对消耗结果。
- [ ] 钱包与账务保留原事务及过期机制，锁顺序为钱包再账务记录。逐轮用量行在调用开始时绑定可空的点数流水 ID，结算事务无需接触该表。轮次完成后使用 `context.WithoutCancel` 加时限保存账务快照与消耗记录，然后调用 `Finish`。已结束后收到的用量只写消耗记录。计费关闭时仍建运行上下文，跳过锁钱包和预冻结，缺价格记录未知成本。用量行超时显示中断。
- [ ] 运行 `go test ./internal/oaedit ./internal/aicredit`。在隔离测试库运行 `-tags integration` 用例。分别覆盖关闭时无账务且可看到消耗、启用后关闭仍结算、关闭后启用该次免扣、取消后估算结算、过期与结算并发及同号重试。

## 任务 3 · 工作台流式预计消耗与生图采集

修改后端 `internal/userapi/official_ai.go`、`internal/oaedit/model.go`、`internal/officialcontent/image_job.go`、`internal/userapi/official_images.go` 和 `internal/aicredit/image.go`。修改工作台 `src/lib/officialAi.ts`、`src/pages/officialContent/{useAiEditing.ts,DraftEditor.tsx,AiThinking.tsx,AiResults.tsx}` 及对应样式。

- [ ] 覆盖预计值跨写作和排版累加、正式回执替换估算、结算结果先于 `done`、前端首段输出后浮层仍存在、停止刷新余额。生图覆盖计费关闭与图片已生成但存储失败两种消耗可追溯的场景。
- [ ] 现有 SSE 和 NDJSON 仅在 `X-AI-Credits: 1` 时增加 `credit_estimate` 与 `credit_result`，携带 `credit: { enabled, points, status }`。`points` 为可空十进制字符串，`status` 沿用设计中的六种状态。预计最多每秒推送一次，轮次结束立即更新。通过同一事件发送循环传递，结束前读到真实结算值并回包。回归覆盖未声明支持时的原事件序列、关闭计费时保持原有的上游请求参数。
- [ ] 工作台按运行状态而非思考文本是否存在挂载浮层。输出阶段更新状态说明，显示本次预计消耗与停止入口。完成、失败或取消后结束显示，复用顶栏与流水刷新。
- [ ] 生图在模型调用处记录原始回执与价格快照，关联持久任务与已有账务。原始供应商用量在客户结算成功判定前保存。验证生成成功而保存失败时有供应商成本、客户扣 0 点、同一任务不重复调用。
- [ ] 运行 `go test ./internal/userapi ./internal/officialcontent`，在工作台运行 `npm run test -- officialAi`。

## 任务 4 · 消耗明细与成本分析接口

新增 `wx-component-pro-server/internal/adminapi/official_ai_usage.go`，在 `internal/aicredit/usage_report.go` 实现只读查询。接口分别为 `GET /platform/ai-usage`、`GET /platform/ai-usage/:id`、`GET /platform/ai-usage/analysis` 和 `GET /platform/ai-usage/options`。

- [ ] 用测试库构造同一 Agent 跨工作空间、同一用户跨 Agent、同一运行两轮、无 Agent、生图、估算、未知成本及北京时间零点边界。核对分页排序、只读权限、成本与去重后运行点数。
- [ ] 日期筛选公共参数为 `start`、`end`，维度参数为 `workspace_id`、`agent_id`、`user_id`。记录另接受 `model`、`source`、`limit`、`offset`，返回 `items`、`total`。分析接受 `group=agent|workspace|user`，返回 `summary`、`days`、`groups`。对缺失的日期使用以北京时间计的最近 7 日，对非法或超过 366 日的时间范围返回 400。
- [ ] 记录投影包括 ID、归属、操作、轮次、事件时间、用量、来源和结算状态。详情含价格快照和请求编号。选项来自有效时间窗内的消耗记录，包括已删除的 Agent。用户操作人展示昵称或脱敏手机号。分析按 UTC 查询时间边界、按换算后的北京时间日分桶，数据库聚合成本和用量。Agent 维度跨空间，用户维度按 `user_id, workspace_id, agent_id`。每项单次平均使用该项有值的调用数。点数从与过滤后调用关联的已结算去重流水读取。
- [ ] 运行 `go test ./internal/adminapi ./internal/aicredit`，并运行带 MySQL 的查询集成测试。

报表使用 `oa_ai_usage` 的 `tenant_id`、`actor_id`、`agent_id`、`agent_name`、`provider_id`、`provider_name`、`model`、`operation`、`round_no`、`run_key`、`credit_id`、`started_at`、`finished_at`、`deadline_at`、`request_id`、`source`、`cost`、`input_tokens`、`output_tokens`、`cache_hit_tokens`、`cache_miss_tokens`、`reasoning_tokens`、`input_images`、`output_images`、`markup`、`quote` 字段。时间保存为 UNIX 毫秒，汇总使用北京时间日分桶。API 将时间序列化为 RFC 3339。

记录响应使用 `workspace_id`、`workspace_name`、`user_id`、`user_name`、`agent_id`、`agent_name` 作为归属字段，其余列按数据库的用量命名返回。列表和详情都包含派生的 `state` 和可空 `charged_points`。汇总、日明细、分组都使用 `calls`、`unknown_count`、`cost`、`estimated_cost`、`input_tokens`、`output_tokens`、`cache_hit_tokens`、`output_images`、`input_count`、`output_count`、`cache_hit_count`。总览另含 `charged_points`。日明细另含 `date`，分组行追加对应归属字段。选项返回 `workspaces`、`agents`、`users` 和 `models`，各项使用 `{id, name}`。

## 任务 5 · 管理端两个页面与交付验证

新增 `wx-component-pro-admin/src/features/platform/{AIUsageRecordsPage,AICostAnalysisPage,AIUsageTrend,AIUsageTokens}.tsx`。修改 `src/app/{AppShell,router}.tsx`、`src/lib/{types,queries}.ts` 及 `src/styles/tokens.css` 所需内容。路由使用 `/platform/ai-usage` 和 `/platform/ai-cost-analysis`。

- [ ] 用 Vitest 覆盖筛选参数、用户前三列、Agent 跨空间汇总视图、公共 Token 呈现和排序。消耗详情复用现有 Modal，数据请求沿用 TanStack Query 和 `src/lib/api.ts`。
- [ ] 消耗记录实现连续序号、时间与维度筛选、分页和详情。共用 Token 摘要显示输入、输出、缓存命中，详情含缓存未命中和思考 Token。缺失字段显示 `—`。
- [ ] 成本分析实现摘要、日消耗曲线与三种分组切换。曲线使用 ECharts 绘制已知成本，未知整日留空，悬停展示估算和未知笔数。排序在界面可按总成本、调用次数、单次成本和单次输入量切换。
- [ ] 用 `code-map-update` 同步服务端、管理端、工作台代码地图。运行服务端 `gofmt -l .`、`go vet ./...`、`golangci-lint run`、`go test ./...` 及相关联调，两个前端分别运行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。用桌面浏览器和视觉稿核对主要路径。
- [ ] 用独立评审复核实现和测试证据。提交子模块时只提交本任务文件，按工作区规范同步父仓指针。环境发布与开启扣费各有独立操作。

## 评审与实施记录

- Claude 设计评审确认了旧版流式协议兼容和无回执结算规则的冲突，设计补充客户端声明、估算规则、终止落库和账务锁顺序。代码终审确认了待核对错误事件缺少阶段的风险，服务端已补齐阶段回落及回归测试。关闭计费时沿用上游原请求参数，兼容性由新旧 SSE 和 NDJSON 集成测试及上游请求测试验证。
- 服务端格式、vet、golangci-lint 和普通单测通过。隔离 MySQL 验证了计费启停、取消结算、人工核对、同次请求去重、生图交付失败保留模型成本和分组汇总。并发回收与结算用例通过 race 检查。既有 `adminapi` 带 integration 标签用例因 `UpdatePassword` 调用签名不匹配无法编译，常规路由与权限用例已运行。
- 管理端 148 项测试，工作台 82 项测试，两端类型检查、Lint 和构建通过。用管理端本地构建和模拟接口核对了日曲线、消耗详情、计费开关保存。真实供应商用量联调安排在部署后。
