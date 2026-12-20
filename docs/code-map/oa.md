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
| OA Server 装配 | `cmd/server/main.go`、`internal/httpapi/router.go` | `GET /health`；配置服务商才启用运营路由，同时配置 OA 主密钥和授权来源才启用密钥管理、OAuth 及 JS-SDK。 |
| 独立站交接 | `internal/httpapi/handoff.go`、`internal/provider/client.go` | `provider.Client.ConsoleOrigins` 通过内部签名接口实时读取工作台地址，`NewOrigins` 校验来源，`RegisterConsole` 装配 `GET /api/oa/v1/handoff/start`、`POST /api/oa/v1/handoff/complete`；`Redeem` 签名兑换后写入专属主机 Cookie。`GET /api/oa/v1/handoff/console` 按当前配置返回微信工作台。 |
| 运营入口与会话 | `internal/httpapi/operator.go`、`internal/provider/client.go` | `GET /api/oa/v1/tenants/:tid/authorizers/:appid/context` 续期 OA 会话引用（同源模式复用工作台 Cookie），通过签名服务接口实时检查会话和账号范围。 |
| 运营接口 | `internal/httpapi/operations.go`、`internal/provider/client.go` | `RegisterOperations` 在账号下挂载 `/operations/tenants/:tid/…`。绑定会话与账号，`Client.Operate` 签名调用服务商。转发文件 Range、AI 事件流和工作台响应信封。 |
| 接入密钥 | `internal/httpapi/keys.go`、`internal/openkey/` | 运营账号路径下 `GET/POST /access-keys`、`POST /access-keys/:id/revoke`；P-256/HKDF，一次性明文由前端派生，按账号和归属版本绑定，签名的 nonce 由 Redis 去重。 |
| 网页授权、身份交换 | `internal/httpapi/oauth.go`、`internal/weboauth/` | `POST/GET /oauth/authorize`、`POST /oauth/wechat/complete`、`POST /oauth/exchange`；Redis 绑定并原子消费 ticket/state/业务码，校验 PKCE；服务商负责代换微信码。`internal/provider/client.go` 将换码子码 50201 转为 `ErrInvalidIdentity`，`weboauth.errorRedirect` 回跳 `server_error`。 |
| JS-SDK | `internal/httpapi/jssdk.go`、`internal/jssdk/` | `POST /jssdk/sign`；按 AppID 和归属版本缓存票据，Redis 并发合并刷新，保留 URL 原文计算签名。 |
| OA 数据 | `sqls/init.sql` | `oa_access_key` 存加密凭据和配置；`oa_wechat_identity` 按二进制 `(appid,openid)` 唯一，存历史 UnionID；主键由 `wxcp:oa:idseq:` 分配。 |
| OA Web 桌面布局 | `src/main.tsx`、`src/style.css`、`src/Workbench.tsx`、`src/Workbench.test.tsx` | `Workspace` 提供可折叠侧栏、顶栏账号切换与概览。侧栏和概览按 `can_manage_keys` 显示密钥入口，无权限深链回到概览。 |
| OA Web 路由与页面 | `src/Workbench.tsx`、`src/routes.ts`、`src/pages/{AccessKeys,Docs}.tsx`、`src/lib/{api,accessKeys}.ts` | 独立站 `/tenants/:tid/authorizers/:appid`，同源模式加 `/oa` 前缀；`vite.config.ts`、`docker/nginx.conf.template` 和 `docker/standalone.conf` 让两种路径共用同一镜像，子页 `/access-keys`、`/docs`；切换账号重新加载空间和账号数据。 |
| OA H5 | `h5/oauth/callback/index.html`、`src/{callback,complete,main}.ts` | 微信回跳先清理地址栏，再同源提交并由 H5 跳转固定登记回调。 |

## 公众号运营

`src/pages/Operations.tsx` 根据当前账号和权限加载内容管理 `/content`、图文编辑器 `/editor`、自定义菜单 `/menu`、自动回复 `/auto-reply`。`src/routes.ts` 处理栏目和登录恢复。`src/lib/api.ts` 的 `operationURL` 生成同源运营地址。`src/lib/{projects,workspaceCredits}.ts` 读取项目和点数。

下表路径分别相对 [wx-component-pro-server](server.md) 和 `wx-component-pro-oa-web`。未启用 OA 的环境保留[原工作台页面](console.md)。

| 功能 | 服务商业务处理 | 公众号工作台 |
| --- | --- | --- |
| 素材、草稿、图文与发布 | `internal/userapi/official_content.go`、`internal/officialcontent/` | `src/pages/officialContent/` |
| 图文写作助手 | `internal/userapi/official_ai.go`、`internal/userapi/official_images.go`、`internal/oaedit/` | `src/pages/officialContent/AiWriting.tsx`、`src/lib/officialAi.ts` |
| 自定义菜单 | `internal/userapi/official_menu.go`、`internal/officialmenu/` | `src/pages/officialMenu/` |
| 自动回复 | `internal/userapi/official_reply.go`、`internal/officialreply/` | `src/pages/AutoReply.tsx` |

服务商保留用户管理、会话（`internal/usersession/`）、账号授权、令牌、权限校验、微信回调验签解密和事件转发。自动回复匹配与未命中转发见 `internal/bootstrap/assemble.go` 。工作台保留登录、工作空间、成员及账号管理。模型配置和工作空间点数等共享能力按原入口维护，见[管理端地图](admin.md)。
