# 微信服务商能力清单（迁移基线）

> **来源**：`fast-wx-cms`（Java / Spring + MyBatis + MySQL + Redis），基线 commit `813095b`
> **目标**：本仓库 `wx-component-pro`（Go），**仅支持单服务商模式**
> **整理日期**：2026-08-14

本文件是从 Java 服务中盘出来的微信服务商（微信开放平台第三方平台）能力全集，作为 Go 重写的对照基线和迁移进度看板。表格中的「状态」列随迁移推进更新。

> 表中的微信接口路径和 HTTP 方法是从老服务依赖的 SDK（`cute-wx-component-plugin` / `cute-wx-plugin` 3.0-SNAPSHOT）的 `@API` 注解里提取的，即**老服务线上实际在调的调用方式**，不是照抄文档。注解未显式写 `method` 的默认为 `post`。

---

## 0. 迁移策略

老服务 `fast-wx-cms` 里，微信服务商能力和淘客返利业务是耦合在一起的。拆分路径：

1. **Java 侧加回调转发** —— 收到微信服务商回调后，把原始加密报文原样转投给本服务；Java 侧原有处理逻辑保持不变，两边并行跑。
2. **本服务逐个实现能力** —— 每完成一个能力，对外暴露接口。
3. **下游逐个切换** —— 业务方一个能力一个能力地把调用切到本服务，每切一个在 Java 侧加一个开关兜底。
4. **接管回调** —— 全部能力就绪后，在微信开放平台把授权事件接收 URL 直接改成本服务地址，Java 侧删掉转发代码。
5. **废弃老服务**。

**已存在的对接缝隙**：Java 侧已有 `use-wx-component` 开关（`WxcUtils.useWxComponent()`），打开后 token 改从本服务获取。这是第一个已经打通的能力，见 §3.1。

**注意迁移顺序的依赖**：本服务签发 token 依赖 ticket，而 ticket 依赖 Java 侧转发。必须先开转发、确认本服务能签出 `component_access_token`，再开 Java 侧的 `use-wx-component`。反过来会让 Java 直接断粮。

---

## 1. 能力清单

优先级：**P0** = 服务商地基，必须最先做；**P1** = 核心业务能力；**P2** = 可选/可能不迁。

### 1.1 服务商基础设施（P0）

| # | 能力 | 微信接口 | Java 实现位置 | 状态 |
|---|---|---|---|---|
| 1.1.1 | 服务商配置管理（appid / secret / token / EncodingAESKey） | — | `WxComponentConfigService` | 已完成（`system_config` + `/setup` 向导） |
| 1.1.2 | `component_verify_ticket` 接收与持久化（微信每 10 分钟推送） | 回调推送 | `WxController.isvCallback` → `WxComponentVerifyTicketService.saveTicket` | 待迁移 |
| 1.1.3 | `component_access_token` 签发 / 缓存 / 续期（分布式锁双检） | `POST /cgi-bin/component/api_component_token` | `RedisWxComponentAccessTokenProvider` | 待迁移 |
| 1.1.4 | `authorizer_access_token` 刷新（用 refresh_token 换） | `POST /cgi-bin/component/api_authorizer_token` | `WxAuthorizationInfoService.refreshAccessToken` | 待迁移 |
| 1.1.5 | 回调消息验签（`signature` / `msg_signature`） | — | `WxUtils.checkSignature` | 待迁移 |
| 1.1.6 | 回调消息 AES 加解密 + `verifyUrl` | — | `WXBizMsgCrypt` / `WxBizMessageCryptWrapper` | 待迁移 |

> **单服务商简化**：1.1.1 在老服务里是一张多行表 + `getDefaultComponent()` 取默认那条。
> 本服务是**单行表** `system_config`（`singleton` 列 + 唯一键钉死），由首次启动的
> `/setup` 向导写入，三项密钥 AES-256-GCM 加密存储，主密钥来自 env `CONFIG_ENCRYPTION_KEY`。
> **2026-08-15 修正**：此处原写「直接读配置文件/环境变量即可，不需要表」，已被管理端设计推翻——
> 走 env 意味着换凭据必须登服务器改环境变量并重启，而管理端的价值恰恰是免掉这一步。
> 1.1.3/1.1.4 的 appId 参数仍然可以从签名里去掉。

### 1.2 授权管理（P0）

| # | 能力 | 微信接口 | Java 实现位置 | 状态 |
|---|---|---|---|---|
| 1.2.1 | 生成预授权码 | `POST /cgi-bin/component/api_create_preauthcode` | `ThirdTokenClient.apiCreatePreAuthCode` | 待迁移 |
| 1.2.2 | 构建授权页链接（PC 扫码 / 移动端，支持 authType=1 公众号 / 2 小程序 / 3 全部） | `https://mp.weixin.qq.com/cgi-bin/componentloginpage` | `AuthUrlBuilder` / `WxAuthorizerInfoService.getAuthorizationUrl` | 待迁移 |
| 1.2.3 | 授权回调换取授权信息（`auth_code` → authorizer token + 权限集） | `POST /cgi-bin/component/api_query_auth` | `WxAuthorizerInfoService.saveAuthorizationAppConfig` | 待迁移 |
| 1.2.4 | 拉取授权方账号信息（昵称/头像/主体/认证类型/小程序信息/业务开通位） | `POST /cgi-bin/component/api_get_authorizer_info` | `WxAuthorizerInfoService.doSaveAuthAppConfig` | 待迁移 |
| 1.2.5 | 授权方信息持久化（含小程序扩展信息、权限集 func_info） | — | `WxAuthorizerInfoService` / `WxAuthorizerMpInfoService` / `WxAuthorizationFuncInfoService` | 待迁移 |
| 1.2.6 | 取消授权事件处理（置授权状态为失效 + 记录取消时间） | 回调推送 `unauthorized` | `WxAuthorizerInfoService.setUnauthorized` | 待迁移 |
| 1.2.7 | 授权方标记：默认 / 主要公众号 / 主要小程序 | — | `setDefault` / `setMainFlag` / `setMainMp` | **不迁移**，属业务侧语义 |

**SDK 里有但老服务未接入的授权接口**（本服务可按需实现）：

| 微信接口 | 用途 |
|---|---|
| `POST /cgi-bin/component/api_get_authorizer_list` | 拉取全部已授权账号列表（用于对账/补偿） |
| `POST /cgi-bin/component/api_get_authorizer_option` | 获取授权方选项 |
| `POST /cgi-bin/component/api_set_authorizer_option` | 设置授权方选项 |

> 建议实现 `api_get_authorizer_list`——老服务只在授权回调那一刻记录授权方，回调丢了就永久缺一条，没有对账手段。

### 1.3 回调接收（P0）—— ✅ 已完成

> 服务端在 `internal/callback`（收验签解密幂等落库路由）+ `internal/dispatch`（转发下游），
> 管理端界面在「回调流水」页与账号区的「事件下推」页。
> 设计见 `superpowers/specs/2026-08-17-authorizer-event-dispatch-design.md`。

老服务有三个回调入口：

| 路径 | 用途 | 是否迁移 |
|---|---|---|
| `POST /wx/isv/callback.do` | 服务商全局：ticket 推送、取消授权通知 | **迁移** |
| `POST /wx/isv/app/{appId}/callback.do` | 代授权方接收消息 / 事件 | **迁移**（只做通道，业务转发给下游） |
| `POST /wx/callback/{tenantCode}/{appCode}` | 直连模式（非服务商，appid+secret） | **不迁移** |

**老服务在 `/wx/isv/callback.do` 上只处理了两种 `InfoType`**：`component_verify_ticket` 和 `unauthorized`。`authorized`（新增授权）和 `updateauthorized`（更新授权）落到了 `else` 分支，只打一行 "unknown infoType" 日志就丢弃——授权方在微信侧变更权限集时老服务是感知不到的。本服务应当补上这两种。

授权方消息处理链（`WxCallbackHelper` + `AbstractWxCallbackHelper`）：

```
解密 → 幂等锁（有 msgId 用 msgId，事件用 fromUser+toUser+createTime）
     → 消息落库 → 分发 handler → 回包加密 → 返回
```

已实现的 handler：

| Handler | 触发 | 归属 |
|---|---|---|
| `TextMsgHandler` | 用户发文本 | 业务侧（关键词自动回复 → 返利转链） |
| `SubscribeEvenHandler` | 关注/取关事件 | 业务侧 |
| `WeappAuditSuccessEventHandler` | `weapp_audit_success` 小程序审核通过 | **服务商侧** |
| `WeappAuditFailEventHandler` | `weapp_audit_fail` 小程序审核驳回 | **服务商侧** |
| `TemplateMessageSendJobFinishHandler` | 模板消息群发任务完成 | 业务侧 |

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

| # | 能力 | 微信接口 | Java 实现位置 | 状态 |
|---|---|---|---|---|
| 1.4.1 | 获取草稿箱列表 | `POST /wxa/gettemplatedraftlist` | `WxCompOriginAction.getTemplateDraftList` | ✅ 已迁移 |
| 1.4.2 | 草稿添加到代码模板库 | `POST /wxa/addtotemplate` | `WxCompOriginAction.addToTemplate` | ✅ 已迁移 |
| 1.4.3 | 获取代码模板列表 | `GET /wxa/gettemplatelist` | `WxCompOriginAction.templateList` | ✅ 已迁移 |
| 1.4.4 | 删除代码模板 | `POST /wxa/deletetemplate` | `WxCompOriginAction.deleteTemplate` | ✅ 已迁移 |
| 1.4.5 | 小程序登录 code2session | `GET /sns/component/jscode2session`<br>（带 `component_appid` query） | `WxCompOriginAction.jsCode2Session` | ✅ 已迁移 |

授权方级接口（用 `authorizer_access_token`）：

| # | 能力 | 微信接口 | Java 实现位置 | 状态 |
|---|---|---|---|---|
| 1.4.6 | 上传代码并生成体验版 | `POST /wxa/commit` | `WxUserOrigAction.commitMp` | ✅ 已迁移 |
| 1.4.7 | 获取体验版二维码 | `GET /wxa/get_qrcode` | `WxUserOrigAction.getQrCode` | ✅ 已迁移 |
| 1.4.8 | 提交审核 | `POST /wxa/submit_audit` | `WxUserOrigAction.submitAudit` | ✅ 已迁移 |
| 1.4.9 | 撤回代码审核 | `GET /wxa/undocodeaudit` | `WxUserOrigAction.undoCodeAudit` | ✅ 已迁移 |
| 1.4.10 | 查询指定审核单状态 | `POST /wxa/get_auditstatus` | `WxUserOrigAction.getAuditStatus` | ✅ 已迁移 |
| 1.4.11 | 查询最近一次审核单状态 | `GET /wxa/get_latest_auditstatus` | `WxUserOrigAction.getLatestAuditStatus` | ✅ 已迁移 |
| 1.4.12 | 发布已审核通过的版本 | `POST /wxa/release` | `WxUserOrigAction.release` | ✅ 已迁移 |
| 1.4.13 | 版本回退 / 查历史版本 | `GET /wxa/revertcoderelease` | `WxUserOrigAction.revertCodeRelease` / `getHistoryAppVersion` | ✅ 已迁移 |
| 1.4.14 | 获取用户手机号 | `POST /wxa/business/getuserphonenumber` | `WxUserOrigAction.getUserPhoneNumber` | ✅ 已迁移 |
| 1.4.15 | 获取用户加密密钥 | `POST /wxa/business/getuserencryptkey` | `WxUserOrigAction.getUserEncryptKey` | ✅ 已迁移 |
| 1.4.16 | 设置 / 获取隐私协议 | `POST /cgi-bin/component/setprivacysetting`<br>`POST /cgi-bin/component/getprivacysetting` | `WxUserOrigAction.setPrivacySetting` / `getPrivacySetting` | ✅ 已迁移 |
| 1.4.17 | 修改服务器域名 | `POST /wxa/modify_domain` | `WxUserOrigAction.modifyDomain` | ✅ 已迁移 |
| 1.4.18 | 获取生效的服务器域名 | `POST /wxa/get_effective_domain` | `WxUserOrigAction.getEffectiveDomain` | ✅ 已迁移 |

### 1.5 代公众号运营（P2，多数不迁）

这是老服务代码量最大的一块（约 20 张表），基于服务商能力之上的公众号 CMS。**如果新返利小程序不做公众号，这整块可以直接丢弃。**

| # | 能力 | 微信接口 | 建议 |
|---|---|---|---|
| 1.5.1 | 自定义菜单创建 / 拉取 / 发布 | `POST /cgi-bin/menu/create`<br>`POST /cgi-bin/menu/get` | 按需 |
| 1.5.2 | 用户列表拉取 / 用户信息 / 批量拉取 | `GET /cgi-bin/user/get`<br>`POST /cgi-bin/user/info`<br>`POST /cgi-bin/user/info/batchget` | 按需 |
| 1.5.3 | 素材管理（图片上传、图文素材、批量拉取） | `POST /cgi-bin/media/uploadimg`<br>`POST /cgi-bin/material/add_material`<br>`POST /cgi-bin/material/batchget_material`<br>（前两个是 multipart 上传） | 按需 |
| 1.5.4 | 草稿箱（新增 / 更新 / 删除 / 批量拉取） | `POST /cgi-bin/draft/add`<br>`/update` `/delete` `/batchget` | 按需 |
| 1.5.5 | 模板消息（模板列表、发送） | `GET /cgi-bin/template/get_all_private_template`<br>`POST /cgi-bin/message/template/send` | 按需 |
| 1.5.6 | 自动回复（关注回复 / 关键词回复） | — | **不迁移** |
| 1.5.7 | 关键词匹配策略（Equals / Like / 正则 / **Groovy / BeanShell**） | — | **不迁移**，Go 无对等物 |
| 1.5.8 | 文章模板 + 批量渲染 | — | **不迁移** |
| 1.5.9 | 应用市场（把返利能力包装成"应用"挂到公众号自动回复上） | — | **不迁移**，纯业务 |

**几个从老 SDK 里带出来的坑，重写时注意**：

- `/cgi-bin/template/get_all_private_template` 的响应在老 SDK 里按 `ISO-8859-1` 解码（`responseEncoding="ISO-8859-1"`），说明微信这个接口的响应编码不规范，Go 侧直接按 UTF-8 解会乱码。
- `/wxa/get_qrcode` 返回的是图片二进制而不是 JSON，不能走通用的 JSON 响应解析。
- `/sns/component/jscode2session` 需要额外带 `component_appid` 查询参数。
- `/cgi-bin/media/uploadimg` 和 `/cgi-bin/material/add_material` 是 multipart 上传，走独立的请求构造路径。

### 1.6 网页授权 / 粉丝授权（P2）

| 能力 | 微信接口 | 状态 |
|---|---|---|
| 服务商代公众号网页授权换 token | `GET /sns/oauth2/component/access_token?grant_type=authorization_code` | SDK 有（`FansManagerClient`），**老服务未接入** |

---

## 2. 数据模型

### 2.1 服务商侧应迁移的表

| 表 | 说明 | 单服务商模式下 |
|---|---|---|
| `wx_component_config` | 服务商配置 appid/secret/token/aeskey | **收成单行表** `system_config`，三项密钥加密存储，见 §1.1.1 |
| `wx_component_verify_ticket` | ticket 历史 | 保留（只需最新一条 + 少量历史用于排障） |
| `wx_component_access_token` | 服务商 token | 保留，可只用缓存 + 持久化兜底 |
| `wx_authorizer_info` | 授权方账号信息 | 保留，去掉 `defaultFlag`/`mainFlag`/`mainMp`/`tenantId` |
| `wx_authorizer_info_mp_info` | 授权方小程序扩展信息 | 保留 |
| `wx_authorization_info` | 授权 token（access_token + refresh_token） | 保留 |
| `wx_authorization_info_func_info` | 授权权限集 | 保留 |
| `wx_authorizer_settings` | 授权方设置 | **拆分**，见下 |

### 2.2 需要剥离的耦合

**`wx_authorizer_settings` 混入了返利业务字段**（`WxAuthorizerSettings.java`）：

| 字段 | 归属 |
|---|---|
| `unitId` | 服务商侧（授权方 ID） |
| `enableReplayMessage` | 服务商侧（是否回复消息） |
| `douYinPid` / `elePid` / `taoBaoPid` | **返利业务侧**，不要带进来 |
| `relAuthorizerId` | **返利业务侧**（公众号与小程序的业务关联） |

**另外两处必须切开的耦合**（老服务里服务商代码直接创建了返利用户）：

1. `WxCallbackHelper.preHandle` → `WxLoginService.loginByOpenId` → `getOrCreateCmsCustomer`：收到消息就建 `cms_customer`。
2. `WxCompOriginAction.jsCode2Session` → `WxLoginService.mpLogin`：小程序登录顺带处理邀请码 → 上下级关系。

> **本服务的边界**：`code2session` 只返回 `openid` / `unionid` / `session_key`，用户体系、邀请关系、会话签发全部归下游业务服务。

### 2.3 明确不迁移的表

返利与后台业务：`cms_customer`、`cms_customer_config`、`cms_customer_order`、`cms_customer_wallet`、`cms_cash_order`、`cms_wx_cash_pay_bill`、`ugr_tenant`、`cms_user`、`cms_role`、`cms_role_power`、`cms_user_role_rel`

电商渠道：`taobao_order`、`tao_bao_refund_order`、`ali_ele_order`、`dou_yin_order`、`ztk_mei_tuan_order`、`cms_taobao_pid`、`cms_ele_pid`、`cms_ztk_pid`、`jd_pid_record`、`tb_access_token`、`tb_application_config`、`ztk_taobao_auth`、`cms_tb_user`、`ele_activity_info`、`cms_third_sync_task_progress`

公众号 CMS：`wx_auto_reply*`、`wx_pub_menu`、`wx_material*`、`wx_draft*`、`wx_article_template`、`wx_article_media`、`wx_message*`（9 张）、`wx_message_template`、`wx_template_message_send_request`、`cms_template_message_relation`、`wx_event_handler*`、`wx_new_items_content`、`wx_user`

直连模式：`wx_app_config`、`wx_app_tb_rel`、`wx_access_token`

---

## 3. 对外接口契约

### 3.1 已存在（Java 侧已在调用，协议不能改）

Java 侧 `WxcUtils` / `RedisWxComponentAccessTokenProvider` 已经在调这两个接口，由 `use-wx-component` 开关控制：

```
GET /inner/component-access-token
→ { "code": 0, "msg": "", "data": { "token": "..." } }

GET /inner/authorizer-access-token?appid={authorizerAppid}
→ { "code": 0, "msg": "", "data": { "token": "..." } }
```

`code != 0` 时 Java 侧抛异常，`msg` 会进错误信息。

### 3.2 回调接收（**微信已直推，Java 侧转发已废弃**）

> **[重要] 2026-08-17 确认：微信开放平台的回调 URL 已改成本服务地址，微信直推。**
> 本节以下关于「Java 侧转发」的内容**只作历史记录**，描述的是已经过去的迁移期，
> 不再是当前状态。当前状态是：两条 `/wx` 路由都直接收微信的推送。
>
> 连带结论：
> - 迁移阶段表里 **S6 的「开放平台改回调 URL 到本服务」已完成**
> - `weapp_audit_*` 三个处理器**现在是活的**，代小程序审核状态早已能自动更新；
>   管理端「与微信校准」从「迁移期唯一手段」降级为「回调丢失时的补救」
> - **「Java 侧删转发代码」属老服务仓库（fast-wx-cms），本文档不下结论** ——
>   要在这里标完成，得先确认那边真的删了
> - 授权方业务消息**已经在转发下游**了（本节末尾的 §1.3 / §3.3 那条），
>   见 `superpowers/specs/2026-08-17-authorizer-event-dispatch-design.md`

迁移期内 Java 侧验签通过后，把**原始加密报文**原封不动转投过来（历史形态）：

```
POST /wx/isv/callback?msg_signature=..&signature=..&timestamp=..&nonce=..
Content-Type: text/xml; charset=utf-8

<xml>
  <AppId>服务商appid</AppId>
  <Encrypt>BASE64密文</Encrypt>
</xml>

→ 返回 "success"
```

> **[重要] 必须透传 `msg_signature`（2026-08-15 提出，**Java 侧已满足**，无需再改）**
>
> 落地方式与当初设想的不同：`WxIsvCallbackForwarder.forward(params, body)` 收的是
> `RequestUtils.getRequestParams(request)` ——**整张 `getParameterMap()`，未做任何过滤**，
> 所以微信发来的参数原样全量透传，`msg_signature` 自然在内。Java 自己只读 `signature`
> 不影响转发。**不需要"多取一个参数"那一行改动。**
>
> 微信的两个签名参数**算法不同**：
> - `msg_signature = SHA1(sort(token, timestamp, nonce, encrypt))` —— **覆盖密文**
> - `signature = SHA1(sort(token, timestamp, nonce))` —— **不覆盖密文**
>
> 老服务的 `WxController.isvCallback`（`WxController.java:86,100`）只读了 `signature`，
> 用三元的 `WxUtils.checkSignature` 校验；而它的授权方回调入口（同文件 `162-163` 行）
> 是同时读 `signature` 与 `msg_signature` 的——**证明微信两个参数都发，只是 isv 入口没取**。
>
> 本服务用四元的 `msg_signature` 校验，理由是安全性：三元签名不绑定密文，
> 只验它等于密文未经签名认证。因此转发时**必须把 `msg_signature` 一并透传**。
>
> 本服务在 `msg_signature` 缺失时会**记一条醒目的 Error 日志并拒绝进入管线**（仍返回 `success`
> 以免微信重推），不会静默回退到 `signature`——回退会导致每一条都验签失败，
> 且在日志里伪装成"签名校验失败"，极难定位。

本服务需要：
- 自行用服务商 token 验签（`msg_signature`）、EncodingAESKey 解密、落库
- **校验解出的 `AppId` 与自身配置的服务商 appid 一致，不一致直接忽略**（Java 侧是多服务商表，本服务单服务商，防串数据）
- **给微信回什么有三条出口，不再是「无论处理结果如何都返回 `success`」**（2026-08-17 起）：
  报文已解密、已识别、路由到处理器后**处理器返回错误**时回**空 body** 让微信重推（最多 3 次）；
  下游给了被动回复时回加密 XML 回包；其余一切（验签/解密失败、AppId 不符、幂等命中、
  无处理器、未配下推地址、下推已停用）仍返 `success` —— 那些重推多少次结果都一样。
  完整规则见 `superpowers/specs/2026-08-17-authorizer-event-dispatch-design.md` §6。

这个端点就是**最终形态**——微信已直接推到本服务，本服务一行没改。

> **[已过去] 迁移期内只有服务商全局回调被转发，授权方回调没有。**
> Java 侧的 `WxController.isvAppCallback`（`/isv/app/{appId}/callback.do`）里**没有**调转发器，
> 所以 `/wx/isv/app/:appid/callback` 那条在迁移期收不到任何东西 ——
> 代小程序的审核结果（`weapp_audit_success` / `weapp_audit_fail` / `weapp_audit_delay`）走的正是这条。
>
> **微信改为直推之后这条限制不存在了**：那三个处理器现在真的在收事件，
> 审核状态会自动更新。管理端的「与微信校准」因此降级为「回调丢失时的补救」，
> 不再是迁移期里唯一的手段。

### 3.3 建议后续增加（按迁移顺序）

| 接口 | 替代 Java 侧的 | 优先级 |
|---|---|---|
| `GET /inner/authorizer?appid=` | `WxAuthorizerInfoService.getByUk` | P0 |
| `POST /inner/code2session` | `CompMiniProgramClient.jsCode2Session` | P0 |
| `GET /inner/auth-url?redirect_uri=&auth_type=` | `getAuthorizationUrl` | P1 |
| `POST /inner/auth-callback`（`auth_code` → 落库授权方） | `saveAuthorizationAppConfig` | P1 |
| ~~授权方消息转发（本服务 → 下游业务方 HTTP 回调）~~ **已实现**（2026-08-17，`internal/dispatch`） | `WxCallbackHelper` 分发链 | ✅ |
| 代小程序发布全流程接口（§1.4.6–1.4.18） | `WxUserOrigAction` | P1 |

---

## 4. 单服务商模式的简化点

老服务处处按多服务商 + 多租户设计，本服务可以一次性砍掉这些维度：

| 老服务 | 本服务 |
|---|---|
| `wx_component_config` 多行 + `getDefaultComponent()` | 单行表 `system_config`，一份服务商配置 |
| 所有 token 接口带 `appId` 参数 | `component_access_token` 无参；`authorizer_access_token` 只需授权方 appid |
| `WxClientFactory` 按 appId 缓存 client 实例 | 服务商 client 单例；授权方 client 按授权方 appid 缓存 |
| `tenantId` / `unitId` 双层隔离 + `DsUnit` 数据源路由 | 无租户概念，授权方 appid 即主键 |
| `WxBizMessageCryptWrapper` 每次从库里查配置重建 | **初始化完成后构造一次并常驻**（`internal/bootstrap`）。未初始化时进程照常监听端口，组件为 nil；`/setup` 完成后就地装配，无需重启。多实例下其它实例在下一个 `/inner` 或管理端请求时读库自愈 |

---

## 5. 明确不迁移的部分（留在 Java 直到废弃，或由新返利服务重写）

- **返利业务全部**：客户体系、订单、钱包、提现、返利计算（`RebateMoneyCalculator`）、邀请上下级
- **电商渠道插件**：淘宝（56 个类）、折淘客/美团、抖音、京东、饿了么、好单库
- **微信支付**：只剩转账到零钱（`WxPayService.transferBatchesToOpenId`，提现用），支付回调在老服务里已被注释掉
- **后台管理**：租户注册、子账号、角色权限、登录会话
- **应用市场**：`ApplicationInvoker` + `*RebateHandler` 反射调度
- **定时任务**：订单拉取、提现单处理、模板消息群发、文章渲染

---

## 6. 建议迁移顺序

| 阶段 | 内容 | 完成标志 |
|---|---|---|
| **S0** | Java 侧加回调转发 → 本服务收 ticket、落库 | 本服务能持续收到 ticket |
| **S1** | `component_access_token` 签发 + `/inner/component-access-token` | Java 侧开 `use-wx-component`，token 走本服务 |
| **S2** | 授权方信息落库 + `authorizer_access_token` 刷新 + `/inner/authorizer-access-token` | Java 侧全部 API 调用的 token 都来自本服务 |
| **S3** | 授权链接 + 授权回调（新增授权走本服务） | 新授权账号只在本服务落库 |
| **S4** ✅ | `code2session` + 授权方消息通道（转发给下游） | 新返利小程序登录走本服务 |
| **S5** ✅ | 代小程序发布全流程 | 小程序发版不再依赖 Java |
| **S6** | 开放平台改回调 URL 到本服务 ✅ / **Java 侧删转发（待确认）** | Java 侧服务商代码可整体删除 |

> **S6 只完成了一半**：微信侧的回调 URL 已经指到本服务、微信直推（2026-08-17 确认）。
> 「Java 侧删转发代码」属老服务仓库（fast-wx-cms），要在这里打勾得先确认那边真的删了 ——
> 本文档不替它下结论。

每个阶段的下游切换都应在 Java 侧留一个开关，出问题能立刻切回。
