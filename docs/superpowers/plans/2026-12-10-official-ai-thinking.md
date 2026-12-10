# 公众号 AI 思考浮层实施计划

> 在当前 `develop` 工作树内使用 executing-plans 和 test-driven-development 执行。保留已有的 SSE 写作改动和旧客户端契约。

## 已确认的设计

以局域网原型 `official-ai-thinking-v2.html` 为准。写文案和续写在编辑器光标旁显示同样的浮层。改稿在候选区等待，原文选区保持高亮。排版在手机预览区等待，审稿在 AI 结果区等待。

浮层显示「正在思考」和操作名称，提供停止按钮。等待模型首包时显示「等待模型返回…」。模型有思考增量时，只保留最近一行，在换行时滚动。长行显示最新文本的尾部。写文案、续写和改稿收到可见正文增量后收起浮层。排版和审稿收到已验证的结构化结果后收起。停止、失败、切篇和过期时清除思考信息。

Claude 评审后确认，纯空白增量不结束思考，同一个模型分片同时携带思考与可见正文时按此顺序转发。已隐藏的自动初稿入口不启用思考浮层。计费用量仍取提供商最终 usage，`SaveUsage` 和 `Finish` 使用脱离请求取消的限时上下文。补测只收到思考便取消的场景。浮层按编辑器滚动和窗口变化更新位置，续写提交时保留编辑器键盘焦点。切离结果页签或滚离光标后，右栏保留停止入口。

## 1. 从提供商到 SSE 的思考增量

- [x] 在 `wx-component-pro-server/internal/oaedit/client_test.go` 加入提供商返回 `reasoning_content`、`content` 和最终 `usage` 的流式样例。断言两个字段分开传递，最终用量与原契约一致。在 `internal/userapi/official_ai_test.go` 断言只有 `Accept: text/event-stream` 且携带 `X-AI-Reasoning: 1` 的客户端收到 `{ "type": "reasoning", "text": "…" }`，正文及结构化结果保持既有格式。
- [x] 运行 `go test ./internal/oaedit ./internal/aicredit ./internal/userapi`，确认新增断言暴露缺失的事件。
- [x] `internal/oaedit/model.go` 定义 `ModelDelta{Content, Reasoning string}`。`client.go` 从 OpenAI 兼容 Chat Completions 的 `delta.content` 和 `delta.reasoning_content` 解码。`aicredit/service.go` 透传同一回调，沿用最终用量的计费逻辑。`agent.go` 只将正文送进段落处理和结构化校验，在首段可见正文之前发出独立的思考事件。`userapi/official_ai.go` 保留原 NDJSON 和 SSE 响应，按客户端请求头转发新增事件。沿用现有草稿权限、流式取消、超时和审计路径，思考文本不写入日志或数据库。
- [x] 跑定向测试，核对无思考字段的提供商和未声明支持的客户端。供应商字段参考 [DeepSeek Chat Completions](https://api-docs.deepseek.com/api/create-chat-completion/)。项目不额外开启供应商的思考模式，已有参数继续决定模型行为。

## 2. 控制台状态与定位

- [x] 在 `wx-component-pro-console/src/lib/officialAi.test.ts` 增加混合思考、正文的 SSE 测试。在 `src/pages/officialContent/aiThinking.test.ts` 覆盖同一行分包、跨包换行、连续空行、超长尾部以及输出开始后丢弃迟到的思考。
- [x] `src/lib/officialAi.ts` 声明 `X-AI-Reasoning: 1` 并解析独立 `reasoning` 事件。`useAiEditing.ts` 只在等待结果时保存最近一行，首次正文或结构化结果清除浮层，确认思考事件不会调用正文或候选写入分支。每次任务从空状态开始。
- [x] `src/pages/officialContent/AiThinking.tsx` 渲染一行遮罩、换行过渡和停止按钮。`DraftEditor.tsx` 和 `RichText.tsx` 将写文案和续写定位到发起时的光标，`AiPopup.tsx` 复用原有坐标和空间不足时翻转的逻辑。续写输入在运行时暂时隐藏，首字前失败可继续编辑原要求。`AiResults.tsx` 在预览或候选结果所在页签放置其他任务的浮层，切换页签时仍可停止。`content.css` 复用当前主题变量和减少动态效果设置。
- [x] 运行控制台测试及构建，确认只读、草稿保护、续写 Esc、改稿高亮和一步撤销继续有效。

## 3. 验收

- [x] 在本地编辑器验证五种入口、首字前后切换、最新一行、停止及早期失败。布局遵循当前桌面编辑器，手机原型用来审阅位置。
- [x] 运行控制台 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`，以及服务端 `gofmt -l .`、`go vet ./...`、`golangci-lint run`、`go test ./...`。
- [x] 更新工作区 `docs/code-map/{server,console}.md`，核对变更范围。当前阶段在本地实现与验证。
