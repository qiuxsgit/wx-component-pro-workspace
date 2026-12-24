# 微信工作台代码导航

文件路径相对于 `wx-component-pro-console/`。React 19、Ant Design 6、Vite 7，Node 24。浏览器访问同源 `/api/v1`，服务端校验会话、工作空间和授权方范围。

| 页面或能力 | 位置 | 接口与行为 |
| --- | --- | --- |
| 应用入口、工作空间导航 | `src/main.tsx`、`src/workspace.tsx` | `createBrowserRouter` 和 `RouterProvider` 承载工作台路由，支持未保存菜单离开提醒。从 `GET /auth/me` 恢复会话。工作空间路径 `/tenants/:tid/*`，以路径 ID 查询详情和权限。 |
| 工作台品牌 | `src/ui.tsx`、`src/lib/api.ts` | 应用入口挂载 `BrandProvider`，通过同源 `GET /api/public/v1/site` 读取名称与图标，应用到登录页、顶栏和浏览器标签。Vite 与 Nginx 代理此路径。 |
| 关注公众号 | `src/ui.tsx`、`src/workspace.tsx`、`src/styles.css` | `BrandProvider` 复用官网配置中的公众号信息。二维码加载成功后，`FollowWeChat` 在工作空间菜单左下角显示按钮，点击打开居中弹窗。 |
| 注册、登录与找回密码 | `src/pages/Auth.tsx`、`src/SmsChallenge.tsx` | `/register`、`/login`、`/password`。注册通过 `POST /auth/register` 验证短信并保存密码及可选昵称。图形验证码和短信重发倒计时与账号设置共用。 |
| 账号与安全 | `src/pages/Profile.tsx`、`src/workspace.tsx` | 官网账号按钮使用 `/settings/profile` 作为跳转入口，登录后优先进入最近可用工作空间的 `/tenants/:tid/settings/profile`，其次进入首个可用工作空间的同一页面。无可用空间时进入 `/tenants`。工作空间内从右上账号菜单的「个人设置」打开当前空间的账号设置页。公众号工作台的退出入口跳到 `/tenants/:tid/workbench?logout=1`，`WorkspaceApplication` 只打开退出确认弹窗，确认后才调用 `POST /auth/logout`。`PUT /auth/nickname` 保存或清除昵称，`POST /auth/password` 改密，`/auth/phone` 下的接口验证旧、新手机号后换号。凭据变更后回登录页。 |
| 选择、创建工作空间 | `src/pages/Spaces.tsx` | `/tenants` 在没有可进入空间时提供创建与邀请引导。`WorkspaceCreationForm` 支持选填标识和备注。成功后进入对应工作台。 |
| 通知中心 | `src/workspace.tsx`、`src/pages/Spaces.tsx`、`src/ui.tsx` | 顶栏 `NotificationTrigger` 打开 `/notifications` 或 `/tenants/:tid/notifications`。两处共用 `NotificationCenter`，通过 `/invitations` 查询当前账号待办，接受后进入受邀空间。旧 `/invitations` 页面地址跳转到通知中心。 |
| AI 点数 | `src/WorkspaceCredits.tsx`、`src/workspaceCredits.css`、`src/lib/workspaceCredits.ts` | 工作台和草稿编辑页顶栏共用入口。`/tenants/:tid/ai-credits/balance` 读取余额，`/ledger` 读取全部、获取或消耗流水。流式 AI 开始和结束时按工作空间刷新，取消后补读。 |
| 公众号工作台跳转 | `src/pages/{Accounts,Workbench,OAEntry,Team}.tsx`、`src/lib/oaEntry.ts`、`src/workspace.tsx` | 账号页主按钮、运营快捷入口和首页的内容管理、新建图文在新标签页打开。旧运营深链兼容，已启用时交接到 OA 的 content、menu、auto-reply、editor。oaQuery 仅保留栏目、发布任务及草稿参数。未接入 OA 时给出提示，禁止访问旧写入路径。运营页面见[公众号地图](oa.md)。`/oa-entry` 校验结构化目标和权限，独立域依次执行 OA start、控制台签发、表单 POST 至 OA complete；未配置独立域时进入同源 OA，失效时沿用登录回跳；团队可授予独立 `oa.access_key.manage`。 |
| 微信账号侧栏与角色首页 | `src/AccountNavigation.tsx`、`src/workspace.tsx`、`src/pages/{Accounts,Workbench,Records}.tsx`、`src/pages/workbench.css` | 侧栏与 `/tenants/:tid/workbench` 共用 `/tenants/:tid/authorizers` 的账号读取。侧栏按类型展开，账号条目直接打开详情。旧 `/tenants/:tid/authorizers` 页面地址转到同空间工作台。仅有权限的所有者首页读取发出的邀请。有日志权限的首页读取最近四条操作。快捷入口复用授权、邀请、创建项目与图文编辑器。 |
| 电脑与扫码授权 | `src/lib/authorization.ts`、`src/pages/Accounts.tsx`、`src/pages/ScanCode.tsx` | 添加弹窗按三种账号类型分别提供电脑授权和微信扫码。电脑回跳 `/tenants/:tid/authorizers/return` 清理一次性参数，扫码关闭或进入终态时停止查询。成功时可打开结果账号详情，并刷新同空间各标签页的侧栏、对应账号详情和已打开的权限集。 |
| 复用公众号主体注册小程序 | `src/workspace.tsx`、`src/pages/MiniProgramRegistration.tsx`、`src/lib/miniProgramRegistration.ts` | 侧栏和添加微信账号弹窗打开 `/tenants/:tid/mini-program-registration`。上方是四步注册流程，下方分页显示本人在同一空间发起的记录。`/mini-program-registration/:attemptId` 在同页打开单笔进度，兼容微信回跳并在启动时清除一次性参数。`/tenants/:tid/mini-program-registrations` 提供列表、发起、确认和取消。成功后刷新账号导航。 |
| 公众号运营权限 | `src/pages/Team.tsx` | 按角色和分组管理内容、发布、群发、删除、粉丝查看和管理、分析、菜单、回复与密钥权限，保存前确认权限差异和受影响成员。`src/lib/oaEntry.ts` 放行 `fans`、`analytics`、`content?view=settings`。运营页面由公众号工作台提供。 |
| 账号详情与业务页 | `src/workspace.tsx`、`src/ui.tsx`、`src/pages/Accounts.tsx`、`src/pages/AccountTools.tsx`、`src/pages/Dispatch.tsx` | `/tenants/:tid/authorizers/:appid` 展示概览，`/versions`、`/audits`、`/permissions` 和 `/dispatch` 各自展示版本、审核、权限集与事件转发。工作台读取当前账号详情，顶栏和各账号页签共用同一份数据。 |
| 同步微信资料 | `src/pages/Accounts.tsx` → `SyncProfile`、`src/lib/authorization.ts` → `syncWeChatProfile` | 持有 `authorizer.authorize` 权限的成员可在已授权账号概览发起 `POST /tenants/:tid/authorizers/:appid/profile/refresh`。成功后通知同空间各标签页重读侧栏列表、当前账号详情及已打开的权限集。 |
| 项目与成员分配 | `src/workspace.tsx`、`src/pages/{projects/Projects,projects/ProjectNavigation,projects/ProjectIcon,Team}.tsx`、`src/lib/projects.ts` | `/tenants/:tid/projects/:pid?` 工作空间项目列表、资料、关联账号及成员分配。侧栏、列表和首页共享项目读取，默认显示最近三个。ProjectHeading 在工作空间顶栏显示项目、关联微信账号和更新时间，详情操作在页签右侧。`IconPicker` 本地预览，保存前由 `src/lib/projects.ts` 申请表单，调用 `src/lib/api.ts` 的 `directUpload`，确认后绑定图标或移除图片。`ProjectIcon` 在列表和详情按项目 ID 和版本显示图标。 |
| 项目档案 | `src/pages/projects/{Projects,ProjectProfile}.tsx`、`src/lib/projects.ts` | `/projects/:pid?tab=profile` 展示六项档案，GET/PUT `/projects/:pid/profile`，提交项目版本与变更字段，冲突时保留输入供核对。 |
| 资料树 | `src/pages/projects/Files.tsx`、`src/pages/projects/projects.css`、`src/lib/projects.ts` | `/projects/:pid/nodes` 搜索、上传、版本编辑、拖拽和删除。图片通过 `upload-token` 与 `upload-confirm` 直传并绑定。预览使用 `image_url`，下载通过 `projectImageBlob` 直接使用详情的 `fetch_url`。缺失或失效时重取一次节点并核对版本。Markdown 预览经 marked 和 DOMPurify。LibraryPanes 默认目录宽 320–340px，支持拖动与键盘调整，目录和搜索结果独立横向滚动。dropLocation 将行间拖放转为相邻节点定位，拖到目录内则移动。 |
| 个人 MCP 令牌 | `src/pages/{Profile,projects/Tokens}.tsx`、`src/lib/projects.ts` | `/tenants/:tid/settings/profile` 打开个人令牌页签，由 `src/ui.tsx` 提供 `project_mcp_origin` 或 `console_url` 作为展示地址，调用 `/tenants/:tid/mcp-tokens`，签发明文仅展示一次。 |
| 小程序版本与发布 | `src/pages/Accounts.tsx`、`src/pages/AccountTools.tsx`、`src/lib/useRequest.ts` | `useAutoRelease` 在账号详情保存开关状态，按 revision 跨页签刷新。四栏并列，体验版内提交代码、提审和按需查看二维码。审核中卡片和版本、审核列表共用自动发布设置。提审带 `auto_release` 与 `version_id`，修改开关用 `PUT /versions/:id/auto-release`，发布传版本记录和审核单号。开启自动发布需 `mp.release`。 |
| 提交小程序代码 | `src/pages/AccountTools.tsx` → `VersionAction`、`src/pages/MPForms.tsx` → `ActionModal` | `GET /tenants/:tid/templates` 按所属模板项目范围读取工作空间可用模板，`POST /tenants/:tid/authorizers/:appid/commit` 上传体验版，服务端复核模板项目范围。提交弹窗显示目标 AppID、常驻扩展配置和当前体验版覆盖提示。 |
| 小程序服务类目 | `src/pages/Accounts.tsx` → `src/pages/MPCategories.tsx`、`src/pages/AccountTools.tsx` | `/tenants/:tid/authorizers/:appid/categories` 显示已设类目、额度、审核与主营设置指引。`CategoryModal` 提交新增、补件或删除，更换类目保留原项。 `CertificateUpload` 支持拖放及预览。所有者或有 `mp.category.manage` 权限的成员可操作（`Team.tsx`）。`AuditCategories` 从 `/categories/audit` 读取二、三级提审类目，保留高级 JSON。 |
| 小程序隐私指引 | `src/pages/Accounts.tsx` → `src/pages/MPSettings.tsx` 的 `PrivacySettings` | `/tenants/:tid/authorizers/:appid/privacy` 打开隐私页签。同源 `GET /tenants/:tid/authorizers/:appid/privacy?privacy_ver=1/2` 只读查询，默认展示现网版。 |
| 小程序域名旧地址 | `src/pages/Accounts.tsx`、`src/pages/MPSettings.tsx` | 旧 `/domain` 深链显示账号概览和服务商维护提示。 |
| 访问密钥 | `src/workspace.tsx`、`src/pages/{AccessKeys,Team}.tsx`、`src/lib/{accessKeys,api}.ts` | `/tenants/:tid/access-keys` 按 `access_key.manage` 展示列表、创建、编辑、吊销和一次性凭据。`createAccessKey` 通过 Web Crypto 的 P-256 ECDH 和 HKDF-SHA256 在本地派生 AccessSecret。复用侧栏已授权账号多选，写入带工作台请求头。通过 `useBrand` 读取 `public_url`，新标签页打开官网令牌接口文档。 |
| 团队和工作空间设置 | `src/pages/Team.tsx`、`src/pages/WorkspaceSettings.tsx` | `/team`、`/team/invitations`、`/team/roles`、`/settings`。设置页展示只读标识和备注。 |
| 模板和操作日志 | `src/pages/Records.tsx` | `/templates`、`/oplog`，日志入口按有效权限显示。 |
| API 客户端 | `src/lib/api.ts`、`src/lib/useRequest.ts` | 同源 Cookie，读取业务信封及二进制二维码。路径变化取消前一次读取，业务子码 `40101` 触发会话恢复提示。 |
| 本地预览 | `package.json`、`vite.config.ts` | `pnpm preview` 在 `localhost:4173` 运行本地源码，将 `/api/v1` 与 `/api/public/v1/site` 代理至测试工作台，目标来自 `.env.preview.local` 的 `CONSOLE_API_ORIGIN`。`dev` 使用本地后端或 `CONSOLE_API_ORIGIN`。 |
| 样式和部署 | `src/styles.css`、`Dockerfile`、`docker/nginx.conf.template` | 1120px 桌面起步，224px 可折叠侧栏与 54px 顶栏，内容区左右各 24px。Nginx 同源代理和 SPA fallback。授权回跳使用独立的访问日志设置。代注册回跳使用无 Referer 响应，确认请求的代理读取超时为 75 秒。 |
