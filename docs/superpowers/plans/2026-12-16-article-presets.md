# 公众号预设排版 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal** 手动和自然语言对同一段应用相同的可调预设。

**Architecture** 在 Tiptap 段落属性中保存预设和主色，手动操作和模型预览共用样式计算。服务端校验扩展的 HTML 和排版枚举。

**Tech Stack** React、Ant Design、Tiptap、Vitest、Go。

## Global Constraints

限平台稿。保持文字、链接、列表和图片，明确命令不走模型，可一步撤销。现有 develop 工作树内按任务范围修改。

## 1. 预设和段落指令

- [x] 在控制台 src/pages/officialContent 的 articlePresets.test.ts 和 aiLayout.test.ts 写入命令定位、撤销、调色、模型一致性用例，运行 npm test -- articlePresets aiLayout 确认失败。
- [x] 在 articleTypography.ts、articlePresets.ts、aiLayout.ts、src/lib/officialAi.ts 共享预设属性和事务，复测。

## 2. 草稿存取和模型契约

- [x] 在服务端 internal/officialcontent 和 internal/oaedit 测试合法样式保留、非法值过滤和原生限制，运行 go test ./internal/officialcontent ./internal/oaedit 观察失败。
- [x] 更新 platform_html.go、draft_push.go、agent.go、prompts.go，控制台同步 draftEditing.ts 和 officialContent.ts，重跑测试。

## 3. 编辑器和对话

- [x] 在 RichText.tsx、content.css 和独立工具栏组件实现常驻第二行和锚定调色板，在 AiWriting.tsx 发送前匹配明确命令。
- [x] 运行控制台测试、类型检查、lint、构建和服务端相关检查。浏览器核对两行、换色、输入指令与撤销，更新代码地图。
