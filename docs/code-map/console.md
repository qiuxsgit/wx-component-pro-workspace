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
| 公众号内容管理 | `src/pages/officialContent/ContentPage.tsx`、`Materials.tsx`、`Drafts.tsx`、`Publications.tsx`、`ArticleDetail.tsx` | `/tenants/:tid/authorizers/:appid/content` 使用统一的账号顶栏，`?view=materials\|drafts\|records` 切换二级导航。历史图文、草稿和发布详情共用逐篇预览。 |
| 公众号草稿编辑 | `src/pages/officialContent/DraftEditor.tsx`、`RichText.tsx`、`CoverPicker.tsx`、`CoverCrop.tsx` | `/tenants/:tid/authorizers/:appid/content/editor?media_id=…` 新标签页打开，经原工作空间门禁。四栏包含本组文章、发布设置、Tiptap 正文和实时预览。封面裁剪后保存为永久素材。 |
| 公众号 AI 编辑 | `src/pages/officialContent/{AiWriting,AiSlashMenu,AiPopup,AiResults,AiThinking}.tsx`、`useAiEditing.ts`、`thinkingLine.ts`、`aiEditor.ts`、`aiLayout.ts`、`aiReview.ts` | 写文案和 `/` 续写在光标旁显示最新一行思考，然后将正文增量直接写入。改稿、排版和审稿在对应结果区等待，改稿高亮选区并由编辑者确认替换。Tiptap History 支持将流式写入作为一次编辑撤销，当前篇的 AI 请求可停止。 |
| 公众号 AI 流式请求 | `src/lib/officialAi.ts`、`src/lib/api.ts`、`docker/nginx.conf.template` | `runOfficialAI` 调用 `POST .../content/ai`，`postEventStream` 解析 SSE 与旧版 NDJSON 响应。`X-AI-Reasoning` 声明支持思考事件，`X-AI-Run-ID` 发送请求编号。Nginx 对该路径关闭响应缓冲，读取空闲超时 100 秒。 |
| 公众号内容请求 | `src/lib/officialContent.ts`、`src/lib/api.ts`、`docker/nginx.conf.template` | 同源内容 API 与 FormData 上传，`BroadcastChannel` 按工作空间、公众号刷新列表。永久素材上传代理限制 12 MB，正文图片与草稿请求限制 2 MB。 |
| 提交小程序代码 | `src/pages/AccountTools.tsx` → `VersionAction`、`src/pages/MPForms.tsx` → `ActionModal` | `GET /tenants/:tid/templates` 按所属模板项目范围读取工作空间可用模板，`POST /tenants/:tid/authorizers/:appid/commit` 上传体验版，服务端复核模板项目范围。提交弹窗显示目标 AppID、常驻扩展配置和当前体验版覆盖提示。 |
| 小程序隐私指引 | `src/pages/Accounts.tsx` → `src/pages/MPSettings.tsx` 的 `PrivacySettings` | `/tenants/:tid/authorizers/:appid/privacy` 打开隐私页签。同源 `GET /tenants/:tid/authorizers/:appid/privacy?privacy_ver=1/2` 只读查询，默认展示现网版。 |
| 小程序域名旧地址 | `src/pages/Accounts.tsx`、`src/pages/MPSettings.tsx` | 旧 `/domain` 深链显示账号概览和服务商维护提示。 |
| 团队和工作空间设置 | `src/pages/Team.tsx`、`src/pages/WorkspaceSettings.tsx` | `/team`、`/team/invitations`、`/team/roles`、`/settings`。设置页展示只读标识和备注。 |
| 模板和操作日志 | `src/pages/Records.tsx` | `/templates`、`/oplog`，日志入口按有效权限显示。 |
| API 客户端 | `src/lib/api.ts`、`src/lib/useRequest.ts` | 同源 Cookie，读取业务信封及二进制二维码。路径变化取消前一次读取，业务子码 `40101` 触发会话恢复提示。 |
| 样式和部署 | `src/styles.css`、`Dockerfile`、`docker/nginx.conf.template` | 1120px 桌面起步，Nginx 同源代理和 SPA fallback。授权回跳使用独立的访问日志设置。代注册回跳使用无 Referer 响应，确认请求的代理读取超时为 75 秒。 |
