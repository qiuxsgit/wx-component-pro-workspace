# 下游业务服务接入

业务服务可使用工作空间访问密钥获取指定微信账号的令牌。受信任的内网服务还可以通过 `/inner/*` 获取授权链接和账号信息、代小程序登录等。事件下推的配置和验签见下文。

## 个人项目 MCP

1. 在工作台打开「项目」，创建项目。成员需要对应的角色权限和项目分配。微信账号关联仅用于标记项目与账号的关系。
2. 进入「个人设置 → MCP 令牌」，选择指定项目或全部可访问项目，选择只读或读写。读写包含删除。保存签发时唯一一次展示的明文，遗失时吊销并重新签发。
3. 在支持 Streamable HTTP 的客户端使用工作台显示的地址，例如 `https://console.example.com/api/v1/mcp`，用 `Authorization: Bearer <个人令牌>` 认证。将凭据放入客户端的秘密存储。平台配置令牌、工作空间访问密钥和登录 Cookie 均不能替代。
4. 用 `list_projects` 获取项目 ID。用 `list_files` 读取节点，传 `query` 可以搜索文件名和正文。用 `read_file` 读取文本或 Base64 原图。所有 ID 为字符串，根目录为 `"0"`。

### 项目档案

向 `read_project_profile` 传入 `{"project_id":"12"}`。返回值包含 `project_id`、整数 `version` 和六个文本字段，未填写项为空字符串。

| 字段 | 含义 |
| --- | --- |
| `positioning` | 产品定位 |
| `target_users` | 目标用户 |
| `core_features` | 核心功能 |
| `selling_points` | 产品卖点 |
| `brand_tone` | 品牌调性 |
| `precautions` | 注意事项 |

修改档案需要项目读取、编辑权限和覆盖该项目的读写令牌。例如读到版本 7 后，向 `update_project_profile` 提交以下参数，可修改品牌调性并清空注意事项，其余字段保持原值。

```json
{"project_id":"12","version":7,"brand_tone":"平实、具体","precautions":""}
```

成功返回 `{"project_id":"12","version":8}`。每次至少提交一项，每项最多 4000 个 Unicode 码点。空更新、未知字段、非字符串档案值或 `null` 会返回 `INVALID_ARGUMENTS`，所有字段保持原值。档案与工作台项目基本信息、成员分配共用版本。遇到 `VERSION_OR_NAME_CONFLICT` 时，重新读取并核对变更后再提交。

### 资料库文件

例如向 `create_file` 传入以下参数，项目 ID 取自当前用户的项目列表。

```json
{"project_id":"12","parent_id":"0","kind":"text","name":"产品介绍.md","text":"产品功能与使用说明"}
```

`kind` 支持 `dir`、`text` 和 `image`。文本限 Markdown 或 TXT，最大 1 MiB。图片用 `image` 传入无前缀 Base64，原图限 JPEG/PNG，最大 10 MiB 和 4000 万像素。`update_file` 需要项目 ID、节点 `id`、最新数字 `version`、名称、类型与目标父目录，省略正文及图片只改名或移动。`delete_file` 需要项目 ID、节点 ID 和版本，目录会连同子项删除。冲突时先重新读取并核对变更。

### 访问范围

令牌只归签发用户管理。每次调用按用户当前成员身份、权限、分配及令牌范围校验。操作日志记录本人及令牌标识，档案更新仅记录字段名，不记录正文。成员退出再加入，需要重新分配并签发新令牌。

在公众号写作助手输入 `@` 选择项目，用 `/` 进入目录或选择文件。一条消息可以引用多个项目的资料。选择整个项目会附带非空档案项，并允许查阅资料库。只选目录或文件时，助手只能查阅授权范围内的内容，无法读取项目档案。权限申请需明确选择，取消或拒绝不会扩权。授权在当前对话内有效，可逐项撤销。插入正文的图片由草稿独立保存。

## 工作空间访问密钥

1. 在微信工作台进入目标工作空间，打开「访问密钥」。所有者默认有权管理，可在「团队 → 角色权限 → 管理员」勾选「管理访问密钥」。授权对该空间的所有管理员生效。
2. 点击「创建密钥」，填写用途名称，选择一个或多个已授权微信账号，并指定过期时间或选择永不过期。新增微信账号不会自动加入已有密钥的范围。
3. 将 AccessKey 和 AccessSecret 保存在业务服务端。AccessSecret 由工作台在浏览器内计算，仅显示一次。丢失时请新建密钥，切换调用方后吊销旧密钥。

创建时请用支持 Web Crypto 的浏览器通过 HTTPS 打开工作台。浏览器与平台通过一次性 P-256 ECDH 公钥协商，分别用 HKDF-SHA256 派生相同的 AccessSecret。创建请求只包含配置和客户端公钥，响应只包含 ID、AccessKey 和服务端公钥。平台使用 `CONFIG_ENCRYPTION_KEY` 加密保存签名密钥。取令牌时业务服务只需进行 HMAC-SHA256 签名。

### 获取微信账号令牌

向工作台 HTTPS 域名发送 `POST /api/v1/integration/authorizer-access-token`，不带查询参数或登录 Cookie。正文为 UTF-8 JSON，例如 `{"appid":"wx1"}`。请求头如下。

| 请求头 | 值 |
| --- | --- |
| `Content-Type` | `application/json` |
| `X-Access-Key` | 工作台显示的 AccessKey |
| `X-Timestamp` | Unix 秒级时间戳，与平台时间相差不超过 300 秒 |
| `X-Nonce` | 每次生成 16 字节随机数，编码为 32 位小写十六进制 |
| `X-Signature` | HMAC-SHA256 的 64 位小写十六进制结果 |

以工作台显示的 **AccessSecret 字符串原文**作为 HMAC 密钥，直接按 UTF-8 编码，无需 Base64 解码。依次拼接大写请求方法、路径、AccessKey、时间戳、随机数和原始请求体，段间使用单字节换行符 `\n`，末尾不追加换行。发送签名时使用的同一份正文，避免再次序列化改变空格或字段顺序。

以下 Python 3 示例使用标准库。将接入方的 `WXCP_API_BASE` 设置为开放接口 HTTPS 地址，例如 `https://api-console.example.com`。请从服务端安全配置中读取其余变量。

```python
import hmac
import json
import os
import secrets
import time
from urllib.request import Request, urlopen

def get_token(appid):
    path = "/api/v1/integration/authorizer-access-token"
    key = os.environ["ACCESS_KEY"]
    secret = os.environ["ACCESS_SECRET"].encode("utf-8")
    timestamp = str(int(time.time()))
    nonce = secrets.token_hex(16)
    body = json.dumps({"appid": appid}, separators=(",", ":")).encode("utf-8")
    prefix = "\n".join(["POST", path, key, timestamp, nonce, ""]).encode("utf-8")
    signature = hmac.digest(secret, prefix + body, "sha256").hex()
    request = Request(os.environ["WXCP_API_BASE"].rstrip("/") + path, data=body, headers={
        "Content-Type": "application/json",
        "X-Access-Key": key,
        "X-Timestamp": timestamp,
        "X-Nonce": nonce,
        "X-Signature": signature,
    })
    with urlopen(request, timeout=15) as response:
        result = json.load(response)
    if result["code"] != 200:
        raise RuntimeError(result["message"], result.get("requestId"))
    return result["data"]["access_token"]
```

**本地验算**。用示例密钥 `example-secret` 对以下六行签名，最后一个字节为 `}`。期望结果为 `0c402e794592faf8da8bb16283b8c547d33fe3a38df190973787988921e2f323`。这是固定时间戳的测试数据，实际调用请使用当前时间。

```text
POST
/api/v1/integration/authorizer-access-token
ak_example
1700000000
000102030405060708090a0b0c0d0e0f
{"appid":"wx1"}
```

每次重试必须生成新的随机数并重新签名。平台在验签成功后按 AccessKey 原子登记随机数 601 秒，覆盖双向时间窗口。多实例部署须共用 Redis。去重服务不可用时拒绝发放令牌。

HTTP 状态为 200，按响应体的 `code` 判断结果。成功时读取 `data.access_token`，用于调用该账号获授权的微信接口。响应示例如下。

```json
{"code":200,"data":{"access_token":"<微信账号令牌>"}}
```

| code | 处理方式 |
| --- | --- |
| 400 | 检查 JSON 和 AppID 格式。 |
| 401 | 核对签名、时间戳和四个签名请求头，使用新随机数重试。 |
| 403 | 检查密钥、有效期、吊销状态、账号范围、空间状态和微信授权。 |
| 500 / 502 | 稍后重试，持续失败时携带 requestId 排查。 |

平台复用现有微信令牌缓存，每次取用均校验密钥。请勿把 AccessSecret 或令牌写入日志、放在 URL 或下发到客户端。密钥按账号授权，持有微信令牌的服务可以直接调用该账号获授权的微信接口。

- 密钥属于工作空间。撤回成员管理权限不会自动吊销已发放的密钥。密钥过期后可以编辑有效期，吊销后无法恢复。
- 移除账号或迁往其他空间时清除对应密钥的授权。账号回到原空间后需重新勾选。空间停用或微信授权失效期间无法取令牌。
- 收窄账号范围、过期或吊销可阻止后续取用。已发出的微信令牌仍可能有效至到期。
- 工作空间操作日志记录密钥的创建、修改和吊销。启用令牌审计时，通过密钥校验后的取用记录在管理端「令牌流水」中显示为 `access_key.<密钥 ID>`。

## 内网接口与事件下推

## 1. 部署要求

- **`/inner/*` 没有鉴权**，只靠网络隔离保护。它只能对下游所在的内网开放，公网必须访问不到。Nginx 写法见 [`deployment.md`](deployment.md) 第 6 节。下游也可以在内网直连服务端端口（默认 8080）。
- 服务端要先完成 `/setup` 初始化，并收到第一张 ticket。在此之前取令牌接口返回 `1005` 或 `1001`，属于正常状态。
- 建议每个请求带上 `X-Caller` 头，值是调用方的服务名，例如 `X-Caller: order-service`。它是可选的；带了之后，管理端「令牌流水」页能看出是谁在取令牌，不带则显示为未具名。只保留字母、数字、`.`、`_`、`-` 字符。
- 响应头 `X-Request-ID` 是本次请求的追踪号。请求里带了就原样透传，没带就由服务端生成。排查问题时把它和服务端日志对上。

## 2. 响应信封与错误码

所有 `/inner/*` 接口的 HTTP 状态码都是 200，结果看响应体：

```json
{ "code": 0, "msg": "", "data": { } }
```

`code` 为 `0` 表示成功，其余都是失败，`data` 为 `null`，`msg` 是给人看的原因。这个信封与管理端接口的 `code:200` 刻意不同，是对下游的固定契约。

| code | 含义 | 下游怎么处理 |
|------|------|--------------|
| `0` | 成功 | — |
| `1001` | `component_verify_ticket` 尚未就绪 | 初始化后的头 10 分钟内属于正常状态，稍后重试。持续出现说明微信停推 ticket，通知运维检查回调配置 |
| `1002` | 授权方不存在或需要重新授权 | 本服务没有该授权方可用的 `refresh_token`。重试没有用，引导商户重新授权 |
| `1003` | 微信接口失败，或服务端内部错误 | 微信返回错误时 `msg` 形如 `微信接口失败: errcode=40013 errmsg=invalid appid`，按 errcode 处理；网络错误等其它情况 `msg` 只有固定文案。可以带退避重试，持续失败时拿 `X-Request-ID` 找运维查服务端日志 |
| `1004` | 参数错误 | `msg` 写明哪个参数不对。修正请求，不要重试 |
| `1005` | 服务端尚未初始化 | 运维还没完成 `/setup`，或这台实例还没装配。稍后重试 |

服务端不会把内部错误原文回传给下游，只有微信返回的 errcode 与 errmsg 会放进 `msg`。

## 3. 接口

`appid` 参数都要符合 `^[A-Za-z0-9_-]{1,32}$`，否则返回 `1004`。

### 3.1 取服务商令牌

`GET /inner/component-access-token`，无参数。

```bash
curl -s -H 'X-Caller: order-service' http://wxcp-server.internal:8080/inner/component-access-token
```

```json
{ "code": 0, "msg": "", "data": { "token": "<component_access_token>" } }
```

可能的错误码：`1001`、`1003`、`1005`。

### 3.2 取授权方令牌

`GET /inner/authorizer-access-token?appid=<授权方 appid>`

```bash
curl -s -H 'X-Caller: order-service' \
  'http://wxcp-server.internal:8080/inner/authorizer-access-token?appid=wx1234567890abcdef'
```

```json
{ "code": 0, "msg": "", "data": { "token": "<authorizer_access_token>" } }
```

可能的错误码：`1001`、`1002`（授权方不存在或需重新授权）、`1003`、`1004`、`1005`。

### 3.3 生成授权页链接

`GET /inner/auth-url?redirect_uri=<回跳地址>&auth_type=<1|2|3>&kind=<pc|mobile>`

| 参数 | 说明 |
|------|------|
| `redirect_uri` | 必填。商户授权完成后微信跳回的地址，查询串里要做 URL 编码。域名必须与开发资料的授权发起页域名一致 |
| `auth_type` | 必填。`1` 只显示公众号，`2` 只显示小程序，`3` 两者都显示 |
| `kind` | 必填，只认小写。`pc` 是电脑端扫码授权页；`mobile` 是移动端链接，只能在微信客户端里打开 |

```json
{ "code": 0, "msg": "", "data": { "url": "https://mp.weixin.qq.com/cgi-bin/componentloginpage?..." } }
```

每次调用都会向微信申请新的预授权码，链接约 10 分钟后失效，不要缓存。授权入口页也必须在授权发起页域名下，并通过页面上的链接或按钮打开，详见 [`wechat-platform-setup.md`](wechat-platform-setup.md)。

可能的错误码：`1001`、`1003`、`1004`、`1005`。

### 3.4 用授权码完成授权

`POST /inner/auth-callback`，`Content-Type: application/json`

```json
{ "auth_code": "<微信跳回 redirect_uri 时附带的 auth_code>" }
```

```json
{ "code": 0, "msg": "", "data": { "appid": "wx1234567890abcdef" } }
```

本服务用授权码向微信换取授权信息，保存 `refresh_token`、令牌、权限集与账号信息，返回授权方 appid。微信同时会推送 `authorized` 事件，本服务收到后也会落库，所以即使下游没调这个接口，授权也不会丢；这个接口的作用是让下游当场拿到 appid。

可能的错误码：`1001`、`1003`、`1004`（缺 `auth_code`）、`1005`。

### 3.5 查询授权方账号信息

`GET /inner/authorizer?appid=<授权方 appid>`

```json
{
  "code": 0,
  "msg": "",
  "data": {
    "appid": "wx1234567890abcdef",
    "account_type": 2,
    "nick_name": "示例小程序",
    "head_img": "https://...",
    "user_name": "gh_0123456789ab",
    "alias": "",
    "principal_name": "示例科技有限公司",
    "service_type": 0,
    "verify_type": 0,
    "func_ids": [17, 18, 19],
    "auth_status": 1,
    "authorized_at": "2026-08-15T10:00:00.123456+08:00",
    "unauthorized_at": null,
    "created_at": "2026-08-15T10:00:00.123456+08:00",
    "updated_at": "2026-08-15T10:00:00.123456+08:00"
  }
}
```

| 字段 | 说明 |
|------|------|
| `account_type` | `1` 公众号，`2` 小程序 |
| `user_name` | 授权方原始 ID（`gh_` 开头） |
| `principal_name` | 主体名称 |
| `service_type` / `verify_type` | 微信 `api_get_authorizer_info` 返回的类型与认证类型，原值透传 |
| `func_ids` | 授权给本平台的权限集 ID 列表，可能为 `null` |
| `auth_status` | `1` 已授权，`0` 已取消授权。已取消授权的账号照常返回 `code: 0`，要看这个字段判断 |
| `authorized_at` / `unauthorized_at` | 最近一次授权成功、取消授权的时间，没有时为 `null` |

时间字段是 RFC 3339 格式。这个接口**不返回任何令牌**，取令牌请用 3.2。

可能的错误码：`1002`（本地没有这个授权方的账号信息）、`1003`、`1004`、`1005`。

### 3.6 小程序登录 code2session

`POST /inner/code2session`

```json
{ "appid": "<小程序 appid>", "js_code": "<小程序 wx.login 拿到的 code>" }
```

```json
{ "code": 0, "msg": "", "data": { "openid": "o...", "unionid": "", "session_key": "<session_key>" } }
```

只返回微信给的 `openid`、`unionid`、`session_key`，不建用户、不发会话。`unionid` 在微信没有返回时是空字符串。`session_key` 能解密用户数据，下游自己保管，不要写进日志。这个接口不查本地授权方表，appid 不对时微信返回错误，表现为 `1003`。

可能的错误码：`1001`、`1003`、`1004`、`1005`。

### 3.7 获取小程序用户手机号

`POST /inner/mp/user-phone`

```json
{ "appid": "<小程序 appid>", "code": "<手机号快速验证组件返回的 code>" }
```

```json
{
  "code": 0,
  "msg": "",
  "data": {
    "phone_number": "+86 13800000000",
    "pure_phone_number": "13800000000",
    "country_code": "86",
    "watermark": { "timestamp": 1755400000, "appid": "<小程序 appid>" }
  }
}
```

字段原样来自微信 `getuserphonenumber` 接口。本服务不落库手机号，也不写日志。

可能的错误码：`1001`、`1003`、`1004`、`1005`。

### 3.8 获取小程序用户加密密钥

`POST /inner/mp/user-encrypt-key`

```json
{ "appid": "<小程序 appid>", "openid": "<用户 openid>", "signature": "<签名>", "sig_method": "hmac_sha256" }
```

`signature` 由下游用该用户的 `session_key` 计算：`hex(HMAC_SHA256(session_key, ""))`，即以 `session_key` 为密钥对空字符串签名。`sig_method` 可省略，默认 `hmac_sha256`。

```json
{
  "code": 0,
  "msg": "",
  "data": {
    "key_info_list": [
      { "encrypt_key": "<密钥>", "version": 10, "expire_in": 3600, "iv": "<iv>" }
    ]
  }
}
```

可能的错误码：`1001`、`1003`、`1004`、`1005`。

## 4. 令牌的使用建议

- **每次调用微信接口前向本服务取令牌，不要自己长期缓存。** 本服务把令牌缓存在 Redis，命中缓存时不访问微信；剩余有效期不足 10 分钟时，先返回仍然有效的旧令牌，同时在后台续期。下游自己缓存的话，本服务续期或管理员人工作废之后，下游手里的旧令牌就失效了。
- **令牌只给调用微信用**，不要写进日志或返回给前端。
- 微信对本服务给的令牌返回 `40001`（令牌无效），通常是有别的系统用同一个 AppSecret 换发了令牌。这时重新取到的多半还是同一个值。请运维在管理端作废该令牌并立即重新取号：服务商令牌在「平台 → 服务商状态」，授权方令牌在该账号的概览页。

## 5. 事件下推

### 5.1 哪些消息会转发

微信推到「消息与事件接收 URL」（`/wx/isv/app/$APPID$/callback`）的授权方消息与事件，本服务验签、解密、去重、落流水之后：

- 代码审核结果 `weapp_audit_success`、`weapp_audit_fail`、`weapp_audit_delay`：本服务先更新自己的版本记录，再**同步转发**。本地处理和转发任一步失败，流水都记为「失败」并让微信重推，重推时两步都会再执行一次，下游可能收到重复报文。
- 公众号和服务号在工作台「自动回复」中从上到下匹配启用的规则。**首条命中即直接回复，不再下推**。无规则、关闭总开关、未命中或消息类型不支持时，原始明文 XML 继续同步转发。未配置或停用接收地址时跳过转发，不回复用户。
- 文字可选完全匹配、包含或前缀，忽略首尾空白和英文大小写。每条规则最多 20 个关键词，任一匹配即可。菜单点击 `CLICK` 和已关注用户扫码 `SCAN` 精确匹配 `EventKey`，区分大小写。扫码关注走关注规则。图片、语音、视频、位置和链接可按消息类型匹配。
- 每个账号最多 100 条规则，保存即生效。例：将「营业时间」完全匹配放在「时间」包含匹配前，发送「营业时间」只得到第一条回复。发送「人工客服」如无匹配，原样下推。工作台「测试匹配」仅预览已保存规则，不调用下游。
- 规则读取错误走微信重推。重推按当时配置重新匹配。手工回放直接下推，即使原消息曾命中本地规则。

服务商全局事件（ticket、授权、更新授权、取消授权）只由本服务消费，不转发。

另外，本服务在代小程序**提交审核**、**撤回审核**调用微信成功后各推一条自定义事件（微信在这两个动作上不发事件），见 5.8。

### 5.2 配置接收地址

接收地址按授权方逐个配置，没有全局默认值。在管理端打开该账号的「事件下推」页：

1. 填写接收地址。必须是 `http://` 或 `https://`，带主机名，不能带 `user:pass@` 和 `#` 片段，最长 512 字符。内网地址可以用；`http://` 会有明文传输提示，但不阻止保存。
2. 首次保存时页面会显示**签名密钥**，形如 `wxc_ep_` 加 64 位十六进制，共 71 个字符。**明文只显示这一次**，请立即复制到下游配置里。之后页面只显示掩码。
3. 需要换密钥时点「重置密钥」，新密钥同样只显示一次，旧密钥立即失效。
4. 下游维护期间可以关掉「启用下推」开关，配置与密钥保留；「删除配置」会连密钥一起删掉。

没有配置或已停用的授权方，消息照常落流水，状态记为「跳过」，并给微信回 `success`。之后配好地址，可以在「平台 → 回调流水」里筛出这些记录重放补投。

### 5.3 请求格式

```http
POST <接收地址>
Content-Type: application/xml; charset=utf-8
User-Agent: wx-component-pro/<版本>
X-Wxc-Appid: wx1234567890abcdef
X-Wxc-Event-Id: 10086
X-Wxc-Idempotency-Key: msg:24000000123456789
X-Wxc-Msg-Type: text
X-Wxc-Delivery: initial
X-Wxc-Timestamp: 1755400000
X-Wxc-Nonce: 7f3a91c2b4d5e6f0
X-Wxc-Signature: <64 位十六进制>

<xml><ToUserName><![CDATA[gh_0123456789ab]]></ToUserName><FromUserName><![CDATA[o...]]></FromUserName>...</xml>
```

请求体是微信报文解密后的**明文 XML 原文**，逐字节原样，格式与微信直接推给公众号或小程序的消息相同。

| 请求头 | 说明 |
|--------|------|
| `X-Wxc-Appid` | 授权方 appid |
| `X-Wxc-Event-Id` | 本服务回调流水的 ID（字符串）。重推与重放时不变 |
| `X-Wxc-Idempotency-Key` | 去重键，请当作不透明字符串使用，最长 128 字符。目前的形式：有 `MsgId` 的报文是 `msg:<MsgId>`，没有 `MsgId` 的事件是 `wevt:<Event>:<ToUserName>:<FromUserName>:<CreateTime>`，带 `AuditId` 的自定义事件在末尾再加 `:<AuditId>`，超长时是 `evth:<sha256>`。无 MsgId 且带 EventKey 的 CLICK、SCAN 使用包含事件值的散列键，历史回放沿用原键 |
| `X-Wxc-Msg-Type` | 报文的 `MsgType`，不解析 XML 也能路由 |
| `X-Wxc-Event` | 报文的 `Event`，只在 `MsgType` 为 `event` 时出现 |
| `X-Wxc-Delivery` | `initial` 首次投递；`retry` 微信重推后再次投递；`replay` 管理员在管理端重放 |
| `X-Wxc-Timestamp` / `X-Wxc-Nonce` | 签名用的 Unix 秒级时间戳与 16 位十六进制随机串 |
| `X-Wxc-Signature` | 签名，算法见 5.4 |

### 5.4 验签

```
signingString   = X-Wxc-Timestamp + "\n" + X-Wxc-Nonce + "\n" + hex(SHA256(请求体原始字节))
X-Wxc-Signature = hex(HMAC_SHA256(签名密钥, signingString))
```

签名覆盖的是请求体的 SHA-256 摘要。下游要用**原始字节**计算，不要先解析 XML 再重新序列化。校验时：

- 用常数时间比较签名；
- 拒绝与当前时间相差超过 300 秒的 `X-Wxc-Timestamp`；
- 防重放用 `X-Wxc-Idempotency-Key` 去重，本服务不保存 nonce。

Go 示例：

```go
import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"strconv"
	"time"
)

func verifyWxc(secret string, h http.Header, body []byte) bool {
	ts := h.Get("X-Wxc-Timestamp")
	t, err := strconv.ParseInt(ts, 10, 64)
	if err != nil {
		return false
	}
	if d := time.Now().Unix() - t; d > 300 || d < -300 {
		return false
	}
	sum := sha256.Sum256(body)
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(ts + "\n" + h.Get("X-Wxc-Nonce") + "\n" + hex.EncodeToString(sum[:])))
	want := hex.EncodeToString(mac.Sum(nil))
	return hmac.Equal([]byte(want), []byte(h.Get("X-Wxc-Signature")))
}
```

Python 示例：

```python
import hashlib, hmac, time

def verify_wxc(secret: str, headers, body: bytes) -> bool:
    ts = headers["X-Wxc-Timestamp"]
    if abs(time.time() - int(ts)) > 300:
        return False
    signing = ts + "\n" + headers["X-Wxc-Nonce"] + "\n" + hashlib.sha256(body).hexdigest()
    want = hmac.new(secret.encode(), signing.encode(), hashlib.sha256).hexdigest()
    return hmac.compare_digest(want, headers["X-Wxc-Signature"])
```

服务端的权威实现是 `internal/dispatch/forwarder.go` 的 `Sign` 函数。

### 5.5 下游怎么响应

本服务只认两种响应，前后空白会被忽略：

| 下游返回 | 本服务的处理 | 流水状态 |
|----------|--------------|----------|
| `2xx`，响应体为空或 `success`（不分大小写） | 不回复用户，给微信回 `success` | 成功 |
| `2xx`，响应体以 `<xml` 开头 | 当作被动回复明文，加密后回给微信 | 成功 |
| `2xx`，其它任何内容（HTML 错误页、JSON 等） | **按失败处理** | 失败，记录响应体前 512 字符 |
| 非 `2xx`，包括 `3xx` | 失败。本服务不跟随重定向 | 失败，记录状态码与响应体前 512 字符 |
| 超时、连接失败 | 失败 | 失败，记录错误 |

第三行是刻意的：下游挂掉时，反代经常返回 HTTP 200 的错误页。宽容处理会让消息悄悄消失，而流水显示成功。本服务最多读取 64KB 响应体。

被动回复的格式与微信公众号、小程序的被动回复相同，`ToUserName` 与 `FromUserName` 对调。下游返回明文，不需要自己加密：

```xml
<xml>
  <ToUserName><![CDATA[用户的 openid]]></ToUserName>
  <FromUserName><![CDATA[gh_0123456789ab]]></FromUserName>
  <CreateTime>1755400000</CreateTime>
  <MsgType><![CDATA[text]]></MsgType>
  <Content><![CDATA[你好]]></Content>
</xml>
```

### 5.6 超时

微信只等 5 秒。本服务给下游的单次请求整体超时是 `DISPATCH_TIMEOUT_MS`，默认 3500 毫秒，包括建立连接与读取响应体。剩下的时间留给解密、落库和加密回包。

下游应在超时内完成响应。耗时的业务先返回 `success`，再异步处理；需要稍后回复用户的，用客服消息接口自己发送。

### 5.7 失败、重推与重放

本服务**不做本地重试**，补偿完全依靠微信重推和管理端重放：

- 转发失败时，本服务给微信回空 body。微信约 5 秒后重推，最多 3 次。重推到达时本服务复用同一条流水再投递一次，`X-Wxc-Event-Id` 与 `X-Wxc-Idempotency-Key` 不变，`X-Wxc-Delivery` 为 `retry`。
- 3 次都失败后，微信不再推送，用户可能看到「该公众号提供的服务出现故障」。这条流水保持失败状态，管理员修好下游后可以在「平台 → 回调流水」里重放。
- 重放时 `X-Wxc-Delivery` 为 `replay`。重放时微信早已不再等待，所以**下游返回的被动回复会被丢弃**；需要回复用户的，下游据此改用客服消息接口。

所以**下游必须按 `X-Wxc-Idempotency-Key` 去重**。最典型的重复投递是：下游已经处理完，但响应超过了超时时间，本服务判为失败，微信随后重推。

### 5.8 提交审核与撤回审核事件

微信在提交审核、撤回审核时都不发事件。管理员在本服务管理端为小程序提审、撤回，调用微信成功后，向该授权方的接收地址推一条与微信事件同形状的报文：

```xml
<xml><ToUserName><![CDATA[gh_0123456789ab]]></ToUserName><CreateTime>1796519174</CreateTime><MsgType><![CDATA[event]]></MsgType><Event><![CDATA[wxc_audit_submit]]></Event><AuditId>123456789</AuditId></xml>
```

| 字段 | 说明 |
|------|------|
| `ToUserName` | 小程序原始 ID。本服务没有该账号信息时为空，可改用 `X-Wxc-Appid` 识别 |
| `CreateTime` | 调用微信成功时的 Unix 秒 |
| `MsgType` | 固定 `event` |
| `Event` | `wxc_audit_submit` 提交审核；`wxc_audit_withdraw` 撤回审核 |
| `AuditId` | 微信审核单号。撤回事件带被撤回的那一单 |

报文不带 `FromUserName`。请求头、签名和响应判定与 5.3 至 5.5 相同，`X-Wxc-Msg-Type` 为 `event`，`X-Wxc-Event` 为事件名。

这两条不是微信推送，**没有微信重推**：

- 投递失败不影响提审、撤回本身的结果。流水记为「失败」，修好下游后在「平台 → 回调流水」里重放。
- 下游返回的被动回复会被丢弃。
- 推送只覆盖经本服务发起的提审和撤回。在微信开发者工具或小程序后台直接操作时，本服务不知道，不会推送。

## 6. 授权一个新商户

由下游页面发起授权的完整流程：

1. 下游页面调用 `GET /inner/auth-url` 取链接，`redirect_uri` 指向下游自己的页面。放置链接的页面、`redirect_uri`、开发资料的授权发起页域名三者域名一致。
2. 商户在页面上点开链接（PC），或在微信里打开移动端链接，确认授权。
3. 微信跳回 `redirect_uri`，查询串带 `auth_code`。下游调用 `POST /inner/auth-callback` 拿到授权方 appid。
4. 之后用 `GET /inner/authorizer?appid=` 查账号信息，用 `GET /inner/authorizer-access-token?appid=` 取令牌。
5. 需要接收该账号的消息时，请运维在管理端为它配置事件下推地址（见 5.2）。

也可以由运维在管理端「平台 → 授权新账号」生成链接发给商户，授权结果由微信推送的 `authorized` 事件落库，下游不需要参与。
