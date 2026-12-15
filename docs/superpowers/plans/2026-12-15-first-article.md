# 下单前首篇推广图文 Implementation Plan

> 范围已调整。这份计划保留为历史提案。本轮采用[自然语言对话成稿设计](../specs/2026-12-15-guided-compose-design.md)，取消产品档案与文档导入。本轮不实施自动保存、自动审稿及合并发布。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 运营者给产品资料或一个话题，单次生成可审阅的平台图文，人工审核后一次确认提交微信公开发布。

**Architecture:** 在现有平台单篇空稿中编排 compose、资产上传、草稿保存、review 和发布。复用微信推送及发布版本校验。产品资料本机可选复用，默认文字封面不依赖生图服务。

**Tech Stack:** Go 1.25.7、Gin、React 19、Ant Design 6、Tiptap、Node 24、Vitest。

## Global Constraints

- [设计提案](../specs/2026-12-15-first-article-design.md) · [输入材料](../specs/2026-12-15-xiadanqian-brief.txt) · [对照样稿](../specs/2026-12-15-xiadanqian-first-article.md)。按测试环境现有配置规划。未完成项不视为已上线。
- 当前 develop 工作树。控制台文件相对 wx-component-pro-console，服务端相对 wx-component-pro-server。先核对并行的 Agent 图片请求改动，不覆盖其字段或测试。每步只提交本任务路径，子仓提交后同步父仓指针。
- 所有 ID 保持字符串。附件通过现有账号范围的 draft-assets 读写。无新数据库表、无新模型、无定时任务。前端沿用居中对话框、桌面布局与原位错误。
- 本次自动化只覆盖单篇平台稿，保留旧入口。自动写稿仅使用原有文本计费，图片模型默认为停用。未获人工确认不得触发微信写操作。

---

### 1. 让产品资料替作者写提示词

**文件**　控制台 src/workspace.tsx、src/pages/officialContent/{DraftEditor.tsx,AiWriting.tsx}，新增同目录 articleBrief.ts、articleBrief.test.ts。

- [ ] 在 articleBrief.test.ts 先覆盖产品名无事实、导入 UTF-8 文本、话题切换和同浏览器不同登录人。只提供「下单前」应显示一次事实追问，点击生成不会请求模型。用「为什么总忘记记账」切到话题时，断言请求不含产品名、图片 ID 或上一份资料。
- [ ] 在控制台跑 `npm run test -- src/pages/officialContent/articleBrief.test.ts`，确认缺少入口函数导致失败。按下面的纯函数建立输入边界，接入现有 AIRequest。自由话题可只填主题，产品资料可编辑，导入时读取「产品名」行。默认不勾选记住。

```ts
type Brief = { kind: 'product' | 'topic'; name: string; facts: string; topic: string; screenshot?: string; code?: string }
export function composeInstruction(b: Brief) {
  if (b.kind === 'topic') return b.topic.trim()
  if (!b.name.trim() || !b.facts.trim()) return ''
  return [
    '请写一篇公众号产品介绍，用一个真实功能展示操作、结果和下一步。',
    '只用下列资料。示例写成示例，不虚构体验、价格、数据、上线状态或链接。',
    b.screenshot ? '有一张操作结果截图。' : '没有截图，不要写见下图。',
    b.code ? '文末将附正式小程序码。' : '只用文字引导，禁止提到扫码。',
    JSON.stringify({ product: b.name.trim(), facts: b.facts.trim(), topic: b.topic.trim() }),
  ].join('\n')
}
export function briefKey(account: string, tenant: string, appid: string) {
  return 'wechat-workspace:article:' + JSON.stringify([account, tenant, appid])
}
```

- [ ] 从 workspace.tsx 把 account.account_id 传入 OfficialDraftEditor，按 briefKey 读写一份自愿保存的资料。失效图片移出本次请求并提示补传。清除仅作用于当前键。产品名和样稿不进入应用常量。
- [ ] 重跑测试确认通过。在空稿导入输入材料，检查生成前的点数说明、素材用途、话题切换和账号隔离。提交本步。

### 2. 一次成稿，自动放入真实素材和封面

**文件**　服务端 internal/oaedit/{prompts.go,model.go,compose.go,prompts_test.go,compose_test.go}，控制台 src/lib/{officialAi.ts,officialAi.test.ts}、src/pages/officialContent/{useAiEditing.ts,RichText.tsx,DraftEditor.tsx}，新增同目录 articleAssets.ts、articleAssets.test.ts。

- [ ] 写失败用例覆盖分片首行 JSON、旧首行无锚点、同一段落出现两次、模型输出外链、正文包含标题与列表。运行服务端 `go test ./internal/oaedit -run 'Compose|Prompt' -count=1` 及控制台 `npm run test -- src/lib/officialAi.test.ts src/pages/officialContent/articleAssets.test.ts`。
- [ ] compose 首行与事件各扩展一个可选字符串 screenshot_anchor。提示词定义为「有操作图时，逐字复制展示操作结果的一整段正文，最多 120 字，否则留空」。前端旧响应缺项按空处理。单独保留原 image_hint、image_request 契约，不把截图请求转成付费生图。

```go
ScreenshotAnchor string `json:"screenshot_anchor,omitempty"`
```

```ts
export function screenshotIndex(paragraphs: string[], anchor = '') {
  const text = anchor.trim()
  if (!text || Array.from(text).length > 120) return -1
  const index = paragraphs.indexOf(text)
  return index === paragraphs.lastIndexOf(text) ? index : -1
}
```

- [ ] 用排版后 Tiptap 的普通段落及对应位置做匹配。仅用本次上传成功的资产 ID 组装图片节点，沿用 RichText 的 draftAsset 属性。截图唯一命中才自动插入，未命中提示手动放置。文末小程序码独立追加，重试前按 ID 查重。不提交图片给文本模型。
- [ ] 工作台用 Canvas 生成 1410×600 PNG 标题封面，先测量文字、按字换行并缩小到完整可见，优先将文字置于中央正方形安全区域。用现有 uploadDraftAsset 保存。测试 1、16、32 字和中英混排，实际检查方形与宽图裁剪。有原封面时跳过。生成失败保留正文并启用上传入口。
- [ ] 重跑本步测试，确认有图有码、无图无码均没有图片模型请求。分别提交服务端和工作台变更。

### 3. 保存完成后自动审稿

**文件**　控制台 src/pages/officialContent/{DraftEditor.tsx,useAiEditing.ts,useAiEditing.test.ts,draftEditing.ts,draftEditor.test.ts,AiResults.tsx}。

- [ ] 扩展 useAiEditing.test.ts 的 runEditing 测试。用 compose 元数据、正文 delta、layout、done 模拟成功流，用 error 和手动停止模拟失败。断言最终保存的是应用版式后的正文和最后收到的标题、摘要，失败不进入审稿。
- [ ] 跑 `npm run test -- src/pages/officialContent/useAiEditing.test.ts src/pages/officialContent/draftEditor.test.ts`，确认新断言失败。让成稿完成回调拿到这一轮最终文档，先插入素材再调用 platformArticleInput，避免拿旧 React 状态保存。savePlatform 返回服务端的 PlatformDraft。
- [ ] 首次保存会切换路由并重挂载。让不随 draft_id 重挂载的 OfficialDraftEditor 持有一次性待审引用，保存成功后在导航前登记，编辑器加载对应版本且正文就绪才消费。已有草稿同样按版本触发。先清引用再调用现有 review，刷新、后退、React 重挂载不会重扣。

```ts
type PendingReview = { path: string; id: string; revision: string }
export function readyToReview(p: PendingReview | undefined, path: string, d?: Pick<PlatformDraft, 'id' | 'revision'>) {
  return !!p && !!d && p.path === path && p.id === d.id && p.revision === d.revision
}
```

- [ ] 让保存失败、审稿失败和余额不足各有明确状态。审稿失败仍可打开保存版本。改动使原建议失效。重跑本步测试，核对首次保存、已有空稿、刷新、停止、改稿后重审，提交本步。

### 4. 人工确认后只发布所见版本

**文件**　控制台 src/pages/officialContent/{DraftEditor.tsx,draftEditing.ts,draftEditor.test.ts,ContentActions.tsx}。复核服务端 internal/officialcontent/{draft_push.go,platform_publish.go,platform_publish_test.go}。

- [ ] 先测确认前无写入、取消、重复点击、保存后内容变化、版本冲突、推送结果未知、已推送同版和发布超时。用模拟请求断言成功时调用顺序是保存、推送、发布，已保存且已推送则仅发布。运行 `npm run test -- src/pages/officialContent/draftEditor.test.ts` 查看失败。
- [ ] 预览确认框显示公众号、文章和公开发布含义。仅单篇、可编辑、有草稿及发布权限且必填项齐全时显示合并操作。锁住确认快照，脏稿等待保存结果。对比经 platformArticleInput 归一后的标题、摘要、正文、封面和发布设置，有实质变化就返回预览。以下判断通过后才可提交发布。

```ts
export function canSubmitReviewed(d: PlatformDraft, revision: string) {
  return d.articles.length === 1 && !d.locked && !d.push_error &&
    d.wechat_state === 'pushed' && d.revision === revision && d.pushed_revision === revision
}
```

- [ ] 未推送用当前保存版本请求 /push，校验响应的稿件 ID 与版本。禁止 force_new。/publish 只传所审 revision。用同步执行锁防连点，结果未知回到核对和记录页，不自动重试。复用发布记录和成功锁稿。
- [ ] 重跑本步测试和 `go test ./internal/officialcontent -run 'PlatformPublish|Push' -count=1`。确认模拟微信只收到一次发布请求，失败路径零误发。提交本步。

### 5. 用首篇文章验收

- [ ] 控制台运行 `npm run typecheck && npm run lint && npm run test && npm run build`。服务端运行 `gofmt -l . && go vet ./... && golangci-lint run && go test ./internal/oaedit ./internal/officialcontent -count=1`。并行工作未结束时只核对本任务改动并单列无关失败。结构变更按 code-map-update 更新 docs/code-map/console.md、docs/code-map/server.md。
- [ ] 测试环境导入材料，不输入样稿。不上传任何图片跑一次，再用已脱敏的实机卡片截图和正式小程序码跑一次。分别记录模型、耗点、草稿版本、是否需人工补写和需修改的事实。另用纯话题检查没有产品信息泄漏。
- [ ] 作者阅读首屏能说出「要发什么消息、会得到什么」，三笔算对，能找到后续操作，无虚构承诺、无占位提示。手机预览和重开草稿后仍有封面、正确图序和可编辑正文。如必须整段重写，回到第 1 步调整事实输入和写作要求。
- [ ] 实机确认小程序能打开、样例能记账、账号有发布权限。真实文章由作者核准后再提交，核对微信结果、公开链接、原稿锁定和复制。没有授权时只验到待审稿和模拟发布，不以真实群发作测试。
