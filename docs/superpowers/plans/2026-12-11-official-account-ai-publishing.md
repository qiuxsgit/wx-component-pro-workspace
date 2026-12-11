# 微信工作台 AI 成稿与公众号发布 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 华翠网络工作室能在工作台完成「下单前」首篇推广图文的写稿、配图、编辑、推送与微信公开发布。

**Architecture:** 平台稿件和图片在工作台保存，推送把确定的保存版本写入对应微信草稿，发布复用现有微信发布任务和回调。AI 在线接口共用工作空间钱包和点值，按供应商模型、计价时点、实际服务档与用量选择价格。编辑器、草稿箱和管理端定价保留既有入口。

**Tech Stack:** Go 1.25.7、Gin、MySQL 8、Redis、GFS、React 19、Ant Design 6、Tiptap、Vite、Vitest。

**Spec:** [业务设计](../specs/2026-12-11-official-account-ai-publishing-design.md) · [UI 审阅稿](../specs/2026-12-11-official-account-ai-publishing-ui.md)

## Global Constraints

- 使用现有 `develop` 分支和工作树。每次变更只暂存本任务文件。提交子模块后按项目规则同步父仓指针。
- 公众号接口沿用现有会话和工作空间账号权限。`oa.content.manage` 管理草稿、图片及推送，`oa.publish` 发布与发布待核对。平台保存和起稿独立于微信草稿权限。
- 稿件整组包含 1 至 8 篇。SQL 主键正值由 Redis idgen 取号，MySQL 列为有符号 `BIGINT`，ID 跨端用字符串。
- 桌面最小宽度为 1120px。编辑器沿用 Ant Design 6，确认和表单弹窗居中，错误原位保留。
- 计费范围是在线文本及图片 API。沿用现有点值、倍率、工作空间余额和历史结算口径。
- 旧微信草稿及旧链接继续可用。正式推广稿通过工作台由运营者确认提交。
- 数据库集成测试使用应用过增量 SQL 的临时 MySQL。沿用 `WXC_TEST_DSN` 与 `WXCP_OFFICIAL_CONTENT_TEST_DSN`，逐项确认集成用例执行而非跳过。上线按 SQL、服务端、工作台和管理端顺序核对兼容性。
- 图片响应契约基准选用方舟 Seedream 4.0 的 `POST /api/v3/images/generations` 按 `usage.generated_images` 计张，OpenAI GPT Image 1.5 的 `POST /v1/images/generations` 按 `usage` 中分类 Token 计价。实施前以测试凭据核对模型开通和用量字段。 [方舟图片 API](https://docs.volcengine.com/docs/ark/image-generation-api?lang=zh) · [OpenAI Images API](https://developers.openai.com/api/reference/resources/images/methods/generate)

## Review Focus

- 推送微信请求超时、进程中断或部分篇目更新后失败。可核对已写入的篇目，重试不写错版本或重复建稿。
- 本地稿被修改或微信稿被外部覆盖后，从旧草稿入口直接发布。所有发布入口都拒绝过期版本。
- 微信发布回调缺失、重复、比任务写回更早到达或只确认了部分篇目。明确确认后锁住源稿，保留公开链接。
- 峰谷跨界、火山服务档回退、百炼阶梯边界与定价版本切换在同一次操作中出现。冻结覆盖可达档位，结算使用实际档位及快照。
- 生图在用户关页、响应丢失或图片保存失败后完成。同一任务只冻结和结算一次，用户能找回已扣点的图片。

---

## 文件分工与交付顺序

| 阶段 | 服务端 | 工作台、管理端和父仓 |
| --- | --- | --- |
| 1. 保存、推送与发布 | `internal/officialcontent/{platform_draft,draft_asset,draft_push,publish,repository}.go`，`internal/userapi/{official_content,platform_drafts}.go`，`internal/gfs/client.go`，`sqls/develop/develop.sql` | `src/lib/officialContent.ts`，`src/pages/officialContent/{ContentPage,Drafts,DraftEditor,Publications}.tsx` |
| 2. 在线价格与扣点 | `internal/oaedit/{pricing,price_repository,agent_billing,usage,client}.go`，`internal/aicredit/{model,cost,service,repository,ledger}.go`，`internal/adminapi/{official_ai_prices,official_ai_credits}.go` | 管理端 `src/features/platform/{AIModelPricesPage,AIModelPriceForm,AIModelBillingEditor,aiModelPricing}.tsx/.ts`，`src/lib/{queries,types}.ts` |
| 3. AI 成稿、配图与联调 | `internal/oaedit/{model,agent,prompts,image_client}.go`，`internal/officialcontent/image_job.go`，`internal/userapi/{official_ai,official_images}.go` | 工作台 `src/pages/officialContent/{RichText,AiWriting,ImageGeneration,CoverPicker,CoverCrop}.tsx`，`useAiEditing.ts`，`content.css`，父仓代码地图和能力清单 |

同一阶段的业务入口随着任务测试交付。列出的新文件以任务中描述的职责为限，现有入口所需改动就地完成。

### 任务 1 · 平台草稿和持久图片

**文件** 新建 `internal/officialcontent/{platform_draft,draft_asset}.go`、`internal/userapi/platform_drafts.go`。调整既有内容路由、GFS 客户端及开发增量 SQL。工作台修改 `officialContent.ts`、`ContentPage.tsx`、`Drafts.tsx`、`DraftEditor.tsx` 和 `draftEditing.ts`。

**契约** 在已有公众号内容前缀下增加 `GET/POST /platform-drafts`、`GET/PATCH /platform-drafts/:id`、`POST /platform-drafts/:id/copy`、`POST /draft-assets`、`GET /draft-assets/:id`。整组保存提交 `revision` 与有序 `articles`，每篇具备稳定字符串 `id`、标题、正文、封面引用及现有字段。复制提交来源的 `article_ids`，回读按原顺序排列。已有微信稿导入走 `POST /platform-drafts/import-wechat`，携带 `media_id`、微信组版本与所选篇目下标。媒体返回稳定资产 ID，通过同源权限校验读取。微信素材引用仍按当前账号解析。

- [ ] 测试 `TestPlatformDraftIncompleteRoundTrip` 验证无标题与封面的正文及图片可保存并重开，失去微信授权时仍可保存。增加 `TestPlatformDraftScopeAndRevision` 覆盖跨空间、未分配账号、过时版本和未变化保存。`TestPlatformDraftCopySelection` 验证部分篇复制、空选择拒绝、全新 ID 及无微信状态。工作台单测验证默认全选。
- [ ] 运行 `go test ./internal/officialcontent ./internal/userapi -run 'TestPlatformDraft|TestDraftAsset' -count=1`，确认缺少新契约的预期失败。
- [ ] 实现稿件版本与整组保存，草稿平台状态按租户和公众号范围查询。本地草稿保存只用现有平台权限。以版本化的安全 HTML 作为正文格式，图片用 `data-draft-asset` 记录平台资产字符串 ID。第一版保留当前 Tiptap 支持的段落、标题、列表、引用、文字标记、链接、图片及对齐。微信特有素材独立校验账号来源。沿用 GFS 存储原图与封面裁剪结果，签名地址仅用于读取，已引用的图片保留在资产库。新增文件验收覆盖真实内容类型、大小、上传归属与预览权限。
- [ ] 工作台新增 `draft_id` 编辑路径，历史 `media_id` 路径继续解析。组内切换保留尚未保存的输入，保存一次写入整组。复制弹窗按篇全选，选中出新稿。微信稿导入回读版本匹配后复制所选篇，并保留同账号可用的素材引用和原顺序。GFS 暂不可用时保留编辑状态和纯文本保存。
- [ ] 重跑 Go 目标测试与工作台 `npm run test -- src/pages/officialContent`，通过后提交相应子模块和父仓指针。

### 任务 2 · 按版本推送微信草稿

**文件** 新建 `internal/officialcontent/draft_push.go` 和测试，改动 `draft.go`、`pkg/wxopen/official_account.go`、`internal/userapi/platform_drafts.go`、开发增量 SQL，以及工作台草稿状态组件。

**契约** `POST /platform-drafts/:id/push` 请求含当前 `revision`，`POST /platform-drafts/:id/push/resolve` 提交 `media_id` 关联或确认结束待核对。返回 `pushed_revision`、`last_pushed_at`、`wechat_media_id`、`wechat_state` 与错误篇 ID。保存版本与推送版本独立。正文配图映射按目标公众号和 GFS 文件 ID 唯一，保存微信正文图片 URL。封面在单篇文章的封面引用旁保存已上传的 GFS 文件 ID 与对应的微信 `media_id`。

- [ ] 测试 `TestPushRevisionIsStableDuringSave`、`TestPushRecoversPartialWechatUpdate`、`TestUnknownPushNeedsReconcile`、`TestPushConflictOrGroupSizeChange` 和 `TestWechatHarmlessRewriteDoesNotConflict`。断言同版本的已确认篇只写一次，新版本重新比对整组，未收到创建 ID 时同请求返回待核对。核对时唯一匹配才允许关联，多个匹配或账号、时间、指纹不符时继续待核对。微信只改写已知等价格式和短期链接时仍可继续推送，真实改动保留冲突。
- [ ] 验证同一 GFS 正文图在同公众号跨稿复用、更换公众号重新上传、上传部分成功后重试只补未上传的图。验证单篇封面文件 ID 不变时复用 `media_id`，换图或重新裁剪后重新上传，所选微信永久素材直接复用。验证微信草稿保存失败后重试仍能复用成功的上传记录。
- [ ] 运行 `go test ./internal/officialcontent ./internal/userapi -run 'TestPush|TestUnknownPush' -count=1`，确认预期失败。
- [ ] 推送开始锁定快照并记录尝试，校验各篇标题、正文和封面。正文图片资产 ID 解析到 GFS 文件 ID，查询映射，缺失时上传并立即保存返回的 URL，再生成微信 HTML。封面文件 ID 与单篇已上传记录一致时复用 `media_id`，否则上传到永久素材库并记录对应关系。并行换封面时，当前文章只接收与当前文件 ID 匹配的封面上传结果。上传记录属于推送元数据，不推进稿件内容版本。
- [ ] 持久化发送快照和成功回读的每篇规范化指纹。下次覆盖前比较远端与回读基准，更新期间按每篇最后确认的基准核对。篇数变化创建新组并保留旧关联。创建结果不明时，以账号、时间窗、篇数和发送指纹核对唯一匹配。解除亦保留指纹。已知外部修改时提供冲突回读与另推确认。
- [ ] 更新工作台推送状态和错误聚焦。平台版本变化后恢复未推送，保留原微信状态及时间。保存未完成、缺必填项或者待核对时在操作点提示对应原因。
- [ ] 重跑目标测试并验证重复推送、外部改动与部分失败，提交子模块和父仓指针。

### 任务 3 · 发布、核对与原稿锁定

**文件** 修改 `internal/officialcontent/{publish,repository}.go`、`internal/userapi/{official_content,platform_drafts}.go` 和发布集成测试。工作台修改 `DraftEditor.tsx`、`Publications.tsx`、`Drafts.tsx`。

**契约** `POST /platform-drafts/:id/publish` 接受 `revision`，返回现有发布任务。任务记录平台草稿 ID、该平台版本及已推送的微信版本。复用发布记录查询与刷新。保留既有旧稿发布契约，旧入口碰到当前或历史关联的微信 ID 时改到对应平台稿版本校验。

- [ ] 测试 `TestStalePushedVersionCannotPublishFromEitherRoute`、`TestPlatformDraftPublicationLocksOnVerifiedResult`、`TestPublishEarlyCallbackAndPartialPublication` 与 `TestLegacyPublishFlagsUnresolvedPushMatch`。断言提交中禁止写入，明确失败可修订，任一篇明确已公开时锁定整组，重复或早到回调用任务查询收敛。微信稿查不到只进入待核对。旧入口匹配待核对或解除后仍有有效指纹的尝试时提示核实平台稿。
- [ ] 运行 `go test ./internal/officialcontent ./internal/userapi -run 'Test.*Publish|Test.*Publication' -count=1` 并确认新增测试失败。
- [ ] 把新入口接入现有发布任务槽位与 `publish_id` 匹配。提交前同时验证平台现存版本和微信回读版本。发布写保护和任务关联在同一数据库事务内生效。复用现有发布结果写入，在首次确认公开时持久化原稿锁和链接。通过回调或查询收敛，平台待核对只在核实远端后关联或解除。
- [ ] 工作台确认显示目标账号、篇数、各篇标题及成功后公开链接和锁定影响。未保存修改及过期版本都禁止发布。进入只读时保留原始内容预览、公开链接、逐篇复制，恢复状态时提示可执行动作。手动确认只使用当前账号的已发布图文。
- [ ] 重跑目标测试与工作台 `npm run test -- src/pages/officialContent`，通过后提交子模块和父仓指针。

### 任务 4 · 按供应商模型配置在线价格

**文件** 修改 `internal/oaedit/{pricing,price_repository,agent_billing}.go`、`internal/adminapi/official_ai_prices.go` 和开发增量 SQL。管理端修改 `AIModelPricesPage.tsx`、`AIModelPriceForm.tsx`、`AIModelBillingEditor.tsx`、`aiModelPricing.ts` 与模型价格 API 类型。

**契约** 保留 `oa_model` 的 `provider_id + model` 身份和现有价格 API，版本新增有限的 `meter`（`text_token`、`image_count`、`image_token`）、`rated_at`（`start` 或 `finish`）、`tiers`。一档可包含在线服务、星期或指定日期、起止分钟、输入和输出 Token 上下界及输出像素区间。价格项按计量单位使用十进制字符串。Token 图片配置尺寸、质量及相应输入和输出用量上限。旧三项 Token 价格与旧时段在迁移后继续按原请求开始时刻命中，同名供应商连接独立定价。

- [ ] 测试 `TestSelectPriceTierByProviderAndModel`、`TestPriceTierHolidayAndFinishBoundary`、`TestPriceTierContextAndOutputRanges` 和 `TestLegacyPriceVersionRemainsEquivalent`。在 `32,000`、`32,001`、`128,000`、`128,001` 及节假日峰时覆盖、价格版本变更点核对选档。管理端增加三类表单显示和重叠区间反馈。
- [ ] 运行 `go test ./internal/oaedit ./internal/adminapi -run 'Test.*Price' -count=1` 和管理端 `npm run test -- src/features/platform/AIModelPricesPage.test.tsx`，确认预期失败。
- [ ] 实现显式服务档、由价格管理员录入的日期覆盖、时段和区间选档。一个版本中的价格条件接受有限字段，重叠在配置提交时拒绝。管理端选择供应商与已有模型，按模式展示字段，显示北京时间，支持成本试算。按 Token 图片欠缺有效规格上限时拒绝启用。上游以其他币种结算的成本按可核对的人民币成本录入。
- [ ] 为现有版本提供兼容读写和可回读的增量迁移。应用前保留一次价格数据备份，在测试库对照迁移前后报价。新增字段只追加，回退时恢复旧应用读取兼容字段及原配置。
- [ ] 用 DeepSeek 官方、百炼和方舟有权限的在线连接捕获脱敏响应夹具，核对时段、计价时点、服务档与用量口径。只用可核实的真实用量和官方账单字段填样例。重跑目标测试并确认历史点数明细可读，通过后提交。

### 任务 5 · 实际用量与工作空间点数结算

**文件** 修改 `internal/aicredit/{model,cost,service,repository,ledger}.go`、`internal/oaedit/{client,usage}.go`、`internal/adminapi/official_ai_credits.go`。保留管理端待结算界面和工作台 AI 点数入口。

**契约** 执行器把实际 `service_tier`、开始和结束时间、请求 ID、分类 Token 或图片数量传给计价逻辑。每笔上游调用保留不可变的候选价格快照，结算记录命中的版本与档位、各计费项用量、成本、倍率、点值和实际扣点。原钱包、流水与原子状态迁移继续使用。

- [ ] 测试 `TestOnlineUsageUsesActualServiceTier`、`TestInputBandRatesWholeRequest`、`TestHoldCoversReachableBandsAndPinsVersion`、`TestMissingFinalUsageReleaseAndReview`。断言火山回退用实际服务档、百炼输入和输出都使用选中档、跨时段在原价格版本内按可达最高费用冻结。执行期间发布新版本仍用原版本。验证跨模型的成本先各乘倍率，之后合计并向上取整一次。
- [ ] 运行 `go test ./internal/aicredit ./internal/oaedit -run 'TestOnlineUsage|TestInputBand|TestHold|TestMissingFinal|Test.*Credits' -count=1`，确认新测试失败。
- [ ] 实现按价格快照和真实用量计算的结算。任务创建时固定阶段各自的模型、价格版本和倍率，所有阶段使用同一人民币点值。冻结覆盖允许用量、任务截止时间和服务档回退。有实际用量但服务档无法确定时保留待核对，有唯一可核定的档位时才自动结算。无最终用量沿用免扣点。文本超额沿用现有人工核对流程，生图已确认报价为扣点上限。历史 Token 账单及流水兼容读取。
- [ ] 重跑 Go 目标测试与集成测试，验证并行请求不会超用点数。通过后提交。

### 任务 6 · 文案成稿、版式与可持续保存的正文

**文件** 修改 `internal/oaedit/{model,agent,prompts}.go`、`internal/userapi/official_ai.go`，工作台修改 `officialAi.ts`、`AiWriting.tsx`、`useAiEditing.ts`、`aiLayout.ts`、`RichText.tsx`、`draftEditing.ts` 和 `content.css`。

**契约** 在现有 AI 流上增加空稿成稿操作，沿用 `write`、`format` 和已定义的多阶段计费，正文继续分片写入，补一个类型明确的结果事件传标题、摘要和配图建议。已有正文走现有候选写稿与确认替换。沿用任务 1 的正文格式和任务 2 的输出转换。只扩充已支持的样式属性及模型写入方式。

- [ ] 测试 `TestComposeWithoutWechatDraftCapability`，以及工作台用例 `空稿分片后标题摘要可独立补写`、`AI 中途失败保留已生成正文`、`样式保存重开与微信序列化保留`。验证一次撤销、尺寸和样式只影响选定内容、图片引用继续可读。
- [ ] 运行 `go test ./internal/oaedit ./internal/userapi -run 'TestCompose|TestOfficialAI' -count=1` 与 `npm run test -- src/pages/officialContent`，确认新增用例失败。
- [ ] 实现空稿成稿与结构排版结果。沿用已有写作与审稿入口，工作台权限和模型配置决定 AI 可用性。对实际产品截图使用用户文字说明。新增一个内置版式以及字号、颜色、行距、段距、对齐和图片尺寸。工作台允许编辑已支持的格式，特殊存量微信正文保留只读预览与原字段。
- [ ] 重跑目标测试，检查微信输出过滤不剥除已支持样式。通过后提交并同步父仓指针。

### 任务 7 · AI 图片报价、生成与取回

**文件** 新建 `internal/oaedit/image_client.go`、`internal/officialcontent/image_job.go`、`internal/userapi/official_images.go` 和对应测试。工作台新增 `ImageGeneration.tsx`，接入 `DraftEditor.tsx`、`RichText.tsx`、`CoverPicker.tsx` 和点数通知。

**契约** 在公众号内容前缀下提供 `POST /image-jobs/quote`、`POST /image-jobs`、`GET /image-jobs/:id` 及按 `draft_id`、`article_id` 读取的 `GET /image-jobs`。创建携带任务 ID、报价上限、草稿 ID、单篇 ID、用途和提示词，结果包含状态、资产 ID、冻结及实际扣点。图片成功持久化后才结算，可用资产与计费状态用同一个可恢复任务关联。管理端提供当前生图模型选择，绑定供应商模型记录，一次只启用一个并验证其有适用的图片定价。

- [ ] 用全局约束选定的 Seedream 4.0 和 GPT Image 1.5 在线端点各录一份脱敏的成功、失败和用量响应，使用固定单图规格。Token 图片上限录入并与请求参数及输出实测核对。
- [ ] 测试 `TestImageQuoteAndDeliveryByCountOrTokens`、`TestImageJobRecoversAfterClientDisconnect`、`TestImageJobDeduplicatesAndReleasesFailedSave`。幂等键按工作空间、操作者与客户端键作用，跨空间允许同一个键。在相同作用域中，同键不同稿件、提示词、用途或规格应冲突。工作台测试报价变化再确认、余额不足、已生成图可取回，以及采用与裁剪不会重复扣点。
- [ ] 运行 `go test ./internal/oaedit ./internal/officialcontent ./internal/userapi -run 'TestImage|Test.*ImageJob' -count=1` 及工作台目标测试，确认新增用例失败。
- [ ] 接入提供商凭据、按模式计量、报价冻结和可恢复的持久图片任务。供应商已调用但结果未确认时查询原任务。失败或到期释放冻结。成功图片可回收，原子记录有效扣点，主动重生成才换任务编号。上游原图入库后复用现有封面裁剪，编辑器维持纯文字生成一张图。
- [ ] 重跑测试并进行两种代表模型的真实响应核对。通过后提交并同步指针。

### 任务 8 · 整体验收和代码地图

**文件** 父仓 `docs/code-map/{server,admin,console}.md`、`docs/capability-inventory.md`，以及实际验证需要的受影响测试文件。

- [ ] 用桌面 1120px 与 1440px，按已确认 UI 稿检查键盘焦点、AI 成稿、报价、保存时可缺字段、两篇选择复制、推送后改稿和发布锁定。用示例授权异常验证工作台本地编辑可用。
- [ ] 有授权的公众号用于核对封面上传、正文样式、推送回读和手机端预览。异常路径用模拟微信服务核对，覆盖部分失败、未知响应和重复回调。公开发布在获准的测试公众号执行。若只有正式账号，等待运营者确认真实「下单前」稿及小程序码，再进行一次正式发布并查询链接。
- [ ] 服务端运行 `gofmt -l .`、`go vet ./...`、`golangci-lint run`、`go test ./...` 及 `go test -tags integration ./internal/oaedit ./internal/aicredit ./internal/officialcontent ./internal/userapi`。工作台与管理端分别运行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。
- [ ] 执行代码地图更新技能，核实新路由、表、计费模式、联调状态和父仓指针。提交对应说明和验证记录。

## Claude 联合评审记录

首轮 Claude 读取业务设计、UI 说明、实施计划及八张截图，提出正文契约依赖、微信回读比对、调价时点、图片 Token 冻结上限及真实发布边界五项高严重度问题。修订将正文格式前置，明确推送基准和未知结果关联，固定在途价格版本，给图片模型补规格及计费用量上限，并将异常发布验证安排在模拟服务。

修订版补充了发布篇目、草稿双状态、同型号跨供应商示例及两种图片报价。Claude 最终对修订后的计划确认「计划评审无阻塞，实施与真实联调按任务进行」。桌面原型在 1120px 和 1440px 验证了草稿、封面报价、复制、发布确认和定价分支。

## 实施验收

服务端 `daf70ac`、工作台 `ed2547d`、管理端 `3556a2c` 已提交到本地 `develop`。已同步代码地图和能力清单。实施保留旧微信草稿入口，平台复制导入只支持编辑器能保留的普通图文。正文原图存于 GFS，超出微信正文上传限制时使用缩小后的副本。

| 验证面 | 结果 |
| --- | --- |
| MySQL 升级及业务集成 | 在临时 MySQL 应用 `v0.0.20` 基线、增量 SQL 和平台设置迁移。公众号草稿与发布、OA 模型、扣点、GFS 客户端模拟和工作台 API 的相关集成测试均通过。 |
| 草稿推送与发布 | 模拟微信验证旧版本拒绝发布、部分篇目失败重试、外部变动冲突、推送待核对、缺失微信草稿进入发布待核对，以及发布部分成功后锁定。 |
| 工作台与管理端 | 类型检查、Lint、测试和生产构建通过，工作台 72 项、管理端 144 项。模拟浏览器在 1120px 和 1440px 检查不完整草稿、推送后改稿、发布锁定和选篇复制，另外检查成稿、样式撤销、报价变化及历史图片取回。 |
| 全量 Go 检查 | `gofmt -l .` 无输出，`go vet ./...`、`golangci-lint run`、`go test ./...` 通过。额外运行的 `adminapi` integration 构建仍受既有 `UpdatePassword` 测试参数类型错误阻塞。 |
| 真实外部联调 | 真实微信账号、GFS 及模型用量回执待联调。首篇正式稿待运营者确认内容、封面和小程序码后公开发布。 |
