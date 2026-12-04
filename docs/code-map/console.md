# 微信工作台代码导航

文件路径相对于 `wx-component-pro-console/`。React 19、Ant Design 6、Vite 7，Node 24。浏览器访问同源 `/api/v1`，服务端校验会话、工作空间和授权方范围。

| 页面或能力 | 位置 | 接口与行为 |
| --- | --- | --- |
| 应用入口、工作空间导航 | `src/main.tsx`、`src/workspace.tsx` | 从 `GET /auth/me` 恢复会话。工作空间路径 `/tenants/:tid/*`，以路径 ID 查询详情和权限。 |
| 注册、登录与账号安全 | `src/pages/Auth.tsx` | `/register`、`/login`、`/password`。注册通过 `POST /auth/register` 验证短信并保存密码及可选昵称。已登录用户可通过 `PUT /auth/nickname` 设置或清除昵称。 |
| 选择、创建工作空间和个人邀请 | `src/pages/Spaces.tsx` | `/tenants` 在没有可进入空间时提供创建与邀请引导。`WorkspaceCreationForm` 支持选填标识和备注，`InvitationPanel` 复用个人邀请操作。成功后进入对应工作台。 |
| 角色首页、账号列表 | `src/pages/Accounts.tsx` | `/tenants/:tid/workbench`、`/authorizers`。只有所有者首页读取发出的邀请。 |
| 电脑与扫码授权 | `src/lib/authorization.ts`、`src/pages/Accounts.tsx`、`src/pages/ScanCode.tsx` | 电脑授权和回跳在新标签页进行，回跳清理一次性参数，成功后通知同工作空间的标签页刷新账号。扫码用独立弹窗，关闭或进入终态时停止查询，成功后刷新列表。 |
| 账号详情与业务页 | `src/pages/Accounts.tsx`、`src/pages/AccountTools.tsx` | `/tenants/:tid/authorizers/:appid`，子页包括版本、审核、域名隐私、权限集和事件转发。 |
| 团队和工作空间设置 | `src/pages/Team.tsx`、`src/pages/WorkspaceSettings.tsx` | `/team`、`/team/invitations`、`/team/roles`、`/settings`。设置页展示只读标识和备注。 |
| 模板和操作日志 | `src/pages/Records.tsx` | `/templates`、`/oplog`，日志入口按有效权限显示。 |
| API 客户端 | `src/lib/api.ts`、`src/lib/useRequest.ts` | 同源 Cookie，读取业务信封及二进制二维码。路径变化取消前一次读取，业务子码 `40101` 触发会话恢复提示。 |
| 样式和部署 | `src/styles.css`、`Dockerfile`、`docker/nginx.conf.template` | 1120px 桌面起步，Nginx 同源代理和 SPA fallback。授权回跳使用独立的访问日志设置。 |
