# 前端代码导航 — wx-component-pro-admin

> **路径前缀 `wx-component-pro-admin/`**（子模块；下表路径均省略该前缀）。
> 🔒 需管理员会话 · 🌐 无会话可达。
> 分层恒定：`features/<域>/*Page.tsx`（页面）→ `lib/queries.ts`（TanStack Query hook）
> → `lib/api.ts`（唯一的 fetch 出口）。下表只在偏离此结构时额外注明。

> **当前阶段：计划 B + C 完成，外加「事件下推」页**（2026-08-17）**与「令牌流水」页**（2026-09-12，
> 平台区第六页，见 [`../superpowers/specs/2026-09-12-token-audit-design.md`](../superpowers/specs/2026-09-12-token-audit-design.md)）。设计 §6 的信息架构已全部落地：
> 平台区**六页**、账号区小程序六页 / 公众号两页，**外加不按账号类型分的「事件下推」一页**。
> 公众号少的那三页**不是没做**，是本服务不做代公众号运营 —— 不给不存在的能力画壳子。
> 设计文档：[`../superpowers/specs/2026-08-15-admin-console-design.md`](../superpowers/specs/2026-08-15-admin-console-design.md)
> 实施计划：[计划 B](../superpowers/plans/2026-08-16-admin-plan-b-frontend-console.md) ·
> [计划 C](../superpowers/plans/2026-08-16-admin-plan-c-mp-release.md)

## 路由总入口

`src/app/router.tsx` → `AppRoutes()`。三段结构，各自的门不同：

| | 路径 | 门 | 页面 | 数据来源 |
|--|------|----|------|---------|
|🌐| `/setup` | `RequireUninitialized`（已初始化 → 跳 `/login`） | `features/setup/SetupWizard` | `/setup/status`、`/setup/unlock`、`/setup/complete` |
|🌐| `/login` | `RequireAnonymous`（未初始化 → 跳 `/setup`；已登录 → 跳来源页） | `features/auth/LoginPage` | `/auth/login` |
|🔒| `/`（index） | `RequireSession` + `AppShell` | 重定向 `/platform/status` | — |
|🔒| `/platform/status` | 同上 | `features/platform/PlatformStatusPage` | `/platform/status`（30s 轮询）、`/platform/component-token/refresh`（mutation，令牌那格的「强制刷新」） |
|🔒| `/platform/sms-providers` | 同上 | `features/platform/SmsProvidersPage` | `GET/PUT /platform/sms-providers`，管理启用顺序、凭据和模板。读取仅提供凭据是否已设置。 |
|🔒| `/platform/settings` | 同上 | `features/platform/SystemSettingsPage` | `GET /platform/system-settings`、`PATCH /platform/system-settings/:key`，逐项编辑值和备注。 |
|🔒| `/platform/public-site` | 同上 | `features/platform/PublicSitePage` | `GET/PUT /platform/public-site`、`POST /platform/public-site/upload-token`，修改名称、图标和工作台入口。 |
|🔒| `/platform/admin-users` | `RequireSession` + 所有者角色 | `features/platform/PlatformAdminUsersPage` | `GET/POST /admin-users`、`PATCH /admin-users/:id`，管理员直接访问显示无权限。 |
|🔒| `/customers/accounts` | 同上 | `features/customers/CustomerAccountsPage` | `/accounts`、`/accounts/:id`、`/platform/settings`，按手机号前缀查询，管理账号状态和自助建租户额度 |
|🔒| `/customers/tenants` | 同上 | `features/customers/TenantsPage` | `/tenants`、`/tenants/:tid`，按名称、所有者手机号和状态查询、代建与启停 |
|🔒| `/customers/tenants/:tid` | 同上 | `features/customers/TenantDetailPage` | `/tenants/:tid`，查看成员、授权方和角色权限，管理租户状态 |
|🔒| `/platform/callback-events` | 同上 | `features/platform/CallbackEventsPage` | `/platform/callback-events`（+ 详情、重放） |
|🔒| `/platform/token-audit` | 同上 | `features/platform/TokenAuditPage` | `/token-audit`（谁在什么时候申请了哪个账号的 access_token） |
|🔒| `/platform/authorize` | 同上 | `features/platform/AuthorizePage` | `/platform/auth-url`（mutation，每次换新预授权码）。**结果卡片按响应里的 `kind` 分叉**：mobile 只给二维码（`QRFrame` + `qrcode.react`），刻意**不显示链接原文**、不给「在新窗口打开」——那条链接只能在微信内打开；pc 才有链接原文、Referer 告警与打开按钮。分叉读响应的 `kind` 而非表单当前值，生成完再动下拉框不会让已出的卡片变形 |
|🔒| `/platform/templates` | 同上 | `features/platform/TemplatesPage` | 模板库与草稿箱页签。`/platform/drafts`、`/platform/templates?template_type=0/1`、`PUT /platform/templates/:id/visibility`，租户选择复用 `/tenants` |
|🔒| `/platform/reconcile` | 同上 | `features/platform/ReconcilePage` | `/platform/reconcile`（mutation：要打微信翻页，且**会写库**——顺带把账号信息补成最新，故 `onSettled` 作废 `qk.authorizers`） |
|🔒| `/accounts/:appid` | 同上 + `AccountLayout` | `features/account/AccountOverviewPage` | `/authorizers/:appid`、`/authorizers/:appid/token/refresh`（mutation，「令牌」卡片的强制刷新） |
|🔒| `/accounts/:appid/versions` | 同上 | `features/account/AccountVersionsPage` | `/slots`、`/versions`、`/qrcode`、`/commit`、`/audit`、`/release`、`/revert`、`/sync` |
|🔒| `/accounts/:appid/audits` | 同上 | `features/account/AccountAuditsPage` | `/audits` |
|🔒| `/accounts/:appid/domain` | 同上 | `features/account/AccountSettingsPage` → `DomainEditor` | `/domain`，微信已保存和生效列表、编辑弹窗 |
|🔒| `/accounts/:appid/privacy` | 同上 | `features/account/AccountSettingsPage` → `PrivacyEditor` | `GET /privacy?privacy_ver=1/2` 默认展示现网版，查询缓存按账号和版本分开。开发版编辑走 `POST /privacy`，`useMPUploadPrivacyFile` 上传补充文件到 `/privacy/file` |
|🔒| `/accounts/:appid/settings` | 同上 | 跳转到 `/accounts/:appid/domain` | — |
|🔒| `/accounts/:appid/funcinfo` | 同上 | `features/account/AccountFuncInfoPage` | `/authorizers/:appid/funcinfo` |
|🔒| `/accounts/:appid/dispatch` | 同上 | `features/account/AccountDispatchPage` | `/authorizers/:appid/endpoint`（GET/PUT/DELETE）、`.../endpoint/secret`（POST）。**这四个都是 mutation 或单条 query，重置密钥刻意不做成 query** |
|🔒| 其它 | 同上 | 404 空态 | — |

**账号区页签按类型分**（`AccountLayout`）：`account_type === 2`（小程序）才渲染
版本与发布、审核记录、域名和隐私四页。

**[重要] 「事件下推」是唯一不按类型分的页签**：上面四页是小程序专属，而下推对公众号与小程序
都适用 —— 公众号私信正是主要场景。所以公众号账号区现在是「概览 / 权限集 / 事件下推」三页。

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

| 模块 | 文件 | 职责 | 关键出口 |
|------|------|------|---------|
| **API 客户端** | `src/lib/api.ts` | **唯一碰 `fetch` 的地方**：解标准信封、`code != 200/201` 转异常、401/40304 分流并保留 `subCode` | `API_BASE`、`ApiError`（含 `isTransport`）、`apiGet`/`apiPost`/**`apiPut`**/`apiDelete`、**`apiGetImage`**（二维码：成功是图片二进制、失败仍是 JSON 信封，按 Content-Type 分辨）、`setSessionHandlers`、`errorMessage`、`toQuery` |
| 查询层 | `src/lib/queries.ts` | 每个端点一个 hook；`queryKey` 集中在 `qk` | 会话与向导：`useSetupStatusQuery`/`useSessionQuery`/`useLogin`/`useLogout`/`useSetupUnlock`/`useSetupComplete`；授权方：`useAuthorizers`/`useAuthorizer`/`useAuthorizerFuncInfo`；平台：`usePlatformStatus`/`useCallbackEvents`/`useCallbackEvent`/`useReplayCallbackEvent`/`useDrafts`/`useCodeTemplates`/`useAddTemplate`/`useDeleteTemplate`/**`useAuthURL`**/**`useReconcile`**/**`useRefreshComponentToken`**/**`useRefreshAuthorizerToken`**（这四个都是 mutation：每次调用都有真实代价，做成 query 会被自动重取；`useReconcile` 还会写库，`onSettled` 作废 `qk.authorizers`；两个 `useRefresh*Token` 会清库并打微信，`useRefreshComponentToken` 成败都作废 `qk.platformStatus` —— 失败时旧令牌也已被清掉，那一格必须跟着变）；令牌审计：**`useTokenAudit`**（**不主动传 `start`/`end`**——默认窗口由服务端定，两边各定一份迟早对不上；返回体里的 `start`/`end` 是实际生效的那一段）；事件下推：**`useAuthorizerEndpoint`**（未配置时服务端回 `data: null`，那是正常页面状态不是错误）/**`useSaveEndpoint`**/**`useRotateEndpointSecret`**/**`useDeleteEndpoint`**（三个 mutation 都在 `onSettled` 作废 `qk.authorizerEndpoint`；**重置密钥必须是 mutation**——做成 query 会被自动重取，等于随机换密钥，下游会在某个说不清的时刻开始验签失败）；代小程序：`useMPSlots`/`useMPVersions`/`useMPQRCode`/`useMPCommit`/`useMPSubmitAudit`/`useMPWithdrawAudit`/`useMPRelease`/`useMPHistoryVersions`/`useMPRevert`/`useMPSync`/`useMPDomains`/`useMPSetDomains`/`useMPPrivacy`/`useMPSetPrivacy` |
| 类型 | `src/lib/types.ts` | 响应类型，字段名与服务端 JSON 逐字一致（保留下划线） | `AuthorizerSummary`/`AuthorizerDetail`、`PlatformStatus`、`CallbackEvent`/`CallbackEventDetail`/`CallbackEventPage`、`SetupCompleteInput`、`MPStage`/`MPVersion`/`MPSlots`/`MPVersionPage`/`HistoryVersion`/`MPSyncResult`、`Domains`/`DomainSettings`、`PrivacySetting`、`TemplateDraft`/`CodeTemplate`、`AuthURLResult`/`ReconcileReport`（含 `ReconcileBackfill`/`ReconcileBackfillFailure`）、**`TokenRefreshResult`**（只有 `expires_at`——这里要是哪天多出 `*_token` 字段，先去查服务端是不是漏了「任何端点都不返回 token」那条铁律）、**`TokenAuditItem`**/**`TokenAuditPage`**/**`TokenAuditFilter`**（`TokenAuditItem` 里**没有也不该有**任何令牌值字段——哪天多出 `*_token`，先去查服务端是不是漏了那条铁律；`TokenAuditPage.start`/`end` 是服务端实际生效的时间段，**不传不等于查全表**）、**`AuthorizerEndpoint`**/**`EndpointSaveResult`**/**`EndpointSecretResult`**（`secret_masked` 是掩码，明文走**另一个字段名** `secret` 且只在服务端生成它的那一次出现——这是那条铁律唯一的、有边界的例外：该密钥由本服务生成并签发给下游，不是微信凭据） |
| 枚举 | `src/lib/enums.ts` | 数值码 → 文案 + 状态色 | `accountTypeLabel`、`authStatusView`、`processStatusView`（**四态**：成功/失败/已接收/**跳过**，后两者都是灰——`PROCESS_SKIPPED = 3` 是「已落库、明确决定不处理」，`process_error` 那格此时存的是决策理由不是错误，界面上不染红）、`callbackSourceLabel`、`KNOWN_INFO_TYPES`、`serviceTypeLabel`/`verifyTypeLabel`、**`templateTypeLabel`**（代码模板 0 普通 / 1 标准；模板库页与上传对话框共用）、**`callerKindLabel`/`tokenKindLabel`/`auditActionLabel`/`auditResultView`**（`auditResultView` **只分成败两档**：`result_code` 分属三套命名空间——`/inner` 的 1001-1004、管理端 HTTP 码、取号失败的 1、panic 的 -1，逐码翻译既做不对也没必要，具体原因在 `fail_reason` 里）、**`CALLER_UNKNOWN`**（`unknown` 不是一个叫 unknown 的服务，而是「这次调用没带 `X-Caller` 头」，界面渲染成「未具名」） |
| **三槽位矩阵** | `src/lib/mpslots.ts` | 体验版/审核中/线上版的**可用操作矩阵**（纯函数，有单测）+ 阶段展示 + 微信审核状态码文案 | `slotActions`、`stageView`/`stageViewOf`、`auditStatusLabel`、`screenshotIDs` |
| 权限集对照 | `src/lib/funcids.ts` | `func_id` → 中文名。**对照参考不是权威**，未收录返回 `null`，界面显示 `—`，不猜 | `funcIdName` |
| 格式化 | `src/lib/format.ts` | 时间展示统一在这里定 | `formatTime`、`formatRelative`、`formatTimeWithRelative`、`isExpired`、**`formatUnixTime`**（秒级 unix 时间戳 → 展示格式；0 与负值当「没有这个时刻」回破折号 —— 微信对没填的时间字段就是回 0） |
| 类名合并 | `src/lib/utils.ts` | shadcn 原语层的 `clsx` + `tailwind-merge` | `cn` |
| 主题 | `src/lib/theme.ts`、`src/app/router.tsx`、`src/app/AppShell.tsx` | `index.html` 首帧读取 `localStorage`；`AppRoutes` 持有主题偏好并监听系统外观，`AppShell` 左栏底部提供亮色、跟随系统、暗色三档 | `useTheme` |
| 装配 | `src/app/Providers.tsx` | `QueryClient`（`retry:false`、`staleTime` 30s）+ `BrowserRouter` | `Providers` |
| 客户管理数据 | `src/lib/queries.ts`、`src/lib/types.ts` | 客户账号、租户及默认额度查询与编辑。手机号查看走独立 POST | `useCustomerAccounts`、`usePlatformTenants`、`usePlatformTenant`、`usePlatformSettings`、`requestAccountPhone` |
| 模板可见范围 | `src/lib/queries.ts`、`src/lib/types.ts` | `CodeTemplate.visibility` 为 `1` 通用或 `2` 专用，`tenant_ids` 是字符串数组。模板库按普通、标准分别读取，账号区上传对话框仍用无参数查询。模板更新作废共享缓存前缀 | `TemplateVisibility`、`useCodeTemplates(templateType?)`、`useUpdateTemplateVisibility`、`qk.templates` |
| 系统设置与官网品牌 | `src/lib/queries.ts`、`src/lib/api.ts` | 逐项保存后刷新相关查询。品牌读公开配置。GFS 跨域请求使用独立直传处理，文件 ID 按字符串传递 | `useSystemSettings`、`useSaveSystemSetting`、`usePublicSite`、`useUploadPublicSiteIcon`、`apiGetPublicSite`、`uploadToGFS` |
| 平台管理员 | `src/lib/queries.ts`、`src/lib/types.ts` | 会话的 `AuthIdentity.role` 用于导航与路由；列表、创建、更新 | `AuthIdentity`、`PlatformAdminUser`、`usePlatformAdminUsers`/`useCreatePlatformAdminUser`/`useUpdatePlatformAdminUser` |
| 外壳 | `src/app/AppShell.tsx`、`src/app/router.tsx` | 左栏可折叠的「客户管理」「平台设置」。当前图标用于导航品牌标和全局 favicon | `AppShell`、`AppRoutes` |

## 组件

| 组件 | 文件 | 说明 |
|------|------|------|
| 代小程序各页组件 | `src/features/account/` | `VersionTable`（版本与发布、审核记录共用）· `QRCodeCard`（体验版二维码，图片由微信返回；白色衬底走 `QRFrame`）· `CommitDialog`（体验版卡片的上传入口，使用 `DialogTrigger` 恢复焦点，私有 `CommitForm` 随弹窗关闭卸载；选中模板带出版本号和多行说明；扩展配置始终可见，提交时按当前账号注入 `extAppid`；页脚标明将覆盖的体验版）· `AuditDialog`（同样拆出挂在 `DialogContent` 里的私有 `AuditForm` 随关闭卸载 —— 版本说明默认带出**当时那个体验版**的 `user_desc`，state 提到外层的话，撤回重传之后带出的还是上一版的说明）· `RevertDialog` · `DomainEditor` · `PrivacyEditor` · **`EndpointEditor`**（事件下推：接收地址 + 签名密钥 + 删除三块。明文密钥**内联展开在卡片里**配复制按钮与「关闭后无法再次查看」，不用 toast —— 那条规则的底层理由是「重要信息不能自己跑掉」，而这个还要留时间给人复制。`http://` 挂橙色提示但**不阻止保存**，下游大概率在内网）。域名和隐私在弹窗打开时初始化草稿，事件下推用 **key 重挂**初始化表单 |
| `QRFrame` | `src/components/QRFrame.tsx` | 二维码的白色衬底（`rounded-[4px]` + `p-[3px]`，设计 §7 的深色补偿）。深色底上直接贴二维码会掉识别率，**这块白是功能性的**，刻意写死不走令牌。两处用：体验版二维码（微信返图）、移动端授权二维码（`qrcode.react` 本地出 SVG，`marginSize={4}` 补足规范要求的静区——该库默认是 0） |
| `AccountRail` | `src/components/AccountRail.tsx` | 左栏账号列表。**刻意无搜索、无分页、无虚拟滚动**——只服务自己的 3 个账号 |
| `StatusDot` / `StatusPill` | 同名文件 | 四种状态色的圆点与徽章。圆点让状态在色觉障碍下有第二重编码 |
| 模板库对话框 | `src/features/platform/TemplateVisibilityDialog.tsx`、`TemplateDraftDialog.tsx`、`DeleteTemplateDialog.tsx` | 分配面板保存完整范围，跨租户搜索和分页保留勾选。加入前选择微信类型。删除失败后通过目标类型的新列表判断是否允许再次提交 |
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

深色是默认；明色是 `:root[data-theme="light"]` 下同名变量换值，不写第二套类名。

## 测试

| 文件 | 覆盖 |
|------|------|
| `src/lib/api.test.ts` | 信封解包、失败映射（含非 JSON 与 AbortError）、401/403/silentSession 分流、`toQuery` |
| `src/features/setup/schema.test.ts` | 初始 token 格式、**密码按字节数**（汉字 3 字节）6–72、四件套格式 |
| `src/app/boot.test.tsx` | 引导三态 + 403 回退 + 服务不可达 |
| `src/lib/mpslots.test.ts` | **三槽位可用操作矩阵**（设计 §13 点名要覆盖的第一件事）、阶段展示、微信审核码（**0 是成功**） |
| `src/features/account/AccountVersionsPage.test.tsx` | 矩阵的**接线**：哪个 flag 接到哪个按钮上 —— 纯逻辑测试发现不了这类错；另覆盖上传弹窗的扩展配置、多行说明、覆盖提示和空模板库 |
| `src/features/platform/AuthorizePage.test.tsx` | 授权页**两种形态的结果卡片不是同一张**：mobile 出二维码且页面上查不到链接原文、没有「在新窗口打开」；pc 反过来。分叉依据钉的是响应里的 `kind` |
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
