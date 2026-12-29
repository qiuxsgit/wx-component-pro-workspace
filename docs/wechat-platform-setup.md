# 微信开放平台配置

本文说明如何在微信开放平台创建第三方平台、开发资料里每个字段怎么填，以及它们与本服务 `/setup` 向导的对应关系。

微信后台的页面名称可能调整，以实际显示为准。字段规则以微信官方文档为准：[创建与配置第三方平台准备工作](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/operation/thirdparty/prepare.html)、[全网发布](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/operation/thirdparty/publish.html)。

下文示例域名是 `wxcp.example.com`，即管理端与 `/wx/*` 回调所在的域名，部署方式见 [`deployment.md`](deployment.md)。

## 1. 准备

- 一个从公网可以 HTTPS 访问的域名，Nginx 已把 `/wx/*` 反代到服务端。
- 服务端调用微信接口时的公网出口 IP。多实例部署时，每台的出口 IP 都要收集。
- 一个用于联调的公众号或小程序，以及它的 AppID。

## 2. 创建第三方平台

1. 用开发者账号登录 [微信开放平台](https://open.weixin.qq.com)，在管理中心创建第三方平台，填写基本信息（官方网站地址、平台图标等）。
2. 在开发配置里选择权限集。权限集决定商户授权后本服务能代调哪些接口。用本服务做代小程序开发，需要勾选小程序的代码管理等相关权限集。各权限集包含的接口见[小程序权限集](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/product/miniprogram_authority.html)与[公众号权限集](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/product/offical_account_authority.html)。
3. 按第 3 节填写开发资料。
4. 在第三方平台详情页拿到 **AppID** 和 **AppSecret**，留给 `/setup` 向导使用。

开发资料分测试版和现网版两份。全网发布之前，测试版只对「授权测试公众号/小程序列表」里的账号生效；全网发布通过后才对所有账号生效。

## 3. 开发资料字段

| 字段 | 填写 |
|------|------|
| 授权事件接收 URL | `https://wxcp.example.com/wx/isv/callback` |
| 消息与事件接收 URL | `https://wxcp.example.com/wx/isv/app/$APPID$/callback`。`$APPID$` 原样填写，微信推送时会替换成授权方的 AppID |
| 消息校验 Token | 自己设定，3–32 位英文字母或数字。与 `/setup` 第三步的 Token 一致 |
| 消息加解密 Key | 43 位字母与数字，即 EncodingAESKey。与 `/setup` 第三步的 EncodingAESKey 一致 |
| 授权发起页域名 | 只写域名，不带 `https://` 和路径。用管理端「平台 → 授权新账号」发起授权时填 `wxcp.example.com`；下游业务服务用 `/inner/auth-url` 在自己的页面发起授权时，填那个页面的域名 |
| 授权测试公众号/小程序列表 | 联调用账号的 AppID，用英文 `;` 分隔。全网发布前只有这些账号能授权 |
| 白名单 IP 地址列表 | 服务端的公网出口 IP，用英文 `;` 分隔。出口 IP 变更时，要先在这里加上新 IP 并发布到现网，否则调用会被拦截 |
| 小程序服务器域名、小程序业务域名 | 可在管理端「微信服务 → 服务商域名」登记，随后在单个小程序「域名」页选用 |

两个回调地址的路由在服务端 `internal/router/router.go` 的 `/wx` 分组。在 `/setup` 第三步核对「微信回调根地址」。例如管理端为 `https://admin.example.com` 时，向导预填 `https://wx.example.com`。其他 HTTPS 主机默认使用当前来源。按实际 Nginx 配置修改后复制两个完整地址，保留 `$APPID$`。初始化后可到「平台设置 → 系统设置 → 微信回调根地址」编辑和复制。此设置只用于生成地址，变更后还需同步微信开放平台和反向代理。

**授权发起页域名的一致性**：放置授权链接的页面、授权链接里的 `redirect_uri`、开发资料里的授权发起页域名，三者的域名必须相同。微信用请求的 `Referer` 判断授权入口页，所以授权链接要从页面上点开，不能粘到浏览器地址栏打开。

启用独立的微信工作台时，电脑授权回跳 `/tenants/:tid/authorizers/return` 和微信扫码回调 `/api/v1/auth/wechat/scan/callback` 都使用工作台的 HTTPS 域名。在系统设置中填写微信工作台地址。单独配置授权回跳主机时，将该主机放在首项。控制台只发送来源站点作为 `Referer`，反向代理的回跳访问日志省略查询字符串。授权发起页只能配置一个域名，切换测试版和现网资料前，都先核对管理端及在用的 `/inner/auth-url` 调用方。

**URL 校验**：微信文档写明，开发资料里填写的 URL 会做一次与普通公众号开发模式相同的 echo 校验。本服务的两个 `/wx` 入口只接受 POST，代码里没有处理 GET 形式的校验请求。如果保存开发资料时提示 URL 校验失败，请提 Issue 并附上微信后台的提示。

### 日常更新服务商域名

首次申请全网发布仍在微信开放平台完成。已发布的第三方平台可以在管理端「微信服务 → 服务商域名」完成日常维护。

1. 在「服务器域名」和「业务域名」分别编辑，保存时选「仅测试版」。可填写裸域名或粘贴 HTTPS 地址，服务器域名也支持 WSS 地址和显式端口。后台会去掉协议和末尾的 `/` 后提交，不能包含具体路径、查询参数或片段。业务域名不带端口，先下载微信校验文件，按原名放在对应网站根目录并确认外网能读取原文。
2. 测试通过后，在页头点击「发布至全网」。核对两类完整差异，特别留意只在全网版存在、发布后会移除的域名。搜索和勾选不缩小发布范围。移除可能影响关联小程序下次发布。
3. 一次确认后后台依次更新服务器域名和业务域名，跳过已一致的类别。核对每一类的结果。失败或结果待核实时，先刷新微信状态，处理原因后重新核对差异。已成功的修改不会自动撤销。
4. 在小程序账号的「域名」页选择服务商域名，也可就地补登记。登记后还需保存到当前小程序。对照已保存与实际生效列表，必要时在提交或发布小程序后再次刷新。发布服务商域名不会发布小程序代码。

微信接口说明见[服务商服务器域名](https://developers.weixin.qq.com/doc/oplatform/openApi/thirdparty-management/domain-mgnt/api_modifythirdpartyserverdomain.html)、[服务商业务域名](https://developers.weixin.qq.com/doc/oplatform/openApi/thirdparty-management/domain-mgnt/api_modifythirdpartyjumpdomain.html)和[代开发小程序域名配置](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/product/domain.html)。

## 4. 与 `/setup` 向导的对应

`/setup` 第三步的四个输入框：

| `/setup` 字段 | 来自微信开放平台 | 向导的格式检查 |
|---------------|------------------|----------------|
| AppID | 第三方平台的 AppID | 6–32 位字母、数字、`-`、`_` |
| AppSecret | 第三方平台的 AppSecret | 至少 16 位，不含空白 |
| Token | 开发资料的「消息校验 Token」 | 3–32 位字母或数字 |
| EncodingAESKey | 开发资料的「消息加解密 Key」 | 43 位字母或数字 |

向导只检查格式。AppID 与 AppSecret 是否正确，要等 ticket 到达、服务端第一次向微信取 `component_access_token` 时才知道，那时向导已经关闭。填错后的恢复步骤见 [`deployment.md`](deployment.md) 的 3.3 节。

Token 与 EncodingAESKey 两边不一致时，有一个更简单的修法：把微信开放平台开发资料里的值改成与 `/setup` 填写的一致。

## 5. 验证

1. **ticket 到达**：填好开发资料后最长等约 10 分钟。管理端「平台 → 服务商状态」页显示收到 ticket 的时间；或在内网执行 `curl -s http://127.0.0.1:8080/inner/component-access-token`，`code` 为 `0` 即成功。
2. **授权一个测试账号**：在管理端「平台 → 授权新账号」生成链接。PC 方式用页面上的按钮打开；移动端方式让商户用微信扫二维码。
3. **确认落库**：「平台 → 回调流水」里出现一条 `authorized`，状态为成功；左侧账号列表出现该账号。

## 6. 全网发布

申请全网发布时，微信会从五组专用账号中随机分配测试号。服务商后端已内置[全网发布接入检测](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/operation/thirdparty/releases_instructions.html)处理逻辑，覆盖五个公众号和五个小程序。无需手动认领测试号、配置事件下推或添加自动回复。

申请前请确认服务商已初始化，授权事件和消息两个接收 URL 均指向已部署此功能的服务，并在管理端核对最近一次票据推送。微信根据勾选的权限集执行对应检测。

| 检测条件 | 预期行为 |
|---|---|
| 票据推送 | 保存 `component_verify_ticket` 并返回纯文本 `success` |
| 公众号消息管理 | 收到 `TESTCOMPONENT_MSG_TYPE_TEXT` 后立即加密回复 `TESTCOMPONENT_MSG_TYPE_TEXT_callback` |
| 公众号消息管理或小程序客服消息管理 | 收到 `QUERY_AUTH_CODE:<授权码>` 后，公众号在 5 秒内回空串，小程序回 `success`。服务端随即兑换临时令牌，向原发送人发送 `<授权码>_from_api` |

专用号授权事件显示为「跳过」，避免提前兑换一次性授权码。专用号不写入正式授权库，不参与对账。普通账号的消息处理不变。

在管理端「回调流水」按测试号 AppID 查看消息记录。客服发送完成后，状态从「收到」变为「成功」或「失败」。失败时查看处理阶段和微信错误码。进程中断可能让流水停在「收到」。请在微信重新发起检测，专用号流水不支持重放。最终结果以微信后台实际检测为准。

## 7. 常见问题

### ticket 迟迟不到

表现：十几分钟后 `/inner/component-access-token` 仍返回 `1001`，「服务商状态」页没有 ticket 时间。按顺序检查：

1. **授权事件接收 URL 的路径**是否为 `/wx/isv/callback`。路径错了就收不到任何推送。
2. **公网是否可达**。从外网执行下面的命令，应该返回 `success`：

   ```bash
   curl -s -X POST https://wxcp.example.com/wx/isv/callback; echo
   ```

   返回 404、502 或超时，问题在 DNS、证书或 Nginx 的 `/wx/` 反代。
3. **服务是否已初始化**。未初始化时日志里有 `callback: 系统尚未初始化，回调已丢弃`，先完成 `/setup`。
4. **Token 与 EncodingAESKey 是否两边一致**。不一致时验签或解密失败，服务端仍给微信回 `success`，微信后台不会报错，只能看服务端日志，见下一条。

### 回调验签失败

服务端日志有 `callback: 处理失败`，`err` 是 `callback: 签名校验失败`：开发资料的「消息校验 Token」与 `/setup` 填写的不一致。

`err` 以 `wxcrypto.Decrypt:` 开头：验签通过但解密失败，「消息加解密 Key」与 `/setup` 填写的 EncodingAESKey 不一致。

日志是 `callback: 缺少 msg_signature，请检查转发方是否透传该参数`：反代把 URL 上的查询参数丢了。微信把 `msg_signature`、`timestamp`、`nonce` 放在查询串里，`proxy_pass` 后面不要写会改写 URI 的路径。本服务只认 `msg_signature`，不会退回去用 `signature`。

改法：把微信开放平台开发资料里的值改成与 `/setup` 一致；记不清 `/setup` 填了什么，就按 [`deployment.md`](deployment.md) 3.3 节清表重填。

### 回调被忽略：AppId 不符

服务端日志有 `callback: 忽略非本服务商的报文`，带 `msg_appid` 与 `self_appid` 两个字段。说明报文能解密，但解出来的服务商 AppID 与 `/setup` 填写的 AppID 不同。这类回调不落流水，直接回 `success`。

常见原因：`/setup` 的 AppID 填错了；或者另一个第三方平台也把回调地址指向了这个域名。前者按 [`deployment.md`](deployment.md) 3.3 节恢复。

### 授权页报「授权入口页所在域名：空」或域名不一致

授权链接被粘到地址栏打开，或者从别的站点跳转过来，请求没有带 `Referer`。在管理端「授权新账号」页用按钮打开链接。仍然报错时，检查第 3 节说的三个域名是否一致。

### 调用微信接口提示 IP 不在白名单

`/inner` 返回 `1003`，`msg` 里带微信的 `errcode` 与 `errmsg`，内容指向调用方 IP 未登记。把服务端的公网出口 IP 加进开发资料的「白名单 IP 地址列表」。多实例时每台都要加。
