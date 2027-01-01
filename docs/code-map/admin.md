# 前端代码导航 — wx-component-pro-admin

> **路径前缀 `wx-component-pro-admin/`**（子模块；下表路径均省略该前缀）。
> 🔒 需管理员会话 · 🌐 无会话可达。
> 分层恒定：`features/<域>/*Page.tsx`（页面）→ `lib/queries.ts`（TanStack Query hook）
> → `lib/api.ts`（唯一的 fetch 出口）。下表只在偏离此结构时额外注明。

> 当前首页为数据看板，服务商状态在顶栏。微信账号详情通过客户工作空间进入。

## 路由总入口

`src/app/router.tsx` → `AppRoutes()`。三段结构，各自的门不同：

| | 路径 | 门 | 页面 | 数据来源 |
|--|------|----|------|---------|
|🌐| `/setup` | `RequireUninitialized`（已初始化 → 跳 `/login`） | `features/setup/SetupWizard`、`StepCredentials` | `/setup/status`、`/setup/unlock`、`/setup/complete`。微信回调根地址默认将 HTTPS 主机的首段 `admin.` 替换为 `wx.`，可修改。与系统设置共用 `src/components/WeChatCallbackURLs.tsx` 展示和复制两个 URL。 |
|🌐| `/login` | `RequireAnonymous`（未初始化 → 跳 `/setup`；已登录 → 跳来源页） | `features/auth/LoginPage`（同目录 `login-page.css`、`login-illustration.webp`，复用 `AppRoutes` 的平台品牌和主题） | `/auth/login` |
|🔒| `/`（index） | `RequireSession` + `AppShell` | `features/platform/DashboardPage` | `GET /platform/dashboard?days=7/30`，默认 30 天 |
|🔒| `/platform/status`、`/platform/authorize`（旧入口） | 同上 | 重定向 `/` | — |
|🔒| `/platform/sms-providers` | 同上 | `features/platform/SmsProvidersPage` | `GET/PUT /platform/sms-providers`，管理启用顺序、凭据和模板。读取仅提供凭据是否已设置。 |
|🔒| `/platform/settings` | 同上 | `features/platform/SystemSettingsPage` | `GET /platform/system-settings`、`PATCH /platform/system-settings/:key`，逐项编辑值和备注。`features/platform/settingsSchema.ts` 校验服务商接口地址（`integration_origin`），供工作台和官网展示。管理端 MCP 使用平台对外访问地址。 |
|🔒| `/platform/ai-models` | `RequireSession` + `AppShell` | 旧链接重定向 `/platform/ai-model-prices` | — |
|🔒| `/platform/ai-providers` | 同上 | `features/platform/AIProvidersPage` | 名称、接口地址、协议、API Key 配置状态和引用数 |
|🔒| `/platform/ai-assets/{persona,work,rule,skill,common,output,tool,scene}` | 同上 | `features/platform/AIAgentAssetPage` | `/platform/ai-assets/:kind`，从「AI 配置 → 提示词库」进入，页内切换八类提示词，分别管理正文和引用。公共指令、输出约定、工具说明、场景补充只展示编辑操作 |
|🔒| `/platform/ai-model-prices` | 同上 | `features/platform/AIModelPricesPage`、`AIModelPriceForm`、`AIModelBillingEditor` | `/platform/ai-model-prices` 与 `/billing`，从目录选择或手填模型 ID，按提供商和型号设置倍率、价格版本和 `image_adapter`。`/image-model` 选择一个全局模型；ToAPIs 仅按张计费 |
|🔒| `/platform/ai-credit-settings` | 同上 | `features/platform/AICreditSettingsPage` | `/platform/ai-credit-settings`，保存平台计费开关和每点金额 |
|🔒| `/platform/ai-model-access` | 同上 | `features/platform/AIModelAccessPage` | AI 用量与计费 → 模型访问记录，筛选调用并在居中弹窗查看请求、流式正文与思考、原始回复和错误。 |
|🔒| `/platform/ai-usage` | 同上 | `features/platform/AIUsageRecordsPage` | `/platform/ai-usage` 与 `/:id`，查询逐轮调用和分类用量。`/options` 提供筛选项 |
|🔒| `/platform/ai-cost-analysis` | 同上 | `features/platform/AICostAnalysisPage`、`AIUsageTrend` | `/platform/ai-usage/analysis`，查看日成本曲线和 Agent、工作空间、用户分组 |
|🔒| `/platform/ai-agent` | `RequireSession` + `AppShell` | `features/platform/AIAgentPage` | `/platform/ai-agents`，对话、写文案、排版、续写、审稿五种角色与状态筛选、同角色启用替换、停用后删除，列表只显示提供商和上游模型名称 |
|🔒| `/platform/public-site` | 同上 | `features/platform/PublicSitePage`、`SiteCases`、`CaseGallery`、`SiteFiling` | `GET/PUT /platform/public-site`、`POST /platform/public-site/upload-token`。基础设置管理品牌、工作台及公众号。客户案例支持上下架、案例和截图排序、图集及扫码预览。网站备案维护两个编号、查询链接与公安图标，实时预览页脚。工作台地址与系统设置共用，个人 MCP 来源留空时跟随该地址。 |
|🔒| `/platform/admin-users` | `RequireSession` + 所有者角色 | `features/platform/PlatformAdminUsersPage` | `GET/POST /admin-users`、`PATCH /admin-users/:id`，管理员直接访问显示无权限。 |
|🔒| `/platform/file-storage` | `RequireSession` | `features/platform/FileStoragePage` | `useFileStorage`、`useSaveFileStorage`、`testStorage`。平台设置中单独选择 GFS 或 OSS，客户端测试直传，切换来源二次确认。 |
|🔒| `/platform/mcp-tokens?confirmation=…` | `RequireSession` | `features/platform/MCPApprovalDialog` | `useMCPApproval`、`useConfirmMCPApproval` 读取和提交授权请求。展示当前目标和申请参数，存储测试在浏览器直传，模型测试由管理员输入原话。审批使用服务端核验后的功能权限键。 |
|🔒| `/platform/mcp-tokens` | `RequireSession` | `features/platform/MCPTokenPage` | `useMCPTokens`、`useCreateMCPToken`、`useUpdateMCPToken`、`useRevokeMCPToken`。按 `permission_options[].key` 和 `requires` 分组勾选权限键和预览工具，`permissions` 使用字符串数组。签发、编辑授权、吊销及一次性显示明文。 |
|🔒| `/customers/accounts` | 同上 | `features/customers/CustomerAccountsPage` | `/accounts`、`/accounts/:id`、`/platform/settings`，按手机号前缀查询，管理账号状态和自助建租户额度 |
|🔒| `/customers/tenants` | 同上 | `features/customers/TenantsPage` | `/tenants`、`/tenants/:tid`，按名称、所有者手机号和状态查询、代建与启停 |
|🔒| `/customers/tenants/:tid` | 同上 | `features/customers/TenantDetailPage` | `/tenants/:tid`，查看成员、授权方和角色权限（含 `access_key.manage`），管理租户状态。通过 `useSetDeveloperMode` 调用 `PUT /tenants/:tid/developer-mode` 切换开发者模式。AI 额度页签由 `TenantAICredits` 提供，对应 `/tenants/:tid/ai-credits` |
|🔒| `/customers/tenants/:tid/mini-program-registration/:attemptId?` | 同上 | `features/customers/{MiniProgramRegistrationPage,RegistrationForm,RegistrationProgress}.tsx`、`registration.ts`、`registrationSchema.ts` | 客户工作空间代注册、历史及异常核实。`lib/queries.ts` 的 `useRegistrationSources`、`useRegistrations`、`useRegistration`、`useStartRegistration`、`useRegistrationAction` |
|🔒| `/customers/tenants/:tid/filing-materials` | 同上 | `features/customers/TenantDetailPage` → `TenantMaterials` | `/tenants/:tid/filing-materials`，工作空间主体、负责人、证明材料查询、预览和新增。平台不提供资料删除操作。 |
|🔒| `/platform/callback-events` | 同上 | `features/platform/CallbackEventsPage` | `/platform/callback-events`（+ 详情、重放） |
|🔒| `/platform/token-audit` | 同上 | `features/platform/TokenAuditPage` | `/token-audit`（谁在什么时候申请了哪个账号的 access_token） |
|🔒| `/platform/templates` | 同上 | `features/platform/TemplatesPage` | 模板库、草稿箱、模板项目。`TemplateProjectsPanel`、`TemplateProjectDialog` 通过 `useSaveTemplateProject` 维护项目范围和开发 AppID（`source_appids`），模板库处理待确认归属 |
|🔒| `/platform/domains` | 同上 | `features/platform/ComponentDomainsPage` | 微信服务 → 服务商域名。`ComponentDomainDialog` 登记、移除、覆盖和获取校验文件，`PublishDomainsDialog` 一次确认两类全网差异，按类别显示结果 |
|🔒| `/platform/reconcile` | 同上 | `features/platform/ReconcilePage` | `/platform/reconcile`（mutation：要打微信翻页，且**会写库**——顺带把账号信息补成最新，故 `onSettled` 作废 `qk.authorizers`） |
|🔒| `/customers/tenants/:tid/authorizers/:appid` | 同上 + `WorkspaceAccountLayout` | `features/account/AccountOverviewPage` | `/authorizers/:appid`、`/authorizers/:appid/token/refresh`（mutation，「令牌」卡片的强制刷新） |
|🔒| `/customers/tenants/:tid/authorizers/:appid/versions` | 同上 | `features/account/AccountVersionsPage` | `/slots`、`/versions`、`/qrcode`、`/commit`、`/audit`、`/release`、`/revert`、`/sync` |
|🔒| `/customers/tenants/:tid/authorizers/:appid/audits` | 同上 | `features/account/AccountAuditsPage` | `/audits` |
|🔒| `/customers/tenants/:tid/authorizers/:appid/basic-info` | 同上 | `features/account/AccountProfilePage` → `ProfileEditDialog`、`AvatarCrop` | `src/lib/queries.ts` 的 `useMPProfile`、`useMPSaveProfile` 按账号类型选择资料接口。公众号和服务号走 `/oa/basic-info`，支持头像裁剪和简介修改。小程序走 `/basic-info`，另有名称检测与审核、`useMPSearch` 搜索设置。额度计算在 `src/lib/mpProfile.ts` |
|🔒| `/customers/tenants/:tid/authorizers/:appid/{subscribe-messages,subscription-notices,template-messages}` | 同上 | `src/features/account/NotificationsPage.tsx` | `src/app/router.tsx` 指定 `mp_subscribe`、`oa_subscribe`、`oa_template`。模板管理、目标选择和单人测试 |
|🔒| `/customers/tenants/:tid/authorizers/:appid/filing` | 同上 | `features/account/AccountFilingPage` → `FilingForm`、`FilingFields`、`useFilingDraft` | `src/lib/queries.ts` 的 `useFilingOverview`、`useFilingDetail`、`useFilingActions` 和 `useFilingDictionaries` 对接 `/authorizers/:appid/filing`，按页面 `tenant_id` 核对归属。与微信工作台共用申请及材料。 |
|🔒| `/customers/tenants/:tid/authorizers/:appid/categories` | 同上 | `features/account/AccountSettingsPage` → `CategoryEditor` | `src/lib/categories.ts` 查询服务类目、额度、资质要求及提交变更。`features/account/CertificateUpload.tsx` 负责拖放、预览和更换资质图片。更换类目走新增申请，保留原类目。`AuditDialog` 用 `useAuditCategories` 读 `/categories/audit` 生成代码提审的 `item_list` |
|🔒| `/customers/tenants/:tid/authorizers/:appid/domain` | 同上 | `features/account/AccountSettingsPage` → `DomainEditor`、`BusinessDomainEditor` | `/domain` 维护服务器域名，`/business-domain` 增删业务域名。两类分别显示已保存和生效列表。共用 `DomainPicker` 选择服务商域名或就地登记，保存小程序时单独提交 |
|🔒| `/customers/tenants/:tid/authorizers/:appid/privacy` | 同上 | `features/account/AccountSettingsPage` → `PrivacyEditor` | `GET /privacy?privacy_ver=1/2` 默认展示现网版，查询缓存按账号和版本分开。开发版编辑走 `POST /privacy`，`useMPUploadPrivacyFile` 上传补充文件到 `/privacy/file` |
|🔒| `/customers/tenants/:tid/authorizers/:appid/settings` | 同上 | 跳转到 `/customers/tenants/:tid/authorizers/:appid/domain` | — |
|🔒| `/customers/tenants/:tid/authorizers/:appid/funcinfo` | 同上 | `features/account/AccountFuncInfoPage` | `/authorizers/:appid/funcinfo` |
|🔒| `/customers/tenants/:tid/authorizers/:appid/dispatch` | 同上 | `features/account/AccountDispatchPage` | `/authorizers/:appid/endpoint`（GET/PUT/DELETE）、`.../endpoint/secret`（POST）。**这三个都是 mutation 或单条 query，重置密钥刻意不做成 query** |
|🔒| `/accounts/*`（旧入口） | 同上 | 重定向工作空间列表 | — |
|🔒| 其它 | 同上 | 404 空态 | — |

`WorkspaceAccountLayout` 先按 `GET /tenants/:tid` 返回的完整列表确认账号归属，再挂载详情与子页面。

**账号区页签按类型分**（`AccountLayout`）：`account_type === 2`（小程序）才渲染
认证与备案、版本与发布、审核记录、服务类目、域名、隐私和订阅消息。认证服务号通过 `isServiceAccount` 判断，显示订阅通知和模板消息。

「概览」「基本信息」「权限集」「事件下推」适用于公众号和小程序。

`src/app/gates.tsx` 是这三道门的实现。**顺序不能反：先问初始化，再问会话**——
未初始化时库里根本没有管理员账号，先问会话只会得到 401 并把人送进一个永远登不进去的登录页。

## 引导三态与错误码分流

`src/app/SessionBridge.tsx` 把 `lib/api.ts` 的两个全局信号接到路由上：

| 信封 code | 含义 | 行为 |
|-----------|------|------|
| 401 | 未登录 / 会话过期 | 跳 `/login`，`state.from` 记住来源 |
| 40304 | **系统尚未初始化** | 作废 `qk.setupStatus` 后跳 `/setup`（`ToSetup` 和 `SessionBridge`） |
| 40301 | 权限不足 | 保留在当前位置，展示错误 |
| 0 | 传输层失败（服务没起、Nginx 502、非 JSON 响应） | 页面上的 `ErrorBanner`，带重试 |

**40304 为什么要先作废缓存**：setup 状态是 `staleTime: Infinity` 的，而 403 恰恰说明那份缓存
不成立了（典型场景：运维清除 `system_config` 的服务商初始化行并重启）。不作废就跳，`/setup` 那道门
会拿着旧的 `initialized:true` 把人踢回 `/login`——两页之间来回弹，谁也进不去。

**引导探测（`/setup/status`、`/auth/me`）与登录页必须带 `silentSession: true`**：
它们**预期**会 401/403，让全局跳转接手就成了自循环。

三态由 `src/app/boot.test.tsx` 钉住（未初始化 / 未登录 / 403 回退 / 已登录 / 服务不可达）。

## 模块

官网设置的 `src/features/platform/siteImages.ts` 处理本地图片和上传凭证，`settingsSchema.ts` 提供表单校验与默认链接。`src/lib/types.ts` 定义 `PublicSiteSettings`、`SiteCase`、`SiteUpload`。`src/lib/queries.ts` 的 `useSavePublicSiteSettings`、`useUploadPublicSiteImage` 复用官网配置及统一表单直传与回执确认，`useSiteCases`、`useSaveSiteCase`、`usePublishSiteCase`、`useOrderSiteCases` 调用 `/platform/public-site/cases` 下的列表、新增、编辑、上下架及排序接口。

| 模块 | 文件 | 职责 | 关键出口 |
|------|------|------|---------|
| **API 客户端** | `src/lib/api.ts` | **唯一碰 `fetch` 的地方**：解标准信封、`code != 200/201` 转异常、401/40304 分流并保留 `subCode` | `API_BASE`、`ApiError`（含 `isTransport`）、`apiGet`/`apiPost`/**`apiPut`**/`apiDelete`、**`apiGetImage`**（二维码：成功是图片二进制、失败仍是 JSON 信封，按 Content-Type 分辨）、`setSessionHandlers`、`errorMessage`、`toQuery` |
| 查询层 | `src/lib/queries.ts` | 每个端点一个 hook；`queryKey` 集中在 `qk` | 会话与向导：`useSetupStatusQuery`/`useSessionQuery`/`useLogin`/`useLogout`/`useSetupUnlock`/`useSetupComplete`；授权方：`useAuthorizer`/`useAuthorizerFuncInfo`；平台：`usePlatformStatus`/`useCallbackEvents`/`useCallbackEvent`/`useReplayCallbackEvent`/`useDrafts`/`useCodeTemplates`/`useAddTemplate`/`useDeleteTemplate`/**`useReconcile`**/**`useRefreshComponentToken`**/**`useRefreshAuthorizerToken`**（这三个都是 mutation：每次调用都有真实代价，做成 query 会被自动重取；`useReconcile` 还会写库，`onSettled` 作废 `qk.authorizers`；两个 `useRefresh*Token` 会清库并打微信，`useRefreshComponentToken` 成败都作废 `qk.platformStatus` —— 失败时旧令牌也已被清掉，那一格必须跟着变）；令牌审计：**`useTokenAudit`**（**不主动传 `start`/`end`**——默认窗口由服务端定，两边各定一份迟早对不上；返回体里的 `start`/`end` 是实际生效的那一段）；事件下推：**`useAuthorizerEndpoint`**（未配置时服务端回 `data: null`，那是正常页面状态不是错误）/**`useSaveEndpoint`**/**`useRotateEndpointSecret`**/**`useDeleteEndpoint`**（三个 mutation 都在 `onSettled` 作废 `qk.authorizerEndpoint`；**重置密钥必须是 mutation**——做成 query 会被自动重取，等于随机换密钥，下游会在某个说不清的时刻开始验签失败）；代小程序：`useMPSlots`/`useMPVersions`/`useMPQRCode`/`useMPCommit`/`useMPSubmitAudit`/`useMPSetAutoRelease`/`useMPWithdrawAudit`/`useMPRelease`/`useMPHistoryVersions`/`useMPRevert`/`useMPSync`/`useMPDomains`/`useMPSetDomains`/`useMPPrivacy`/`useMPSetPrivacy` |
| 类型 | `src/lib/types.ts` | 响应类型，字段名与服务端 JSON 逐字一致（保留下划线） | `AuthorizerSummary`/`AuthorizerDetail`、`PlatformStatus`、`CallbackEvent`/`CallbackEventDetail`/`CallbackEventPage`、`SetupCompleteInput`、`MPStage`/`AutoReleaseStatus`/`MPVersion`/`MPSlots`/`MPVersionPage`/`HistoryVersion`/`MPSyncResult`、`Domains`/`DomainSettings`、`PrivacySetting`、`TemplateDraft`/`CodeTemplate`、`DashboardData`/`ReconcileReport`（含 `ReconcileBackfill`/`ReconcileBackfillFailure`）、**`TokenRefreshResult`**（只有 `expires_at`——这里要是哪天多出 `*_token` 字段，先去查服务端是不是漏了「任何端点都不返回 token」那条铁律）、**`TokenAuditItem`**/**`TokenAuditPage`**/**`TokenAuditFilter`**（`TokenAuditItem` 里**没有也不该有**任何令牌值字段——哪天多出 `*_token`，先去查服务端是不是漏了那条铁律；`TokenAuditPage.start`/`end` 是服务端实际生效的时间段，**不传不等于查全表**）、**`AuthorizerEndpoint`**/**`EndpointSaveResult`**/**`EndpointSecretResult`**（`secret_masked` 是掩码，明文走**另一个字段名** `secret` 且只在服务端生成它的那一次出现——这是那条铁律唯一的、有边界的例外：该密钥由本服务生成并签发给下游，不是微信凭据） |
| 枚举 | `src/lib/enums.ts` | 数值码 → 文案 + 状态色 | `accountTypeLabel`、`authStatusView`、`processStatusView`（**四态**：成功/失败/已接收/**跳过**，后两者都是灰——`PROCESS_SKIPPED = 3` 是「已落库、明确决定不处理」，`process_error` 那格此时存的是决策理由不是错误，界面上不染红）、`callbackSourceLabel`、`KNOWN_INFO_TYPES`、`serviceTypeLabel`/`verifyTypeLabel`、**`templateTypeLabel`**（代码模板 0 普通 / 1 标准；模板库页与上传对话框共用）、**`callerKindLabel`/`tokenKindLabel`/`auditActionLabel`/`auditResultView`**（`auditResultView` **只分成败两档**：`result_code` 分属三套命名空间——`/inner` 的 1001-1004、管理端 HTTP 码、取号失败的 1、panic 的 -1，逐码翻译既做不对也没必要，具体原因在 `fail_reason` 里）、**`CALLER_UNKNOWN`**（`unknown` 不是一个叫 unknown 的服务，而是「这次调用没带 `X-Caller` 头」，界面渲染成「未具名」） |
| **四栏操作** | `src/lib/mpslots.ts` | 体验版/审核中/待发布/线上版的**可用操作矩阵**（纯函数，有单测）+ 阶段展示 + 微信审核状态码文案 | `slotActions`、`stageView`/`stageViewOf`、`auditStatusLabel`、`screenshotIDs` |
| 权限集对照 | `src/lib/funcids.ts` | `func_id` → 中文名。**对照参考不是权威**，未收录返回 `null`，界面显示 `—`，不猜 | `funcIdName` |
| 格式化 | `src/lib/format.ts` | 时间展示统一在这里定 | `formatTime`、`formatRelative`、`formatTimeWithRelative`、`isExpired`、**`formatUnixTime`**（秒级 unix 时间戳 → 展示格式；0 与负值当「没有这个时刻」回破折号 —— 微信对没填的时间字段就是回 0） |
| 类名合并 | `src/lib/utils.ts` | shadcn 原语层的 `clsx` + `tailwind-merge` | `cn` |
| 主题 | `src/lib/theme.ts`、`src/app/router.tsx`、`src/app/AppShell.tsx` | `index.html` 首帧读取 `localStorage`；`AppRoutes` 持有主题偏好并监听系统外观，`AppShell` 左栏底部提供亮色、跟随系统、暗色三档 | `useTheme` |
| 装配 | `src/main.tsx`、`src/app/Providers.tsx` | `QueryClient`（`retry:false`、`staleTime` 30s）+ `createBrowserRouter` 和 `RouterProvider` | `Providers` |
| 微信通知 | `src/lib/notifications.ts`、`src/lib/queries.ts`、`src/lib/types.ts` | `NotificationScope` 按空间、账号、通道区分请求和缓存，`notificationPath` 带 `tenant_id`，`templateFields` 解析占位符 | `useNotificationList`、`useNotificationWrite`、`NotificationKind`、`NotificationLists` |
| 订阅模板手机预览 | `src/features/account/{NotificationsPage.tsx,SubscriptionPreview.tsx,subscriptionPreview.css}`、`src/styles/tokens.css` | 小程序和服务号订阅模板选用、测试输入和确认共用浅色手机预览。管理端仅手输 OpenID | `Add`、`Send`、`SubscriptionPreview`、`exampleRows` |
| 客户管理数据 | `src/lib/queries.ts`、`src/lib/types.ts` | 客户账号、租户及默认额度查询与编辑。手机号查看走独立 POST | `useCustomerAccounts`、`usePlatformTenants`、`usePlatformTenant`、`usePlatformSettings`、`requestAccountPhone` |
| 模板项目 | `src/lib/queries.ts`、`src/lib/types.ts` | `CodeTemplate.project` 是范围来源，未归项目为 null。模板库分别读取普通、标准，平台上传保留原查询方式 | `TemplateProject`、`TemplateImport`、`useTemplateProjects`、`useSaveTemplateProject`、`useAssignTemplateProject`、`useResolveTemplateImport` |
| 服务商域名 | `src/lib/queries.ts`、`src/lib/types.ts`、`src/features/platform/domainValues.ts` | `/platform/domains/:kind` 依次读取服务器、业务域名。发布前重读完整列表，`/platform/domains/publish` 返回逐类结果 | `useComponentDomains`、`useChangeComponentDomains`、`getDomainConfirmFile`、`usePublishComponentDomains`、`publishPreview` |
| 系统设置与官网品牌 | `src/lib/queries.ts`、`src/lib/api.ts` | `src/features/platform/SystemSettingsPage.tsx` 和 `settingsSchema.ts` 管理服务商联系电话（`mp_filing_phone`）、微信回调根地址（`wechat_callback_origin`）、官网来源、公众号网页授权地址、两个工作台地址、授权回跳主机和个人 MCP 来源。逐项保存后刷新相关查询。代运营收益入口（`show_agency_ads`）用显示/隐藏单选，仅控制工作台入口。品牌读公开配置。存储跨域请求使用独立直传处理，文件 ID 按字符串传递 | `useSystemSettings`、`useSaveSystemSetting`、`usePublicSite`、`useUploadPublicSiteImage`、`apiGetPublicSite`、`uploadFile` |
| AI 提供商 | `src/lib/queries.ts`、`src/lib/types.ts`、`features/platform/AIModelPicker` | 按提供商 ID 调用服务端模型目录，切换清空旧模型。列表和下拉显示上游模型名。 | `useAIProviders`、`useAIProviderModels`、`useSaveAIProvider` |
| 公众号 AI 模型定价 | `src/lib/queries.ts`、`src/lib/types.ts` | 在线文本支持时段、日期、服务和用量档，图片支持按张或 Token。成本使用人民币十进制字符串。 | `useAIModelBilling`、`useSaveAIModelBilling`、`useAIModelPrices`、`useSaveAIModelPrice`、`useDeleteAIModelPrice`、`useAIImageModel`、`useSaveAIImageModel` |
| 工作空间 AI 额度 | `src/lib/queries.ts`、`src/lib/types.ts` | 查询余额与记录、发放调减、核对待结算用量、保存平台计费开关与点值。按 stage.image_spec 识别图片，核对用量或确认无费用后以 release=true 释放。余额和数据库 ID 用字符串。 | `useAICredits`、`useAdjustAICredits`、`useReconcileAICredits`、`useAICreditSettings` |
| 模型访问记录 | `src/lib/queries.ts`、`src/lib/types.ts` | `/platform/ai-model-access` 分页，打开详情时请求 `/:id`，关闭后释放报文缓存。 | `useAIModelAccess`、`useAIModelAccessDetail` |
| AI 消耗记录与成本 | `src/lib/queries.ts`、`src/lib/types.ts`、`features/platform/AIUsageTokens.tsx` | 增加筛选、模型调用明细、日成本曲线与三种分组。Token 金额及数据库 ID 用字符串。 | `useAIUsageRecords`、`useAIUsageRecord`、`useAIUsageAnalysis`、`useAIUsageOptions` |
| Agent 与八类配置 | `src/lib/queries.ts`、`src/lib/types.ts` | `AIAgentRole` 包含对话角色 `chat`。Agent 选模型及配置引用，启停提交列表上的当前启用 ID。409 刷新确认目标。配置正文保存后作用于新任务。 | `useAIAgents`、`useSaveAIAgent`、`useChangeAIAgent`、`useAIAssets`、`useSaveAIAsset` |
| 平台管理员 | `src/lib/queries.ts`、`src/lib/types.ts` | 会话的 `AuthIdentity.role` 用于导航与路由；列表、创建、更新 | `AuthIdentity`、`PlatformAdminUser`、`usePlatformAdminUsers`/`useCreatePlatformAdminUser`/`useUpdatePlatformAdminUser` |
| 外壳 | `src/app/AppShell.tsx`、`src/app/router.tsx` | 左栏保留数据看板，`MenuGroups` 按当前路径展开客户管理、微信服务、AI 配置、AI 用量与计费、平台设置中的一组。顶栏常驻服务商状态。当前图标用于导航品牌标和全局 favicon | `AppShell`、`AppRoutes` |

## 组件

| 组件 | 文件 | 说明 |
|------|------|------|
| 日期与时间 | `src/components/ui/date-picker.tsx` | `DateRangeField` 用 Ant Design RangePicker 处理 AI 用量与模型访问记录的起止日期。`DateField`、`TimeField` 用于模型定价和 MCP 令牌，`PickerDialogContent` 处理弹窗内的主题、浮层与 Esc。 |
| 小程序驳回截图 | `src/features/account/{AccountVersionsPage,VersionTable,AuditScreenshots}.tsx`、`src/lib/{queries,types,api}.ts` | 卡片与列表按 `audit_screenshot_count` 展示 `AuditScreenshots`。`useMPAuditScreenshots` 按账号、版本及审核单读取 `MPAuditScreenshot`，按需补建和重试。居中预览支持切图、缩放；`downloadImage` 不携带会话下载。 |
| 代小程序各页组件 | `src/features/account/` | `VersionTable`（版本与发布、审核记录共用）· `AutoRelease`（在审开关、历史执行结果，版本与审核记录共用，`PUT /authorizers/:appid/versions/:id/auto-release`）· `QRCodeCard`（点击后在居中弹窗读取体验版二维码，图片由微信返回；白色衬底走 `QRFrame`）· `CommitDialog`（体验版卡片的上传入口，使用 `DialogTrigger` 恢复焦点，私有 `CommitForm` 随弹窗关闭卸载；选中模板带出版本号和多行说明；扩展配置始终可见，提交时按当前账号注入 `extAppid`；页脚标明将覆盖的体验版）· `AuditDialog`（同样拆出挂在 `DialogContent` 里的私有 `AuditForm` 随关闭卸载 —— 版本说明默认带出**当时那个体验版**的 `user_desc`，state 提到外层的话，撤回重传之后带出的还是上一版的说明）· `RevertDialog` · `DomainEditor` · `PrivacyEditor` · **`EndpointEditor`**（事件下推：接收地址 + 签名密钥 + 删除三块。明文密钥**内联展开在卡片里**配复制按钮与「关闭后无法再次查看」，不用 toast —— 那条规则的底层理由是「重要信息不能自己跑掉」，而这个还要留时间给人复制。`http://` 挂橙色提示但**不阻止保存**，下游大概率在内网）。域名和隐私在弹窗打开时初始化草稿，事件下推用 **key 重挂**初始化表单 |
| `QRFrame` | `src/components/QRFrame.tsx` | 二维码的白色衬底（`rounded-[4px]` + `p-[3px]`，设计 §7 的深色补偿）。用于体验版二维码（微信返图） |
| 顶栏服务商状态 | `src/features/platform/PlatformStatusControl.tsx` | 30 秒查询 `/platform/status`，居中弹窗查看检查详情及刷新令牌。轮询错误就地显示。 |
| 数据看板 | `src/features/platform/DashboardPage.tsx`、`DashboardTrend.tsx` | `usePlatformDashboard` 读取汇总与序列，ECharts 折线按需加载并支持键盘查看每日数据。 |
| `StatusDot` / `StatusPill` | 同名文件 | 四种状态色的圆点与徽章。圆点让状态在色觉障碍下有第二重编码 |
| 模板项目与入库 | `src/features/platform/TemplateProjectsPanel.tsx`、`TemplateProjectDialog.tsx`、`TemplateProjectAssignmentDialog.tsx`、`TemplateDraftDialog.tsx`、`TemplateImportDialog.tsx`、`DeleteTemplateDialog.tsx` | 项目范围编辑、逐条归入与移动、选择微信类型和项目后入库、待确认恢复和删除 |
| `ErrorBanner` | `src/components/ErrorBanner.tsx` | 页面级失败条，带 `requestId` 与重试。**失败不用 toast**（设计 §12） |
| `PhoneDisplay` / `PhoneDisplayScope` | `src/features/customers/PhoneDisplay.tsx` | 默认展示脱敏号码，点击才调用 `POST /accounts/:id/phone`。完整号码仅留在当前显示范围内 |
| `InlineConfirm` | `src/components/InlineConfirm.tsx` | 就地二次确认 + **常驻**结果文案（同上条铁律：失败原因不许自己消失）。收 `{isPending,isSuccess,isError,error}` 结构类型而非 `UseMutationResult`，调用方入参类型与它无关。用在两处强制刷新令牌的按钮上 |
| `EmptyState` / `PageHeader` / `Pagination` / `DescList` / `CopyButton` / `Mono` | 同名文件 | 通用件。`Mono` 用于要逐字符比对的内容（appid / 时间戳 / 错误码） |
| shadcn 原语 | `src/components/ui/*` | button · input · label · card · badge · table · tabs · dialog · select · separator · skeleton · alert。源码在仓内可改，颜色只引用设计令牌 |

## 视觉令牌

`src/styles/tokens.css` 是**唯一**的颜色来源（设计 §7），`src/styles/index.css` 用
Tailwind 4 的 `@theme inline` 把它们映射成工具类：

| 变量 | 工具类 | 用途 |
|------|--------|------|
| `--bg` / `--surface` / `--surface-raised` | `bg-bg` / `bg-surface` / `bg-raised` | 层次 |
| `--border` / `--border-strong` | `border-border` / `border-border-strong` | 分隔、输入框 |
| `--text` / `--text-muted` / `--text-faint` | `text-fg` / `text-muted` / `text-faint` | 文字 |
| `--accent` | `bg-accent` / `text-accent` | **仅表示可交互**，不承载状态含义 |
| `--ok` `--warn` `--bad` `--idle`（各带 `-bg` `-bd`） | `text-ok` / `bg-ok-bg` / `border-ok-bd` … | **状态语义色，全站只有这四种** |

数据看板通过 `--chart-*` 为指标和曲线设置明暗主题配色。

深色是默认；明色是 `:root[data-theme="light"]` 下同名变量换值，不写第二套类名。

## 测试

官网设置回归见 `src/features/platform/{PublicSitePage.test.tsx,SiteSections.test.tsx,settingsSchema.test.ts}`，覆盖原基础设置、备案与客户案例。

| 文件 | 覆盖 |
|------|------|
| `src/lib/api.test.ts` | 信封解包、失败映射（含非 JSON 与 AbortError）、401/403/silentSession 分流、`toQuery` |
| `src/features/setup/schema.test.ts` | 初始 token 格式、**密码按字节数**（汉字 3 字节）6–72、四件套格式 |
| `src/app/boot.test.tsx` | 引导三态 + 403 回退 + 服务不可达 |
| `src/lib/mpslots.test.ts` | **四栏可用操作矩阵**（设计 §13 点名要覆盖的第一件事）、阶段展示、微信审核码（**0 是成功**） |
| `src/features/account/AccountVersionsPage.test.tsx` | 矩阵的**接线**：哪个 flag 接到哪个按钮上 —— 纯逻辑测试发现不了这类错；另覆盖上传弹窗的扩展配置、多行说明、覆盖提示和空模板库 |
| `src/features/account/AccountDispatchPage.test.tsx` | 下推页**三态**（未配置 / 已配置 / 刚生成密钥）—— 关键是「服务端回 `null` 也是正常状态」，写成 `isError` 分支的话一个还没配下推的账号打开这页会看到报错，而那恰恰是最常见的初始状态。另覆盖 `http://` 提示不阻止保存、`enabled` 如实传给服务端、失败给常驻错误条而非 toast |

**不做 E2E**（设计 §2 明确不做）。网络一律 `vi.stubGlobal('fetch', …)`。

## 命令

Node 20.19.4（`.nvmrc`，与部署环境的 CI 工具同版本）。质量门控四项：

```bash
npm run typecheck && npm run lint && npm run test && npm run build
```

`npm run dev` 起在 5173，`/api` 代理到 `127.0.0.1:8080`（`VITE_DEV_API_TARGET` 可覆盖）。

## 部署

| 文件 | 职责 |
|------|------|
| CI 部署流水线 | 手动触发、无参数。目标机与静态目录由 `wxc_admin_host` / `wxc_admin_path` 指定；**不跑 typecheck / lint / test**（那些是 `scripts/deploy.sh` 内部的质量门控步骤）。Node 版本与 `.nvmrc` 对齐。流水线本身不进这个仓库，由各自的部署环境维护 |
| `scripts/deploy.sh` | `npm ci` → 质量门控 → `npm run build` → 写 `version.json` → rsync 到目标机 |
| `Dockerfile` / `docker/nginx.conf.template` | `node:20` 构建 → `nginx:alpine` 托管 `dist/`。SPA 回落 `index.html`；`/api/admin/v1/` 与 `/wx/` 反代到 **`API_UPSTREAM`**（envsubst，缺省 `http://server:8080`）；**`/inner/`、`/ops/` 显式 404**（不写的话会落进 SPA 回落返回 200） |

前端是**纯静态文件**：没有进程、不重启、不碰数据库，所以这条流水线没有服务端那条的
「SQL 变更检测 / 人工确认 DDL」两步（server 部署还要处理数据库迁移，admin/public 只是复制静态文件）。

**同步分两趟且带 `--delete`**：第一趟只上传（保证新 index.html 引用的 asset 已经在），
第二趟才清旧文件。结束时在目标机上校验 index.html 引用的每个 asset 真的存在 ——
rsync 报成功但文件不全（磁盘满、权限）时能当场发现，而不是等使用者看到白屏。

Nginx 的 root 必须指向 `wxc_admin_path`，未知路径回落 `/index.html`（SPA），
且 `index.html` 不可缓存、`/assets/` 可永久缓存。片段见 `wx-component-pro-admin/README.md`。
线上版本用 `/version.json` 确认 —— 静态站点没有启动日志可查。
