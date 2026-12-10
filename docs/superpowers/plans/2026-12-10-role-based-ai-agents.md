# 按角色管理 AI Agent 实施计划

> **执行方式** 使用 `superpowers:executing-plans` 在当前 `develop` 工作树直接实现。先由 Claude 联合评审设计和计划。影响正确性或验收的发现修订后复审。验证通过后以显式路径收尾，不推送或部署。

**目标** 四个公众号 AI 操作各使用本角色已启用的 Agent。管理员管理配置资源、提供商和 Agent，从提供商返回的模型列表选择模型。

**架构** 在 `oaedit` 管理 Agent、共享正文和连接，沿用 `oa_model` 的内部计费身份。每个角色只存一个可空的启用指针。工作台请求以一个数据库读取快照得到 Agent、提示词、连接和计费模型，在进入流式输出前初始化计费。

**技术** Go、Gin、MySQL 8、Redis idgen、现有密文存储、React、TanStack Query、Vitest。

**设计** [按角色管理 AI Agent](../specs/2026-12-10-role-based-ai-agents-design.md)，界面以 v4 原型为准。

## 全局约束

- 当前父仓及三个子模块的 `develop` 工作树直接执行。只修改本任务文件。数据库 DDL 只追加 `sqls/develop/develop.sql`，保持有符号主键、Redis 分配、无外键和脚本可重跑。
- `/api/admin/v1` 采用现有 `requireAIOperator` 和操作记录。ID 用十进制字符串。模型协议与输出契约沿用已有实现；保留工作空间作用域、现有扣点规则及历史记录。
- Agents 列表及选项以提供商名称和上游模型显示名为准。API 地址只出现在提供商管理。资源保存即时供新任务读取。新功能不提供提示词版本、独立模型库、角色配置或编排。

## 评审重点

- 已停用或删除之后升级 SQL 重跑，不会恢复启用指针、初始 Agent 或删除的资源。
- 同地址的不同 API Key 或同一模型 ID 的多套旧价格不会被错误合并；保留历史 `oa_model.id`。
- 两个管理员同时替换 Agent，以及共享配置编辑与启用或删除交错时，引用有效且误覆盖可检测。
- 提供商切换后延迟返回的 `/models` 结果不能覆盖新选项；不能转发凭据到重定向目标。
- 单角色停用、缺少计费和旧 `draft` 均在上游调用前处理；其它已启用角色不受影响，计费用同一快照的提供商与模型。

## 1. 数据结构、升级与 Agent 配置仓库

**文件** `wx-component-pro-server/sqls/develop/develop.sql`，`internal/oaedit/{agent_repository,agent_repository_integration_test}.go`，`internal/oaedit/{prompts,model_repository}.go`，`internal/sqlscript/execute.go`。

- [x] 先写 `TestAgentLifecycle` 集成测试。断言四个已知角色、新建停用、启用替换后仅一条启用、跨角色不互相影响、过期确认返回冲突、启用项删不掉、使用中的配置删不掉、编辑共享配置下一次读取见新正文、已读快照不变、溢出时保存回滚。另写 `TestAgentSchemaMigration` 验证旧数据、不同连接、重跑与停用保留。先用 `go test -tags integration ./internal/oaedit -run 'TestAgent(Lifecycle|SchemaMigration)$'` 看失败。
- [x] 新表 `oa_ai_role(id, active_agent_id, legacy_seed_done)` 固定负数角色 ID，`oa_ai_agent(id, role_id, name, provider_id, model, model_name, persona_id, work_id, rule_ids JSON, skill_ids JSON)`，`oa_ai_provider(id, name, base_url, protocol, key_enc, legacy_endpoint)`。`oa_model` 增 `provider_id` 与 `(provider_id, model)` 唯一键，原模型 ID 保留，旧连接专用 `endpoint` 与 `key_enc` 放宽为可空。`oa_prompt` 增 `content TEXT NULL`，旧内容由 `current_version_id` 回填一次，新增资源只写正文。全部 DDL 在前，新列和索引用现有 `execute-sql` 的可重跑机制处理。随后 `START TRANSACTION`，读取并固定“角色 -1 不存在”的本次初始化条件，做回填、逐旧模型复制提供商、关联计费、种四个初始 Agent。角色行最后插入，随后 `COMMIT`，无旧绑定时只种空指针。迁移提供商 ID 是原模型 ID 取负，初始 Agent 固定为 `-11/-12/-13/-14`。已确认现有 `secretbox` 使用空 AAD，旧密文可直接复制，测试验证可解密。迁移段中途失败需整组回滚，原样重跑能完成。
- [x] 实现 `AgentRepository` 的 `List(ctx)`、`Save(ctx, id, AgentInput)`、`SetActive(ctx, id, enabled, expectedActiveID *int64)`、`Delete(ctx, id)`、`ListAssets(ctx, kind)`、`SaveAsset(ctx, id, kind, name, content)`、`DeleteAsset(ctx, id, kind)`、`Resolve(ctx, role)` 与 `Available(ctx)`。角色编码沿用 `write` / `format` / `continue` / `review`，Go 与 SQL 使用 `-1/-2/-3/-4`。Agent、共享资源、提供商和计费设置写入在各自事务中首先锁固定的 `oa_ai_role.id=-1` 行，然后读取其它状态，不按被修改对象切换锁。角色指针精确比较请求中的 nullable ID，启停更新角色指针，删除与编辑都在该锁内检查。先查后写，引用类型校验，正文最多 4000 字符，按配置列表 ID 顺序组合，含现有系统说明的 `systemPrompt` 最多 16000 字符。`Resolve` 用只读一致性事务获取当前启用项、提供商、计费和正文，错误不退回旧环境 Agent。集成测试加同角色并发启用，以及同时启用与修改共享配置会导致组合超限的交错用例。
- [x] 在独立集成数据库应用完整加增量 SQL，再跑本任务测试。确认旧表相关测试和本任务都能通过。
- [x] 释放发布 SQL 连接前，在执行异常的同一会话显式回滚剩余事务，保留首个报错和 MySQL 既有 DDL 行为。用带中途错误的迁移 DML 测试部分数据不会在连接归还或重试时被提交。

## 2. 提供商、模型目录与计费配置

**文件** `wx-component-pro-server/internal/oaedit/{provider_repository,provider_repository_test,model_endpoint,model_repository}.go`，`internal/adminapi/{ai_agents,official_ai_models,official_ai_prices,official_ai_prompts,api}.go`，`internal/{httpx/subcode,oplog/model}.go`，`cmd/admin-cli/{main,import_official_ai}.go`。

- [x] 写 `TestProviderModels` 验证请求路径、Bearer 仅发给对应提供商、拒绝重定向、解析 `id` 和 `display_name` / `name`，并验证无效响应不夹带上游 body。写 `TestAIAgentAdminRoutes` 验证权限和旧写接口的冲突提示。先跑 `go test ./internal/oaedit ./internal/adminapi -run 'Test(ProviderModels|AIAgentAdminRoutes)$'` 看失败。
- [x] 提供商 CRUD 并声明 `ProviderRepository.Models(ctx, id) ([]UpstreamModel, error)`。复用 `secretbox` 和公网拨号校验，内网例外仅限部署配置的相同协议、主机、端口，禁止重定向。目录请求有超时和响应上限，只返回 `id` 和 `display_name`。按协议追加 `/models` 与 `/chat/completions`。迁移的非标准调用路径保持原样，目录提示改基础地址；更改规范化后的地址时解除旧覆盖并重填密钥。删提供商时同一锁内查 Agent 与计费引用，有引用即保留。
- [x] 增 `admin-cli import-official-ai`，在 SQL 成功后、切换流量前执行。复用 `config.Load`、`secretbox`、数据库及 idgen 装配，在固定锁内检查 `legacy_seed_done`，若未使用旧绑定且无手工 Agent，使用完全配置的 `OFFICIAL_AI_*` 创建密文提供商、四个 Agent 及启用指针，最后写入该标记。首次手动创建 Agent 同样写入标记。测试首次导入、重复导入、停用或删光后重跑、导入后前四角色可用。运行时只读取部署地址以保留可信网关规则。
- [x] 管理端路径 `GET/POST /platform/ai-agents`、`PUT/DELETE /platform/ai-agents/:id`、`PUT /platform/ai-agents/:id/status`。列表 `{items,roles}`，状态请求 `{enabled,expected_active_id}`，nullable ID 字符串；`rule_ids` 和 `skill_ids` 为字符串数组。资源 `GET/POST /platform/ai-assets/:kind`、`PUT/DELETE /platform/ai-assets/:kind/:id`。提供商 `GET/POST /platform/ai-providers`、`PUT/DELETE /platform/ai-providers/:id`、`GET /platform/ai-providers/:id/models`。返回的摘要不含密钥，Agent 摘要不含地址。写操作入审计。用 `httpx.ErrorS` 为启用项变更、仍在使用与旧接口分别定义 409 业务子码。旧写请求提示「AI 配置已升级，请刷新管理端」。
- [x] 增 `GET/PUT /platform/ai-model-prices/billing`。计费记录输入为 `provider_id, model, model_name, markup, billing_limits`，内部按提供商和上游模型字符串定位，固定锁下先查后写，新记录取号并省略已可空的连接专用列。原定价版本 API 继续使用稳定数字 ID。`SelectedModel` 持有该计费身份及构造的同一模型客户端。未开启扣点时无需计费记录。如计费开启，启用或变更在用 Agent 的模型要校验计费上限和当前有效价格，缺失时表单指向模型定价页。
- [x] 写并运行计费身份集成断言，两个提供商相同型号命中不同的费率/用量设置，旧 ID 的历史价格照常读取。运行上文单元测试。

## 3. 公众号运行时与工作台

**文件** `wx-component-pro-server/internal/{userapi/official_ai.go,userapi/api.go,aicredit/service.go}` 与其测试，`cmd/server/{main,tenant_auth}.go`；`wx-component-pro-console/src/pages/officialContent/AiWriting.tsx` 与测试。

- [x] 写四操作测试，断言 loader 收到与操作一致的角色，旧 `draft` 及停用角色不调用 loader/模型或扣点，其它角色照常返回 NDJSON。准备两个不同模型的计费用例，断言计费直接使用传入快照。用 `go test ./internal/userapi ./internal/aicredit -run 'TestOfficialAI'` 看失败。
- [x] `userapi.Deps` 改为接收 Agent loader 与「任一角色启用」探测。草稿权限仍优先，能力响应只在所有角色不可用时标记 AI 不可用。新请求 `draft` 在流开始前返回 HTTP 200 标准信封、业务码 400 与「生成初稿暂不可用」。单项操作解析对应角色。`RunRequest` 接收 loader 的 `Selected *oaedit.SelectedModel`，积分服务先处理计费开关，再从同一份选择读取价格、上限和客户端。运行审计含 `agent_id, provider_id, model`，保持现有流式事件及账本。缺少任一必要配置在发模型请求前返回错误。
- [x] 写工具栏测试并看现有「生成初稿」断言失败，修改 `AiWriting.tsx` 移除入口，核对写文案、排版、审稿、斜杠续写。保留服务端解析旧 `draft` 以返回明确信息，工作台的正常操作不发送 `draft`。
- [x] 跑工作台 `npm run test`，服务端 `go test ./internal/{userapi,aicredit,oaedit}` 和相关集成测试。

## 4. 管理端界面与验收

**文件** `wx-component-pro-admin/src/app/{router,AppShell}.tsx`、`src/lib/{queries,types}.ts`、`src/features/platform/{AIAgentPage,AIProvidersPage,AIAgentAssetPage,AIModelPricesPage,AIModelPriceForm}.tsx` 与相应测试；`docs/code-map/{server,admin,console}.md` 和升级说明。

- [x] 先写 `AIAgentPage.test.tsx` 的目录切换用例、显示名和无地址断言，以及创建默认停用、替换确认、只能删除停用项。故意让先选提供商的目录最后到达，确认第二个提供商选项不受影响。另测空列表、失败重试和已有 Agent 在目录失败时保留并能保存原组合。运行 `npm run test -- AIAgentPage` 看失败。
- [x] 以 v4 原型实现管理端。提供商置顶、Agents、四类配置独立路由。沿用同源 API 层、在 queryKey 中绑定提供商 ID 并转发 abort signal，切换提供商清除模型。已有 Agent 可以保留当前组合。冲突时保留弹窗并刷新列表，显示替换目标更新。新增、编辑及确认用居中 Dialog。原定价页增加计费参数编辑、按提供商选择上游模型，再复用现有定价版本界面。移出独立模型页与版本管理；保留旧深链至新定价入口。
- [x] 更新代码地图与工作区部署说明，写明从执行 SQL 前至版本切换完毕冻结旧 AI 配置写入，环境变量专用部署在 SQL 后运行 `admin-cli import-official-ai` 再切流量。保留原 `/platform/ai-agent` 深链进入列表、逐次账本记录和不含密钥的审计。
- [x] 全量验证。服务端 `go test ./...`、`gofmt -l .`、`go vet ./...`、`golangci-lint run`、独立数据库 `go test -tags integration ./internal/{oaedit,aicredit}`。管理端、工作台分别 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。本地以管理员会话及测试数据在 1120px 与 1440px 通过真实页面校验 v4 的三条主要路径。若实际环境阻塞，注明代替的验证和缺项。
- [x] 按 `requesting-code-review` 复查整体改动、修复和回归。审阅改动后只提交本任务文件；如提交对应子模块，按项目规范在父仓同步指针和两份设计文档，保留当前分支。

## Claude 联合评审记录

首轮报告三项实施阻塞，涉及 DDL 与 DML 的边界和哨兵写入顺序、共享引用的统一锁、环境变量实例的切换前导入。以上同时修订了兼容路径、计费校验、冲突子码、目录失败用例和发布冻结说明。现有 `secretbox` 使用空 AAD；发布 SQL 执行器在同一连接上串行执行并识别重复增列与增索引。

2026-12-10 复审结果为「可实施」。三项阻塞均已关闭，未发现新的阻塞项。

## 验证记录

- Go 单测、`gofmt -l .`、`go vet ./...`、`golangci-lint run` 通过。MySQL 8 集成覆盖同角色并发替换、共享配置超长竞争、价格写锁、环境导入重跑与发布 SQL 的失败回滚。另用升级前结构与旧数据跑过真实发布 SQL 两次，核对四角色、旧价格 ID、密文和停用、删除状态。
- 管理端 Node 20.19.4 下类型检查、Lint、142 项测试和构建通过。工作台类型检查、Lint、52 项测试和构建通过。
- 本地使用真实管理端与服务端，连接两个由测试网关提供的模型目录，验证切换提供商、显示上游模型名、创建默认停用、同角色替换、停用项删除确认、配置保存，并检查 1120px 和 1440px 桌面视口。
- 实现复查提出三项问题。已固定确认框的启停意图与预期启用 ID；计费参数写入拒绝空用量；定价写入与启用校验使用同一把锁。相关回归通过。
