# 公众号图文卡片 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** 支持双栏编辑小程序卡片、图片、文字与公众号名片，并在微信回读时核对目标。

**Architecture:** 编辑器区分块和行内原子节点。平台正文沿用 HTML 与现有图片引用，微信出站统一处理图片与本地字段，回读时保留现有指纹比对。

**Tech Stack:** React 19、Ant Design 6、Tiptap 3、Vitest、Go、x/net/html

## Global Constraints

最小桌面宽度 1120 像素。沿用现有权限、发布锁和关联微信稿回到平台稿编辑的规则。当前 develop 工作树保留并行编辑，不提交混有他人改动的子仓文件。真实联调限独立测试稿，不公开发布。

---

### Task 1 微信格式及草稿回读

在 wx-component-pro-server/internal/officialcontent 下修改 platform_html.go、platform_draft.go、draft.go、draft_push.go，增加 article_cards.go 与 article_cards_test.go。消费 parsePlatformHTML、platformAssetID、walkPlatformImages，提供 changedCard(sent, got string) string。
- [x] 先用 `if got := sanitizePlatformContent(body); !strings.Contains(got, "data-miniprogram-appid") { t.Fatal(got) }` 及名片、非法属性、素材 ID、链接丢失样例运行 `go test ./internal/officialcontent -run Card`，确认现有清洗丢失卡片。
- [x] 限定 mp-miniprogram、mp-common-profile、a 上的卡片属性。封面走现有素材归属检查，上传后写入 data-miniprogram-imageurl。直接保存只转换用户提交的正文。用 `if kind := changedCard(sent, got); kind != "" { return fmt.Sprintf("第 %d 篇的%s与提交内容不一致，请核对微信草稿。", index+1, kind) }` 区分卡片冲突。直接写入的响应增加可选 card_warning，保留 media_id。
- [x] 重跑包测试，覆盖三种小程序形式和公众号标识的差异，确认读失败不报成功。

### Task 2 正文往返和编辑保护

在 wx-component-pro-console/src 下增加 lib/articleCards.ts、pages/officialContent/ArticleCardNode.ts、articleCards.test.ts，修改 lib/officialContent.ts、pages/officialContent/{draftEditing,chatEditing}.ts 和 DraftEditor.tsx。
- [x] 以 `expect(profileID('https://mp.weixin.qq.com/s?__biz=MzEyMw%3D%3D')).toBe('MzEyMw==')`、节点撤销和 AI 改写选区案例运行 `npm test -- articleCards`，先见失败。
- [x] 解析和输出受支持的标签。使用 `Node.create({ name: 'articleCard', group: 'block', atom: true })` 与对应行内节点。正文预览和编辑使用相同 DOM，未识别的复杂正文保持只读。用 `if (saved.card_warning) { setCardWarning(saved.card_warning); setRefreshRequired(true); return }` 在重载前保留本地文本并显示微信草稿标识。
- [x] 重跑 Vitest，验证 `profileID(value: string): string`、重新载入、AI 不吞掉跳转内容和样式。

### Task 3 双栏插入及验收

在同一 pages/officialContent 下增加 CardDialog.tsx，修改 RichText.tsx、content.css。复用工作空间授权方列表、现有图片上传 API 和 Task 2 的节点。
- [x] 在本地 Chromium 用 `page.getByRole('button',{name:'小程序',exact:true})` 检查入口，确认旧版不存在。
- [x] 通过 `<Modal centered width={866} />` 布局表单和预览，按账号类型筛选、手填、切换形式、编辑、删除。选中图片或文字时仅替换原选区，取消不修改正文。
- [x] 浏览器检查两类稿件、1120 与 1440 宽度、已有卡片再编辑、撤销、预览及放大。执行控制台 typecheck、lint、test、build 和服务端 gofmt、vet、golangci-lint、go test。按实际改动同步 docs/code-map 与能力清单。检查 git diff --check。


## 验收记录

控制台和服务端在原 develop 工作树上验证。浏览器使用隔离的本地接口响应，覆盖两类稿件、四种形式、旧稿往返、手输与账号列表、复用图片、编辑删除与撤销、专注写作、回读警告和放大预览。微信真实草稿接口和手机内跳转尚未联调。

服务端全仓 Lint 存量问题位于 image_async.go、image_async_store.go、image_reconcile.go，未随本次改动处理。
