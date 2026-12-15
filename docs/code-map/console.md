# 微信工作台代码导航

文件路径相对于 `wx-component-pro-console/`。React 19、Ant Design 6、Vite 7，Node 24。浏览器访问同源 `/api/v1`，服务端校验会话、工作空间和授权方范围。

| 页面或能力 | 位置 | 接口与行为 |
| --- | --- | --- |
| 应用入口、工作空间导航 | `src/main.tsx`、`src/workspace.tsx` | 从 `GET /auth/me` 恢复会话。工作空间路径 `/tenants/:tid/*`，以路径 ID 查询详情和权限。 |
| 工作台品牌 | `src/ui.tsx`、`src/lib/api.ts` | 应用入口挂载 `BrandProvider`，通过同源 `GET /api/public/v1/site` 读取名称与图标，应用到登录页、顶栏和浏览器标签。Vite 与 Nginx 代理此路径。 |
| 注册、登录与找回密码 | `src/pages/Auth.tsx`、`src/SmsChallenge.tsx` | `/register`、`/login`、`/password`。注册通过 `POST /auth/register` 验证短信并保存密码及可选昵称。图形验证码和短信重发倒计时与账号设置共用。 |
| 账号与安全 | `src/pages/Profile.tsx`、`src/workspace.tsx` | 官网账号按钮使用 `/settings/profile` 作为跳转入口，登录后优先进入最近可用工作空间的 `/tenants/:tid/settings/profile`，其次进入首个可用工作空间的同一页面。无可用空间时进入 `/tenants`。工作空间内左侧「设置」和右上同名菜单打开当前空间的账号设置页。`PUT /auth/nickname` 保存或清除昵称，`POST /auth/password` 改密，`/auth/phone` 下的接口验证旧、新手机号后换号。凭据变更后回登录页。 |
| 选择、创建工作空间 | `src/pages/Spaces.tsx` | `/tenants` 在没有可进入空间时提供创建与邀请引导。`WorkspaceCreationForm` 支持选填标识和备注。成功后进入对应工作台。 |
| 通知中心 | `src/workspace.tsx`、`src/pages/Spaces.tsx`、`src/ui.tsx` | 顶栏 `NotificationTrigger` 打开 `/notifications` 或 `/tenants/:tid/notifications`。两处共用 `NotificationCenter`，通过 `/invitations` 查询当前账号待办，接受后进入受邀空间。旧 `/invitations` 页面地址跳转到通知中心。 |
| AI 点数 | `src/WorkspaceCredits.tsx`、`src/workspaceCredits.css`、`src/lib/workspaceCredits.ts` | 工作台和草稿编辑页顶栏共用入口。`/tenants/:tid/ai-credits/balance` 读取余额，`/ledger` 读取全部、获取或消耗流水。流式 AI 开始和结束时按工作空间刷新，取消后补读。 |
| 微信账号侧栏与角色首页 | `src/AccountNavigation.tsx`、`src/workspace.tsx`、`src/pages/Accounts.tsx` | 侧栏与 `/tenants/:tid/workbench` 共用 `/tenants/:tid/authorizers` 的账号读取。侧栏按类型展开，账号条目直接打开详情。旧 `/tenants/:tid/authorizers` 页面地址转到同空间工作台。只有所有者首页读取发出的邀请。 |
| 电脑与扫码授权 | `src/lib/authorization.ts`、`src/pages/Accounts.tsx`、`src/pages/ScanCode.tsx` | 添加弹窗按三种账号类型分别提供电脑授权和微信扫码。电脑回跳 `/tenants/:tid/authorizers/return` 清理一次性参数，扫码关闭或进入终态时停止查询。成功时可打开结果账号详情，并刷新同空间各标签页的侧栏、对应账号详情和已打开的权限集。 |
| 复用公众号主体注册小程序 | `src/workspace.tsx`、`src/pages/MiniProgramRegistration.tsx`、`src/lib/miniProgramRegistration.ts` | 侧栏和添加微信账号弹窗打开 `/tenants/:tid/mini-program-registration`。上方是四步注册流程，下方分页显示本人在同一空间发起的记录。`/mini-program-registration/:attemptId` 在同页打开单笔进度，兼容微信回跳并在启动时清除一次性参数。`/tenants/:tid/mini-program-registrations` 提供列表、发起、确认和取消。成功后刷新账号导航。 |
| 账号详情与业务页 | `src/workspace.tsx`、`src/ui.tsx`、`src/pages/Accounts.tsx`、`src/pages/AccountTools.tsx`、`src/pages/Dispatch.tsx` | `/tenants/:tid/authorizers/:appid` 展示概览，`/versions`、`/audits`、`/permissions` 和 `/dispatch` 各自展示版本、审核、权限集与事件转发。工作台读取当前账号详情，顶栏和各账号页签共用同一份数据。 |
| 公众号内容管理 | `src/pages/officialContent/{ContentPage,Materials,Drafts,PlatformDrafts,Publications,ArticleDetail}.tsx` | `/tenants/:tid/authorizers/:appid/content` 使用账号顶栏。平台稿、微信草稿、素材和发布记录各有列表。历史图文共用逐篇预览。 |
| 公众号草稿编辑 | `src/pages/officialContent/{DraftEditor,RichText,CoverPicker,CoverCrop,PlatformDrafts}.tsx` | `/content/editor?draft_id=…` 打开平台草稿，旧微信稿以 `media_id` 打开。保存与推送分开，已推送当前版本可提交发布。核对后锁定的原稿提供逐篇公开链接和按篇复制。 |
| 公众号 AI 编辑 | `src/pages/officialContent/{AiWriting,AiSlashMenu,AiPopup,AiResults,AiThinking}.tsx`、`useAiEditing.ts`、`aiEditor.ts`、`aiLayout.ts` | 成稿生成正文与排版，编辑者选择采用标题、摘要及配图建议。Agent SSE 可返回受控的配图请求，工作台带入正文配图生成入口并由用户确认报价。思考与正文输出期间持续显示本次预计消耗，光标区域不可见时在预览区显示。手动样式与通用版式支持预览及撤销。 |
| 对话成稿与素材 | `src/pages/officialContent/{ComposeDialog.tsx,guidedCompose.ts,articleArt.ts,useAiEditing.ts}` | 空白平台稿「AI 编辑 → AI 成稿」。`buildBrief` 合并本轮描述、问答和图片用途。可选 `thumbnail` 识图。排版完成后 `illustrate` 上传正文素材，`placeImages` 按原段落序号和文末用途插图，`articleArt` 本机绘制标题封面与重点卡片。 |
| 公众号 AI 生图 | `src/pages/officialContent/ImageGeneration.tsx`、`src/pages/officialContent/imageJob.ts` | 封面和正文分用途报价、确认、轮询、取回并采用。任务结算中继续轮询；采用前把稳定资产 ID 写入待保存文章。 |
| 公众号 AI 流式请求 | `src/lib/officialAi.ts`、`src/lib/api.ts`、`docker/nginx.conf.template` | `runOfficialAI` 调用 `POST .../content/ai`，解析 SSE 与兼容 NDJSON。平台编辑请求携带 `platform: true`，用 `X-AI-Credits: 1` 订阅 `credit_estimate` 和 `credit_result`，并接收思考、正文及成稿建议。对话成稿带 `guided`，支持 `question` 和 `compose.image_positions`。 |
| 公众号内容请求 | `src/lib/officialContent.ts`、`src/lib/api.ts`、`docker/nginx.conf.template` | 同源 API 和 FormData 上传。 `BroadcastChannel` 按工作空间和公众号刷新列表。平台正文与封面通过 `/draft-assets` 保存，预览按稳定 ID 同源读取。 |
| 小程序版本与发布 | `src/pages/Accounts.tsx`、`src/pages/AccountTools.tsx`、`src/lib/useRequest.ts` | `useAutoRelease` 在账号详情保存开关状态，按 revision 跨页签刷新。四栏并列，体验版内提交代码、提审和按需查看二维码。审核中卡片和版本、审核列表共用自动发布设置。提审带 `auto_release` 与 `version_id`，修改开关用 `PUT /versions/:id/auto-release`，发布传版本记录和审核单号。开启自动发布需 `mp.release`。 |
| 提交小程序代码 | `src/pages/AccountTools.tsx` → `VersionAction`、`src/pages/MPForms.tsx` → `ActionModal` | `GET /tenants/:tid/templates` 按所属模板项目范围读取工作空间可用模板，`POST /tenants/:tid/authorizers/:appid/commit` 上传体验版，服务端复核模板项目范围。提交弹窗显示目标 AppID、常驻扩展配置和当前体验版覆盖提示。 |
| 小程序隐私指引 | `src/pages/Accounts.tsx` → `src/pages/MPSettings.tsx` 的 `PrivacySettings` | `/tenants/:tid/authorizers/:appid/privacy` 打开隐私页签。同源 `GET /tenants/:tid/authorizers/:appid/privacy?privacy_ver=1/2` 只读查询，默认展示现网版。 |
| 小程序域名旧地址 | `src/pages/Accounts.tsx`、`src/pages/MPSettings.tsx` | 旧 `/domain` 深链显示账号概览和服务商维护提示。 |
| 团队和工作空间设置 | `src/pages/Team.tsx`、`src/pages/WorkspaceSettings.tsx` | `/team`、`/team/invitations`、`/team/roles`、`/settings`。设置页展示只读标识和备注。 |
| 模板和操作日志 | `src/pages/Records.tsx` | `/templates`、`/oplog`，日志入口按有效权限显示。 |
| API 客户端 | `src/lib/api.ts`、`src/lib/useRequest.ts` | 同源 Cookie，读取业务信封及二进制二维码。路径变化取消前一次读取，业务子码 `40101` 触发会话恢复提示。 |
| 样式和部署 | `src/styles.css`、`Dockerfile`、`docker/nginx.conf.template` | 1120px 桌面起步，Nginx 同源代理和 SPA fallback。授权回跳使用独立的访问日志设置。代注册回跳使用无 Referer 响应，确认请求的代理读取超时为 75 秒。 |
