# WeChat Official Account · 公众号代码地图

三个子仓各有独立构建与部署入口。各仓 `AGENTS.md` 链接到 `CLAUDE.md`。参见[服务协作](../oa-integration.md)、[开放接口协议](../oa-web-authorization.md)和[部署](../oa-deployment.md)。

| 目标子仓 | 职责 | 开发规范 |
| --- | --- | --- |
| [wx-component-pro-oa-server](../../wx-component-pro-oa-server/README.md) | 公众号和服务号的业务接口、规则与数据 | [CLAUDE.md](../../wx-component-pro-oa-server/CLAUDE.md) |
| [wx-component-pro-oa-web](../../wx-component-pro-oa-web/README.md) | 公众号和服务号的运营页面 | [CLAUDE.md](../../wx-component-pro-oa-web/CLAUDE.md) |
| [wx-component-pro-oa-h5](../../wx-component-pro-oa-h5/README.md) | 微信用户网页授权、公众号内置业务页面 | [CLAUDE.md](../../wx-component-pro-oa-h5/CLAUDE.md) |

## 工程和接口

| 能力 | 位置 | 接口与约定 |
| --- | --- | --- |
| OA 数据库升级 | `cmd/execute-sql/main.go`、`Dockerfile`、`sqls/{publication,fans,analytics,image-link,file-storage,draft-push,union-identity,operations}.sql` | 生产 Jenkins 在首台执行本版增量 SQL，全部成功后才滚动部署。 |
| OA Server 装配 | `cmd/server/main.go`、`internal/httpapi/router.go` | `GET /health`；配置服务商才启用运营路由，同时配置 OA 主密钥启用密钥管理、OAuth 及 JS-SDK。网页授权地址由服务商按请求提供。 |
| MCP 运营写入 | `internal/httpapi/mcp_actions.go`、`internal/officialcontent/{text_edit,fans,delivery,schedule,worker}.go`、`internal/officialreply/service.go` | `mcpAction` 提供直传、单篇封面及插图、生图、粉丝汇总、菜单、回复、发布、群发及任务管理。高影响操作只接受服务商签名信封中的 `approved`。队列在执行前使用 `provider.MCPGrant.Check` 复核签发人权限。 |
| MCP 运营工具 | `internal/httpapi/{internal,mcp,mcp_operations}.go`、`internal/provider/access.go` | 服务商签名 POST `/internal/oa/mcp`。核验归属、成员和令牌权限，复用单篇服务和 `internal/officialcontent/text_edit.go`，提供运营查询、Markdown 编写和原文定位改稿。推送只生成确认预览，页面提交 `mcp_push` 时 `ConfirmMCPPush` 向服务商复核。 |
| OA Redis | `internal/cache/cache.go` | `NewRedisClient` 供服务端与 `cmd/migrate-operations` 的目标库共用，读取 `REDIS_DB`，默认 0。迁移源库独立使用 `SOURCE_REDIS_DB`。 |
| 独立站交接 | `internal/httpapi/handoff.go`、`internal/provider/client.go` | `provider.Client.ConsoleOrigins` 通过内部签名接口读取两个工作台地址及 `oa_auth_origin`，`NewOrigins` 校验两个必填的独立站来源，`validTarget` 和 `operationQuery` 限定完整子页标识及业务参数，`RegisterConsole` 装配 `GET /api/oa/v1/handoff/start`、`POST /api/oa/v1/handoff/complete`；`Redeem` 签名兑换后写入专属主机 Cookie。`GET /api/oa/v1/handoff/console` 按当前配置返回微信工作台，支持账号详情、事件转发、通知、个人设置和退出确认。 |
| 工作台品牌 | `internal/httpapi/handoff.go`、`internal/provider/client.go`、`src/lib/api.ts`、`src/ui.tsx` | `BrandProvider` 通过同源 `GET /api/oa/v1/site` 读取名称、图标及公众号关注信息，应用到浏览器标签和侧栏。`provider.Client.Site` 调用服务商签名接口 `/api/v1/internal/oa/site`。 |
| 运营入口与会话 | `internal/httpapi/operator.go`、`internal/provider/client.go` | `GET /api/oa/v1/tenants/:tid/authorizers/:appid/context` 仅接受并续期独立站 `__Host-wxcp_oa_session` 引用，通过签名服务接口实时检查会话和账号范围。返回权限列表、昵称、脱敏手机号、空间名称和账号列表（含 `head_img`）。 |
| 运营接口 | `internal/httpapi/operations.go`、`internal/provider/client.go` | `RegisterOperations` 在账号下挂载 `/operations/tenants/:tid/…`。`internal/userapi/api.go` 的 New 挂载本地业务，`internal/provider/access.go` 核验归属、权限和令牌。仅工作空间读取和文本 AI 经 `Client.Operate` 调用服务商。令牌子码 50202 和微信 61004 均在内容和菜单页提示检查出口 IP 白名单。 |
| 接入密钥 | `internal/httpapi/keys.go`、`internal/openkey/` | 运营账号路径下 `GET/POST /access-keys`、`POST /access-keys/:id/revoke`；P-256/HKDF，一次性明文由前端派生，按账号和归属版本绑定，签名的 nonce 由 Redis 去重。 |
| 网页授权、身份交换 | `internal/httpapi/oauth.go`、`internal/weboauth/` | `POST/GET /oauth/authorize`、`POST /oauth/wechat/complete`、`POST /oauth/exchange`；`weboauth.Service.AuthOrigin` 实时读取网页授权来源，授权入口校验 Host，完成请求校验 Host 和 Origin。Redis 绑定并原子消费 ticket/state/业务码，校验 PKCE；服务商负责代换微信码。`internal/provider/client.go` 将换码子码 50201 转为 `ErrInvalidIdentity`，`weboauth.errorRedirect` 回跳 `server_error`。 |
| 开放平台绑定版本 | `internal/provider/{access,client}.go`、`internal/weboauth/{service,identity}.go` | `provider.OpenAccount` 与归属版本分开。网页授权 `Start/Complete/Exchange` 保存或核验快照。未纳管账号沿用旧身份记录。 |
| 单人 UnionID 查询 | `internal/httpapi/{internal,unionid_contract_test}.go`、`internal/officialcontent/unionid.go`、`pkg/wxopen/official_fans.go` | `RegisterInternal` 挂载签名 `POST /internal/oa/unionid`。通过 `AccountAccess` 复核，`LookupUnionID` 未命中时使用 `FanUnionID` 查询微信。[服务协作](../oa-integration.md#开放平台绑定和-unionid-查询) |
| 工作空间统计导出 | `internal/httpapi/{internal,analytics}.go`、`internal/officialcontent/{analytics_export,analytics_sync}.go`、`pkg/wxopen/analytics.go` | 签名 `POST /internal/oa/analytics` 通过 `AccountAccess` 复核归属。`ExportAnalytics` 按日导出概览、关注来源和按发表日统计的图文，独立检查权限集 7 和 2。复用 `official_analytics_day` 与刷新锁。 |
| 身份映射 | `internal/unionidentity/store.go`、`internal/officialcontent/{fan_sync,fans}.go` | `cmd/server/main.go` 将 `unionidentity.Store` 注入 `weboauth.IdentitySQL` 和内容服务。按 `Scope` 调用 `Lookup/Save`，同步时写入版本，`listFans` 按版本和冲突状态过滤。 |
| JS-SDK | `internal/httpapi/jssdk.go`、`internal/jssdk/` | `POST /jssdk/sign`；按 AppID 和归属版本缓存票据，Redis 并发合并刷新，保留 URL 原文计算签名。 |
| 绑定版本迁移 | `sqls/init.sql`、`sqls/union-identity.sql` | `oa_union_identity` 按 `(binding_id,openid)` 唯一，`official_fan.binding_id` 可空。`Dockerfile` 打包，`cmd/execute-sql/main.go` 执行增量，`internal/migration/sequences.go` 恢复序列。 |
| OA 数据 | `sqls/init.sql` | `oa_access_key` 存加密凭据和配置；`oa_wechat_identity` 按二进制 `(appid,openid)` 唯一，存历史 UnionID；主键由 `wxcp:oa:idseq:` 分配。 |
| OA Web 桌面布局 | `src/main.tsx`、`src/style.css`、`src/Workbench.tsx`、`src/ui.tsx`、`src/Workbench.test.tsx`、`src/navigation.test.tsx` | `AccountLayout` 校验参数，`AccountWorkspace` 按空间和 AppID 复用，切栏目使用站内路由，恢复焦点时后台核验。`WorkbenchLayout` 顶栏显示公众号头像、切换菜单和可复制的 AppID。`UserActions` 复用 `src/WorkspaceCredits.tsx` 的点数余额和流水，`src/routes.ts` 的 `consoleUserPath` 将通知、个人设置和退出确认交给微信工作台。侧栏按 `can_manage_keys` 显示密钥入口，无权限深链展示运营首页和权限提示。 |
| OA Web 路由与页面 | `src/router.tsx`、`src/Workbench.tsx`、`src/routes.ts`、`src/pages/{AccessKeys,Docs}.tsx`、`src/lib/{api,accessKeys}.ts` | `routes` 定义独立站 `/tenants/:tid/authorizers/:appid` 嵌套路由、运营首页索引、`/access-keys`、`/docs` 和 404。`parseRoute` 通过 `matchRoutes` 复用路由树。`vite.config.ts`、`docker/nginx.conf.template` 和 `docker/standalone.conf` 从根目录提供静态资源及深链接入口。 |
| OA H5 授权回跳 | `h5/oauth/callback/index.html`、`src/main.tsx`、`src/{callback,complete}.ts` | 授权域 `/oauth/callback` 由 React 共用入口处理回跳，先清理地址栏，再同源提交并跳转固定登记回调。 |
| OA H5 小程序备用网页 | `h5/wechat-upgrade/index.html`、`src/WeChatUpgrade.tsx`、`src/main.tsx`、`vite.config.ts`、`docker/nginx.conf.template` | 公众号 H5 域的 `/wechat-upgrade` 预渲染升级提示并由 React 接管，无需授权。与授权回跳[分域部署](../oa-deployment.md)。 |

## 运营工作空间

`src/Workbench.tsx` 的 `Overview` 在账号根页挂载 `OperationsWorkspace`。单号侧栏切换运营首页、内容管理和运营日历，旧 `?view=topics` 转到当前账号 `/content/drafts?view=board`，`src/routes.ts` 的 `operationsPage`、`operationsPath` 在账号路径上处理 `?view=topics` 与 `?view=calendar`，登录交接后恢复视图。`src/router.tsx` 和 `WorkspaceLayout` 仍处理 `/tenants/:tid/workspace` 及其 `/topics`、`/calendar` 子页。`src/pages/operations/{Workspace,Home,Board,Calendar,Details,TopicForm}.tsx` 和 `src/lib/operations.ts` 负责账号筛选、待处理、选题看板、周月历和详情。选定具体账号后进入原编辑器或发布流程。

`cmd/server/main.go` 通过 `RegisterConsole` 装配 `WorkspaceRoutes`。前缀为 `/api/oa/v1/tenants/:tid/workspace`。`internal/httpapi/operator.go` 经 `internal/provider/client.go` 的 `WorkspaceSession` 复核成员及账号归属。除上下文外，业务路由在 `internal/httpapi/workspace.go`，调用 `internal/officialcontent/{topics,operations}.go`。

| 方法 | 路径 | 实现与范围 |
| --- | --- | --- |
| GET | `/context` | `operator.go` 返回成员、空间、角色、权限和可见账号，归属版本仅在服务间使用。 |
| GET | `/overview` | `operations.go` 的 `Overview` 汇总可见账号任务。有 `oa.content.manage` 时同时返回选题、计划和平台稿。 |
| GET | `/performance` | `Performance` 要求 `oa.analytics.view`，只读近 30 个统计日缓存，延迟和缺失值保留为空。 |
| GET | `/topics/:id`、`/drafts/:id/topic?appid=…` | `topics.go` 的 `GetTopic` 和 `operations.go` 的 `DraftTopic` 要求内容管理权，只返回可见分配。 |
| POST / PATCH | `/topics`、`/topics/:id` | `topics.go` 的 `SaveTopic` 新建或按版本更新选题。选题最多分配给一个号。`?appid=…` 将选题与计划访问限定到当前号。存量多号选题编辑时复制当前分支并迁移该计划，不改其他号。 |
| POST | `/plans/:id/start` | `StartPlan` 在事务中锁定分配，重复开稿返回已有稿件。 |
| PUT | `/plans/date` | `SetPlanDate` 更新计划日，也可为旧稿首次排期。空日期取消安排。 |

写操作要求 `oa.content.manage`，由 `internal/httpapi/audit.go` 记录审计。接管条件和日期语义见[服务协作](../oa-integration.md#运营工作空间)。

## 公众号运营

`src/pages/Operations.tsx` 根据当前账号和权限加载内容管理 `/content`、图文编辑器 `/editor`、自定义菜单 `/menu`、关联小程序 `/mini-links`、自动回复 `/auto-reply`、粉丝管理 `/fans`、数据分析 `/analytics`。`src/routes.ts` 处理栏目和登录恢复。`src/lib/api.ts` 的 `operationURL` 生成同源运营地址。`src/lib/{projects,workspaceCredits}.ts` 读取项目和点数。

下表路径分别相对 `wx-component-pro-oa-server` 和 `wx-component-pro-oa-web`。

| 功能 | 公众号服务端 | 公众号工作台 |
| --- | --- | --- |
| 素材、草稿、图文与发布 | `internal/userapi/official_content.go`、`internal/officialcontent/` | `src/pages/officialContent/` |
| 定时发布、群发与预览 | `internal/userapi/official_delivery.go`、`internal/officialcontent/{schedule,worker,delivery,mass_result,mass_settings}.go`、`pkg/wxopen/mass.go` | `src/pages/officialContent/{PublishDialog,AudiencePicker,Schedule,MassSettings,Publications,PublicationActions}.tsx`、`publishing.ts`、`publishing.css` |
| 粉丝和关联标签 | `internal/userapi/official_fans.go`、`internal/officialcontent/{fans,fan_sync,fan_tags}.go`、`pkg/wxopen/official_fans.go` | `src/pages/{Fans,FansIdentity,FansTags}.tsx`、`src/lib/fans.ts`。有效关注为默认筛选，去群发先选微信草稿。 |
| 图文和群发分析 | `internal/userapi/official_analytics.go`、`internal/officialcontent/{analytics,analytics_sync}.go`、`pkg/wxopen/analytics.go` | `src/pages/{Analytics,AnalyticsGraph}.tsx`、`src/lib/analytics.ts` |
| 图文写作助手 | `internal/httpapi/writing.go`、`internal/userapi/official_images.go`、`internal/officialcontent/image*.go` | `src/pages/officialContent/AiWriting.tsx`、`src/lib/officialAi.ts` |
| 关联小程序 | `internal/userapi/mini_links.go`、`pkg/wxopen/mini_links.go` | `src/lib/miniLinks.ts`、`src/pages/miniLinks/{MiniLinks,LinkDialog}.tsx` |
| 自定义菜单 | `internal/userapi/official_menu.go`、`internal/officialmenu/` | `src/pages/officialMenu/` |
| 自动回复 | `internal/userapi/official_reply.go`、`internal/officialreply/` | `src/pages/AutoReply.tsx` |

服务商保留用户管理、会话（`internal/usersession/`）、账号授权、令牌、权限校验、微信回调验签解密和事件转发。匹配在 OA 执行，未命中转发见服务商 `internal/bootstrap/assemble.go`。工作台保留登录、工作空间、成员及账号管理。模型配置和工作空间点数等共享能力按原入口维护，见[管理端地图](admin.md)。

平台稿直达手机预览或发布时，`src/pages/officialContent/{DraftEditor,DraftPushDialog,Drafts}.tsx` 复核整组版本及微信稿。`internal/officialcontent/{draft,schedule}.go` 的 `DraftStatus` 仅在微信回读与推送基线一致时标记 `push_matched`。

`internal/officialcontent/schedule.go` 的 `validSchedule` 校验新增定时和改期，前端共用 `Schedule.tsx` 和 `publishing.ts`。`internal/httpapi/internal.go` 注册签名 `POST /internal/oa/publish/run-due`，由 `internal/officialcontent/worker.go` 的 `RunPublishDue` 按调度模式计数或领取首次定时任务。见[部署与回滚](../deployment.md#87-公众号定时发布与群发)。

## 公众号工作台编辑功能

下表路径相对 `wx-component-pro-oa-web`。`src/router.tsx` 在账号布局下分别挂载工作台和全屏编辑器，`src/pages/Operations.tsx` 提供运营数据。

| 功能 | 路径 | 行为 |
| --- | --- | --- |
| 小程序备用网页 | `src/pages/MiniProgramFallback.tsx`、`src/pages/officialMenu/ActionFields.tsx`、`src/pages/officialContent/CardDialog.tsx` | 自定义菜单的跳转小程序动作和文章中的小卡片、图片、文字共用 `MiniProgramFallback`，可手填或点击「填入微信升级页」。菜单保存到 `url`，正文链接保存到 `href`。 |
| 公众号内容管理 | `src/pages/officialContent/{ContentPage,Materials,Drafts,PlatformDrafts,Publications,ArticleDetail}.tsx` | `ContentLayout` 共享页签及能力请求，`CapabilityLayout` 处理依赖微信能力的页面。账号下 `/content/drafts`、`/content/wechat-drafts`、`/content/materials`、`/content/records`、`/content/settings` 分别进入文章库、微信草稿、素材库、发布记录及群发设置。仅发布记录通过 `job` 定位任务。微信草稿、历史图文和发布详情通过 `ArticleDetail` 共用逐篇手机预览，`ArticlePreview` 读取账号头像和昵称，`content.css` 限定手机比例与正文滚动区域。 |
| 文章库与分组 | `src/pages/officialContent/{ArticleLibrary,ArticleRows}.tsx`、`articleLibrary.css`、`src/lib/articleLibrary.ts` | 当前账号 `/content/drafts` 按篇检索和整理，按组分页。与微信草稿共用首篇行、列头收展和封面预览。`/editor?draft_id=…&article_id=…` 由 `routes.ts` 与 `DraftEditor.tsx` 恢复到目标篇目。 |
| 创作看板 | `src/pages/operations/{AccountBoard,TopicForm}.tsx`、`accountBoard.css` | `/content/drafts?view=board` 按当前号独立加载选题、创作中、已定时、已完成，逐列滚动、游标分页，发布任务指向原任务记录。 |
| 公众号正文卡片 | `src/lib/articleCards.ts`、`src/pages/officialContent/{CardDialog.tsx,ArticleCardNode.ts,ArticleDetail.tsx,RichText.tsx,DraftEditor.tsx,chatEditing.ts}` | 两类草稿共用双栏弹窗，选工作空间已授权账号或手填。小程序支持卡片、小卡片、图片、文字。小卡片（`compact`）只显示头像、名称和简介。公众号名片接受标识或含 `__biz` 的文章链接。`readCard`、`cardHTML` 处理正文往返，`previewArticle` 兼容微信回读的名称标签与嵌套样式，和编辑器共用 `cardView`。`PreviewBody` 在手机预览和只读正文中处理卡片点击，仅提示在微信内跳转。改写跳过含卡片的选区。微信稿保存返回 `card_warning` 时保留输入并提示核对。 |
| 单篇保存与推送确认 | `src/pages/officialContent/{DraftEditor.tsx,draftEditing.ts,DraftPushDialog.tsx}`、`src/lib/officialContent.ts`、`src/{routes.ts,Workbench.tsx}` | `savePlatformArticle` 按篇保存及回填，保留其他篇编辑状态。整组推送前重读版本及差异，`mcpPushRequest` 解析确认参数。令牌设置经 `page=tokens` 回工作台。 |
| 公众号正文 Markdown | `src/pages/officialContent/{RichText.tsx,articleMarkdown.ts,MarkdownPaste.tsx,articleTypography.ts,QuickToolbar.tsx,content.css}` | 两类草稿共用 `ArticleMarkdown` 和列表快捷输入。代码块启用 Tab 缩进，平台稿的 `BlockAppearance` 处理预设段落回车退出，`QuickToolbar` 在光标上方定位加号。`markdownArticle` 解析粘贴内容，`useMarkdownPaste` 预览排版与原文，按原选区一次写入或取消。OA 服务端 `internal/officialcontent/platform_html.go` 仅为 ol 保留合法的 start 起始编号。 |
| 公众号正文代码高亮 | `src/pages/officialContent/{articleHighlight.ts,RichText.tsx,draftEditing.ts,content.css}` | `ArticleHighlight` 用编辑器装饰实时着色，`highlightArticle` 将语法颜色写为行内样式，`articleCodeLanguage` 识别可恢复颜色的语言。OA 服务端 `internal/officialcontent/platform_html.go` 的 `cleanPlatformAttributes` 只在 pre 直接子元素 code 上保留合法的 language-* 类名。 |
| 平台稿富文本兼容 | `src/pages/officialContent/{RichText.tsx,draftEditing.ts,articleTypography.ts,RichText.test.tsx}` | `hasUnsupportedBody` 判断正文可编辑性。平台稿通过 `ArticleTable` 和 `BlockAppearance` 读写表格及单元格样式，列宽保存在单元格上，合并格的 `data-oa-widths` 记录拆分比例，`renderWechatPresets` 在推送副本上移除。只读预览与初始化不回写正文。服务端 `internal/officialcontent/platform_html.go` 的 `cleanPlatformAttributes` 仅给 td/th 保留合法跨度与垂直对齐。 |
| 平台稿表格与就地编辑 | `src/pages/officialContent/{articleTable.ts,TableTools.tsx,QuickToolbar.tsx,editorTools.css}` | `currentTable` 和 `changeTable` 按 Tiptap 表格选区处理合并、拆分、行列和百分比列宽。`TableEdges` 提供边线增删与调宽，`QuickToolbar` 按选区显示单元格工具、文字工具或段落入口。 |
| 平台稿颜色与格式刷 | `src/pages/officialContent/{EditorPalette.tsx,editorFormatting.ts,useFormatPainter.tsx,PresetToolbar.tsx}` | 顶部和选区工具共用 `Palette`。最近八色仅保存在浏览器。`captureFormat` 与 `applyFormat` 负责格式刷读取和可撤销写入，单击一次、双击连续、Esc 退出。 |
| 公众号草稿编辑 | `src/pages/officialContent/{DraftEditor,DraftLeaveGuard,RichText,PresetToolbar,CoverPicker,CoverCrop,ArticleDetail,PlatformDrafts}.tsx`、`content.css` | 文章列表、AI 助手、正文与微信阅读预览四栏排列。正文随内容增高，平台稿两行工具栏吸顶，第二行在表格中切换为表格操作，正文中提供引言、引用、提示框、自由配色、边框、背景和恢复正文。封面、摘要、原文链接、留言及保存跟随文末。专注写作收起侧栏。`/editor?draft_id=…` 打开平台草稿，微信稿以 `media_id` 打开。`DraftLeaveGuard` 在有未保存修改时拦截站内导航、后退和关闭页面。保存与推送分开。发布只能从微信草稿发起，平台新版本未推送时需明确确认。核对后锁定的原稿提供逐篇公开链接和按篇复制。 |
| 公众号 AI 编辑 | `src/pages/officialContent/{AiWriting,AiSlashMenu,AiPopup,AiResults,AiThinking}.tsx`、`useAiEditing.ts`、`aiEditor.ts`、`aiLayout.ts` | 与写作助手共用技能执行流程。改稿针对选中文本或光标所在段落，AiResults 在右侧预览区弹窗确认改动，审稿建议在对话区采纳。正文指令和助手技能均支持「快速配图」。对话发起的任务在助手中显示过程，成稿与写文案完成后一次写入。正文续写保留光标处进度和实时写入，外部操作不写入对话。手动样式与通用版式支持预览及撤销。 |
| 资料引用和反问 | `src/QuestionCard.tsx`、`src/pages/officialContent/{ProjectReferences,AiWriting,AiChatInput}.tsx`、`src/lib/officialAi.ts` | 行内引用携带项目与节点 ID，支持多选和逐项撤销。通过对话流接收问题组、查阅进度与选图。`writingImages.ts` 中的 `insertProjectImages` 再查目录范围及版本，读取原图并通过平台或微信正文上传接口按段落插入。 |
| 公众号写作助手 | `src/pages/officialContent/{AiWriting.tsx,AiChatInput.tsx,AiChatInput.css,aiChat.ts,chatEditing.ts,imagePlan.ts,useAiEditing.ts}` | Tiptap 行内技能节点支持句中输入 / 及退格删除。手选技能按当前对话能力执行。平台稿无附件时，`isDirectImageRequest` 识别明确的单张配图指令，直接调用快速配图。其余请求由 `runChat` 发送本篇文章上下文，按整轮裁剪历史。结算完成后按发送时的编辑目标调用技能，`editCommand` 组装编辑请求。对话和技能消耗分别计入本轮。 |
| 对话删除正文 | `src/lib/officialAi.ts`、`src/pages/officialContent/{AiWriting.tsx,aiChat.ts,chatEditing.ts,aiReview.ts}` | `canDeleteText` 识别删除请求，附图时提示并将本轮缩略图交给对话模型定位。`runChat` 结算后交付 `delete_text`，`applyChatDelete` 核对发送时的选区或通过 `resolveQuote` 唯一匹配块内原文，整段删除不留空行，支持撤销。 |
| 对话调整正文配图 | `src/lib/officialAi.ts`、`src/pages/officialContent/{AiWriting.tsx,aiChat.ts,chatEditing.ts,writingImages.ts}` | `chatContext` 按图片块 ID 和说明提供定位信息。`runChat` 结算后交付 `image_edit`，`applyChatImageEdit` 互换原图或移到指定块前后。单张附件可由 `insertSourceImages` 原位替换，保留宽度。操作可撤销，不触发生图。 |
| 对话修改发布设置 | `src/lib/officialAi.ts`、`src/pages/officialContent/{AiWriting.tsx,aiChat.ts,chatEditing.ts,DraftEditor.tsx}` | `runChat` 在结算及流结束后交付 `ChatSettingsChange`。`settingsChange` 和 `applyChatSettings` 按需写入摘要、原文链接、留言权限。平台稿的 `cover_prompt` 交给 `generateCover`，新篇首次保存包含同轮的字段修改。 |
| 公众号智能排版 | `src/lib/{officialAi,officialContent}.ts`、`src/pages/officialContent/{aiLayout,articleTypography,articlePresets,draftEditing}.ts` | `AIChange` 和 `AITextStyle` 描述整段与局部样式。平台稿的明确指令由 `AiWriting` 在请求前交给 `styleCommand`，与工具栏共用 `styleTransaction`，预设通过 `styleAttrs` 与模型预览保持一致。平台稿独立排版由 `planArticleLayout` 将已有列表逐项送给模型，按原位置还原样式。留空自动排版会补充引言、标题和步骤的视觉层次。`previewLayout` 按块和唯一原文应用 `highlights`。平台稿通过 `BlockAppearance`、`TextAppearance` 保存引言、字体、颜色、底色与边框，`sanitizedArticle`、`hasUnsupportedBody` 处理预览和重开。 |
| 写作助手图片 | `src/pages/officialContent/{AiChatInput.tsx,AiWriting.tsx,ComposeDialog.tsx,guidedCompose.ts,writingImages.ts}` | 空白稿和已有正文都可粘贴图片。`pendingImages` 区分待发送图片和追问保留的素材，`AiWriting` 在对应消息中显示图片并支持预览。看图写文案、改稿、续写由 `thumbnail` 提供缩略图，普通对话不携带图片数据。`insertSourceImages` 经平台草稿资产或微信正文图片接口上传原图，按顺序插入目标段落后，可整体撤销。 |
| 对话成稿与素材 | `src/pages/officialContent/{ComposeDialog.tsx,guidedCompose.ts,articleArt.ts,useAiEditing.ts}` | 空白平台稿先由对话 Agent 澄清需求，返回成稿动作后使用 `guided=write`。对话停用且没有项目引用时，手选成稿沿用 `guided=ask` 和「按现有资料写」。ComposeDialog 配置图片用途与识图。`buildBrief` 合并本轮描述、问答和图片用途。可选 `thumbnail` 识图。排版完成后 `illustrate` 上传已有素材，`placeImages` 按原段落序号和文末用途插图，`titleCover` 仅在用户提供封面背景时叠加标题。 |
| 公众号 AI 生图 | `src/pages/officialContent/{AiWriting.tsx,DraftEditor.tsx,ImageGeneration.tsx,ImageSuggestion.tsx,imageJob.ts,imagePlan.ts,imageSlot.ts,useImagePolling.ts,CoverPicker.tsx,cover-generating.webp}` | 助手配图由 `chatImagePlan` 定位，缺少信息先在对话中追问。`generateChatImage` 插入正文占位并自动生成，正文工具栏仍可编辑提示词。成稿按缺失素材和 `image_request` 规划封面与插图，续写通过 `needsIllustration` 判断是否建议配图。新篇先保存平台草稿。`startImage` 获取报价后提交报价标识和点数，`useImagePolling` 轮询，sessionStorage 按草稿和文章恢复任务。正文通过 ProseMirror 装饰定位，成功原位插图，失败可重试，原段落删除后手动定位。封面上传区播放彩色动图，完成后自动设为封面，支持重新裁剪。 |
| 公众号 AI 流式请求 | `src/lib/officialAi.ts`、`src/lib/api.ts` | `runOfficialAI` 和 `runOfficialChat` 调用 `POST .../content/ai`，解析 SSE 与兼容 NDJSON。平台编辑请求携带 `platform: true`，用 `X-AI-Credits: 1` 订阅 `credit_estimate` 和 `credit_result`，并接收思考、正文及成稿建议。对话成稿带 `guided`，支持 `question` 和 `compose.image_positions`。 |
| 公众号内容请求 | `src/lib/officialContent.ts`、`src/lib/api.ts` | 同源 API 和 FormData 上传。 `BroadcastChannel` 按工作空间和公众号刷新列表。平台正文与封面由 `uploadDraftAsset` 申请表单、直传和确认。预览沿用稳定 ID，引用项目原图使用节点的 `fetch_url`，`draftAssetFile` 优先使用草稿或生图结果返回的封面直读地址。 |

## 运营业务路由

下表路径均加前缀 `/api/oa/v1/tenants/:tid/authorizers/:appid/operations`。外层和内层账号必须一致，OA Server 在本地校验角色权限。微信调用在 `pkg/wxopen/{official_account,official_menu}.go`，`internal/httpapi/audit.go` 回传操作记录。

### 服务号通知

运营前缀后追加 `/tenants/:tid/authorizers/:appid`，再追加下表路径。`internal/httpapi/operations.go` 用 `internal/userapi/notifications.go` 的 `NotificationRoute` 核对白名单，`registerNotifications` 注册成员请求。

| 方法 | 路径 | 操作 |
| --- | --- | --- |
| GET | /subscription-notices/{categories,public-templates,keywords} | 订阅通知类目、公共模板、关键词 |
| GET | /{subscription-notices,template-messages}/{templates,targets} | 我的模板、可跳转小程序。目标列表要求对应发送权限 |
| POST | /{subscription-notices,template-messages}/{templates,templates/delete,test-send} | 添加、删除、单人测试。权限前缀分别为 `oa.subscribe`、`oa.template`，管理用 `.manage`，测试用 `.send` |

- OA Web 的 `src/routes.ts`、`src/router.tsx`、`src/Workbench.tsx` 和 OA Server 的 `internal/httpapi/handoff.go` 识别两个栏目。`src/pages/Operations.tsx` 的 `SubscriptionPage`、`TemplatePage` 加载 `src/pages/Notifications.tsx`，字段与接口见 `src/lib/notifications.ts`、`src/lib/api.ts`。
- 订阅通知的 `Keywords`、`TestSend` 共用 `src/pages/SubscriptionPreview.tsx` 和 `src/style.css` 的手机预览。`src/lib/notifications.ts` 的 `exampleRows` 按标签匹配示例。有 `oa.fans.view` 时 `src/pages/FanRecipientPicker.tsx` 经 `src/lib/fans.ts` 查询当前账号有效粉丝，单选回填可编辑的 OpenID。
- 服务商调用独立签名入口 `POST /internal/oa/messages`，见 `internal/httpapi/internal.go` 的 `RegisterInternal` 与 `internal/httpapi/notifications.go` 的 `messageHandler`。与成员操作共用 `internal/notification/service.go` 的 `Service.Run`、`Execute`。装配见 `cmd/server/main.go`。
- `internal/provider/access.go` 的 `MessageGrant`、`Client.MessageAccess` 回查服务商的身份、归属及目标权限。`pkg/wxopen/notifications.go` 负责模板和 `SendNotification`，按通道选择 `subscribe/bizsend` 或 `template/send`。写结果未知由 `internal/httpx/subcode.go` 定义 `SubMessageResultUnknown`（50203）。[双向调用约定](../oa-integration.md#认证服务号通知)

### 公众号自动回复（`/tenants/:tid/authorizers/:appid`）

`internal/userapi/official_reply.go` 的 `registerOfficialReply` 注册以下接口。`cmd/server/main.go` 注入 OA 配置仓库。PUT 和 POST 要求 `X-Workspace-Request: 1`，审计不保存请求正文。

| METHOD | 路径 | 权限与行为 |
| --- | --- | --- |
| GET | /auto-reply | 账号可见的成员读取总开关、规则和版本 |
| PUT | /auto-reply | `oa.reply.manage`。按版本保存完整有序列表，冲突返回业务码 409 |
| POST | /auto-reply/match | 账号可见的成员按版本测试已保存规则，返回从 0 开始的 index，未命中为 -1 |

### 公众号关联小程序（`/tenants/:tid/authorizers/:appid/mini-links`）

`internal/httpapi/operations.go` 使用 `MiniLinkRoute` 限定路径和方法。`registerMiniLinks` 检查账号范围和公众号权限集 33，写入使用 `oa.miniprogram.manage` 和工作台请求头。微信返回的关联状态和本次申请回执分开显示。

| 方法 | 路径 | 功能 |
| --- | --- | --- |
| GET | /mini-links | `MiniLinks` 查询微信关联与确认状态，按当前公众号返回列表 |
| POST | /mini-links/link | `LinkMiniProgram` 发起关联，可选择主页展示和通知粉丝 |
| POST | /mini-links/unlink | `UnlinkMiniProgram` 申请解除已有关联，等待公众号管理员确认 |

菜单的 `ActionFields` 复用 `LinkDialog`。微信 45064 对应 OA 子码 50204，`MenuPage` 使用 `unlinkedButtons` 核对最新状态，`MenuEditor.focusAppID` 定位菜单按钮。关联写入结果未知使用 50205，刷新核对。

### 公众号自定义菜单（`/tenants/:tid/authorizers/:appid/menu`）

`internal/userapi/official_menu.go` 的 `registerOfficialMenu` 检查账号类型、归属及成员分配。`cmd/server/main.go` 装配 `Deps.OfficialMenu`。POST 要求 `X-Workspace-Request: 1`，审计不记录请求正文。新空间管理员默认有编辑和发布权限，存量空间由所有者配置。

| METHOD | 路径 | 权限与行为 |
| --- | --- | --- |
| GET | /drafts、/live | 账号可见的成员查空间草稿与待核对状态、微信线上菜单与摘要 |
| GET / POST | GET /tags、POST /match | `oa.menu.manage` 或 `oa.menu.publish`。读取标签和测试粉丝线上匹配 |
| POST | /save、/import、/discard | `oa.menu.manage`。保存、从线上导入、删除草稿，校验草稿版本 |
| POST | /publish、/remove、/resolve | `oa.menu.publish`。按最新线上摘要确认发布、下线或核对结果 |

### 公众号内容管理（`/tenants/:tid/authorizers/:appid/content`）

`internal/userapi/official_content.go` 的 `registerOfficialContent` 沿用授权方归属与成员分配检查。写接口要求同源工作台请求头 `X-Workspace-Request: 1`，并审计。微信素材、推送和发布操作需要对应的微信权限集。平台草稿、平台资产和 AI 成稿在空间内使用。存量空间可由所有者给角色授予新增权限。

| METHOD | 路径 | 权限与说明 |
|---|---|---|
| GET | /capabilities | 已通过账号范围检查的成员，读取素材、草稿、发布和 AI 编辑能力。AI 未配置时返回 `ai.available=false` |
| DELETE | /ai/questions/:task | `internal/httpapi/writing.go` 经签名调用服务商文本 Agent 取消当前用户在该空间及账号下的待回答任务。 |
| 📡 POST | /ai | `internal/httpapi/writing.go` 经签名调用服务商文本 Agent，`oa.content.manage`、账号范围和同源请求头。旧微信稿调用还检查草稿权限，平台调用携带 `platform: true`。成功后根据 `Accept` 返回 SSE 或兼容 NDJSON。SSE 客户端通过 `X-AI-Reasoning: 1` 接收思考事件，通过 `X-AI-Credits: 1` 订阅 `credit_estimate`、`credit_result`。`X-AI-Run-ID` 标识一次运行。`chat` 携带 `assistant` 时支持 `material` 查阅进度、`questions` 反问组和 `action.images` 选图。常规对话返回 `reply`、`clarify`、`action`、`image_edit` 或 `settings`。仅携带当前文章设置的请求可收到 `settings`。文本技能另起一次运行。`compose` 依次调用写文案和排版，独立事件提供标题、摘要和配图建议。旧 `draft` 不可用。 |
| GET | /article-library | `internal/userapi/article_library.go`、`internal/officialcontent/article_library.go`。成员按篇检索当前号平台稿和可用的原文链接，分页单位为组。 |
| POST | /article-library/organize | 当前成员收藏，`oa.content.manage` 才可批量设置分类、标签或归档。按 ID 排序锁定草稿，整批事务提交。 |
| GET | /board | `internal/officialcontent/board.go` 的 `Board` 按归属版本、lane、q 和 cursor 取最多 15 条摘要。选题和创作稿要求 `oa.content.manage`。 |
| GET | /materials、/materials/detail、/materials/file | 读取永久素材及历史图文分组，`SearchMaterials` 按 query 匹配文件名和历史标题。文件同源读取，支持 Range |
| POST | /materials、/article-images | `oa.content.manage`，分别上传永久素材与正文图片 |
| DELETE | /materials | `oa.content.manage`，图片、视频、语音支持删除 |
| GET | /drafts、/drafts/detail | 分组读取，详情返回组版本及各篇版本。关联稿通过 `PlatformDraftLink` 返回 `platform_draft_id`，`platform_current=true` 表示当前关联，其他关联为历史稿。 |
| POST / PATCH / DELETE | /drafts | `oa.content.manage`，新建或另存整组、按篇更新、按版本删除整组。关联微信稿也可删除，删除当前关联会清空推送状态，保留平台原稿。 |
| GET | /platform-drafts、/platform-drafts/:id | 按空间和公众号读取平台草稿、当前版本、最后推送版本、微信状态及发布锁。单份草稿响应额外提供 `cover_fetch_urls`，按封面资产 ID 取公网 OSS 地址。 |
| POST | /platform-drafts、/platform-drafts/:id/articles | `internal/userapi/platform_drafts.go`、`internal/officialcontent/platform_article.go`。需要 `oa.content.manage`，首篇和新增篇均只传 `article`，新增还需组版本，可传 `before_id`。 |
| PATCH / DELETE | /platform-drafts/:id/articles/:article_id | 按稳定 ID 修改本篇，PATCH 传 `article_revision` 和变化字段 `article`，DELETE 按组 `revision` 单独移除。旧整组更新不可用。 |
| GET | /platform-drafts/:id/changes | `internal/officialcontent/platform_changes.go` 的 `PlatformDraftChanges` 按组版本对比最近一次成功推送的原稿，列出全部篇目和改动。 |
| POST | /platform-drafts/import-wechat、/platform-drafts/:id/copy | `oa.content.manage`，按篇导入支持的普通微信图文，或按篇复制平台稿。 |
| POST | /platform-drafts/:id/push、/platform-drafts/:id/push/resolve | `oa.content.manage`，映射图片到微信，按版本推送。重复推送复用微信稿，篇数变化或微信端改动时提示冲突。结果不明时核对或解除。 |
| POST / GET | /draft-assets/prepare、/draft-assets、/draft-assets/:id | 上传需 `oa.content.manage`，申请表单后由浏览器直传，提交票据和回执生成草稿资产。预览按稳定资产 ID 鉴权后 302 直读。原图地址失效时 GET 带 `?use=fetch`，重新鉴权后返回 JSON 中的 `url`。推送微信由 `internal/filestorage/{client,object}.go` 使用 wechat 用途读取。 |
| POST | /image-jobs/quote、/image-jobs | `oa.content.manage`，报价返回 `quote_id`，创建时连同点数和请求 ID 提交，`internal/officialcontent/image_provider.go` 调服务商签名接口。 |
| GET | /image-jobs、/image-jobs/:id | 读取本空间公众号对应草稿和篇目的任务、图片及结算状态。单个已完成封面任务附带 `fetch_url`。历史列表不批量签名。 |
| POST | /publish-jobs | `StartPublication` 按微信稿版本及关联状态创建任务。仅发布用 `oa.publish`，群发用 `oa.mass.send`，OpenID 名单另需 `oa.fans.view`。 |
| POST | /publish-audience | `oa.mass.send`，核验标签及账号能力，预估人数和批数 |
| POST | /publish-jobs/:job_id/action | 按任务权限和版本改期、取消、立即执行、继续或终止 |
| POST | /publish-jobs/:job_id/delete、/published/delete | `oa.publish.delete`，按索引删除一篇或整组，保留快照 |
| GET / POST | /mass-settings | 群发速度与转载规则用 `oa.mass.send`，常用接收人用 `oa.content.manage`，写名单校验版本 |
| POST | /mass-preview | `oa.content.manage`，核对稿件版本后按 OpenID 或微信号预览 |
| POST | /fans/list、/fans/sync、/fans/change | `oa.fans.view` 查粉丝，`oa.fans.manage` 同步和管理标签，具体粉丝修改还需查看权 |
| GET | /fans/tags、/fans/logs | 粉丝标签与同步记录，仅群发权限时只返回可用微信标签 |
| GET / POST | GET /analytics/report、POST /analytics/sync | `oa.analytics.view`，账号概览、单篇趋势、群发统计与异步刷新 |
| GET | /publish-jobs、/publish-jobs/:job_id | 查看本空间任务和提交快照 |
| POST | /publish-jobs/:job_id/refresh | 按任务权限主动查询微信结果 |
| POST | /publish-jobs/:job_id/resolve、/publish-block/resolve | 按任务权限核对，公开发布可关联 `article_id`，群发可关联 `msg_id`。按媒体 ID 解除仅适用于当前空间的公开发布 |
| GET | /published、/published/detail | 按微信 `article_id` 分组读取已公开发布的文章 |

## 运营数据表

`sqls/init.sql` 初始化表结构。`cmd/migrate-operations` 调用 `internal/migration.Copy` 核对并复制存量数据，`EnsureSequences` 在启动前校准 OA Redis 取号。[执行方法](../../wx-component-pro-oa-server/cmd/migrate-operations/README.md)

| 表 | 实现 | 用途 |
| --- | --- | --- |
| `official_topic` | `internal/officialcontent/topics.go`、`sqls/operations.sql` | 按空间和创建者保存选题、笔记、参考链接与版本。 |
| `official_content_plan` | `internal/officialcontent/{topics,operations}.go`、`sqls/operations.sql` | 同空间、选题、AppID 和归属版本唯一，稿件最多关联一条计划。选题、稿件和计划日均可为空。 |
| `official_reply` | `internal/officialreply/repository.go` | 按 AppID 和 ownership_binding 唯一保存空间、版本、开关和规则。重新绑定后旧规则不参与匹配。DDL 在 `sqls/init.sql`。 |
| `official_menu_workspace`、`official_menu_pending` | `internal/officialmenu/repository.go` | 前者按工作空间与 AppID 保存各套菜单草稿。后者按 AppID 唯一占用尚未确认的线上操作。DDL 在 `sqls/init.sql`。 |
| `official_mass_batch`、`official_mass_settings` | `internal/officialcontent/{mass_result,mass_settings}.go` | 群发回执按 AppID 和消息号归并。账号设置按归属版本隔离。升级脚本 `sqls/publication.sql`。 |
| `official_fan`、`official_fan_tag`、`official_fan_log` | `internal/officialcontent/{fans,fan_tags,fan_sync}.go` | 有效粉丝、标签及差异、匿名取关事件和同步日志。升级脚本 `sqls/fans.sql`。 |
| `official_analytics_day` | `internal/officialcontent/analytics_sync.go` | 按账号归属和统计日缓存，升级脚本 `sqls/analytics.sql`。 |
| `official_publish_job` | `internal/officialcontent/repository.go` | 按空间和账号读取发布快照。MCP 发起的任务在私有任务 JSON 保留令牌 ID、版本、工具和归属范围，供发出前复核。微信任务 ID 在账号内唯一，草稿在账号内只能有一个活动槽位，按递增版本更新。DDL 在 `sqls/init.sql`。 |
| `official_platform_draft` | `internal/officialcontent/platform_draft.go` | 工作空间和公众号内的图文组、整组版本和推送版本。`currentWechatMedia` 兼容旧稿回读未确认时的关联。发布状态及原稿锁随发布任务更新。`sqls/article-library.sql` 补充 `library_meta`，独立保存每篇的分类、标签、归档、本篇编辑时间和个人收藏，不参与推送版本。 |
| `official_draft_asset` · `official_draft_media` | `internal/officialcontent/{draft_asset,draft_push_repository}.go`、`sqls/file-storage.sql` | 资产关联平台 `file_id`，素材按账号、统一文件 ID 和文章标识复用。单篇封面回执存入 `official_platform_draft.storage_cover_uploads`。 |
| `official_draft_push` · `official_draft_push_link` | `internal/officialcontent/draft_push_repository.go` | `sqls/draft-push.sql` 增加 `platform_articles` 原稿快照，按成功版本比对。推送尝试保留发送快照、核对基准和状态。`attachPushMedia` 在创建成功时记录微信媒体 ID。历史关联阻止从旧入口发布过期稿。 |
| `official_image_link` | `internal/officialcontent/{image_job,image_async_store,image_result,image_reconcile}.go`、`sqls/image-link.sql` | 按账号归属版本关联文章、请求、服务商任务和资产，查询完成后在事务中复用或创建草稿资产。旧任务不迁移。 |

### 生产滚动部署

`scripts/deploy-hosts.sh` 由生产 Jenkins 在增量 SQL 成功后加载。逐台通过标准输入运行当前发布的 `scripts/server.sh stop`，按 AEC 的 `.lb.conf` 对 8099 摘流。停止后 rsync，再由 start 通过健康检查并回流。status 成功才写版本并处理下一台。

### 调度入口

`cmd/server/main.go` 启动 `Service.RunPublishing`。每 10 秒扫描到期任务，重启后补发。由 `internal/provider/access.go` 的 `TaskAccess` 按原创建人和绑定复核权限，提交前写入状态及本批名单。每 10 分钟通过 `SyncAccounts` 扫描已授权账号，`AccountAccess` 只用于后台账号级操作。按北京时间每日同步粉丝，08:00 后更新统计。新表同时包含于 `sqls/init.sql`，计数器由 `internal/migration/sequences.go` 初始化。

## 服务商发来的事件

`internal/httpapi/internal.go` 的 RegisterInternal 在 `/internal/oa` 下面挂载三个签名 POST。Redis 校验 nonce，禁止公网代理。服务商调用入口在 `internal/oaclient/client.go`。

| 路径 | 处理 |
| --- | --- |
| `/reply` | `officialreply.Handler.HandleWithReply` 按实时归属版本读取规则，返回明文回复或空结果 |
| `/publish` | `officialcontent.Service.Handle` 按 AppID 与任务号处理公开发布与群发结果 |
| `/fans` | 按服务商授权归属处理关注与取关，独立于自动回复 |
