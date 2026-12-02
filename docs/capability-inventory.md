# 微信服务商能力清单

> **目标**：本仓库 `wx-component-pro`（Go），**仅支持单服务商模式**
> **整理日期**：2026-08-14

本文件是微信服务商（微信开放平台第三方平台）的能力全集与实现进度看板。表格中的「状态」列随实现推进更新。

> 表中的微信接口路径和 HTTP 方法记的是本服务实际的调用方式。个别接口的方法与微信文档存在出入、
> 尚未在真环境确认的，登记在 `ACCEPTANCE.md` §五。

---

## 0. 项目定位

本服务**只做微信服务商通道**：票据与令牌、授权链路、回调收验签解密、代小程序开发，
以及把授权方的业务消息转发给下游。用户体系、邀请关系、返利业务、会话签发全部归下游业务服务。

下游通过两条路径使用本服务：

1. **`/inner/*` 内网接口** —— 取令牌、授权链接、账号信息、code2session 等，契约见 §3.1。
2. **事件下推** —— 本服务把授权方的业务消息同步转发给该授权方配置的接收地址，见 §1.3。

---

## 1. 能力清单

优先级：**P0** = 服务商地基，必须最先做；**P1** = 核心业务能力；**P2** = 可选/按需。

### 1.1 服务商基础设施（P0）—— ✅ 已完成

| # | 能力 | 微信接口 | 状态 |
|---|---|---|---|
| 1.1.1 | 服务商配置管理（appid / secret / token / EncodingAESKey） | — | ✅ 已完成（`system_config` + `/setup` 向导） |
| 1.1.2 | `component_verify_ticket` 接收与持久化（微信每 10 分钟推送） | 回调推送 | ✅ 已完成（`internal/component`） |
| 1.1.3 | `component_access_token` 签发 / 缓存 / 续期（分布式锁双检） | `POST /cgi-bin/component/api_component_token` | ✅ 已完成（`internal/component` + `internal/token`） |
| 1.1.4 | `authorizer_access_token` 刷新（用 refresh_token 换） | `POST /cgi-bin/component/api_authorizer_token` | ✅ 已完成（`internal/authorizer` + `internal/token`） |
| 1.1.5 | 回调消息验签（`msg_signature`） | — | ✅ 已完成（`pkg/wxcrypto`） |
| 1.1.6 | 回调消息 AES 加解密 | — | ✅ 已完成（`pkg/wxcrypto`） |

> **单服务商**：1.1.1 是**单行表** `system_config`（`singleton` 列 + 唯一键钉死），由首次启动的
> `/setup` 向导写入，三项密钥 AES-256-GCM 加密存储，主密钥来自 env `CONFIG_ENCRYPTION_KEY`。
> **2026-08-15 修正**：此处原写「直接读配置文件/环境变量即可，不需要表」，已被管理端设计推翻——
> 走 env 意味着换凭据必须登服务器改环境变量并重启，而管理端的价值恰恰是免掉这一步。
> 令牌接口因此都不带服务商 appId 参数：`component_access_token` 无参，`authorizer_access_token` 只需授权方 appid。

### 1.2 授权管理（P0）—— ✅ 已完成

| # | 能力 | 微信接口 | 状态 |
|---|---|---|---|
| 1.2.1 | 生成预授权码 | `POST /cgi-bin/component/api_create_preauthcode` | ✅ 已完成（`internal/authflow`） |
| 1.2.2 | 构建授权页链接（PC 扫码 / 移动端，支持 authType=1 公众号 / 2 小程序 / 3 全部） | `https://mp.weixin.qq.com/cgi-bin/componentloginpage` | ✅ 已完成（`internal/authflow/authurl.go`） |
| 1.2.3 | 授权回调换取授权信息（`auth_code` → authorizer token + 权限集） | `POST /cgi-bin/component/api_query_auth` | ✅ 已完成（`internal/authflow`） |
| 1.2.4 | 拉取授权方账号信息（昵称/头像/主体/认证类型/小程序信息/业务开通位） | `POST /cgi-bin/component/api_get_authorizer_info` | ✅ 已完成（`internal/authflow`） |
| 1.2.5 | 授权方信息持久化（含权限集 func_info 与原文快照 `raw_info`） | — | ✅ 已完成（`internal/authorizer`） |
| 1.2.6 | 取消授权事件处理（置授权状态为失效 + 记录取消时间） | 回调推送 `unauthorized` | ✅ 已完成（`internal/authflow`） |
| 1.2.7 | 授权方标记：默认 / 主要公众号 / 主要小程序 | — | **不做**，属业务侧语义 |
| 1.2.8 | 新增授权 / 更新授权事件处理（权限集变更时及时感知） | 回调推送 `authorized` / `updateauthorized` | ✅ 已完成（`internal/authflow`） |
| 1.2.9 | 拉取全部已授权账号列表（对账/补偿） | `POST /cgi-bin/component/api_get_authorizer_list` | ✅ 已完成（`internal/reconcile`） |

> 1.2.9 是唯一的对账手段：只在授权回调那一刻记录授权方的话，回调丢了就永久缺一条且无从发现。
> 它由 `admin-cli sync-authorizers` 与管理端「对账」页共用。**注意它只返回 appid、不返回 `refresh_token`**，
> 能发现缺失，但补不回凭据。

**其它授权相关接口**（按需实现）：

| 微信接口 | 用途 |
|---|---|
| `POST /cgi-bin/component/api_get_authorizer_option` | 获取授权方选项 |
| `POST /cgi-bin/component/api_set_authorizer_option` | 设置授权方选项 |

### 1.3 回调接收（P0）—— ✅ 已完成

> 服务端在 `internal/callback`（收验签解密幂等落库路由）+ `internal/dispatch`（转发下游），
> 管理端界面在「回调流水」页与账号区的「事件下推」页。
> 设计见 `superpowers/specs/2026-08-17-authorizer-event-dispatch-design.md`。

两个回调入口，均由微信直推（契约见 §3.2）：

| 路径 | 用途 |
|---|---|
| `POST /wx/isv/callback` | 服务商全局：ticket 推送、新增 / 更新 / 取消授权事件 |
| `POST /wx/isv/app/:appid/callback` | 代授权方接收消息与事件：代码审核结果由本服务处理，其余转发给下游 |

公众号 / 小程序的直连模式（非服务商，appid+secret）**不做**。

**服务商全局回调按 `InfoType` 路由，处理四种**：`component_verify_ticket`、`authorized`、`updateauthorized`、`unauthorized`。
`authorized` 与 `updateauthorized` 共用同一处理器——不处理后者的话，授权方在微信侧变更权限集时本服务是感知不到的。

授权方消息处理链：

```
验签 → 解密 → AppId 校验 → 两道幂等（Redis SetNX + DB 唯一键）→ 落流水
     → 按 Event 路由（命中代码审核三事件则本服务处理）→ 未命中则转发下游 → 下游回复加密回包 → 返回
```

| 事件 | 归属 |
|---|---|
| `weapp_audit_success` / `weapp_audit_fail` / `weapp_audit_delay`（代码审核结果） | **服务商侧**（`internal/mpdev`） |
| 文本消息、关注/取关、模板消息发送结果等其余一切 | **业务侧**，转发给下游 |

> **本服务的定位**：只做「收 → 验签 → 解密 → 幂等 → 转发给业务方 → 把业务方的回复加密回包」这条通道，加上小程序审核结果这类服务商自身要消费的事件。业务 handler 全部留给下游。

**这条通道已经打通**（2026-08-17，`internal/dispatch`）：

- 每个授权方在管理端配自己的**接收地址**与**签名密钥**（表 `authorizer_endpoint`，密钥 AES-256-GCM 存）
- 收到消息 → 验签解密落流水 → **同步** POST 给该授权方的下游 → 把下游的回复加密回给微信
- **严格逐授权方配，没有全局默认**：没配 = 不转发（流水标 `3 skipped` 并写明理由）
- 转发契约：body 是**解密后的明文 XML 原文**（逐字节，不重新序列化）；
  签名 `X-Wxc-Signature = hex(HMAC_SHA256(secret, timestamp + "\n" + nonce + "\n" + hex(SHA256(body))))`；
  投递上下文走 `X-Wxc-Appid` / `X-Wxc-Event-Id` / `X-Wxc-Idempotency-Key` / `X-Wxc-Msg-Type` /
  `X-Wxc-Event` / `X-Wxc-Delivery`（`initial` | `retry` | `replay`）
- **下游必须做幂等**：靠微信重推做补偿，下游一定会收到重复投递（尤其「已处理完但响应超时」那种）
- 下游回包只认两种形状：`2xx` + 空/`success`（不回复），或 `2xx` + 以 `<xml` 开头（当被动回复）。
  **其余一律算失败** —— 下游挂掉时反代常返 200 错误页，宽容解析会让消息静默消失而流水显示绿色
- **不做异步投递、不做本地重试**：需求是同步转发；补偿手段是微信重推 + 管理端回放

**本轮明确不做**：服务商全局事件（ticket / 授权三兄弟）下推（它们没有「归属某个授权方」的语义，
且本服务是唯一消费方）· `weapp_audit_*` 下推（服务商自己要消费，已有处理器）· 全局默认接收地址 ·
一个授权方推给多个地址（与「同步转发并返回下游回复」根本冲突：谁的回复算数）。

### 1.4 代小程序开发（P1）—— ✅ 已完成

> 服务端在 `internal/mpdev` + `pkg/wxopen/wxa*.go`，管理端界面在 `wx-component-pro-admin`
> 的「版本与发布 / 审核记录 / 域名与隐私 / 代码模板库」四页。
> §1.4.14 / §1.4.15 走 `/inner/mp/user-phone`、`/inner/mp/user-encrypt-key`（调用方是下游业务服务，不是人）。

服务商级接口（用 `component_access_token`）：

| # | 能力 | 微信接口 | 状态 |
|---|---|---|---|
| 1.4.1 | 获取草稿箱列表 | `POST /wxa/gettemplatedraftlist` | ✅ 已完成 |
| 1.4.2 | 草稿添加到代码模板库 | `POST /wxa/addtotemplate` | ✅ 已完成 |
| 1.4.3 | 获取代码模板列表 | `GET /wxa/gettemplatelist` | ✅ 已完成 |
| 1.4.4 | 删除代码模板 | `POST /wxa/deletetemplate` | ✅ 已完成 |
| 1.4.5 | 小程序登录 code2session | `GET /sns/component/jscode2session`<br>（带 `component_appid` query） | ✅ 已完成 |

授权方级接口（用 `authorizer_access_token`）：

| # | 能力 | 微信接口 | 状态 |
|---|---|---|---|
| 1.4.6 | 上传代码并生成体验版 | `POST /wxa/commit` | ✅ 已完成 |
| 1.4.7 | 获取体验版二维码 | `GET /wxa/get_qrcode` | ✅ 已完成 |
| 1.4.8 | 提交审核 | `POST /wxa/submit_audit` | ✅ 已完成 |
| 1.4.9 | 撤回代码审核 | `GET /wxa/undocodeaudit` | ✅ 已完成 |
| 1.4.10 | 查询指定审核单状态 | `POST /wxa/get_auditstatus` | ✅ 已完成 |
| 1.4.11 | 查询最近一次审核单状态 | `GET /wxa/get_latest_auditstatus` | ✅ 已完成 |
| 1.4.12 | 发布已审核通过的版本 | `POST /wxa/release` | ✅ 已完成 |
| 1.4.13 | 版本回退 / 查历史版本 | `GET /wxa/revertcoderelease` | ✅ 已完成 |
| 1.4.14 | 获取用户手机号 | `POST /wxa/business/getuserphonenumber` | ✅ 已完成 |
| 1.4.15 | 获取用户加密密钥 | `POST /wxa/business/getuserencryptkey` | ✅ 已完成 |
| 1.4.16 | 设置 / 获取隐私协议 | `POST /cgi-bin/component/setprivacysetting`<br>`POST /cgi-bin/component/getprivacysetting` | ✅ 已完成 |
| 1.4.17 | 修改服务器域名 | `POST /wxa/modify_domain` | ✅ 已完成 |
| 1.4.18 | 获取生效的服务器域名 | `POST /wxa/get_effective_domain` | ✅ 已完成 |

### 1.5 代公众号运营（P2，暂不做）

基于服务商能力之上的公众号运营能力。**本服务当前不做，有需求再逐条评估**；
自动回复、关键词匹配、文章模板这类运营逻辑属业务侧，即使要做也归下游。

| # | 能力 | 微信接口 | 建议 |
|---|---|---|---|
| 1.5.1 | 自定义菜单创建 / 拉取 / 发布 | `POST /cgi-bin/menu/create`<br>`POST /cgi-bin/menu/get` | 按需 |
| 1.5.2 | 用户列表拉取 / 用户信息 / 批量拉取 | `GET /cgi-bin/user/get`<br>`POST /cgi-bin/user/info`<br>`POST /cgi-bin/user/info/batchget` | 按需 |
| 1.5.3 | 素材管理（图片上传、图文素材、批量拉取） | `POST /cgi-bin/media/uploadimg`<br>`POST /cgi-bin/material/add_material`<br>`POST /cgi-bin/material/batchget_material`<br>（前两个是 multipart 上传） | 按需 |
| 1.5.4 | 草稿箱（新增 / 更新 / 删除 / 批量拉取） | `POST /cgi-bin/draft/add`<br>`/update` `/delete` `/batchget` | 按需 |
| 1.5.5 | 模板消息（模板列表、发送） | `GET /cgi-bin/template/get_all_private_template`<br>`POST /cgi-bin/message/template/send` | 按需 |

**几个微信接口的坑，实现时注意**：

- `/cgi-bin/template/get_all_private_template` 的响应编码不规范（见过按 `ISO-8859-1` 解码才正确的情况），直接按 UTF-8 解可能乱码，实现时先实测。
- `/wxa/get_qrcode` 返回的是图片二进制而不是 JSON，不能走通用的 JSON 响应解析。
- `/sns/component/jscode2session` 需要额外带 `component_appid` 查询参数。
- `/cgi-bin/media/uploadimg` 和 `/cgi-bin/material/add_material` 是 multipart 上传，走独立的请求构造路径。

### 1.6 网页授权 / 粉丝授权（P2）

| 能力 | 微信接口 | 状态 |
|---|---|---|
| 服务商代公众号网页授权换 token | `GET /sns/oauth2/component/access_token?grant_type=authorization_code` | 未实现（按需） |

---

## 2. 数据边界

本服务的表清单与各表约束见 `code-map/server.md`「数据表」。这里只记**哪些东西不进本服务**：

- **授权方上不挂业务字段**：推广位 PID、公众号与小程序之间的业务关联等，一律归下游。
- **收到消息不建用户**：回调链路里不创建、不登录任何业务用户。
- **`code2session` 只返回 `openid` / `unionid` / `session_key`**：用户体系、邀请关系、会话签发全部归下游业务服务。
- **无租户概念**：授权方 appid 即主键。

---

## 3. 对外接口契约

### 3.1 `/inner` 内网接口

下游业务服务通过 `/inner/*` 取用服务商能力。无鉴权，靠网络隔离（不对公网暴露）。

**[重要] 信封是 `{code:0, msg, data}`**：这是下游业务服务的既定契约，与 `/api` 的标准信封 `code:200`
**刻意不同，不要顺手统一**。

```
GET /inner/component-access-token
→ { "code": 0, "msg": "", "data": { "token": "..." } }

GET /inner/authorizer-access-token?appid={authorizerAppid}
→ { "code": 0, "msg": "", "data": { "token": "..." } }
```

`code != 0` 即失败，`msg` 说明原因。错误码是固定小集合：1001 ticket 未就绪 / 1002 授权方需重新授权 /
1003 微信接口失败（msg 带 errcode+errmsg）/ 1004 参数错误 / 1005 系统未初始化。

其余 `/inner` 接口（全部已实现，接口全表见 `code-map/server.md`）：

| 接口 | 用途 |
|---|---|
| `GET /inner/authorizer?appid=` | 授权方账号信息（**绝不返回 token**） |
| `POST /inner/code2session` | 小程序登录 |
| `GET /inner/auth-url?redirect_uri=&auth_type=&kind=` | 授权页链接 |
| `POST /inner/auth-callback` | `auth_code` 换授权信息并落库 |
| `POST /inner/mp/user-phone` | 用户手机号（§1.4.14） |
| `POST /inner/mp/user-encrypt-key` | 用户加密密钥（§1.4.15） |

### 3.2 回调接收

微信开放平台把回调直推到本服务：

```
POST /wx/isv/callback?msg_signature=..&signature=..&timestamp=..&nonce=..
Content-Type: text/xml; charset=utf-8

<xml>
  <AppId>服务商appid</AppId>
  <Encrypt>BASE64密文</Encrypt>
</xml>
```

授权方回调同形，路径为 `/wx/isv/app/:appid/callback`。微信把 `$APPID$` 替换在路径上，
**报文体里没有授权方 appid**，由管线从 URL 补进去。

> **[重要] 只认 `msg_signature`，不回退 `signature`**
>
> 微信的两个签名参数**算法不同**：
> - `msg_signature = SHA1(sort(token, timestamp, nonce, encrypt))` —— **覆盖密文**
> - `signature = SHA1(sort(token, timestamp, nonce))` —— **不覆盖密文**
>
> 三元签名不绑定密文，只验它等于密文未经签名认证，所以本服务只用四元的 `msg_signature` 校验。
> 微信直推时它一定在。缺失时**记一条醒目的 Error 日志并拒绝进入管线**（仍返回 `success`，
> 缺参数重推多少次都还是缺），不会静默回退到 `signature`。

本服务的处理：

- 用服务商 token 验签（`msg_signature`）、EncodingAESKey 解密、落库
- **校验解出的 `AppId` 与自身配置的服务商 appid 一致，不一致直接忽略**（防串数据；
  用的是解密后的 appid，外层信封里的 `AppId` 未经签名，不可信）
- **给微信回什么有三条出口，不是「无论处理结果如何都返回 `success`」**：
  报文已解密、已识别、路由到处理器后**处理器返回错误**时回**空 body** 让微信重推（最多 3 次）；
  下游给了被动回复时回加密 XML 回包；其余一切（验签/解密失败、AppId 不符、幂等命中、
  无处理器、未配下推地址、下推已停用）仍返 `success` —— 那些重推多少次结果都一样。
  完整规则见 `superpowers/specs/2026-08-17-authorizer-event-dispatch-design.md` §6。

---

## 4. 单服务商模式的设计取舍

本服务只服务一个服务商，因此一次性砍掉了多服务商与多租户两个维度：

- 服务商配置是单行表 `system_config`，只有一份
- `component_access_token` 无参；`authorizer_access_token` 只需授权方 appid
- 服务商 client 单例；授权方 client 按授权方 appid 缓存
- 无租户概念，授权方 appid 即主键
- 加解密组件**初始化完成后构造一次并常驻**（`internal/bootstrap`）。未初始化时进程照常监听端口，组件为 nil；
  `/setup` 完成后就地装配，无需重启。多实例下其它实例在下一个 `/inner` 或管理端请求时读库自愈

---

## 5. 明确不做

以下归下游业务服务，或根本不在本服务范围内：

- **业务**：客户体系、订单、钱包、提现、返利计算、邀请上下级
- **电商渠道对接**
- **微信支付**
- **多租户后台**：租户注册、子账号、角色权限（本服务管理端只有一个运维账号，见 `admin_user`）
- **业务定时任务**：订单拉取、提现单处理、模板消息群发等

---

## 6. 实施阶段

| 阶段 | 内容 | 完成标志 |
|---|---|---|
| **S0** ✅ | 骨架 + 回调接收 + ticket 落库 | 本服务能持续收到 ticket |
| **S1** ✅ | `component_access_token` 签发 + `/inner/component-access-token` | 下游的服务商令牌都来自本服务 |
| **S2** ✅ | `authorizer_access_token` 刷新 + `/inner/authorizer-access-token` | 下游调微信 API 用的授权方令牌都来自本服务 |
| **S3** ✅ | 授权链接 + 授权回调 + 三个授权事件 + 对账 + `code2session` | 新授权账号在本服务落库；小程序登录走本服务 |
| **S4** ✅ | 授权方消息通道（转发给下游） | 业务消息由本服务下推给各授权方的接收地址 |
| **S5** ✅ | 代小程序发布全流程 | 小程序发版在管理端完成 |
