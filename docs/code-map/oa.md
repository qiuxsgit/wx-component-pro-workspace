# WeChat Official Account · 公众号代码地图

三个子仓目前只有职责和开发规范，尚无可运行工程。各仓的 `AGENTS.md` 均链接到 `CLAUDE.md`。双向 HTTP 鉴权和用户会话边界见[服务协作约定](../oa-integration.md)。

| 目标子仓 | 职责 | 开发规范 |
| --- | --- | --- |
| [wx-component-pro-oa-server](../../wx-component-pro-oa-server/README.md) | 公众号和服务号的业务接口、规则与数据 | [CLAUDE.md](../../wx-component-pro-oa-server/CLAUDE.md) |
| [wx-component-pro-oa-web](../../wx-component-pro-oa-web/README.md) | 公众号和服务号的运营页面 | [CLAUDE.md](../../wx-component-pro-oa-web/CLAUDE.md) |
| [wx-component-pro-oa-h5](../../wx-component-pro-oa-h5/README.md) | 微信用户网页授权、公众号内置业务页面 | [CLAUDE.md](../../wx-component-pro-oa-h5/CLAUDE.md) |

## 迁移前的实现入口

下表路径分别相对 [wx-component-pro-server](server.md) 和 [wx-component-pro-console](console.md)。迁移时按功能更新对应行。

| 功能 | 服务端 | 微信工作台 |
| --- | --- | --- |
| 素材、草稿、图文与发布 | `internal/userapi/official_content.go`、`internal/officialcontent/` | `src/pages/officialContent/` |
| 图文写作助手 | `internal/userapi/official_ai.go`、`internal/userapi/official_images.go`、`internal/oaedit/` | `src/pages/officialContent/AiWriting.tsx`、`src/lib/officialAi.ts` |
| 自定义菜单 | `internal/userapi/official_menu.go`、`internal/officialmenu/` | `src/pages/officialMenu/` |
| 自动回复 | `internal/userapi/official_reply.go`、`internal/officialreply/` | `src/pages/AutoReply.tsx` |

服务商保留用户管理、会话（`internal/usersession/`）、账号授权、令牌、权限校验、微信回调验签解密和事件转发。自动回复迁移时需核对 `internal/bootstrap/assemble.go` 中的消息分发和未命中转发。工作台保留登录、工作空间、成员及账号管理。模型配置和工作空间点数等共享能力按原入口维护，见[管理端地图](admin.md)。
