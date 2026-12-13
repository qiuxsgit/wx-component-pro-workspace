# 文本 AI 累计冻结实施计划

**目标**　移除文本 Token 上限，按已产生的消耗冻结并在会话结束时结算。

**实现**　复用 `aicredit` 的钱包事务和单笔运行流水，在模型输出与轮次结束处更新用量和冻结。工作台根据流式结束事件保留部分结果。管理端只显示模型加价倍率。

- [x] 在 `internal/aicredit/service_integration_test.go` 覆盖零初始冻结、余额不足停止、取消后结算和供应商用量超出余额。
- [x] 修改 `internal/aicredit/{service,repository,model,text_hold}.go`，让文本运行逐次更新冻结，并在 `Finish` 仅扣可支付点数。使用 MySQL 验证扣点相关集成用例。
- [x] 修改 `internal/oaedit/{agent_billing,agent_repository,client,usage}.go`，由有效文本定价决定计费可用性，省略模型请求中的输出上限字段。验证价格档与用量明细测试。
- [x] 在 `AIModelBillingEditor.tsx` 和 `AIModelPricesPage.tsx` 移除文本上限控件，在 `useAiEditing.ts` 和 `AiResults.tsx` 保留余额不足时已输出的文案。运行管理端和工作台的类型、规则、测试和构建检查。
- [x] 同步代码地图，核对三仓差异和相关集成用例。
