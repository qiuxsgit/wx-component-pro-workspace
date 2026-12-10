# 公众号 AI 模型定价实施计划

> **For agentic workers:** Use executing-plans in the current develop worktrees. Check each task after verification.

**Goal.** 按记账本模式拆出模型定价版本和时段档，管理端能新建、编辑、展开及删除定价版本。

**Architecture.** 继续用 `ModelRepository` 管理模型。在 `oa_model_price` 保存每个版本的默认价及其时段 JSON，同一个版本一次写入。数据库事务迁移旧价，应用使用调用时刻与星期判断档位。加价倍率继续归模型。

**Tech stack.** Go、Gin、MySQL、Redis idgen、React、TanStack Query。

## 1. 服务端

- [x] 先在 `internal/oaedit/pricing_test.go` 写周二忙时边界、周末、跨零点本日星期、同星期重叠、未来版本、停用版本测试。用 `go test ./internal/oaedit -run 'TestPrice'` 验证初始失败。
- [x] 在 `sqls/develop/develop.sql` 追加 `oa_model_price(id,model_id,effective_at,input_miss_cost,input_hit_cost,output_cost,windows,enabled,remark)`，唯一键 `(model_id,effective_at)`。用 Unix 秒存生效时刻。追加模型迁移标志，使用 `ADD COLUMN` 的发布工具重跑支持。单独的数据事务按 `-model_id` 写基准版本，`effective_at=946684800` 对应北京时间 2000-01-01 08:00。旧成本列非空，包含显式零价。插入重试保留同 ID 记录，标记已迁移后删除版本也不会在重跑中重新创建。新模型创建时直接标记已迁移。发布期暂停旧后台模型配置写入，按服务端迁移、服务端更新、管理端更新的顺序切换。
- [x] 实现 `PriceInput`、`PriceVersion` 与 `PriceWindow` 于 `internal/oaedit/pricing.go`。校验 DECIMAL(18,8) 非负字符串、0 至 1439 起止分钟和星期位图（周一 1 至周日 64），同一天的时段禁止重叠。开始包含、结束不包含。按北京时间自然星期计算跨零点。已到点的最新版停用时，标为定价未启用。
- [x] `internal/oaedit/price_repository.go` 提供列表、新建、编辑和删除。行内时段使用 JSON 原子保存。不同连接用不同模型配置 ID。更新或删除返回不存在。使用数据库唯一索引判定同模型同生效秒的冲突。对模型列表返回的时间档包含可空的时段下标。时段下标为空且版本当前启用表示默认档。
- [x] `internal/adminapi/official_ai_prices.go` 注册 `GET /platform/ai-model-prices`、`POST /platform/ai-model-prices`、`PUT /platform/ai-model-prices/:id`、`DELETE /platform/ai-model-prices/:id`。沿用 `requireAIOperator`、标准 HTTP 信封和写操作审计。ID 是 JSON 字符串，时刻用 RFC3339。列表返回 `{items}`。价格请求含 `model_id,effective_at,input_hit_cost,input_miss_cost,output_cost,windows,enabled,remark`；时段字段含 `weekdays,start_min,end_min,input_hit_cost,input_miss_cost,output_cost,remark`。列表补充 `id,is_current,active_window`。
- [x] `internal/oaedit/model_repository.go` 的连接表单仅校验连接和倍率。拒绝旧版表单提交成本字段并提示刷新。旧列暂时作为列表的只读兼容字段，新增模型向其中写零并标记已迁移。核对现有选择、凭据和连接行为。补 MySQL CRUD、唯一键和迁移重跑用例。

## 2. 管理端

- [x] 写 `src/features/platform/AIModelPricesPage.test.tsx` 覆盖进入路由、展开时段和新建提交，先运行确认测试失败。
- [x] `src/app/{AppShell,router}.tsx` 加「AI 模型定价」导航和 `/platform/ai-model-prices`。在 `src/lib/{types,queries}.ts` 集中定义 API 类型和 hooks。使用现有加载、错误、空状态、表格、按钮、备注明细和居中 Dialog。支持星期快捷选项与单天选择、添加及移除时段。禁用保存期间的关闭，失败留住输入。
- [x] `src/features/platform/AIModelsPage.tsx` 移除成本列和成本表单，保留加价倍率。更新其用例，验证模型保存不提交价格字段。金额保留字符串精度。时间表单显式使用 +08:00。
- [x] 验证路由、展开、提交和切换模型，跑管理端 typecheck、lint、test、build 以及服务端 gofmt、go vet、golangci-lint、go test 和相关 MySQL 集成用例。

## 3. 收尾

- [x] 用实际管理端本地页面核对简版原型。更新父仓服务端及管理端代码地图。独立代码评审后修正阻塞项。
- [x] 本次交付定价配置与时段匹配。工作空间实际扣点、上游使用量账本和测试环境部署由对应任务接入。

Claude 联合评审后的决定见任务 1。新增测试覆盖周日和工作日跨零点。已生效但停用的版本标出「定价未启用」。选择时同时显示连接名称和上游模型 ID，同名时附连接配置 ID。当前仓库没有 AI 模型删除接口。实际扣点由工作空间额度任务接入。

最终代码复审指出跨零点和迁移重跑用例缺少自动覆盖，已补齐并通过。实际本地页面验证了迁移旧价、保存版本、时段展开、重叠报错、编辑基准价，以及桌面宽度 1120 下的弹窗操作。相关 MySQL 集成用例通过，管理端的 137 项用例通过。管理 API 的带 integration 标签整包检查仍有基线编译错误，`platform_tenants_integration_test.go:405` 使用旧的 `UpdatePassword` 参数签名。
