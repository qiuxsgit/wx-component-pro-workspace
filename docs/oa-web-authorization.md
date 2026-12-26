# 公众号网页授权与 JS-SDK 签名开放接口 v1

首版提供网页授权和 JS-SDK 页面签名，两项能力可单独开通。网页授权只交付本次授权的 `appid`、`openid`、`unionid`。接入时请使用对应环境的开放接口地址和密钥。

## 1. 在 OA 管理端签发密钥

微信工作台是用户端总入口。运营人员从账号详情进入 `oa-web`，也可在[公众号工作台内切换账号](oa-integration.md#公众号工作台内切换账号)，选择当前工作空间中有权访问的公众号或服务号，再打开「开放接口 → 访问密钥」。公众号平台沿用[工作台会话](oa-integration.md#工作台用户和运营会话)，无需单独登录。`oa-server` 通过服务商核验运营人员会话、工作空间、目标账号归属和密钥管理权限。密钥页支持创建、查看授权范围和有效期、吊销。

每把密钥绑定当前工作空间下的一个公众号。创建时填写用途名称、有效期并选择一项或两项权限，测试和生产分别签发。

| 权限 | OA 管理端登记内容 | 允许的操作 |
| --- | --- | --- |
| 网页授权 | 一个固定 HTTPS 回调地址，不含用户凭据、查询串、片段或通配符 | 申请授权链接、兑换身份 |
| JS-SDK 签名 | 一个或多个 HTTPS 页面源，例如 `https://shop.example.com` 和 `https://m.example.com` | 仅为登记范围内的页面签名 |

只开通 JS-SDK 签名无需登记网页授权回调。两项权限互不推导。更换回调地址或轮换密钥时创建新密钥，切换后吊销旧密钥。

沿用[微信工作台访问密钥](integration.md#工作空间访问密钥)的签发流程。管理端和服务端通过一次性 P-256 ECDH 与 HKDF-SHA256 派生 AccessSecret，管理端仅在创建成功后展示一次，服务端加密保存。接入方在自己的后端保管密钥。OA 开放接口密钥、工作台访问密钥、OA 与服务商互调的密钥各自独立。

## 2. 网页授权和跳转顺序

以下是首版接口路径。统一授权域名下分别部署 H5 静态页面与 OA 接口，支持同源提交和主机 Cookie。全部使用 HTTPS。

| 顺序 | 调用方 | 目标 | 结果 |
| --- | --- | --- | --- |
| 1 | 接入方后端 | `POST /oauth/authorize` | 签名创建授权请求，返回短时一次性启动链接 |
| 2 | 微信浏览器 | `GET /oauth/authorize?ticket=…` | OA 绑定浏览器并 302 跳转微信 |
| 3 | 微信授权回跳 | `GET /h5/oauth/callback?code=…&state=…` | 由 `oa-h5` 加载统一落地页 |
| 4 | H5 页面 | `POST /oauth/wechat/complete` | 同源异步提交，OA 校验、换码并返回完整跳转地址，由 H5 执行跳转 |
| 5 | 接入方后端 | `POST /oauth/exchange` | 签名兑换一次性业务码，返回本次微信身份 |

只有第 1、5 步使用接入方的 AccessKey 签名。浏览器、H5 和微信授权跳转都不携带该密钥。服务商内部调用遵循[服务协作约定](oa-integration.md)。

### 签名规则

申请授权链接、兑换身份和 JS-SDK 签名三个服务端接口均只接受无查询串的 POST 请求，正文为 UTF-8 JSON。`Content-Type` 使用 `application/json`，可附带 `charset=UTF-8`，字符集名称不区分大小写。沿用工作台的 `X-Access-Key`、`X-Timestamp`、`X-Nonce`、`X-Signature` 请求头。时间戳为 Unix 秒，允许相差 300 秒。每次生成 16 字节随机数，编码为 32 位小写十六进制作为 nonce。

签名输入为以下各段，以单个换行符连接，末尾不额外换行。

```text
POST
请求路径
AccessKey
时间戳
nonce
原始请求体
```

以 AccessSecret 字符串的 UTF-8 字节为密钥计算 HMAC-SHA256，输出 64 位小写十六进制。接收方用原始请求体验签，验签通过后按密钥和 nonce 原子去重 601 秒。三个接口均检查有效期、吊销状态、账号归属和授权范围。验签与兑换码的一次性消费分别处理。

### 发起授权

接入方生成随机业务 state 和 PKCE 验证值，保留在后端并绑定当前浏览器。按 [RFC 7636](https://www.rfc-editor.org/rfc/rfc7636.html#appendix-B) 的 S256 方法生成挑战值。签名提交以下字段，示例挑战值来自 RFC 测试向量。

```json
{
  "state": "EXAMPLE_RANDOM_STATE",
  "code_challenge": "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
  "code_challenge_method": "S256"
}
```

OA 根据密钥确定公众号及回调地址。请求不接受动态回调地址、任意跳转目标或自选授权范围。首版代公众号使用固定 `snsapi_userinfo`，页面提示用户授权；只保留身份标识，不保存昵称、头像等资料。服务商通过微信 `/sns/oauth2/component/access_token` 代换码；若需调用 `/sns/userinfo`，必须使用本次网页令牌并比对 OpenID。微信拒绝时可只返回 state；微信提供 AppID 时，OA 比对它与授权 state 绑定的账号，但不把 AppID 作为必须字段。成功返回 HTTP 200。

```json
{"authorize_url":"https://auth.example.com/oauth/authorize?ticket=EXAMPLE_TICKET","expires_in":60}
```

接入方引导浏览器顶层打开链接。OA 原子消费 ticket，生成独立的 64 位小写十六进制微信 state，保存请求信息及浏览器绑定，有效期 10 分钟。按每次授权独立关联仅当前主机可用的 Secure、HttpOnly、SameSite=Lax Cookie，避免多标签页互相覆盖。微信回调地址固定指向 H5 落地页。

### 微信回到 H5

落地页显示「正在确认授权」。读取一次回调参数，拒绝同名重复参数，立即用 `history.replaceState` 清理地址栏。页面不加载第三方脚本、统计或外部资源，不记录授权参数，不将其持久化。静态托管及反向代理须对该路径关闭查询串日志。响应设置 `Cache-Control: no-store` 和 `Referrer-Policy: no-referrer`。参见 [RFC 6749 §3.1.2.5](https://www.rfc-editor.org/rfc/rfc6749.html#section-3.1.2.5)。

页面通过同源异步 POST 提交微信 code、微信 state 或明确的拒绝结果。OA 校验来源、浏览器绑定和微信 state，校验通过后原子消费 state。无效请求本地返回 400，不访问微信、不回跳。没有收到回调时按授权未完成处理。

OA 通过签名接口调用服务商，由服务商代公众号兑换微信 code，按需获取用户信息并核对 OpenID。服务商令牌和微信网页令牌留在后端。OA 在发起微信授权时记录[开放平台绑定版本](oa-integration.md#开放平台绑定和-unionid-查询)，在微信换码和签发前复核。关系变更待核实或版本变化时停止签发，请从原入口重新授权。

已绑定的公众号按当前版本保存区分大小写的身份映射，网页授权和粉丝同步共用。空值保留已有映射，同版本非空值冲突或保存失败时拒绝签发。从未核实的公众号沿用原 `(appid, openid)` 身份校验，历史记录不导入新版本。已确认未绑定也可授权，不建立查询映射。OA 生成的随机业务码有效期 60 秒，绑定密钥、公众号、登记地址、PKCE 挑战、归属和开放平台绑定版本及本次身份快照。

OA 根据已登记的回调地址生成完整的 `redirect_url`，以 JSON 返回给 H5。H5 展示结果后调用 `window.location.replace(redirect_url)`。成功仅带业务 code 和原业务 state，失败仅带 error 和原业务 state。用户拒绝或授权已撤销时返回 `access_denied`，微信服务暂不可用时返回 `temporarily_unavailable`。身份字段缺失、两次 OpenID 不一致或 UnionID 与适用范围内的记录冲突时返回 `server_error`，不签发业务码。UnionID 缺失本身允许正常兑换。H5 不拼接跳转地址。页面刷新、回退或请求结果不明时提示从原入口重新发起，不重复提交微信 code。

### 一次性兑换

接入方核验原业务 state 与浏览器绑定后，使用发起授权时的同一把密钥签名提交。业务码与微信 code 不可互换。

```json
{"code":"EXAMPLE_BUSINESS_CODE","code_verifier":"dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"}
```

OA 校验全部绑定及 PKCE 后原子消费业务码。错误凭证和错误验证值不消耗合法码。成功返回 HTTP 200 和固定三个字段。

```json
{"appid":"wx_example","openid":"example_openid","unionid":null}
```

本次微信未返回 UnionID 时始终传 null。兑换不查询历史身份补值，不再次访问微信。兑换时复核账号归属及开放平台绑定版本。解绑、改绑或重新绑定同一目标后，旧业务码不可兑换。兑换结果未知时重新发起授权。如需按 OpenID 查询当前映射，另用[工作空间访问密钥](integration.md#查询单个用户的-unionid)。

| 签名接口 HTTP 状态 | error | 场景 |
| --- | --- | --- |
| 400 | `invalid_request` | 参数缺失、重复或格式错误，包括兑换时缺少或传空 `code`、`code_verifier` |
| 401 | `invalid_client` | 密钥、签名、时间戳或 nonce 无效 |
| 403 | `access_denied` | 当前公众号或接口权限不足 |
| 400 | `invalid_grant` | 业务码已用、过期或绑定不符 |
| 503 | `temporarily_unavailable` | 依赖服务暂不可用 |

所有授权响应和重定向禁用缓存。应用与代理均不记录原始查询串、签名头、Cookie、请求及响应正文、身份值或带参数的 Location。

## 3. JS-SDK 页面签名

签名目标为调用 `wx.config` 的实际页面。微信回跳的统一 H5 地址、接入方登记的业务回调和 JS-SDK 页面可以分别使用不同域名。OA 只按完整 HTTPS 来源匹配，不自动放行父域名下的其他主机。[第三方平台 JS-SDK 说明](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/Before_Develop/Official_Accounts/js_sdk_instructions.html)明确第三方平台的网页开发域名用作授权公众号的 JS-SDK 安全域名，但没有明确第三方平台子域名覆盖范围；不能把[普通公众号 JS-SDK 文档](https://developers.weixin.qq.com/doc/subscription/guide/h5/jssdk.html)的子域名说明直接沿用到第三方平台。每个实际主机的可用性以微信后台设置及真机 `wx.config` 为准。网页授权回调遵循[代公众号网页授权说明](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/Before_Develop/Official_Accounts/official_account_website_authorization.html)，微信网页授权与 JS-SDK 均需核对[公众号权限集「网页服务」](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/product/offical_account_authority.html)。

1. 页面取 `window.location.href.split('#')[0]`，向自己的后端提交页面 URL。接入方后端按第 2 节规则签名请求 OA。页面不持有 AccessSecret，无需先兑换微信身份。
2. OA 根据密钥确定 AppID，校验签名权限和页面源。URL 必须是绝对 HTTPS 地址，拒绝用户凭据、片段和未登记来源。按协议、主机、有效端口精确匹配，拒绝后缀或前缀冒充。仅解析 URL 以校验来源，不请求目标网页。
3. OA 服务端以平台配置的服务间密钥向服务商发起签名请求。服务商校验服务调用权限、工作空间和 AppID 的当前归属及授权状态。需要刷新票据时，OA 取得授权方 `access_token`，直接向微信获取 `jsapi_ticket`。OA 按 AppID 缓存票据，按微信返回的有效期刷新，同一公众号并发刷新时只取一次票据。
4. OA 生成时间戳和随机串，用票据和去除片段的原始 URL 计算 JS-SDK 页面签名，保留路径、查询参数顺序和原始编码。参与签名的页面地址变化时重新签名。票据缓存不代表授权有效。账号解绑、迁移或取消授权后不得继续用旧密钥签名；仅撤去「网页服务」权限集也会立即拒绝请求，重新授予该权限集且归属未变才恢复。
5. OA 向接入方后端返回 `wx.config` 所需的四项参数，由接入方后端转交页面。OA 不向接入方或浏览器下发授权方令牌和票据。OA 接口调用的 HMAC 签名与返回给微信 JS-SDK 的页面签名用途不同。

**凭据边界**

用户无需在工作台给 OA 创建工作空间访问密钥。OA 与服务商互调用平台配置的服务间密钥。运营人员操作还要核验服务商会话和成员权限。外部接入方用 OA 签发的访问密钥调用开放接口，授权范围取自该密钥的绑定记录，不能指定其他工作空间或公众号。

服务商已有[获取微信账号令牌](integration.md#获取微信账号令牌)的能力。现有公开接口按工作空间访问密钥鉴权，OA 通过独立签名的服务间接口核验账号归属及工作空间范围，复用已有令牌获取逻辑。服务商无需接收页面 URL 或增加 JS-SDK 签名接口。

接口为 `POST /jssdk/sign`，请求示例如下。

```json
{"url":"https://shop.example.com/detail?id=42&from=menu"}
```

成功返回 HTTP 200。以下参数仅示意字段格式。

```json
{"appId":"wx_example","timestamp":1700000000,"nonceStr":"exampleNonce","signature":"0123456789abcdef0123456789abcdef01234567"}
```

沿用上节错误格式。格式错误返回 400，来源未登记或缺少签名权限返回 403，票据服务暂不可用返回 503。不得在日志中记录完整签名 URL。

## 4. 首版验收

- 成员可在公众号工作台内从订阅号 A 切换到有权访问的服务号 B。若两者均可管理密钥，切换后只显示 B 的密钥，A 的延迟响应不得覆盖 B 的页面。此时会话失效，重新登录并通过校验后回到 B 的「访问密钥」页。
- 无权访问的账号不出现在切换列表中。列表加载后被撤权的账号也不能切入。对目标账号仅有访问权限时，不能借用原账号的权限创建或吊销密钥。
- 从微信工作台进入目标公众号时无需再次登录。未登录直接打开「访问密钥」或在该页会话失效时，跳转到微信工作台登录。登录成功且权限核验通过后，自动回到原工作空间、原公众号的「访问密钥」页，不自动重试创建或吊销操作。
- 重新登录后无权访问时，留在微信工作台提示原因，不循环跳转。篡改工作空间 ID、AppID 或回跳目标不能越权或跳转到外部站点。微信用户的网页授权落地页无需工作台会话。

- 同一公众号分别对两个登记域名的实际页面签名，真机验证两页各自的 `wx.config`。覆盖只改变路径、查询串、编码或片段的情况。核对微信侧域名配置，不能仅凭 OA 接口返回 200 判定通过。
- 拒绝同父域下未登记的子域名、相似域名、伪装主机的用户信息和非登记端口。验证单独开通任一权限都不能调用另一项能力，确认票据按 AppID 隔离。
- 同一公众号的两个已登记页面共用有效票据，分别由 OA 生成签名。核对 OA 使用服务间凭据取得对应工作空间和 AppID 的授权方令牌，直接向微信取票，缓存命中时不重复取票，撤权后即使票据尚未过期也拒绝签名。

- 同一浏览器并行授权两个接入方，分别返回登记地址，微信身份记录按公众号和 OpenID 去重。
- 错误浏览器和重放回调不能触发换码。密钥在中途吊销、账号解绑或迁移后不得继续签发或兑换。
- 错误签名、重复 nonce、跨密钥兑换和错误 PKCE 均被拒绝。使用不同有效签名并发兑换同一码最多一次成功。
- 验证 UnionID 补齐、缺失、冲突及保存失败。核查 H5 首次请求、跳转和失败路径的代理及应用日志。
- 本地使用两个测试接入方与模拟微信响应。真实联调另验公众号网页授权权限、授权域名、微信浏览器回跳及已关注和未关注用户的返回结果。
