# 对话式写作助手 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal** 让公众号助手能连续讨论文章、自动调用技能，也允许在句中显式选择技能。

**Architecture** 以现有 content/ai 的 chat 操作产生一个回答、追问或技能决定。工作台在流结束并核对费用和原稿后复用原技能，手动选择直接执行。

**Tech Stack** Go、MySQL、React、TypeScript、Tiptap、Vitest。

## Global Constraints

[设计和验收用例](../specs/2026-12-16-official-writing-assistant-design.md)。输入上限 32,768 字符。一次最多一个技能。切换文章清空对话。保留原有确认流程。只用当前分支，既有并行改动不得暂存或提交，按模块检查差异。

### 1. 服务端对话角色与响应

- [x] 在 server 的 internal/oaedit/chat_test.go 用模拟模型输出 `{"type":"action","skill":"rewrite","instruction":"精简"}`，验证仅允许本轮技能，覆盖 reply、clarify、无效返回及超限。先运行 `go test ./internal/oaedit -run Chat` 观察失败。
- [x] 在 internal/oaedit/{model,agent,chat,prompts,agent_repository}.go 增加 chat，在 sqls/develop/develop.sql 补独立角色和提示词。复用 internal/userapi/official_ai.go 计费流程。将配置、用量相关的角色校验补全。
- [x] 约定请求 `{operation:'chat',instruction,title,blocks,selection,cursor?:number,skills:string[],history:{user:string,reply:string}[]}`。流事件 `{type:'action',skill,instruction}` 或 `{type:'reply'|'clarify',text}`。运行 `go test ./internal/oaedit ./internal/userapi ./internal/aicredit`，检查格式和静态检查。

### 2. 输入框

- [x] console 的 src/pages/officialContent/AiChatInput.test.ts 先验证 `https://example.org` 不打开菜单，`改短/改` 仅替换末尾命令。运行 `npm test -- AiChatInput`。
- [x] 在同目录 AiChatInput.tsx 复用 Tiptap 做行内单技能节点和菜单，content.css 定义输入样式。组件导出 skills、Skill 及 ref 方法 `choose(skill)`、`clear()`、`restore(text,skill?)`。覆盖中文输入、删除和粘贴。复跑用例及类型检查。

### 3. 协议、临时上下文及管理端

- [x] 在 console 的 src/lib/officialAi.test.ts 验证 `{type:'action',skill:'publish',instruction:'发布'}` 被拒绝，在 src/pages/officialContent/aiChat.test.ts 验证按整轮裁剪及异常流终止。
- [x] 在 src/lib/officialAi.ts 和 src/pages/officialContent/aiChat.ts 解析上述协议，等待结算成功与 done，封装历史和点数合计。admin 的 src/lib/types.ts 增加 chat 及相关显示和测试。
- [x] 运行 `npm test -- officialAi aiChat` 及管理端 `npm run typecheck`，验证新角色可选。

### 4. 工作台执行和联调

- [x] 核对 console 的 src/pages/officialContent/{AiWriting,AiResults,RichText,DraftEditor}.tsx 和 useAiEditing.ts。增加测试覆盖 `reply → action → 取消`、仅移动光标、编辑正文、停止、重复事件及手动技能。
- [x] AiWriting 统一分派，提交前快照编辑状态，chat 调用结束后复核目标，保留原来的写作和预览入口。配图先确认，分开呈现对话和技能费用。清理过期状态并保留重试入口。
- [x] 跑各子仓类型、测试、lint、构建及服务端 go vet、golangci-lint，检查 diff 和设计逐项验收，更新 docs/code-map/{console,server,admin}.md。无外部凭据时使用模拟流验证，记录未实测部分。

## 验证记录

- 工作台类型检查、Lint、153 项测试和构建通过。管理端类型检查、Lint、169 项测试和构建通过。两个前端均有 Vite 大分块提示。
- 模拟 SSE 的本机 Chrome 验证覆盖普通讨论、上下文改稿及取消、手动审稿、配图确认取消、停止、正文变动、重试合计和新标题、空白稿追问、对话中断后直接成稿。
- 服务端 go test ./...、go vet ./...、gofmt 和本次涉及包的 golangci-lint 通过。全仓 golangci-lint 仍报 internal/officialcontent 既有 9 项问题，涉及 image_async.go、image_async_store.go 和 image_reconcile.go。
- 临时 MySQL 8.0 执行完整基线和增量，验证对话角色增量可重复执行并保留旧角色的启用 ID。TestAgentSchemaMigration、TestAgentLifecycle、TestBillableRunUsesPriceAndSettles 通过。
- 未部署或调用真实模型。启用时先应用本版新增 SQL 并更新服务端和管理端，在管理端为「对话」角色绑定模型、人设、工作内容和技能并启用，再更新工作台。
