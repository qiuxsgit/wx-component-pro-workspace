# 后端代码导航 — wx-component-pro-server

> **路径前缀 `wx-component-pro-server/`**（子模块；下表路径均省略该前缀）。接口路径省略 `/api/v1`（应用）或 `/api/admin/v1`（管理）；`/inner`、`/wx` 是顶层组，写全。
> 🔒 需对应的管理端或租户会话（HttpOnly Cookie） · 🌐 公开 · 🔑 内网靠网络隔离 · 📡 非信封响应。
> 分层恒定：每个域 `handler.go`(Gin 收发) → `service.go`(业务) → `repository.go`(纯 SQL+idgen) → `model.go`(结构体)。下表只在偏离此结构时额外注明。

> **当前阶段：S0 + S1 + S2 + S3 完成**（骨架 + 回调管线 + ticket 落库 + 两种令牌签发
> + 授权链路 + 三个授权事件 + 对账 + code2session），**管理端服务端侧（计划 A）完成**
> （初始化向导 + 管理员会话 + `/api/admin/v1` 只读接口），
> **代小程序开发全流程（计划 C 服务端，能力清单 §1.4）完成**
> （模板库 + commit/提审/发布/回退 + 域名与隐私 + 三个代码审核回调处理器 + 管理端写接口）。
> **S4（授权方业务消息转发下游）已完成**（2026-08-17，新域 `internal/dispatch`）——
> 见[能力清单](../capability-inventory.md) §1.3。
> **令牌申请审计已完成**（2026-09-12，新域 `internal/tokenaudit` + `internal/opsapi`，新顶层组 `/ops`）。
> **多租户 P1 基础层已完成**（错误子码、数据表、权限清单与仓储）。
> **多租户 P2** 接入租户侧登录、会话、自助建租户与租户列表。
> **多租户 P3–P5** 覆盖租户成员与权限、授权方归属、模板范围、平台管理和写操作审计。

> **[重要] 服务商四件套不来自环境变量**：`component_appid` / `app_secret` / `token` /
> `encoding_aes_key` 存在 `system_config` 的服务商专用行（后三项 AES-256-GCM 密文），由 `/setup`
> 向导写入。进程可以在**未初始化**状态下正常监听端口，凭据相关的组件由
> `internal/bootstrap` 在初始化完成后（或别的实例完成后、本实例下一个请求时）装配。
> 环境变量里只剩解密主密钥 `CONFIG_ENCRYPTION_KEY`。

## 路由总入口

`internal/router/router.go` → `New(d Deps) *gin.Engine`。中间件顺序固定：`RequestID → Recovery → AccessLog`。

`Deps` 按分组注入 API：

| 字段 | 类型 | 为 nil 时 |
|------|------|----------|
| `Logger` | `*slog.Logger` | 中间件必需，不可为 nil |
| `Registry` | `router.RuntimeRegistry`（接口：`Initialized`/`Ready`/`Pipeline`） | 不注册 `/wx`，且 `/inner` 不挂就绪门 |
| `Inner` | `*innerapi.API` | 不注册 `/inner` |
| `Admin` | `*adminapi.API` | 不注册 `/api/admin/v1` |
| `User` | `*userapi.API` | 不注册 `/api/v1` |
| `Ops` | `*opsapi.API` | 不注册 `/ops`。**main 只在 `OPS_TOKEN` 配了值时才构造它**——没配密钥就让路由压根不存在，比「没配就放行」安全、比「没配就 500」诚实 |

| 分组 | 信封 | 用途 |
|------|------|------|
| `/health` 🌐 | 真实 HTTP 状态码（豁免恒 200） | 探活 |
| `/wx` 📡 | 无信封，**三条出口**（`success` / 空 body 重推 / 加密回包），见下 | 微信回调推送 |
| `/api/admin/v1` | 标准信封 `code:200` | 管理端，已实现，见下 |
| `/api/v1` | 标准信封 `code:200` | 租户侧账号与租户入口 |
| `/inner` 🔑 | **`{code:0,msg,data}` 兼容契约** | 已实现，见下 |
| `/ops` | 标准信封 `code:200` | 运维接口，靠 `X-Ops-Token` 共享密钥头鉴权，见下 |
| `/api/v1/mcp` | Streamable HTTP / JSON-RPC | 工作空间个人令牌，`cmd/server/main.go` 注入 `settings.ProjectMCPOrigin` 和 `projectmcp.Services`。来源留空跟随工作台。按令牌动作、本人权限、项目分配及微信账号授权交集注册工具，包含项目、工作空间、小程序和公众号。 |
| `/mcp` | Streamable HTTP / JSON-RPC | 独立平台令牌，按 `settings.PlatformBaseURL` 校验 Host 和 Origin。`internal/mcp/{server,permissions}.go` 逐请求仅注册有效权限的工具，覆盖 AI 配置、只读诊断和需确认的维护操作。功能按字符串权限键匹配，旧令牌迁移后保留原工具集合。 |

## 微信回调（前缀 `/wx`）

| | METHOD | 路径 | Handler | 说明 |
|--|--------|------|---------|------|
|📡| POST | /wx/isv/callback | `callback.NewGinHandler(Registry.Pipeline, SourceComponent, log)` | 服务商全局：ticket 推送、授权事件 |
|📡| POST | /wx/isv/app/:appid/callback | `callback.NewGinHandler(Registry.Pipeline, SourceAuthorizer, log)` | 授权方消息与事件。全网发布专用号优先由 `internal/callback/releasecheck.go` 处理。**代码审核结果**（`weapp_audit_success`/`fail`/`delay`）和**公众号发布及群发结果**（`PUBLISHJOBFINISH`、`MASSSENDJOBFINISH`）在此处理，之后也转发下游；可回复消息由 `internal/oaclient.Delivery` 请求 OA 匹配，未命中走 `internal/dispatch`|

**首参是「取管线的函数」而非管线本身**：路由无条件注册，管线在**请求时**才解析——
进程可能在未初始化状态下就已经监听端口了，那时管线还不存在。
取到 nil 时记一条 Error 并丢弃该次回调，**仍返明文 `success`**：返别的只会让微信持续重推，
而没有 `EncodingAESKey` 时重推多少次都解不开。

**`/wx` 应答**由 `Pipeline.Process` 返回的 `callback.Result` 决定。

| 情形 | 给微信 | 流水状态 |
|------|--------|---------|
| 报文已解密、已识别、路由到了处理器，**处理器返回错误**（含下推转发失败） | **空 body** → 微信 5 秒后重推（最多 3 次） | `2 failed` + 错误原文 |
| 落库本身失败（DB 抖动） | **空 body** | 无行 |
| 专用号客服消息检测 | 公众号正常空响应（`EmptyAck`），小程序回 `success`，重复投递沿用相同应答 | 首次投递在应答后异步发送，完成后由 `0 received` 更新为成功或失败 |
| 本地或下游给了被动回复 | 加密 XML 回包（`Encrypt`/`MsgSignature`/`TimeStamp`/`Nonce`，用请求里的 timestamp/nonce，密文里的 appid 是**服务商 appid**） | `1 succeeded` |
| 缺 `msg_signature` / 未初始化 / 验签/解密/解析失败 / AppId 不符 / 普通消息幂等命中 | 明文 `success` | 不落库 |
| 无处理器 / 未配下推地址 / 下推已停用 | 明文 `success` | `3 skipped` + **决策理由** |

最后两行的共同点是**重推多少次结果都一样**。「未配置下推地址」归入不重推那一组是刻意的：
地址不会在微信 20 秒的重推窗口里被人配上，它的补救是 `status=3` 让管理端筛得出来，配好之后用回放补。

**[重要] `/wx` 的管线解析不自愈**（`bootstrap/providers.go` 的 `Pipeline()` 只读原子指针、**不读库**，
与 `/inner` 就绪门用的 `Ready()` 刻意不同）。多实例部署下的后果：实例 A 完成 `/setup` 后，
实例 B 在收到第一个 `/inner`（或管理端）请求触发装配**之前**，会静默丢弃打到自己身上的授权回调。
ticket 每 10 分钟一推可自然补齐，**授权事件不会**。**窗口不是自动有界的**：下游接入之前根本没有 `/inner` 流量替你触发装配 ——
**上线时必须逐台绕开负载均衡直接打一次 `/inner`**（见 `../ACCEPTANCE.md` 上线步骤）。单实例部署无影响。让 `Pipeline()` 读库的代价是每条回调都可能
多一次单行表查询，且这条路径不能阻塞——所以选了不自愈。

**[重要] 只认 `msg_signature`，不回退 `signature`**（`callback/handler.go`）：两者算法不同，
`msg_signature` 四元覆盖密文、`signature` 三元不覆盖。缺失时记 Error 并拒绝进管线，仍返 `success`
（缺参数重推多少次都还是缺）。微信直推时它一定在。

## 内网接口（前缀 `/inner`，无鉴权靠网络隔离）

| | METHOD | 路径 | 说明 |
|--|--------|------|------|
|🔑| GET | /inner/component-access-token | 服务商令牌。下游业务服务的契约，不可改 |
|🔑| GET | /inner/authorizer-access-token?appid= | 授权方令牌。appid 需过 `^[A-Za-z0-9_-]{1,32}$` 校验 |
|🔑| GET | /inner/auth-url?redirect_uri=&auth_type=&kind= | 授权页链接。`kind` 只认小写 `pc`/`mobile`；先取预授权码再拼 URL |
|🔑| POST | /inner/auth-callback | body `{auth_code}` → `data.appid`。授权码换授权信息并落库 |
|🔑| GET | /inner/authorizer?appid= | 授权方账号信息。**逐字段显式构造，绝不返回任何 token** |
|🔑| POST | /inner/code2session | body `{appid, js_code}` → `{openid, unionid, session_key}` |
|🔑| POST | /inner/mp/user-phone | body `{appid, code}` → `{phone_number, pure_phone_number, country_code, watermark}` |
|🔑| POST | /inner/mp/user-encrypt-key | body `{appid, openid, signature, sig_method?}` → `{key_info_list}` |

信封 `{code:0,msg,data}`。错误码：1001 ticket 未就绪 / 1002 授权方需重新授权 /
1003 微信接口失败（msg 带 errcode+errmsg）/ 1004 参数错误 / **1005 系统未初始化**。
**上游错误原文不回传**，只记服务端日志——只有 `wxopen.APIError`（仅含 errcode+errmsg，无凭据）
才外传，其它错误可能带内部细节。

**就绪门 `middleware.RequireInitialized(Registry, logger)` 挂在整组最前**，未初始化时短路成 1005，
八个 handler 都不必各自处理这件事（散开写只会让八处慢慢漂移）。
它调的是 `Registry.Ready(ctx)` 而非 `Initialized()`——**前者会读库自愈**，
所以别的实例完成 `/setup` 后，本实例无需重启就能恢复服务。

**[重要] 只有 `bootstrap.ErrNotInitialized` 才回 1005**。`Ready` 还可能返回读库失败、
或主密钥解不开密文导致的装配失败——这些回 **1003** 并记 Error 日志（含 `request_id`）。
把它们一律说成「系统尚未初始化」且不记日志，会让「某台主密钥配错」变成
对下游永远 1005、服务端零线索的故障。

**[重要] `/inner/authorizer` 绝不能返回 token**：它是账号信息接口，返回 token 等于开一条绕过
令牌管理的旁路（调用方会缓存住，本服务的刷新机制管不到）。响应体**逐字段显式构造**而非序列化
`*authorizer.Profile`——将来给 Profile 加 token 字段时，直接序列化会静默泄露。

**`/inner/auth-url` 的错误码分流**：`ErrTicketNotReady` 只可能来自第一步（取预授权码依赖服务商令牌），
在那里拦成 1001；第二步 `BuildAuthURL` 是纯字符串构建碰不到微信，失败一律 1003。

**`/inner/code2session` 刻意没有 1002 分支**：`internal/innerapi/handler.go` 换码前尽力读取绑定快照，微信成功后按原版本积累非空映射。快照或保存失败不阻断登录，非法 appid 在微信侧失败成 1003。
`session_key` 是**正当返回值**（调用方要用它解密用户数据），但与 `js_code` 一样**绝不进日志**。

## 管理端接口（前缀 `/api/admin/v1`）

标准信封 `code:200`，与 `/inner` 的 `code:0` **刻意不同**。实现在 `internal/adminapi/`，
路由挂载在 `api.go` 的 `Register`，分三段挂、鉴权要求各不相同。

| | METHOD | 路径 | 鉴权 | 说明 |
|--|--------|------|------|------|
|🌐| GET | /setup/status | 无 | `{initialized}`。**已初始化后仍要能回话**——前端靠它决定跳 `/setup` 还是跳登录页 |
|🌐| POST | /setup/unlock | 无（凭初始 token） | body `{token}`。校验通过下发 setup 会话 Cookie（15 分钟） |
|🌐| POST | /setup/complete | setup 会话 Cookie | body `{username,password,component_appid,app_secret,token,encoding_aes_key,wechat_callback_origin?}`。校验凭据后，同一事务插入配置并创建所有者。非空微信回调根地址由 `platformsetting.NormalizeWeChatCallbackOrigin` 校验，在 `setup.Repository.Initialize` 内一并保存。恢复时只接受现任所有者用户名。提交后就地装配。密码 **6–72 字节**，越界回 400 |
|🌐| POST | /auth/login | 无 | body `{username,password}`，成功下发管理员会话 Cookie（7 天，滑动续期），返回 `{username,role}` |
|🔒| POST | /auth/logout | 管理员会话 | 服务端销毁会话 + 清 Cookie |
|🔒| GET | /auth/me | 管理员会话 | `{username,role}`，角色由当前数据库账号读取 |
|🔒| GET / POST | /admin-users | 所有者会话 | 管理员摘要含 `role`。新建 `{username,password}` 固定创建管理员 |
|🔒| PATCH | /admin-users/:id | 所有者会话 | 提交 `{status}` 或 `{password}`。停用所有者返回 `40908`。管理员访问账号管理接口返回 `40301` |
|🔒| GET / POST | /tenants | 管理员会话 | 分页以 `q` 搜索租户名或所有者手机号，按 `status` 筛选。平台代建提交 `{name,owner_phone}`，不占自助创建额度。响应的所有者手机号脱敏 |
|🔒| GET / POST | /tenants/:tid/mini-program-registration-sources、/tenants/:tid/mini-program-registrations | 管理员会话 | `internal/adminapi/mp_registration.go` 的 `RegistrationHTTP` 与工作台共用。GET 来源、列表、`/:attempt_id`，POST 发起、`/:attempt_id/{refresh,resume,cancel}`，仅平台 POST `/:attempt_id/resolve` 核实直注册未知结果 |
|🔒| GET / PATCH | /tenants/:tid | 管理员会话 | 租户详情含 `developer_mode`、成员、授权方和两类角色权限，所有者和成员手机号脱敏。修改 `{status}` 在停用和启用之间切换 |
|🔒| PUT | /tenants/:tid/developer-mode | 管理员会话 | `internal/adminapi/platform_tenants.go` 接收布尔字段 `developer_mode`，由 `tenant.Repository.SetDeveloperMode` 修改工作空间开关 |
|🔒| GET | /accounts | 管理员会话 | 客户账号分页，`phone` 按手机号前缀筛选。响应含 `nickname` 和脱敏 `phone` |
|🔒| POST | /accounts/:id/phone | 管理员会话 | `revealAccountPhone` 同步写入 `platform.account.phone.view` 审计后返回 `{phone}`，成功响应禁止缓存 |
|🔒| PATCH | /accounts/:id | 管理员会话 | 修改 `{status}` 或 `{tenant_quota}`，`tenant_quota: null` 恢复平台默认值 |
|🔒| GET / PUT | /platform/settings | 管理员会话 | 兼容接口，读取或整组更新两个额度 KV |
|🔒| GET / PATCH | /platform/system-settings · /platform/system-settings/:key | 管理员会话 | 列出设置，逐项保存值和备注。读写均排除旧 GFS 配置 |
|🔒| GET / PUT | /platform/file-storage | 管理员会话 | `internal/adminapi/file_storage.go` 读写唯一生效的存储配置，Secret 不回显 |
|🔒| POST | /platform/file-storage/test | 管理员会话 | 用待保存配置申请测试表单或核验测试上传，返回公网预览地址与服务商内网检查结果 |
|🔒| GET / POST | /platform/ai-providers | 平台所有者或管理员 | 列出或创建提供商。密钥只返回配置状态，接口地址只在提供商管理响应中出现。 |
|🔒| PUT / DELETE | /platform/ai-providers/:id | 同上 | 编辑提供商或删除未被 Agent、计费记录引用的提供商。 |
|🔒| GET | /platform/ai-providers/:id/models | 同上 | 由服务端代理 `/models`，只返回上游模型 ID 与显示名。 |
|🔒| GET / POST | /platform/ai-agents | 同上 | 列出预设角色和 Agent，新增默认停用。保存提供商、模型及四类配置引用。 |
|🔒| PUT / DELETE | /platform/ai-agents/:id · PUT /platform/ai-agents/:id/status | 同上 | 更新、删除停用 Agent；启停提交 `expected_active_id`，同角色原子替换。 |
|🔒| GET / POST / PUT / DELETE | /platform/ai-assets/:kind · /platform/ai-assets/:kind/:id | 同上 | 维护人设、工作内容、规则、技能及公共指令、输出约定、工具说明、场景补充。后四类固定名称，仅可编辑正文。 |
|🔒| GET / POST | /platform/mcp-tokens | 平台所有者或管理员 | `internal/adminapi/mcp_tokens.go` 列出令牌和 `permission_options`。选项含 `key` 和 `requires`，签发传 `permissions` 字符串数组，明文只返回一次。 |
|🔒| PUT | /platform/mcp-tokens/:id | 同上 | `updateMCPToken` 提交 `ver` 和 `permissions` 字符串数组修改有效令牌授权，冲突回 `40921`。 |
|🔒| GET / POST | /platform/mcp-tokens/confirmations/:confirmation | 当前有效的令牌签发人 | `internal/adminapi/mcp_approval.go` 的 `mcpApproval` 展示目标和影响，确认时重读令牌和目标快照，校验版本并一次性消费。 |
|🔒| POST | /platform/mcp-tokens/:id/revoke | 同上 | 提交 `ver` 吊销令牌，版本不匹配回 `40921`；不返回明文。 |
|🔒| GET / PUT | /platform/ai-model-prices/billing | 同上 | 按提供商和上游型号更新加价倍率，保持数字计费 ID。 |
|🔒| GET / POST | /platform/ai-model-prices | 平台所有者或管理员 | 查询或新增定价版本。以模型配置 ID 归属，支持旧默认档和时段档、在线文本和两种图片计价模式。|
|🔒| PUT / DELETE | /platform/ai-model-prices/:id | 平台所有者或管理员 | 修改或删除版本，写操作入审计。管理端按字符串传递 ID，迁移基准版本使用负 ID。|
|🔒| GET / PUT | /platform/ai-model-prices/image-model | 平台所有者或管理员 | 为封面和正文绑定一个有适配器、有效连接和图片价格的全局模型，写入时入审计。 |
|🔒| GET / PUT | /platform/ai-credit-settings | 平台所有者或管理员 | 读取并保存计费开关和正数点值，开启前校验生效 Agent 的文本模型定价。旧客户端可只保存点值。 |
|🔒| GET | /platform/ai-model-access · /platform/ai-model-access/:id | 平台所有者或管理员 | 按时间、工作空间、用户、型号、访问状态及运行或请求编号分页。详情单独解密请求、回复、地址和错误。 |
|🔒| GET | /platform/ai-usage · /platform/ai-usage/:id · /platform/ai-usage/options | 平台所有者或管理员 | 查询逐轮模型调用、分类用量与来源、人民币成本、归属、关联结算及筛选项。 |
|🔒| GET | /platform/ai-usage/analysis | 平台所有者或管理员 | 按北京时间汇总每日成本，按 Agent、工作空间或用户分组，实扣点数按整次运行去重。 |
|🔒| GET / POST | /tenants/:tid/ai-credits · /tenants/:tid/ai-credits/adjustments | 平台所有者或管理员 | 读取工作空间额度和分页记录，幂等发放或调减，调整前以工作空间为范围。 |
|🔒| POST | /tenants/:tid/ai-credits/:id/reconcile | 平台所有者或管理员 | 按原价格快照事务结算。图片提交 usage 中的 image_usage 及可选 service_tier，明确无费用用 release=true 且不传 usage，均须填写 reason。 |
|🔒| 原方法 | /platform/ai-agent/prompts* · /platform/ai-agent/model · /platform/ai-models* | 平台所有者或管理员 | 旧入口返回升级提示 `40920`。 |
|🔒| GET / PUT | /platform/public-site | 管理员会话 | 品牌、工作台地址、公众号、ICP 和公安备案信息。按字段更新，备案校验合并后的编号、HTTPS 链接和公安图标，空文件 ID 清除对应图片 |
|🔒| POST | /platform/public-site/upload-token · /platform/public-site/upload-confirm | 管理员会话 | 直传表单及回执确认。用途 `icon`、`wechat_qrcode`、`police_icon`、`case_screenshot`、`case_qrcode`。平台图标仅 PNG，其他支持 PNG/JPEG，案例截图另支持 WebP |
|🔒| GET / POST | /platform/public-site/cases | 管理员会话 | `internal/adminapi/public_site_cases.go` 的 `listPublicCases`、`savePublicCase`，查询全部案例或创建下架案例 |
|🔒| PUT | /platform/public-site/cases/:id | 管理员会话 | `savePublicCase` 编辑资料和有序截图，原图只能复用同案例同用途的文件 |
|🔒| PUT | /platform/public-site/cases/:id/published | 管理员会话 | `publishPublicCase` 按 `published` 上下架 |
|🔒| PUT | /platform/public-site/cases/order | 管理员会话 | `orderPublicCases` 用完整 `ids` 序列保存展示顺序 |
|🔒| GET / PUT | /platform/sms-providers | 管理员会话 | 读取脱敏供应商状态或整组保存启用顺序、凭据、签名和模板 |
|🔒| GET | /authorizers | 管理员会话 | 授权方摘要含 `tenant_id`、`tenant_name`，支持按 `tenant_id` 筛选，`none` 查询未归属 |
|🔒| GET | /authorizers/:appid | 管理员会话 | 授权方详情。`appid` 过 `^[A-Za-z0-9_-]{1,32}$` |
|🔒| GET | /authorizers/:appid/funcinfo | 管理员会话 | `{appid, func_ids}`，`func_ids` 为空时给 `[]` 不给 `null` |
|🔒| PUT | /authorizers/:appid/ownership | 管理员会话 | `{tenant_id}` 强制迁移，显式 `null` 解除归属。原租户的分配与下推配置随迁移清理 |
|🔒| POST | /authorizers/:appid/token/refresh | 管理员会话 | **人工作废该授权方令牌并立即重新取号**，只回 `{expires_at}`。见下 |
|🔒| GET | /authorizers/:appid/endpoint | 管理员会话 | 事件下推配置。**未配置返 `data: null` 而非 404**（「还没配」是前端要正常渲染的页面状态）；`secret_masked` 恒为掩码 |
|🔒| PUT | /authorizers/:appid/endpoint | 管理员会话 | body `{url, enabled?, allow_private?}`，`enabled` 省略即启用。已有公网限制的配置如需转发到内网须显式传 `allow_private: true`。首次创建时返回一次明文 `secret` |
|🔒| POST | /authorizers/:appid/endpoint/secret | 管理员会话 | 重置签名密钥，明文返回一次。POST 而非 PUT：每次调用都换一把新钥匙，不幂等 |
|🔒| DELETE | /authorizers/:appid/endpoint | 管理员会话 | 删除配置。**不是**停用——停用改 `enabled`，删会连带删掉密钥 |
|🔒| GET | /platform/dashboard | 管理员会话 | 读取平台总量、有效授权账号构成及北京时间每日新增，`days` 为 7 或 30，默认 30。 |
|🔒| GET | /platform/status | 管理员会话 | 顶栏轮询的服务商健康信号。鉴权时不延长会话。 |
|🔒| GET | /platform/callback-events | 管理员会话 | 回调流水分页，`info_type`/`authorizer_appid`/`status`(**0/1/2/3**) 过滤，`limit` 默认 50 上限 200 |
|🔒| GET | /platform/callback-events/:id | 管理员会话 | 单条流水，**含 `payload`** |
|🔒| POST | /platform/callback-events/:id/replay | 管理员会话 | 从密文重放一条流水。使用该行的 `authorizer_appid`、`source` 和去重用的 `id`。重放操作按当前授权方归属记审计。专用测试号返回 `callback.ErrReleaseCheckReplay`，`internal/adminapi/platform.go` 保留原流水结果 |
|🔒| POST | /platform/component-token/refresh | 管理员会话 | **人工作废服务商令牌并立即重新取号**，只回 `{expires_at}`。见下 |
|🔒| GET | /token-audit | 管理员会话 | 令牌申请审计流水分页。`caller`/`target_appid`/`token_kind`/`action`/`result`(**只收 `ok`/`failed`**)/`start`/`end` 过滤。**`start`/`end` 有默认值（最近 24 小时），不传不等于查全表**——与 `/platform/callback-events` 刻意不一致，那张表量级小两三个数量级，本表无时间下界的 offset 深翻页就是全表扫。响应回显生效的 `start`/`end` |
|🔒| POST | /platform/reconcile | 管理员会话 | 授权方对账**并补齐账号信息**。三组结论分开出参，标签文案与 `admin-cli sync-authorizers` 同源（`internal/reconcile`）；另出 `backfill`（已刷新/失败逐条带原因/跳过）。**本端点会写库**——两侧都有的账号逐个拉 `api_get_authorizer_info` 覆盖成最新（含权限集与原文快照）。CLI 那条仍是只读，两条入口刻意不同 |
|🔒| GET | /platform/drafts | 管理员会话 | 草稿箱列表（服务商级） |
|🔒| GET+POST | /platform/domains/:kind | 管理员会话 | 服务商 `server`、`business` 的测试版和全网版。新增、移除、覆盖必须指定 `include_published`，覆盖另传 `expected` |
|🔒| GET | /platform/domains/business/confirm-file | 管理员会话 | 业务域名校验文件原名和内容，不缓存 |
|🔒| POST | /platform/domains/publish | 管理员会话 | 提交两类完整快照，校验后依次发布有差异的类别。分别返回 `status`、`snapshot`、`message`，调用方须检查逐类结果 |
|🔒| GET+POST | /platform/templates | 管理员会话 | 列表附 `project`（未归项目为 null）。加入提交草稿 ID、上传时间、微信类型和项目 ID，返回已归属或待确认 |
|🔒| GET+POST | /platform/template-projects | 管理员会话 | 项目、开发来源 `source_appids`、通用或专用范围、已分配租户和模板数 |
|🔒| PUT | /platform/template-projects/:id/visibility | 管理员会话 | 替换项目范围及租户分配。可同时传 `source_appids`，省略保留，空数组清空 |
|🔒| PUT | /platform/templates/:id/project | 管理员会话 | 设置既有模板所属项目，提交项目 ID 和微信类型 |
|🔒| GET | /platform/template-imports | 管理员会话 | 待确认入库记录及原选项目 |
|🔒| POST | /platform/template-imports/:id/resolve | 管理员会话 | 重查微信列表，或明确选择候选模板并确认归属 |
|🔒| DELETE | /platform/template-imports/:id | 管理员会话 | 重查后结束微信未确认且无候选的入库记录 |
|🔒| DELETE | /platform/templates/:id | 管理员会话 | 拦截待确认版本；删除微信模板后清理本地归属和已完成入库记录 |
|🔒| GET | /authorizers/:appid/{subscribe-messages,subscription-notices}/{categories,public-templates,keywords} | 管理员会话 | 两种订阅的类目、公共模板和关键词。所有通知路由带查询参数 `tenant_id`，校验当前账号绑定 |
|🔒| GET | /authorizers/:appid/{subscribe-messages,subscription-notices,template-messages}/templates | 管理员会话 | 微信私有模板列表 |
|🔒| GET | /authorizers/:appid/{subscription-notices,template-messages}/targets | 管理员会话 | 服务号可跳转的同空间小程序和归属版本 |
|🔒| POST | /authorizers/:appid/{subscribe-messages,subscription-notices,template-messages}/{templates,templates/delete,test-send} | 管理员会话 | 选用、删除、单人测试。通道由路由指定 |
|🔒| GET | /authorizers/:appid/slots | 管理员会话 | **四个并行区域** `{trial,auditing,approved,released}`，任一为 null 即该格为空 |
|🔒| GET | /authorizers/:appid/versions | 管理员会话 | 版本流水分页 |
|🔒| GET | /authorizers/:appid/audits | 管理员会话 | 只列提审过的行（`audit_id <> 0`） |
|🔒| GET | /authorizers/:appid/versions/:id/audits/:audit_id/screenshots | 管理员会话 | `internal/adminapi/mp_screenshots.go` 的 `mpScreenshots` 返回逐图状态及已就绪图片的短期预览、下载地址。`/slots`、`/versions`、`/audits` 增加可见数量 `audit_screenshot_count` |
|🔒| POST | /authorizers/:appid/versions/:id/audits/:audit_id/screenshots/{ensure,:position/retry} | 管理员会话 | `screenshotRoutes`，补建缺失存档任务、按从 1 开始的序号重试单张失败图片，JSON `{}` |
|🔒| POST | /authorizers/:appid/commit | 管理员会话 | 上传代码生成体验版，body `{template_id,user_version,user_desc,ext_json}` |
|📡🔒| GET | /authorizers/:appid/qrcode | 管理员会话 | 体验版二维码**图片二进制**。**失败时仍回标准信封**，前端按 Content-Type 分辨 |
|🔒| POST+DELETE | /authorizers/:appid/audit | 管理员会话 | 提交审核 / 撤回审核。提审支持 `auto_release`，开启时须传体验版 `version_id` |
|🔒| PUT | /authorizers/:appid/versions/:id/auto-release | 管理员会话 | `mpSetAutoRelease` 按版本记录和审核单号更新在审开关，body `{audit_id,auto_release}` |
|🔒| POST | /authorizers/:appid/release | 管理员会话 | 发布审核通过的版本，body `{version_id,audit_id}`。仅微信最新审核单一致且明确通过时执行，`pkg/wxopen/wxadev.go` 校验审核状态与发布回执 |
|🔒| GET | /authorizers/:appid/history-versions | 管理员会话 | 微信侧可回退的历史版本 |
|🔒| POST | /authorizers/:appid/revert | 管理员会话 | 回退线上版，body `{app_version}`（空=退回上一个） |
|🔒| GET / POST | /authorizers/:appid/oa/basic-info | 管理员会话 | GET 读取公众号、服务号资料，POST 子路径 `/avatar`（file）或 `/signature`（signature）修改头像或简介。两端共用 `internal/adminapi/oa_profile.go` 的 `oaProfile` |
|🔒| GET | /authorizers/:appid/basic-info、/basic-info/search | 管理员会话 | `internal/adminapi/mp_profile.go` 的 `mpSettingsRoutes`、`mpProfile`。分别查询资料、最近改名审核结果和微信搜索状态 |
|🔒| POST | /authorizers/:appid/basic-info/{check-name,name,avatar,signature,search} | 管理员会话 | 名称检测、设置名称、头像、简介与微信搜索。改名和头像使用 multipart，其余使用 JSON |
|🔒| GET / POST / DELETE | /authorizers/:appid/filing | 管理员会话 | `internal/adminapi/mp_filing.go` 的 `registerFiling`、`filingRoutes`。GET 根路径、`/options?key=`、`/applications/:id`，POST `/refresh`、`/draft`、`/actions`、`/upload-token`、`/upload-confirm`，DELETE `/draft/:id?revision=`。所有账号办理请求附带页面 `tenant_id`，首建草稿提交概览返回的 `ownership`。平台核实未知结果用 resolve |
|🔒| GET / POST | /tenants/:tid/filing-materials | 管理员会话 | GET 列表及 `/:id`，POST 新增资料、`/upload-token`、`/upload-confirm`。平台不注册原件删除 |
|🔒| GET | /authorizers/:appid/categories、/categories/options、/categories/audit | 管理员会话 | `internal/adminapi/mp_category.go` 的 `categoryRoutes`、`mpCategories`。已设类目和额度、主体可选类目及资质组、代码提审可选类目 |
|🔒| POST | /authorizers/:appid/categories/{file,add,modify,delete} | 管理员会话 | `mpCategoryWrite`、`uploadCategoryFile`。上传资质图片、添加类目、补件与删除 |
|🔒| GET+POST | /authorizers/:appid/domain | 管理员会话 | 服务器域名。GET 分别回 `configured` 和微信 `effective_domain`，POST 覆盖时保留 UDP/TCP 域名 |
|🔒| GET+POST | /authorizers/:appid/business-domain | 管理员会话 | 小程序业务域名。分别读取第三方配置和生效列表，按 `add` 或 `delete` 批量修改 |
|🔒| GET | /authorizers/:appid/privacy | 管理员会话 | `privacy_ver=1` 查现网版，`privacy_ver=2` 或省略查开发版。返回配置和标准类型 `privacy_desc` |
|🔒| POST | /authorizers/:appid/privacy | 管理员会话 | 保存并回读开发版。保留 SDK 声明，`setting_list: null` 时沿用现有条目 |
|🔒| POST | /authorizers/:appid/privacy/file | 管理员会话 | `mpUploadPrivacyFile` 接收 multipart `file`，转微信 `UploadPrivacyFile`，返回 `ext_file_media_id` |
|🔒| POST | /authorizers/:appid/sync | 管理员会话 | 与微信校准审核状态（回调丢失时的补救） |

> 这里的 🔒 是**会话 Cookie**（`wxcp_admin_session`），不是 Bearer。
> `id` 一律以**字符串**出参：`BIGINT` 超出 JS 安全整数范围。

**[重要] 🔒 分组前面还有一道就绪门，排在会话门之前**（`api.go` 的 `requireInitialized`）：

| 状态 | 响应 |
|------|------|
| 未初始化 | **403** + msg「系统尚未初始化，请先完成初始化」 |
| 就绪检查失败但不是未初始化（读库失败、主密钥解不开密文） | **500**，走 `httpx.Fail` 记真实 err |
| 已就绪、无有效会话 | 401（会话门） |

顺序不能反：未初始化时库里根本没有管理员账号，会话门先判会得到 401「未登录」，
前端据此跳去一个**永远登不进去**的登录页。`40304` 是前端据以跳 `/setup` 向导的信号
（设计 §5.1 / §11：401 跳登录、403 跳 setup）。
门走 `Registry.Ready(ctx)`（**读库自愈**）而非 `Initialized()`，否则多实例下先启动那台会一直锁死在 403。
**`/setup/*` 与 `/auth/login` 刻意不挂这道门**：前者正是未初始化时唯一该活着的入口，
后者维持既有的 401 行为。

**[重要] 铁律：任何端点都不返回 token，也不返回服务商三项密钥——连掩码都不返回。**
响应体**逐字段显式构造**，禁止直接序列化内部结构体：将来给 `authorizer.Profile` 之类加
token 字段时，直接序列化会静默泄露。同理 `authorizers/:appid` 刻意不出 `raw_info`——
那是微信 `api_get_authorizer_info` 的原文快照，里头带两种 authorizer token。
`platform/status` 只回「有没有 / 什么时候 / 还剩多久」：运维要判断的是通不通，不是值对不对。

**[重要] 两个 `token/refresh` 端点的作废必须是持久的，顺序不可颠倒**（`internal/adminapi/tokens.go`
→ `token.Refresher.ForceRefresh`）：**先清持久化兜底（DB），再删缓存键，最后同步取号**。
`Refresher.Invalidate` 只删共享缓存键 + 置**进程内**的 `storeInvalidated`，40001 自愈够用，
但人工作废不够：多实例下别的实例并不知道 Store 不可信，会从 `component_secret` /
`authorizer_token` 把那个已失效的旧值读回来再写进缓存。顺序反过来（先删缓存）还会留下
「缓存空、库里脏」的空窗。按这个顺序则任何观察到缓存为空的实例必然也观察到库为空。
清库失败即整趟中止且**不删缓存**；取号失败则库保持已清空（旧值不许复活），
代价是这段时间没有可用令牌——走到这个端点的前提本就是它已经不能用了。
错误分流在 `tokenFail`（形状对齐 `mpFail`）：ticket 未就绪 / 缺 `refresh_token` → 409、
微信明确拒绝 → 400 带 errcode、其余 → 500 走 `httpx.Fail`。

**setup 组在已初始化后整组 404**（`unlock` 与 `complete` 都会 gone 掉），唯独 `status` 例外——见上表。
`complete` **必须验 setup 会话**，只验初始 token 不验会话等于让它变成一个可被任意来源调用的初始化接口。

**`/platform/callback-events/:id` 是 `payload` 唯一的出口**：它按设计存全量解密内容（含 ticket 等凭据），
排障与审计需要看到原文，前提是调用方已过管理员会话鉴权。**列表接口刻意不带它**
（`callback.listColumns` 不含 `payload` 与 `raw_encrypted`）——列表一次拉几十行，
每行都拖着凭据穿过序列化、日志、浏览器内存，风险与收益不成比例。

**重放对 `authorized`/`updateauthorized` 大概率失败**：它们携带的 `authorization_code` 只有约 10 分钟有效期。
重放对 `unauthorized` 与 `component_verify_ticket` 才真正有用。重放结果（成功/失败原文）会写回
该行的 `process_status`/`process_error`，否则界面上看不出这次重放做了什么。
未初始化时重放返 409（**加了 auth 分组就绪门之后这一支实际到不了 handler：整组先回 403**，
保留是为了防「门开着但组件没了」的竞态）；**读库/主密钥类故障返 500 并记日志**，两者刻意不混——
一律映射成 409 会让真实故障零线索。

**`platform/status` 的 `initialized` 会自愈**：handler 本身走无副作用的 `Registry.Initialized()`，
但整个 auth 分组前面有一道走 `Registry.Ready(ctx)`（读库自愈）的就绪门，请求进到 handler 之前
装配已经完成，所以它不会再报出「本机还没装配」这种假阴性。handler 内不再重复触发读库是刻意的。
（加就绪门之前它确实是唯一不自愈的端点，旧文档那条说明已作废。）

**登录失败限速与已接受的时序侧信道**（`adminapi/auth.go`）：

- 失败按 **(用户名, 来源 IP) 限速 10 次 / 5 分钟**，触发返 **429**（文案与 401 刻意不同：
  限速是「你这个 IP 对这个用户名试太多次」，与账号真伪无关）。
- **缓存故障时放行而非拒绝**：不能因为 Redis 抖动就把管理员锁在自己的后台外面。
  与回调管线「Redis 幂等写失败则降级由 DB 唯一键兜底」是同一条取舍原则。
- 「用户不存在」与「密码错误」共用同一文案与同一 401（区分开等于免费送一个用户名枚举接口），
  但**时序仍可区分**：前者直接返回，后者要跑 bcrypt cost 12（约 200-300ms）。
  这是**已知且已接受**的取舍，不是疏漏——拉平耗时的标准修法会把这个**未鉴权**端点变成
  250ms/请求的 CPU 消耗点。理由与**重新评估的触发条件**（管理端对公网开放、或引入多账号）
  写在 `internal/adminapi/auth.go` 的 `badCredentialsMsg` 注释里，改这块前先读它。

**会话 Cookie 带 `Secure`**（还有 `HttpOnly` + `SameSite=Strict`），所以管理端**必须经 HTTPS 访问**：
纯 HTTP 下浏览器不会存这个 Cookie，表现为 unlock/login 看着成功、下一个请求就 401。

## 官网接口

| | METHOD | 路径 | 文件 | 说明 |
|--|--------|------|------|------|
| 🌐 | GET | /api/public/v1/site | `internal/router/router.go` | 返回品牌、工作台、公众号、备案编号及链接、公安图标读地址。`internal/platformsetting/site.go` 的 `PublicSite.IntegrationOrigin` 提供服务商接口地址 `integration_origin`，留空省略。开启代运营收益入口时附加 `show_agency_ads=true`，默认省略。`Site` 使用 `user_auth_public_origins` 首项作为 `public_url`，按当前存储来源判断是否有上架截图（`has_cases`）。`?include=cases` 追加已上架案例及可用图片读地址，失败时仅清空图集，响应禁止缓存 |

## 租户侧接口（前缀 `/api/v1`）

`internal/userapi/api.go` → `Register`。已登录接口由 `requireUser` 校验会话与账号状态。回调流水列表、详情与重放通过管理端 `/api/admin/v1/platform/callback-events` 路由组提供。

| | METHOD | 路径 | 文件 | 说明 |
|--|--------|------|------|------|
| 🔒 | GET / POST | /tenants/:tid/oa-entry | `internal/userapi/{oa_integration,oa_handoff}.go` | `oaEntry` 检查成员与独立站配置，`issueOA` 为不带 AppID 的工作空间目标签发一次性短码。 |
| HMAC | POST | /internal/oa/workspace-session | `internal/userapi/oa_integration.go`、`internal/authorizer/tenants.go` | `oaWorkspaceSession` 复核角色、权限与可见账号，`ListOAProfiles` 提供归属版本。指定创建者时由 `oaCreatorCanEdit` 核验共享选题接管资格。 |
| 🔒 | GET | /tenants/:tid/authorizers/:appid/oa-entry | `internal/userapi/oa_integration.go` | 供工作台中转。检查成员、归属和 OA 是否启用，`internal/platformsetting/console.go` 的 `ConsoleOrigins.ValidForOA` 校验两个工作台地址。配置有效时返回 `oa_origin`，缺少独立域时返回 `enabled: false`。 |
| 🔒 | POST | /tenants/:tid/authorizers/:appid/oa-entry | `internal/userapi/oa_handoff.go` | `validOAPage` 校验完整子页标识。登录控制台同源 POST 签发绑定该目标的一次性短码。 |
| HMAC | POST | /internal/oa/operations | `internal/userapi/{oa_operations,oa_integration,scope}.go` | `oaOperationRoute` 仅挂载工作空间、账号、点数、项目只读依赖。`registerTextAI` 在内部路由表单独提供文本 Agent 流及追问取消。 |
| HMAC | POST | /internal/oa/{storage,audit} | `internal/userapi/oa_shared.go` | 按账号绑定和工作空间核验上传操作人、草稿目录。上传使用 `prepare` 和 `confirm`，统一文件 ID 按 `preview`（展示）、`fetch`（公网 OSS 直读）或 `wechat`（服务端读取）换取限时地址。账号审计核验会话和绑定版本。空间审计仅接受选题创建、更新及拒绝记录。 |
| HMAC | POST | /internal/oa/images/{quote,jobs,jobs/query} | `internal/userapi/oa_images.go` | 报价、按请求键创建任务、按任务或请求 ID 查询。交付文件引用，密钥留在服务商。 |
| HMAC | POST | /internal/oa/site | `internal/userapi/oa_integration.go`、`cmd/server/tenant_auth.go` | `oaSite` 核验签名后调用 `settings.PublicSite`，为公众号工作台读取管理端配置的公开品牌。 |
| HMAC | POST | /internal/oa/origins | `internal/userapi/oa_integration.go` | 请求体 `{}`，返回系统设置中的 `console_origin`、`oa_console_origin` 和 `oa_auth_origin`。 |
| HMAC | POST | /internal/oa/message-access | `internal/userapi/oa_integration.go`、`internal/userapi/oa_message_access.go` | `oaMessageAccess` 核验服务号绑定，`checkMessageActor` 按成员、平台管理员、访问密钥复核权限与跳转目标 |
| HMAC | POST | /internal/oa/handoff | `internal/userapi/oa_handoff.go` | 服务商一次性消费短码，核验浏览器绑定、原会话、账号归属和成员，返回 OA 专用引用；`oaSession` 每次回查原会话。 |
| HMAC | POST | /internal/oa/mcp-access、/internal/oa/mcp-confirm | `internal/userapi/oa_mcp.go` | 按操作人、令牌版本、工具与账号归属核验权限。整组推送由 OA 登录会话核验用户并消费一次性确认请求。 |
| HMAC | POST | /internal/oa/task-access、/internal/oa/sync-accounts | `internal/userapi/oa_integration.go`、`internal/authorizer/tenants.go` | `oaTaskAccess` 不依赖浏览器会话，重新核验创建人、角色、账号分配和绑定。 `SyncAccounts` 按 AppID 游标读取已授权账号的当前归属，供 OA 定时同步。 |
| HMAC | POST | /internal/oa/{session,account,authorizer-token,oauth-exchange} | `internal/userapi/oa_integration.go` | 完整前缀 `/api/v1`，只供平台内部，独立 Redis nonce 命名空间；核验会话、权限和归属版本。`session` 同时返回昵称、脱敏手机号、空间名称和可访问账号的头像。网页能力另验权限集 4。operations 用于核对运营归属、获取或刷新授权方令牌。会话、任务核验与运营账号查询返回权限集、服务号及认证标识。`oaTokenError` 将微信 61004 映射为 `SubOAIPDenied`（50202），不透传原始报错。 |
| HMAC | POST | /integration/messages/send | `internal/userapi/access_keys.go`、`internal/userapi/message_send.go` | `sendMessage` 校验 `sendInput`、操作权限、范围与签名。`sendMP` 核对发送权限和归属，`sendOA` 跳小程序时还需 `mp:MessageTarget`，OA 发出前由 `checkMessageActor` 再核验。见[代发契约](../integration.md#单条微信通知代发) |
| 🔒 | POST | /integration/authorizer-access-token | `internal/userapi/access_keys.go` | `exchangeAccessKey` 取令牌前后复核 `wechat:GetAccessToken`，使用[公共库](common.md)的 `accesskey.Parse` 和 `Signature.Verify` 校验 HMAC-SHA256 签名（方法、路径、AccessKey、时间戳、随机数、原始 JSON 正文），`Cache.SetNX` 按密钥和随机数防重放，返回 `data.access_token`。由 `cmd/server/tenant_auth.go` 注入 `KeyBox`、缓存、授权方令牌提供器与令牌审计。 |
| 🔒 | POST | /integration/code2session | `internal/userapi/{access_keys,mp_users}.go` | `exchangeLoginCode` 校验签名、换码权限和小程序范围，复用 `cmd/server/tenant_auth.go` 注入的 `registry.Code2Session`，复核后记录用户 |
| 🔒 | POST | /integration/unionid | `internal/userapi/unionid.go` | `lookupUnionID` 校验签名、查询权限和账号范围，实时核实关系，按版本读取小程序映射或调用 `internal/oaclient/client.go` 的 `UnionID`，返回前复核。 |
| 🌐 | GET | /auth/captcha | `internal/userapi/auth.go` | 图形验证码挑战，按 IP 限频 |
| 🌐 | GET | /auth/mini-program-registration/{launch,return} | `internal/userapi/mp_registration.go`、`internal/mpregistration/bridge.go` | 两端共用工作台域名打开微信确认页，服务端加密暂存回跳票据，原发起人在原端恢复 |
| 🌐 | POST | /auth/sms-code | `internal/userapi/auth.go` | 消费挑战，发送注册或登录验证码，或统一受理重置验证码。登录、重置验证码绑定当时的账号和会话版本。三种场景互不通用 |
| 🌐 | POST | /auth/register | `internal/userapi/auth.go` | 使用注册验证码创建账号并登录。密码必填，昵称可选。手机号重复返回 `40916` |
| 🌐 | POST | /auth/login/sms | `internal/userapi/auth.go` | 短信登录。未注册手机号通过登录验证码后创建无密码账号并登录 |
| 🌐 | POST | /auth/login/password | `internal/userapi/auth.go` | 已创建且设置了密码的账号可用密码登录，连续输错触发锁定 |
| 🌐 | POST | /auth/password | `internal/userapi/auth.go` | 验证重置场景短信，条件更新密码并递增会话版本 |
| 🌐 | GET | /auth/wechat/scan/callback | `internal/userapi/scan.go`、`scanresult.go`、`scanresult.html` | 微信扫码回调，使用一次性 state，303 跳转到同路径的公开结果页。服务端渲染独立手机 HTML，品牌从同源 `/api/public/v1/site` 获取，处理中显示水波纹 |
| 🔒 | POST | /auth/logout | `internal/userapi/auth.go` | 吊销当前会话 |
| 🔒 | GET | /auth/me | `internal/userapi/auth.go` | 当前账号、可选昵称及密码设置状态 |
| 🔒 | PUT | /auth/nickname | `internal/userapi/auth.go` | 保存当前账号的 `{nickname}`，最多 40 个字符，空字符串清除 |
| 🔒 | POST | /auth/phone/sms-code | `internal/userapi/phone.go` | 消费图形验证码。省略 `new_phone` 时给当前手机号发码，指定新号时要求当前会话的旧号验证仍有效 |
| 🔒 | POST | /auth/phone/verify | `internal/userapi/phone.go` | 消费当前手机号短信验证码，为当前账号和会话保存五分钟换号证明 |
| 🔒 | PUT | /auth/phone | `internal/userapi/phone.go` | 消费绑定到换号证明的新号验证码并更新手机号。成功后清 Cookie 和旧会话。`40009` 表示需要重新验证旧号，`40916` 表示新号被其他账号使用 |
| 🔒 | GET | /auth/site-session | `internal/userapi/auth.go` | 用工作台会话返回 `{phone_masked, nickname?}`。`requirePublicOrigin` 按请求调用 `platformsetting.Repository.PublicOrigins` 核对官网来源 |
| 🔒 | GET | /tenants | `internal/userapi/tenants.go` | 当前账号的租户成员关系，含标识和备注 |
| 🔒 | POST | /tenants | `internal/userapi/tenants.go` | 按额度自助建租户，接收 `{name,identifier?,remark?}`。标识留空随机生成，重复返回 `40917` |
| 🔒 | GET | /invitations | `internal/userapi/management.go` | 查当前账号待办邀请 |
| 🔒 | POST | /invitations/:id/accept、/invitations/:id/decline | `internal/userapi/management.go` | 接受或拒绝发给当前账号的邀请 |

### 租户管理（再加前缀 `/tenants/:tid`）

`internal/userapi/scope.go` 的 `reg` 统一注册权限和审计，按账号、租户、成员、状态、授权方归属与分配的顺序检查，再判定操作权限。

| METHOD | 路径 | 文件 | 权限或职责 |
|------|------|------|------|
| GET / PATCH / DELETE | / | `internal/userapi/management.go` | 成员查看，`tenant.update` 改名，owner 注销 |
| POST | /transfer、/leave | `internal/userapi/management.go` | owner 转让，成员退出 |
| GET | /members | `internal/userapi/management.go` | 成员列表，手机号脱敏 |
| PATCH / DELETE | /members/:account_id | `internal/userapi/management.go` | owner 改角色，`member.manage` 与目标角色共同决定能否移除 |
| GET / POST | /invitations | `internal/userapi/management.go` | `member.manage` 查邀请、创建邀请，邀请 admin 需 owner |
| DELETE | /invitations/:id | `internal/userapi/management.go` | `member.manage` 撤回，撤回 admin 邀请需 owner |
| GET / PUT | /members/:account_id/authorizers | `internal/userapi/management.go` | `member.assign` 查询或覆盖 user 的授权方分配 |
| GET | /permission-catalog | `internal/userapi/management.go` | 权限点清单，来自 `internal/tenantperm/perm.go` 的 `Catalog` |
| GET / PUT | /roles/:role/permissions | `internal/userapi/management.go` | 成员查看，owner 整组覆盖 |
| GET / POST | /projects | `internal/userapi/projects.go` | `project.read` 列表和 `project.create` 创建。创建者自动分配 |
| PUT | /projects/:pid、/projects/:pid/members | `internal/userapi/projects.go` | `project.edit` 更新资料，`project.assign` 分配成员。按项目 version 校验 |
| GET / PUT | /projects/:pid/profile | `internal/userapi/projects.go`、`internal/project/profile.go` | 读取六项档案需 project.read 与项目分配。更新还需 project.edit 和工作台请求头，仅提交变更键和项目版本，空串清除。 |
| POST | /projects/{upload-token,upload-confirm} · /projects/:pid/{upload-token,upload-confirm} | `internal/userapi/projects.go` | 创建项目用 `project.create` 申请图标上传，已有项目用 `project.edit` 校验项目分配后上传图标或资料图片。确认返回统一文件 ID |
| GET | /projects/:pid/icon | `internal/userapi/projects.go`、`internal/project/icon.go` | 按成员和项目鉴权后 302 直读。保存项目带 `icon_storage_id` 和 `icon_ticket`，省略保留，字符串 0 移除。 |
| GET / POST | /projects/:pid/nodes | `internal/userapi/projects.go` | 目录树，按 q 检索名称与正文，新增目录、文本和图片 |
| GET / PUT / DELETE | /projects/:pid/nodes/:nid | `internal/userapi/projects.go` | 图片详情同时返回展示用 `image_url` 和公网直读 `fetch_url`。读取、更新、移动和删除，更新用正文 version，删除用查询参数 version。PUT 可携带 position（相邻节点字符串 id、version、side 为 before 或 after）指定同级顺序 |
| GET / POST | /mcp-tokens | `internal/userapi/project_tokens.go` | 成员列出个人令牌及动作工具表 `actions`。签发或更新提交 `grants`、`all_appids`、`appids` 和独立的项目范围，明文只在签发时返回。 |
| GET / POST | /mcp-confirmations/:ticket | `internal/userapi/{project_tokens,mcp_confirm}.go` | 当前空间的令牌本人预览或提交 `decision=approve/cancel`。经工作台会话复核身份、权限、账号绑定与版本。 |
| PUT / POST | /mcp-tokens/:id、/mcp-tokens/:id/revoke | `internal/userapi/project_tokens.go` | 本人更新授权、吊销 |
| POST | /authorizers/:appid/users/list | `internal/userapi/{authorizers,mp_users}.go` | `mp.users.view` 和账号范围，`listMPUsers` 按完整 OpenID 查询及分页 |
| GET / POST | /access-keys | `internal/userapi/{access_keys,key_policies}.go` | `access_key.manage` 列表与创建。按模式返回原授权或 `policies_enabled`、绑定与生效权限。创建由 `accesskey.Issue` 与浏览器交换临时公钥，各自派生 AccessSecret |
| PUT | /access-keys/:id | `internal/userapi/access_keys.go`、`internal/tenant/key_changes.go` | 同权限，按版本更新名称、有效期和全部绑定。只调整绑定时可保留原名和已过期时间。切换后拒绝旧开关写入 |
| GET / POST | /access-key-policies | `internal/userapi/key_policies.go` | 策略与动作目录、创建自定义策略 |
| GET / PUT | /access-key-policies/:code | `internal/userapi/key_policies.go` | 按代码查策略及关联密钥、更新自定义策略 |
| POST | /access-keys/preview | `internal/userapi/key_policies.go` | 预览新建、完整编辑、追加或共享策略变更，返回影响、风险确认和 `preview_version` |
| POST | /access-keys/:id/bindings | `internal/userapi/key_policies.go` | 仅追加未绑定策略及各自账号，冲突整批拒绝 |
| POST | /access-keys/:id/revoke | `internal/userapi/access_keys.go` | 同权限，永久吊销 |
| GET | /open-accounts | `internal/userapi/open_accounts.go` | `registerOpenAccounts` 注册本组接口。列表限所有者或 `open_account.manage`，按账号范围返回分组、账号及可用操作。`authorization.go`、`scan.go` 在认领后通过 `refreshClaim` 核实单个账号 |
| GET | /analytics/metrics/:metric、/analytics/trend、/analytics/accounts | `internal/userapi/analytics.go` | `registerAnalytics`。每张指标卡、趋势和账号对比分别查询，按工作空间、项目与账号过滤。`internal/analytics/{report,sync}.go` 的 `reading` 按 0 计入成功查询无记录的访问、来源、阅读和关注日，错误及未查询日期不补零 |
| GET | /analytics/insights、/analytics/insights/:rule/evidence | `internal/analytics/insights.go` | 权限内的规则摘要和单条证据 |
| GET | /analytics/sources/{distribution,comparison}、/analytics/sources/:source/{trend,accounts} | `internal/analytics/report.go` | 来源分布只检查本期，来源对比检查两期。按来源查询趋势与账号贡献 |
| GET | /analytics/{engagement,retention,pages,portrait,follow-sources,articles} | `internal/analytics/report.go` | 停留及深度、留存、页面、画像、关注与图文 |
| GET | /analytics/ads/{metrics/:metric,trend,insights,insights/:rule/evidence,contributions,accounts/:appid,units,efficiency} | `internal/analytics/{ads,insights,service}.go` | 仅收益权限可查账，访问效率和联动洞察另验访问权限 |
| GET | /analytics/ads/{settlement-totals/:metric,settlements,settlements/:id} | `internal/analytics/ads.go` | 按半月账期去重。金额单位核实前仅返回状态和明细类型 |
| GET | /analytics/publisher/{metrics/:metric,trend,insights,insights/:rule/evidence,contributions,accounts/:appid,units,efficiency,daily,inventory,settlement-totals/:metric,settlements,settlements/:id} | `internal/userapi/analytics.go`、`internal/analytics/{service,ads,wechat_ads}.go` | 自营广告收益及明细，独立使用 `publisher_*` 快照。同步状态传 `scope=publisher`。自营和代运营收入不合并。 |
| GET / POST | GET /analytics/sync/{status,accounts}、POST /analytics/sync | `internal/userapi/analytics.go`、`internal/analytics/{service,sync,model}.go` | 所有者补同步与定时任务共用 Redis 串行锁。`Accept: text/event-stream` 下 POST 逐账号推送类型、日期与结果，GET `status` 通过 `Service.Watch` 等待已有任务结束。JSON 状态区分已查询 `queried` 和数据齐全 `covered`，`accounts` 列出详情。审计 `analytics.sync` |
| PUT | /open-accounts/:id | `internal/userapi/open_accounts.go` | 所有者修改本空间名称 |
| DELETE | /open-accounts/:id | `internal/userapi/open_accounts.go` | `deleteOpenAccount` 限所有者删除本空间空分组，有当前绑定或指向该组的待核实关系时拒绝，记录 `open_account.delete` |
| POST | /authorizers/:appid/open-account/refresh | `internal/userapi/open_accounts.go` | `authorizer.authorize` 或 `open_account.manage`，核实目标账号 |
| POST | /authorizers/:appid/open-account/{create,bind,unbind} | `internal/userapi/open_accounts.go` | 创建和绑定要求 `open_account.manage`，解绑限所有者并复核 `confirm_appid` 和 `open_appid` |
| GET | /oplog | `internal/userapi/operation_log.go` | `oplog.view` 查看本租户操作审计 |
| GET | /ai-credits/balance、/ai-credits/ledger | `internal/userapi/workspace_credits.go` | 成员查看本空间点数及简化流水。流水支持获取或消耗筛选，按入账时间和记录 ID 向后分页。 |
| GET | /authorizers | `internal/userapi/authorizers.go` | 当前租户授权方和原始 `service_type`，user 只列分配给自己的授权方 |
| GET | /auth-url | `internal/userapi/authorization.go` | `authorizer.authorize` 生成授权链接。使用 `platformsetting.Repository.RedirectHosts` 实时读取回跳主机，留空跟随工作台 |
| POST | /authorizers/claim | `internal/userapi/authorization.go` | `authorizer.authorize` 用一次性 state 与授权码认领，成功返回 appid。授权链接及扫码可带 `registration_id` 补授权，复核注册权限与原单 AppID |
| POST / GET | /authorizers/scan-attempts、/authorizers/scan-attempts/:attempt_id | `internal/userapi/scan.go` | `authorizer.authorize` 发起扫码及查询结果，绑定发起账号和租户 |
| GET / POST / DELETE | /filing-materials | `internal/userapi/mp_materials.go` | `mp.material.view` 允许 GET 列表和 `/:id`、POST 新增和 `/upload-token`、`/upload-confirm`。删除确认用 `GET /:id?impact=1` 查询影响范围，不签发预览。DELETE `/:id` 需 `mp.material.delete`。写入需 `X-Workspace-Request: 1` |
| GET | /mini-program-registration-sources | `internal/userapi/mp_registration.go` | 这组注册接口均需 `mp.registration.manage`。来源为当前空间已授权、已微信认证且有权限集 27 的公众号和服务号 |
| GET | /mini-program-registrations | `internal/adminapi/mp_registration.go` | 共享空间历史，按 `keyword`、`kind`、`status` 筛选，支持 `limit` 和 `offset`，返回 `{items,total}` |
| POST | /mini-program-registrations | `internal/adminapi/mp_registration.go` | 按 `enterprise`、`personal`、`official` 发起，返回申请、公众号确认入口或同空间在办冲突 |
| GET | /mini-program-registrations/latest、/mini-program-registrations/:attempt_id | `internal/adminapi/mp_registration.go` | 最近申请和单笔详情。详情含操作记录、适用的个人核验链接和原端公众号待恢复标识 |
| POST | /mini-program-registrations/:attempt_id/{refresh,resume,cancel,confirm} | `internal/userapi/mp_registration.go`、`internal/adminapi/mp_registration.go` | 查询微信进度、恢复公众号确认、取消等待扫码、兼容原回跳。写操作校验工作台请求头 |
| GET | /templates | `internal/userapi/authorizers.go` | 返回 `developer_mode` 和归入通用项目或项目范围包含本租户的版本 |

### 授权方操作（前缀 `/tenants/:tid/authorizers/:appid`）

`internal/adminapi/tenant_authorizers.go` 的 `TenantAuthorizers.Routes` 列出共享业务处理器，`internal/userapi/authorizers.go` 为每条路由接权限链与审计。`WithWriteChecks` 绑定操作前的归属复核和开启自动发布所需的发布权限检查。

| METHOD | 路径 | 权限 |
|------|------|------|
| GET | /subscribe-messages/{categories,public-templates,keywords,templates} | 已分配账号的成员。公共库按 `category_id`、`start`、`limit` 分页，关键词按 `tid` 查询 |
| POST | /subscribe-messages/{templates,templates/delete,test-send} | 添加和删除需 `mp.subscribe.manage`，测试需 `mp.subscribe.send`。带 `X-Workspace-Request: 1`，执行前复核归属与权限。服务号成员请求走 [OA 运营接口](oa.md#服务号通知) |
| GET | /、/funcinfo、/slots、/versions、/audits、/history-versions、/qrcode | 已通过归属及分配检查的成员 |
| GET | /versions/:id/audits/:audit_id/screenshots | `internal/adminapi/tenant_authorizers.go` 复用 `screenshotRoutes`。`internal/userapi/authorizers.go` 的 `screenshotVisible` 复核会话、归属与成员分配 |
| POST | /versions/:id/audits/:audit_id/screenshots/{ensure,:position/retry} | 同审核记录成员权限，JSON `{}` 和 `X-Workspace-Request: 1`。补建与单图重试分别记 `mp.screenshot.ensure`、`mp.screenshot.retry` |
| GET / POST | /oa/basic-info | 按归属与分配 GET 读取公众号、服务号资料。POST 子路径 /avatar、/signature 需 `oa.profile.manage` 和 `X-Workspace-Request: 1`，写前复核账号归属。头像仅接收 2 MB 以内方图，上传微信临时素材 |
| GET | /basic-info、/basic-info/search | 按归属与分配查看。资料用权限集 30，微信搜索用 18。审核查询失败不影响资料 |
| POST | /basic-info/{check-name,name,avatar,signature,search} | `mp.profile.manage` 和 `X-Workspace-Request: 1`。名称检测需 31。头像传 `file`，改名传 `nick_name`、个人 `id_card` 或组织 `license`，可附加最多 5 张 `extra`。图片每张最多 2 MB，提交时转微信临时素材 |
| GET / POST | /filing、/filing/applications/:id、/filing/refresh | 工作空间成员按账号范围读取进度、申请详情或 POST 刷新。`internal/userapi/mp_materials.go` 复用 `TenantAuthorizers.FilingRoutes`，非 GET 需 `X-Workspace-Request: 1` |
| GET / POST / DELETE | /filing/options、/filing/draft、/filing/draft/:id、/filing/actions、/filing/upload-token、/filing/upload-confirm | `mp.filing.manage` 允许读选项、保存及删除草稿、办理与表单内直传。首次保存原样传入打开页面时的 `ownership`，删除草稿用 DELETE 并带 revision |
| GET | /categories、/categories/options、/categories/audit | 已通过归属及分配检查的成员。服务类目用微信权限集 30，代码提审类目用 18 |
| POST | /categories/file、/categories/add、/categories/modify、/categories/delete | `mp.category.manage` 和 `X-Workspace-Request: 1`，执行前复核归属。图片字段 `file`，其余请求传 `first`、`second` 和按需提供的 `certificates` |
| GET | /privacy | 已通过归属及分配检查的成员。共用管理端查询处理器，`privacy_ver=1/2` 查现网版或开发版 |
| POST | /privacy、/privacy/file | `mp.privacy.manage` 和 `X-Workspace-Request: 1`。共用 `internal/adminapi/mp.go` 的 `mpSetPrivacy`、`mpUploadPrivacyFile`。通过 `internal/adminapi/registry.go` 的 `MPDevService` 传入 `canWrite`，在 `internal/mpdev/settings.go` 调微信写入或上传前复核归属。开发版保存传 `owner_setting` 和 `setting_list`（null 保留，数组替换），保留 SDK 声明。写入后返回开发版，回读失败返回 `readback_failed: true`。上传用 multipart `file`（非空 TXT，最大 100 KB），返回 `ext_file_media_id` |
| GET | /template-drafts | `mp.code.commit` 和开发者模式。按开发 AppID 与本空间可用的模板项目筛选草稿，不返回客户名单 |
| POST | /import-and-commit | `mp.code.commit` 和开发者模式。普通模板入库，确认实际归属并复核权限后以模板 ID 提交。成功返回 version_id 和 user_version。状态为 committed、pending、commit_failed、unknown 或 unrecorded |
| POST | /commit | `mp.code.commit`，按模板所属项目检查本租户是否可使用 |
| POST / DELETE | /audit | `mp.audit`，勾选自动发布还需 `mp.release` |
| PUT | /versions/:id/auto-release | `mp.release`，仅限当前审核单 |
| POST | /sync | `mp.audit` |
| POST | /release、/revert | `mp.release` |
| GET / PUT / DELETE | /endpoint | `dispatch.manage`，配置读取用 `GetForTenant` 匹配当前归属 |
| POST | /endpoint/secret | `dispatch.manage` |
| POST | /profile/refresh | `authorizer.authorize`，`internal/userapi/authorization.go` 的 `syncAuthorizerProfile` 同步当前已授权账号的资料与权限集，审计动作 `authorizer.profile.refresh` |
| POST | /token/refresh | `token.refresh` |
| DELETE | /ownership | `authorizer.unbind`，解除系统内归属并清理成员分配、下推配置 |

### 公众号运营业务

内容、菜单、回复、发布和生图文章关联由 [OA Server](oa.md#运营业务路由) 执行，服务商不再挂载旧运营路由。`internal/userapi/*_legacy_test.go` 只为迁移前的契约测试保留。`cmd/server/tenant_auth.go` 装配共用的身份、项目、模型和点数服务。

## 运维接口（前缀 `/ops`，共享密钥头鉴权）

鉴权和路由在 `internal/opsapi/api.go`，生图补偿入口在 `official_images.go`。

| | METHOD | 路径 | 说明 |
|--|--------|------|------|
| | POST | /ops/token-audit/prune | 删除 `days` 天前的令牌审计流水。`days` **必传、无默认值**，范围 1–3650。回 `{deleted, truncated, before}` |
| | POST | /ops/official-publish-jobs/run-due | `cmd/server/main.go` 在配置运维令牌与 OA 客户端时接入 `internal/oaclient/client.go` 的 `RunPublishDue`。核验 `X-Ops-Token` 后签名调用 OA，返回模式、到期、领取、失败和积压数。 |
| | POST | /ops/official-image-jobs/reconcile | `internal/opsapi/official_images.go`，需 `X-Ops-Token`，提交 `{"limit":10}`（1–100）。由 `imagejob.Service.Reconcile` 领取异常任务，恢复查询或结算。 |

标准信封 `code:200`（不是 `/inner` 的 `code:0`——它是运维口，不是给下游业务服务的契约）。

**[重要] 为什么单开一组而不挂进 `/inner`**：`/inner` 是**只读取数**的业务口，无鉴权靠网络隔离；
本组是**写删**口。挂进 `/inner` 意味着任何能触达内网的东西都能抹掉审计数据——
而审计数据的价值恰恰在于不能被随意抹掉。

**[重要] `OPS_TOKEN` 未配置时整组不注册**（`cmd/server/main.go` 的 `newOpsAPI` 返回 nil）。
不是「不鉴权」：路由压根不存在，扫都扫不到。鉴权用 `subtle.ConstantTimeCompare`——
`==` 会在第一个不同的字节处短路，逐字节试探即可把密钥问出来。
失败只记 IP + `request_id`，**绝不记收到的 token 正文**（要么是真密钥，要么是攻击者的输入）。

**刻意不挂就绪门**：prune 不碰任何凭据，未初始化时照样该能跑。

`days` 同时收 query 与 JSON body：定时任务平台各有各的习惯，两种都收比逼对方改造省事。
分批删（每批 1000，单次上限 100 万行）避免大事务锁表；`truncated: true` = 没删完，下次接着删。
运维调度走内网，公网 Nginx 拒绝 `/ops/`。

## 业务域

| 域 | 目录 | 职责 | 关键出口 |
|----|------|------|---------|
| 全网发布检测 | `internal/releasecheck/accounts.go`、`internal/callback/releasecheck.go` | `Lookup` 与 `IsTestUser` 按 AppID 和原始 ID 识别五组专用号，`detectReleaseCheck` 识别授权事件和消息，`handleReleaseCheck` 在常规路由前处理，`ReplayEvent` 拒绝重放，`Event.canReclaim` 阻止重复投递覆盖专用号发送结果。对账在 `internal/reconcile/reconcile.go` 排除专用号 | `internal/bootstrap/assemble.go` 将 `internal/authflow/releasecheck.go` 的 `Service.ReplyReleaseCheck` 注入 `PipelineDeps.ReplyReleaseCheck`。HTTP 应答后执行 `Result.afterResponse`，通过 `wxopen.Client.QueryAuth` 和 `pkg/wxopen/custom.go` 的 `SendCustomText` 完成临时兑换和发送 |
| 回调管线 | `internal/callback/` | 验签→解密→AppId 校验→两道幂等→落库→按 InfoType 路由（未命中且来源是授权方则落兜底槽位）；以及流水查询与重放 | `NewPipeline(PipelineDeps)`、`(*Pipeline).Register/RegisterEvent/`**`RegisterEventAndForward`**`/`**`SetAuthorizerFallback`**`/Process/Replay/`**`Emit`**（`emit.go`：自生成的授权方事件落流水并经兜底转发器下推，可回放）、`NewGinHandler(resolve func() *Pipeline, ...)`、`Handler`/**`ReplyingHandler`**/`EventStore` 接口、`NewRepository`、**`InsertOrReclaim`**`/MarkProcessed`/`List`/`CountByFilter`/`GetByID`、`ListFilter`、**`Result{Reply,Retriable,EmptyAck}`**、**`Delivery`**/**`Attempt`**（`AttemptInitial`/`Retry`/`Replay`）、**`InsertMode`**（`ModeFresh`/`ModeReclaimed`/`ModeSkip`）、**`SkipError`**/**`Skip()`**、`StatusReceived`/`StatusSucceeded`/`StatusFailed`/**`StatusSkipped`**、`ErrEventNotFound`/`ErrNoHandler`、`EventWxcAuditSubmit`/`EventWxcAuditWithdraw`。**`Insert` 已被 `InsertOrReclaim` 取代**（撞键回查而非跳过），`Process` 返回 `(Result, error)` 而非裸 `error`，`Replay` 多收 `source int8, eventID int64` |
| 服务商 | `internal/component/` | 服务商级**运行时**凭据存取（ticket / access_token）、ticket 处理器、**令牌签发** | `NewRepository`、`Get/Upsert`/**`ClearAccessToken`**、`KindVerifyTicket`/`KindAccessToken`、`NewTicketHandler`、`NewTokenService`(**末参 `RefreshHook func(expiresAt, err)`，可为 nil**)、**`RefreshHook`**、`(*TokenService).Token`/`Invalidate`/**`ForceRefresh`**、`ErrTicketNotReady`/`ErrNotFound`。**`ClearAccessToken` 的方法名钉死 kind**，不做成 `ClearValue(kind)` 通用形态：`verify_ticket` 那行的 `updated_at` 是 ticket 停推的唯一健康信号，传错 kind 会把它刷成"刚刚收到" |
| 授权方 | `internal/authorizer/` | 授权方令牌与账号信息存取 | `NewRepository`、`GetToken`、**五个窄写入方法**`SaveRefreshToken`/`SaveAccessToken`/**`ClearAccessToken`**/`SaveProfile`/`SetAuthStatus`、`GetProfile`/`ListProfiles`（管理端列表）、**`ListAppIDsWithRefreshToken`（凭据判据）**/`ListAppIDs`（账号信息）、`NewTokenService`(**末参 `RefreshHook func(appID, expiresAt, err)`，比 component 那个多一个 appID——本服务一个授权方一台状态机**)、**`RefreshHook`**、`(*TokenService).Token`/`Invalidate`/**`ForceRefresh`**、`ErrNeedReauth`/`ErrNotFound`。`ClearAccessToken` 同样是窄方法：**SQL 层面碰不到 `refresh_token`** —— 后者不可再生，误清就要商户重新授权 |
| 授权方租户范围 | `internal/authorizer/tenants.go` | 读取归属，查询本租户并按 user 分配过滤，平台可按租户筛选全局摘要 | `TenantOf`、`ListProfilesForTenant`、`ListPlatformSummaries`、`Summary`、`PlatformSummary` |
| 授权方归属事务 | `internal/authorizer/ownership.go` | 原租户失去归属时，事务内清除项目关联、成员分配、访问密钥的账号授权和下推配置。旧自动回复按当前归属隔离 | `ClaimOwnership`、`ClaimOwnershipForPlatform`、`UnbindOwnership`、`MoveOwnership` 返回 `OwnershipChange` |
| 小程序代注册 | `internal/mpregistration/`、`internal/authorizer/registration.go` | `internal/bootstrap/registry.go` 装配 `Registration` 和 `RegistrationBridge`。原有 `Start`、`Confirm`、`Cancel` 处理公众号，`StartDirect`、`Refresh`、`Handle`、`Resolve` 处理企业和个人，`Search`、`Get` 共享记录 | `LockRegistrationScope`、`ClaimRegisteredMiniProgram` 在归属事务内复核发起人、空间及适用的来源 |
| 回调租户范围 | `internal/callback/` | 授权方回调入库时记录租户快照。回调查询和重放 HTTP 入口在 `internal/adminapi/platform.go` | `PipelineDeps.TenantOf`、`TenantScope`、`Repository.GetFiltered`、`ReplayEvent`、`ErrTenantLocalReplay` |
| **授权链路** | `internal/authflow/` | 授权页链接、授权码换信息落库、三个授权事件处理器、**账号信息刷新** | `BuildAuthURL(kind,...)`、`KindPC`/`KindMobile`、`NewService`、`PreAuthCode`/`CompleteAuthorization`、`NewAuthorizedHandler`/`NewUpdateAuthorizedHandler`/`NewUnauthorizedHandler`、`AuthorizerStore` 接口。工作台经 `internal/bootstrap/providers.go` 的 `Registry.SyncAuthorizedProfile` 调用 `Service.SyncAuthorizedProfile`，仅同步已授权账号的资料和权限集。平台对账用 `RefreshProfile` 补齐缺失资料并按需纠正授权状态，避免改写正常账号的 `authorized_at`。两者共用 `fetchAndSaveProfile`，无需授权码。 |
| 内网接口 | `internal/innerapi/` | `/inner` 组的 handler 与错误码分流 | `New(Deps)`、`Register`、`ComponentTokenProvider`/`AuthorizerTokenProvider`/`AuthFlowProvider`/`AuthorizerProfileProvider`/`SessionProvider` 接口。`Deps` 新增 **`TokenAudit tokenaudit.Recorder`**；`Register` 把审计中间件**只挂两条令牌路由**，不挂整组——其余端点不签发令牌，给它们记「取用」会让那张表语义糊掉 |
| **令牌审计** | `internal/tokenaudit/` | 记录「谁在什么时候申请了哪个账号的 access_token」。文件：`model.go`/`recorder.go`/`repository.go`/**`middleware.go`**（无 handler/service） | `Recorder` 接口（**只有 `Record(Record)`：不收 ctx、不返回错误**）、`Nop`、`NewAsync(store,Config,logger)`/`Start`/`Close(ctx)`/`SetClock`、`Store` 接口、`NewRepository`、`BatchInsert`/`List`/`CountByFilter`/`Prune`、`Middleware(rec,MiddlewareConfig)`、`QueryAppID`/`StaticAppID`、`CallerHeader`(`X-Caller`)、`Record`/`Item`/`ListFilter`、枚举 `CallerDownstream|Admin|System`·`TokenComponent|Authorizer`·`ActionIssue|ForceRefresh|Fetch`、`CallerUnknown`/`CallerSystemName`/`ResultCodeFetchFailed`/`ResultCodeUnknown`。**`Record` 不收 ctx 不返错**是本包的核心约束：前者因为调用方 ctx 随时可能被取消（微信 5 秒断连那类），后者在语法层面堵死「审计失败连累令牌接口」 |
| **运维接口** | `internal/opsapi/` | `/ops` 组的鉴权中间件与 handler（`api.go`、`official_images.go`） | `New(Deps)`、`Register`、`AuditPruner` 接口（`Prune`）、`TokenHeader`(`X-Ops-Token`) |
| 令牌状态机 | `internal/token/` | 提前刷新 + 单飞 + 不阻塞，component 与 authorizer 共用 | `New(mc,Config,Fetcher,Store,logger)`、`Value`/`Invalidate`/**`ForceRefresh`**、`Store` 接口（`Load`/`Save`/**`Clear`**）、`ExpiresAtFrom`、`ErrNoStored`、`DefaultExpirySafetyPad`、**`Config.OnRefresh func(expiresAt, err)`**（一次**真实取号**结束后触发，成败都触发；没抢到锁、双检命中缓存这两条出口**不**触发——那时本实例并没向微信要过号。**持锁期间同步调用，实现必须非阻塞**；回调 panic 被 `notifyRefresh` 兜住，不带走刷新流程）。取号那段抽成了 `fetchAndPersist`，让「一次真实取号」有单一出入口——内联时 `store.Save` 那条 `if` 会用 `:=` 遮蔽外层 `err`，回调会把「持久化失败」谎报成成功。**人工作废的三步顺序收在本包的 `ForceRefresh`**，不在两个 TokenService 里各写一遍——那段时序是整件事唯一容易写错的地方，放这里才能用纯 fake 单测；`ForceRefresh` 只回过期时刻，令牌值不出这个函数 |
| **运行时装配** | `internal/bootstrap/` | 持 `atomic.Pointer[Components]`；未初始化时为 nil，装配后整体替换。三类入口在请求时向它取组件 | `New(Deps)`、`Components(ctx)`/`Ready(ctx)`/`Initialized()`/`Assemble`/`Validate`、`Pipeline()`、三个 `*Provider()`、`Code2Session`、`ComponentAppID()`、三个 `*Repo()`、`PreAuthCode`/`Reconcile`、**`ForceRefreshComponentToken`/`ForceRefreshAuthorizerToken`（签名里只有 `time.Time`，拿不到令牌值）**、**`DispatchService()`**、**`TokenAuditRepo()`**、`ErrNotInitialized`。`Deps` 新增 **`Box *secretbox.Box`**（给 dispatch 用）、**`DispatchTimeout`** 与 **`TokenAudit tokenaudit.Recorder`**（为 nil 即装 `Nop`）。`build` 里把两个 `RefreshHook` 注进两个 TokenService（`componentFetchHook`/`authorizerFetchHook` → `recordFetch`），这是「本服务向微信取号」那类审计的唯一来源。**无 handler/service/repository 分层**：它是装配容器 |
| **服务商配置** | `internal/systemconfig/` | 只读写 `system_config` 中 `singleton='X'` 的服务商凭据行 | `NewRepository`、`NewService(store,box)`、`Load`、`Init`（唯一键裁决并发初始化）、`Save`、`ErrNotInitialized`/`ErrAlreadyInitialized` |
| **管理员账号** | `internal/adminuser/` | 所有者 `owner` 与管理员 `admin`，bcrypt（cost 12），禁止停用所有者 | `NewRepository`、`GetByUsername`/`GetByID`/`List`/`Create`/`Update`/`TouchLogin`/`InitializeOwner`、`HashPassword`/`VerifyPassword`、`MinPasswordLen`/`MaxPasswordLen`（6–72 字节） |
| **管理端会话** | `internal/adminsession/` | 管理员鉴权核对数据库状态与版本。普通请求原子续期，状态轮询只读会话，初始化使用独立短会话 | `NewStore`、`CreateAdmin`/`DestroyAdmin`/`DestroyVersion`、`Require`/`RequireWithoutRenewal`、`Subject`/`UserID`/`Role`、`CookieAdmin`/`CookieSetup`、`TTLAdmin`(7d)/`TTLSetup`(15m) |
| 租户侧接口 | `internal/userapi/` | 租户登录、会话、成员、邀请、角色权限、分配和审计查询 | `api.go` 注册入口，`scope.go` 权限链，`management.go` 租户管理，`operation_log.go` 审计查询 |
| 工作空间数据分析 | `internal/analytics/{model,repository,service,report,samples,insights,ads,sync,wechat,wechat_ads}.go`、`pkg/wxopen/{analytics,analytics_ads}.go`、`internal/oaclient/client.go` | `cmd/server/{main,tenant_auth}.go` 装配。按授权方、归属版本与日期同步，分开检查 `mp.analytics.view`、`oa.analytics.view` 和 `mp.ad_revenue.view` | `Service.Run`、`Service.Query`、`Repository.ReadStatus`（本期与上期覆盖，逐账号区分权限、签约、延迟与异常）、`FetchWeChat`、`Client.Analytics` |
| 图形验证码 | `internal/captcha/` | 生成 base64 PNG，校验时原子消费挑战 | `Verifier`、`Challenge`、`NewImage`、`ErrInvalid` |
| 短信验证码 | `internal/sms/` | 发送限频与额度、按场景保存和消费验证码、按手机号在已启用供应商中轮换 | `Sender`、`ProviderStore`、`NewService`、`Send`/`Verify`、`NewAliyun` |
| 租户会话 | `internal/usersession/` | Redis 原子续期，按账号和会话版本索引，鉴权核对数据库中的状态、版本和密码绑定。Cookie 为 `wxcp_user_session` | `NewStore`、`Create`/`Resolve`/`Destroy`/`DestroyVersion`、`MatchesCredential`、`SetCookie`/`ClearCookie` |
| 租户账号 | `internal/account/` | 按手机号管理租户侧全局账号、密码哈希、独立额度和登录记录。更新凭据时检查账号快照和会话版本 | `NewRepository`、`Create`/`GetByID`/`GetByPhone`/`GetOrCreateByPhone`、`UpdatePassword`/`UpdatePhone`/`SetStatus`/`SetTenantQuota`/`TouchLogin`/`List`、`ValidPhone`/`MaskPhone` |
| 租户与成员 | `internal/tenant/` | 租户创建与注销、owner 转让、成员管理和角色权限 | `repository.go` 负责创建与查询、`members.go` 提供 `Delete`/`TransferOwner`/`Leave`/`SetMemberRole`/`RemoveMember` |
| 平台看板 | `internal/adminapi/dashboard.go` | 从 `account`、`tenant`、`authorizer` 和 `authorizer_token` 读取汇总，按北京时间生成日期桶 | `platformDashboard`、`readDashboard` |
| 平台租户与账号 | `internal/adminapi/platform_tenants.go`、`platform_accounts.go` | 平台代建、租户详情、客户账号列表、需审计的手机号查看、状态和额度调整、全局设置 | `registerTenantOperations`、`revealAccountPhone`，平台租户查询用 `tenant.Repository.List` |
| 平台授权方与模板项目 | `internal/adminapi/ownership.go`、`templates.go`、`template_projects.go`、`template_imports.go` | 平台强制迁移、项目配置、模板归属和入库确认 | `moveOwnership`、`platformTemplateProjects`、`platformAssignTemplateProject`、`platformResolveTemplateImport` |
| 租户邀请 | `internal/tenant/invitations.go` | 查待办邀请、发出或撤回邀请、按手机号加入租户。个人邀请列表和接受操作仅适用于启用的租户 | `ListInvitations`/`ListPendingInvitations`、`Invite`/`RevokeInvitation`/`RespondInvitation` |
| 开放平台账号 | `internal/openaccount/{service,repository,identity}.go` | `Scope` 标识租户、账号及归属版本，`Snapshot` 标识状态和绑定版本。按账号串行核实与写入，`Group`、`Relation` 供工作台展示 | `Service.Resolve/Current/Apply`、`Repository.List/Rename/Delete`、`Service.Capture/SaveMP/LookupMP/VerifyUnionID` |
| 小程序订阅消息 | `internal/adminapi/subscribe_message.go`、`internal/mpdev/subscribe_message.go`、`pkg/wxopen/subscribe_message.go` | `subscribeRoutes` 供管理端和工作台复用。`internal/bootstrap/assemble.go` 注入 `SubscribeClient`，`subscribeCall` 核验权限集 18 和令牌 | `AddSubscribeInput`、`SubscribeMessage`、`SendSubscribeMessage` |
| 服务号通知 | `internal/adminapi/mp.go`、`internal/adminapi/oa_messages.go`、`internal/oaclient/messages.go` | `registerOAMessages` 注册两类服务号操作。`cmd/server/main.go`、`cmd/server/tenant_auth.go` 注入 `OAMessages`，签名调用 OA `POST /internal/oa/messages` | `MessageRequest`、`Client.Messages`、`MessageResult` |
| 通知范围和审计 | `internal/tenant/message_targets.go`、`internal/tenantperm/perm.go`、`internal/oplog/model.go` | `MessageTarget` 按空间、授权和归属版本核对目标。`MessageAudit` 记录安全摘要，`internal/userapi/operation_log.go` 接受 `actor_type=3`。结果未知见 `internal/httpx/subcode.go` | `CheckMessageTarget`、`CheckPlatformMessageTarget`、`CheckKeyMessageTarget`、`ActorAccessKey`、`SubMessageResultUnknown` |
| 工作空间访问密钥 | `internal/tenant/access_keys.go` | `AccessKey`、`AccessKeyConfig`，读写密钥与账号范围，取令牌前后检查有效性 | `ListAccessKeys`、`SaveAccessKey`、`RevokeAccessKey`、`CheckAccessKey`、`CheckUnionIDKey`、`CheckCode2SessionKey` |
| 密钥权限策略 | `internal/tenant/key_policy.go` | 七项操作、策略语句和账号绑定。解析策略 JSON，按指定账号匹配的规则求值，显式拒绝优先并返回来源代码 | `KeyActions`、`ParseKeyDocument`、`DecideKeyAction` |
| 密钥策略管理 | `internal/tenant/{key_policy_store,key_changes,key_impact}.go` | 核对成员和令牌范围，按策略代码和 AppID 管理绑定，核验预览版本、显式拒绝来源和权限恢复 | `KeyActor`、`KeyCatalog`、`ChangeKeyBindings`、`KeyImpact`、`KeyActionCatalog` |
| 密钥策略切换 | `internal/tenant/key_bindings.go`、`cmd/admin-cli/{execute_sql,key_policies}.go` | 流水线 `admin-cli execute-sql` 通过 `activateKeyPolicies` 识别本版增量中的 `-- Activate access key policies.`，在无流量窗口随建表一起迁移、核对并原子切换 | `MigrateKeyPolicies`、`KeyPoliciesEnabled`、`LegacyKeyRules` |
| 授权方分配 | `internal/tenant/assignments.go` | 查询 user 的授权方分配并整组替换 | `ListMemberAuthorizers`/`ReplaceMemberAuthorizers`/`HasMemberAuthorizer` |
| 公众号服务调用 | `internal/oaclient/client.go`、`internal/bootstrap/assemble.go` | `Client.Handle` 交付公开发布与群发结果，`Delivery.HandleWithReply` 向 OA `/fans` 交付关注和取关事件，并为有效公众号请求规则匹配。消息加密回包和下游分发仍由服务商执行 | `OA_SERVICE_URL` |
| 公众号 AI 编辑 | `internal/oaedit/{model,client,agent,prompts,agent_repository,compose}.go`、`internal/userapi/official_ai.go` | 写文案、排版、续写、审稿各按角色取一个运行快照，包含 Agent、正文、连接和计费配置。`ModelDelta` 单独传递提供商正文和 `reasoning_content`，支持思考的 SSE 客户端在正文开始前接收思考事件。写文案和续写按正文增量推送，旧客户端使用 NDJSON。AI 成稿组合写文案、排版并提供独立建议字段。审计记录 Agent、提供商和模型。 | `RoleForOperation`、`AgentRepository.Resolve` / `Available`、`Agent.Run` / `RunText`。旧 `draft` 在开流前返回不可用。 |
| 工作空间项目资料 | `internal/project/{project,files,icon,profile}.go`、`internal/userapi/projects.go` | 租户角色与成员分配取交集，浏览器直传直读，MCP 保留二进制契约，目录版本随子项更新。 | `Store.List` / `Save` / `ReadProfile` / `UpdateProfile` / `IconURL` / `Preview` / `Assign` / `Nodes` / `Read` / `SaveNode` / `DeleteNode` |
| 个人 MCP | `internal/project/tokens.go`、`internal/projectmcp/{server,permissions,contracts,query,operations}.go`、`internal/oaclient/client.go` | 工作空间和项目读写、公众号签名调用、推送确认，按本人记录工作空间审计。 | `Store.Authenticate`、`loadAccess`、`access.visible`、`CheckOA`、`ConfirmPush`、`Client.MCP` |
| 个人 MCP 密钥策略 | `internal/projectmcp/{key_policies,permissions,contracts,approval,preview}.go`、`internal/userapi/mcp_confirm.go` | `key.read` 查策略、密钥、权限及预览；`key.policy` 维护策略；`key.bind` 在授权账号内增删绑定。高风险变更由本人确认，执行时复核影响与令牌范围 | `keyOperation`、`keyChange`、`PendingAction.keyApproval`、`patch_key_bindings` |
| 个人 MCP 统计查询 | `internal/projectmcp/{analytics,analytics_access,contracts,permissions,operations,server}.go`、`internal/project/tokens.go`、`internal/analytics/{model,service,report,samples,ads}.go`、`internal/platformsetting/kv.go` | `cmd/server/main.go` 注入本地统计和代运营开关。小程序、公众号、收益共用状态工具，项目筛选独立授权。11 个只读工具见[接入说明](../integration.md#工作空间统计查询)。`Filter.AllowedAppIDs` 在读取快照前限制账号，`Sample` 记录两期样本 | `access.statRequest`、`Services.queryStats`、`Store.AnalyticsProjects`、`Service.Query`、`Repository.AgencyAdsEnabled` |
| 个人 MCP 小程序发版 | `cmd/server/main.go`、`internal/projectmcp/{miniapp,permissions,contracts,operations,approval,server}.go`、`internal/userapi/{project_tokens,mcp_workspace,mcp_confirm}.go`、`internal/adminapi/{workspace_drafts,template_imports,mp}.go`、`internal/mpdev/visibility.go` | `mp.draft` 依赖提交权限与开发者模式。`mp.direct` 仅改变模板提交、入库并提交、提审、自动发布设置的执行方式，按模式读取 project_mcp 说明。复用工作台处理器，按提交回执 version_id 提审 | `list_mp_drafts`、`import_and_commit_mp_code`、`RunMiniApp`、`Services.Recheck`、`DraftScope.Matches`、`RecordMP` |
| 个人 MCP 管理 | `internal/projectmcp/{approval,preview,project_changes}.go`、`internal/userapi/{mcp_workspace,mcp_writing}.go` | 直接创建或编辑项目，成员和关联变更、小程序手动发布及回退、OA 线上操作与付费调用需在工作台确认。缓存键 `wxcp:mcp:pending:`、`wxcp:mcp:result:` 分别保存 10 分钟。 | `Pending`、`ExecuteConfirmed`、`executeWorkspaceAction`、`runMCPWriting`、`get_mcp_operation_result` |
| 平台 MCP 维护 | `internal/mcp/{approval,approval_snapshot}.go`、`internal/adminapi/mcp_approval.go`、`internal/oaedit/agent_probe.go` | 令牌刷新、客户与授权、存储和官网、提示词恢复、Agent 测试、回调重放、点数及设置。独立功能权限键，确认缓存 `wxcp:mcp:approval:` 有效 5 分钟。 | `ReadApproval`、`Approval.Snapshot`、`Approval.Consume`、`PrepareProbe` |
| 平台 MCP 诊断 | `internal/mcp/{permissions,diagnostics,callback_diagnostics,cost_diagnostics,prompt_diagnostics}.go`、`internal/oaedit/agent_repository.go` | 按模块授权，提供平台状态、授权与回调、客户、成本、提示词、配置与 MCP 审计查询。独立权限 `callback.decrypt` 允许 `decrypt_callback_event` 按 ID 解码已验签回调，投影脱敏字段与处理错误，不重放。`get_authorizer_health` 的 `analytics_sync` 只提供当前归属的统计类别、日期、状态和受限错误标识，不返回报表或错误原文。`cost.read` 可列出访问摘要，独立权限 `image.access.read` 按访问记录 ID 查询单条生图或查图详情，含生图提示词。 | `PlatformPermissions`、`platformTools`、`PreviewAgentPrompt`、`list_ai_access_logs`、`get_image_access_detail` |
| 结构化反问与查阅 | `internal/oaedit/assistant.go`、`internal/userapi/{assistant,assistant_files}.go` | 整项目引用由 `references` 注入非空 `Material.Profile`，反问恢复重读，局部引用不带档案。SSE 多轮查阅、真实图片与授权校验，按 `wxcp:assistant:<tid>:<uid>:<appid>:<task>` 缓存问答任务 30 分钟，恢复沿用提示词快照。 | `Agent.assistantChat` / `prepareAssistant` / `Browse` / `Recheck` / `CheckImages` |
| 公众号写作助手 | `internal/oaedit/{chat,model,agent,prompts}.go`、`internal/userapi/official_ai.go` | `chat` 角色读取当前指令、正文、选区、光标和近期问答。仅对话支持 `kind: image` 块。`ChatDeleteText.valid` 仅在 `can_delete_text` 开启时允许 `delete_text`，按块 ID 核对唯一原文或完整选区。`ChatImageEdit.valid` 按块 ID 校验配图互换、前移或后移到指定块旁的操作，原位替换须有 `can_replace_image`。`ChatSettings` 提供当前摘要、原文链接、留言权限和封面状态。`chatSettings` 校验单次多项变更，原文链接限用户消息里的完整网址，封面提示词仅供允许生图的平台稿使用。对话未启用时仍可手选技能。 | `validateChat`、`Agent.chat`、`ChatTurn`、`ChatSettings`、`providedSourceURL` |
| 公众号智能排版 | `internal/oaedit/{prompts,model,agent,compose}.go`、[OA 端图文渲染](oa.md) | 独立排版和成稿共享排版要求。`layout.changes` 按块携带 `TextStyle` 和原文定位的 `Highlight`。平台稿支持引言、引用、提示框及 `accent` 主色。草稿保留预设标记和内联样式，推送时转为微信正文装饰。 | `Agent.format`、`validChange`、`platformStyle`、`renderWechatPresets` |
| 对话成稿与可选识图 | `internal/oaedit/{model,guided,agent,client,compose}.go` | `Request.Guided` 仅限 compose。ask 可返回独立 question 事件并跳过排版，write 直接成稿。成稿事件带可选 image_positions。`image_previews` 支持带 guided 的成稿、写文案、改稿、续写及允许删除正文的对话。项目识图由工具在确认范围内生成缩略图。validateGuided 核验最多 4 张 JPEG 缩略图，userMessage 将缩略图交给对应的写作或对话模型。 | `validateGuided`、`guidedPrompt`、`userMessage`、`Agent.compose` |
| 管理端 AI 提供商 | `internal/adminapi/ai_agents.go`、`internal/oaedit/{provider_repository,model_endpoint}.go` | 连接集中配置，密钥加密。按同一出站规则调用目录和模型，目录请求禁止重定向。 | `ModelRepository.Providers` / `SaveProvider` / `DeleteProvider` / `ProviderModels` |
| 平台 MCP 定价 | `internal/mcp/{pricing,ai_config_tools,calls}.go`、`internal/oaedit/{agent_billing,price_repository,image_model}.go` | 定价和生图模型分别授权，读取倍率、价格版本、当前生图模型和不可选原因。写入使用 `SaveModelBillingAudited`、`SavePriceAudited`、`SaveImageModelAudited`，成功记录与配置同事务提交。 | `list_model_billing`、`upsert_model_billing`、`list_model_prices`、`upsert_model_price`、`get_image_model`、`set_image_model` |
| 管理端 AI 模型定价 | `internal/adminapi/official_ai_prices.go`、`internal/oaedit/{agent_billing,online_pricing,price_repository,image_model}.go` | 按供应商和型号维护倍率和价格版本。支持北京时间的时段和日期覆盖、服务档、用量区间、图片按张或 Token 计费。 | `ModelRepository.ListModelBilling` / `SaveModelBilling` / `ListPrices` / `SavePrice` / `ImageModel` |
| 统一生图 | `internal/imagejob/{service,worker,storage}.go`、`internal/oaedit/{image_adapter,image_client,toapis_image,image_model,image_connection}.go`、`cmd/server/{main,image_storage}.go` | 服务商读取提示词并冻结点数，按模型适配器执行。每 5 秒轮询已受理任务，外部 CronJob 单独补偿，启动不扫描异常任务。 | `Service.Quote` / `Start` / `Query` / `Poll` / `Reconcile`、`oaedit.Generate` / `Query`、`Storage.Save` |
| 工作空间 AI 扣点 | `internal/aicredit/{service,cost,repository,model,text_hold,image,settings}.go`、`internal/adminapi/official_ai_credits.go` | 工作空间共享钱包。文本运行按累计用量冻结，点数不足时停止上游并结算可支付点数。每轮优先用供应商报告，缺失时按输出估算。整次运行结算一次。无法匹配定价的用量可进入待核对。生图按原任务报价和交付状态结算。 | `Service.Prepare` / `QuoteImage` / `BeginImageWith` / `TrackImage` / `FinishImage`、`Run.Stream` / `Finish`、`Repository.SaveConfig` / `Adjust` / `Reconcile` |
| 模型访问记录 | `internal/oaedit/{model_access,model_access_repository,client,image_client,toapis_image}.go`、`internal/adminapi/model_access.go` | `internal/aicredit/service.go` 注入文本轮次，`internal/imagejob/worker.go` 关联服务商图片任务 ID。生图请求参数和完整提示词加密保存，图片 HTTP 错误提取错误码、参数和消息，省略图片响应正文。 | `WithModelAccess`、`ModelRepository.SaveModelAccess` / `ListModelAccess` / `ModelAccessDetail` |
| AI 消耗与分析 | `internal/aicredit/{usage_repository,usage_report}.go`、`internal/adminapi/official_ai_usage.go` | 按次采集文本与生图用量，独立于计费开关。保留 Agent 与提供商归属、分类 Token、价格和原始模型成本。支持成本分析与点数流水关联。 | `Repository.ListUsage` / `UsageDetail` / `AnalyzeUsage` / `UsageOptions`；`Service.TrackImage` / `CompleteImageUsage` |
| 工作台点数查询 | `internal/userapi/workspace_credits.go`、`internal/aicredit/ledger.go` | 本空间成员读取余额和已入账或免扣点的记录，流水仅返回事项所需字段。 | `Repository.Balance` / `ListLedger` |
| 管理端 Agent 与八类配置 | `internal/adminapi/ai_agents.go`、`internal/oaedit/{agent_repository,agent_assets}.go` | 启停与共享资源写入持同一锁，角色只有一个启用指针。保存配置后，后续任务读取当前正文。 | `AgentRepository.List` / `Save` / `SetActive` / `Delete` / `ListAssets` / `SaveAsset` / `DeleteAsset` |
| 租户权限清单 | `internal/tenantperm/perm.go` | owner、admin、user 角色与可配置权限点，校验角色授予上限 | `Role`、`Key`、`ParseRole`、`Catalog`/`Lookup`/`Grantable`/`Defaults`/`Normalize`。`mp.registration.manage` 单独控制三种注册方式，仅可授予管理员，默认关闭。`mp.filing.manage`、`mp.material.view` 可授予普通成员，`mp.material.delete` 仅可授予管理员且依赖查看权限，三项默认关闭。 |
| 工作空间开发草稿 | `internal/userapi/authorizers.go`、`internal/adminapi/workspace_drafts.go`、`template_imports.go` | 来源过滤、复用平台入库和按目标小程序提交体验版 | `TenantAuthorizers.TemplateDrafts`、`ImportAndCommit`、`importTemplate`、`mpdev.ErrCommitNotSent`、`mpdev.ErrCommitSave` |
| 模板项目与入库 | `internal/mpdev/visibility.go`、`template_imports.go` | 读写项目和租户分配、管理模板归属和入库记录。工作空间入库时在模板绑定事务中复核来源及共享范围。未归项目的模板对租户不可见 | `TemplateProjectRepository.BindImport`、`TemplatePolicy.VisibleTo`、`TemplateProject.VisibleTo`、`TemplateImport.Candidates` |
| 平台设置 | `internal/platformsetting/` | 额度读写、可编辑 KV、文件存储入口及官网配置。代运营收益入口由 `kv.go` 的 `KeyShowAgencyAds` 控制，取值 0 或 1，默认 0 | `Get`/`Update`、`ListSettings`/`UpdateSetting`、`Storage`、`PublicSite`/`Site`/`UpdateSite`、`PlatformBaseURL`/`ConsoleURL` |
| 官网客户案例 | `internal/platformsetting/cases.go`、`internal/adminapi/public_site_cases.go` | `cmd/server/main.go` 通过 `NewRepositoryWithIDs` 注入取号器。路由在 `internal/adminapi/platform_tenants.go` 注册 | `SiteCase`、`SiteImage`、`PublicCase`、`PublicCases`、`ListCases`、`SaveCase`、`SetCasePublished`、`OrderCases` |
| 文件存储 | `internal/filestorage/{storage,service,repository,gfs,oss}.go`、`internal/gfs/{client,object}.go` | 一套配置，GFS V2 读取或私有 OSS 签名。确认校验票据、路径、实际类型和尺寸 | `Repository.Storage`、`Prepare`、`Confirm`、`Bound`、`Save`、`URL`、`BrowserURLs`、`Read` |
| 认证与备案资料库 | `internal/mpfiling/material.go`、`internal/filestorage/service.go`、`internal/gfs/object.go` | 工作空间资料入库、申请关联、预览签发与删除，向微信提交时按当前申请复核发送占用，内网读取 | `NewMaterialLibrary`、`PrepareMaterial`、`BindMaterial`、`AddMaterial`、`ListMaterials`、`GetMaterial`、`MaterialImpact`、`DeleteMaterial`、`ReadMaterial`、`OpenForWeChat`、`DeleteObject` |
| 文件管理配置与品牌 | `internal/adminapi/{file_storage,public_site,public_site_cases}.go` | 测试配置、直传图片、绑定业务用途 | `fileStorage`、`saveFileStorage`、`testFileStorage`、`publicSiteUploadToken`、`publicSiteUploadConfirm` |
| **初始化向导** | `internal/setup/` | 初始 token 生命周期 + 首次初始化流程 | `NewService(Deps)`、`Prepare`（启动时调）/`Initialized`/`Unlock`/`Complete(CompleteInput)`（顺序：校验凭据 → 单事务插入配置与初始化所有者 → 提交后装配）、`GenerateToken`/`HashToken`/`TokenMatches`/`WriteTokenFile`/`RemoveTokenFile`、`Store.Initialize` 接口与 `Repository`、`ErrAlreadyInitialized`/`ErrBadSetupToken` |
| **管理端接口** | `internal/adminapi/` | `/api/admin/v1` 的 handler。文件按分组切：`setup.go`/`auth.go`/`authorizers.go`/`platform.go`/`templates.go`/**`tokens.go`**/**`dispatch.go`**/`mp.go`（接口与适配器在 `registry.go`） | `New(Deps)`、`Register`、`FromRegistry`、`SetupService`/`UserStore`/`Pinger`/`Registry`（含 `Ready`/`MPDev`/`PreAuthCode`/`Reconcile`/**两个 `ForceRefresh*`**）/`AuthorizerStore`/`CallbackStore`/`ComponentSecretStore`/`Replayer`/**`EndpointService`**/`MPDevService` 接口、`requireInitialized` 就绪门、`endpointFail` 与 `internal/upstreamerr` 错误分流。**`dispatch.go` 收下推配置四端点**（同理由）。`Registry.Endpoints()` **不收 ctx、不返回错误** —— 下推配置是本地配置，没有「未初始化所以拿不到」这回事。**`tokens.go` 收「令牌」这一个主题**：两个作废端点 + 令牌审计列表（`listTokenAudit`）。两个作废端点共用 `upstreamerr.TokenFail`，拆开挂进 platform.go 与 authorizers.go 会让两个调用方隔着一整个文件各自漂移；审计列表放一起是因为它与那两个端点是同一件事的两面——一个产生流水，一个看流水。**`upstreamerr.TokenFailStatus` 统一映射**：响应走 `upstreamerr.TokenFail`、审计走 `recordForceRefresh`，两处各写一遍必然漂移，而漂移的结果是审计里的 `result_code` 与调用方实际收到的状态码对不上。`Deps` 新增 **`TokenAudit tokenaudit.Recorder`**，`Registry` 接口新增 **`TokenAuditRepo() TokenAuditStore`** |
| 小程序认证与备案 | `internal/mpfiling/{model,repository,draft}.go`、`internal/authorizer/ownership.go` | 按工作空间、AppID 和归属版本保存加密草稿。归属变更由 `guardFiling` 检查在途单，冲突返回 `ErrFilingActive` | `ScopeFor`、`SaveDraft`、`GetDraft`、`DeleteDraft`、`FinishPreparation`、`BeginSubmit` |
| 认证备案流程 | `internal/mpfiling/{service,validation,progress,callbacks,auth_sync}.go`、`internal/bootstrap/{assemble,registry}.go` | `Components.MPFiling` 由 `NewService` 装配。`syncProgress` 查单失败时仅凭匹配原申请的支付完成通知恢复认证审核中，`recoverAuthPayment` 兼容历史流水。`internal/platformsetting/kv.go` 的 `MPFilingPhone` 读取 `mp_filing_phone` | `Action`、`Application`、`Refresh`、`Options`、`Progress`（仅平台待核实操作返回 `resolve_evidence`）、`Overview` |
| 公众号小程序关联权限 | `internal/tenantperm/perm.go`、`internal/userapi/oa_handoff.go` | `OfficialMiniProgramManage` 对应 `oa.miniprogram.manage`。新空间管理员默认开启。账号页交接 `validOAPage` 支持 `mini-links`，实际操作在 OA 服务。 |
| 公众号基本信息 | `internal/mpdev/oa_profile.go`、`internal/mpdev/profile.go`、`pkg/wxopen/mp_profile.go` | `oaProfileToken` 检查公众号类型、授权状态与权限集 3，回读核验 AppID 后同步名称和头像。权限 `oa.profile.manage` 可授予普通成员，新空间管理员默认开启 | `OABasicInfo`、`SetOAAvatar`、`SetOASignature` |
| 小程序基本信息 | `internal/mpdev/profile.go`、`pkg/wxopen/mp_profile.go` | `profileToken` 检查小程序类型、授权状态和权限集。按 AppID 串行改名，刷新时按审核单查询 | `MPBasicInfo`、`CheckMPName`、`SetMPName`、`MPNameStatus`、`SetMPAvatar`、`SetMPSignature`、`MPSearchable`、`SetMPSearchable` |
| 服务商域名 | `internal/adminapi/templates.go`、`internal/adminapi/component_domain.go`、`internal/mpdev/component_domain.go`、`pkg/wxopen/component_domain.go` | 两类微信调用共用锁，写后回读。统一发布跳过相同列表，失败或结果未知时停止。审计 `platform.domain.change`、`platform.domain.publish` | `ComponentDomains`、`DomainConfirmFile`、`PublishComponentDomains`、`ComponentDomainChange`、`PublishInput`、`PublishResult` |
| 小程序业务域名 | `internal/adminapi/mp.go`、`internal/mpdev/settings.go`、`pkg/wxopen/wxadev.go` | 使用授权方令牌，区分 `third_webviewdomain` 与 `effective_webviewdomain` | `BusinessDomains`、`ChangeBusinessDomains`、`BusinessDomainSettings` |
| 小程序服务类目 | `internal/mpdev/category.go`、`pkg/wxopen/category.go` | `categoryToken` 校验账号类型与授权，直接读写微信，不保存资质图片 | `Categories`、`CategoryOptions`、`AuditCategories`、`ChangeCategory`、`UploadCategoryFile`。类型 `CategoryList`、`CategoryOption`、`AuditCategory`、`CategoryInput` |
| **代小程序开发** | `internal/mpdev/` | 四栏、commit/提审/撤回/发布/回退/校准，`auto_release.go` 负责账号锁、在审开关、发布和中断恢复（`bootstrap/assemble.go` 注入 `Deps.Cache`）、域名、隐私协议、代码模板库；三个代码审核回调处理器（幂等，重推和回放会再跑）；提审、撤回成功后经 `Deps.Events` 发 `wxc_audit_submit`/`wxc_audit_withdraw`（`events.go`） | `NewService(Deps)`、`Slots`/`ListVersions`/`Commit`/`QRCode`/`SubmitAudit`/`SetAutoRelease`/`WithdrawAudit`/`Release`/`HistoryVersions`/`Revert`/`SyncFromWeixin`/`Domains`/`SetDomains`/`Privacy`/`UploadPrivacyFile`/`SetPrivacy`/`Drafts`/`Templates`/`AddTemplate`/`DeleteTemplate`、`NewAuditSuccessHandler`/`NewAuditFailHandler`/`NewAuditDelayHandler`、`WxClient`/`VersionStore`/`ProfileStore`/**`EventSink`**/`ComponentTokenProvider`/`AuthorizerTokenProvider` 接口、`ErrNotMiniProgram`/`ErrNoTrialVersion`/`ErrAuditInProgress`/`ErrNoAuditing`/`ErrNoApprovedVersion`/`ErrMissingAppID`。版本仓储在 `mpversion`，模板可见性仓储在 `visibility.go` |
| 小程序驳回截图 | `internal/mpdev/screenshots.go`、`internal/bootstrap/assemble.go`、`cmd/server/main.go` | `recordAudit` 在驳回落库后登记，`fillAuditScreenshot` 按同单查单结果补空图或核验相同素材与提审归属证据，不覆盖不同素材。`RunScreenshotWorkers` 从当前服务领取任务，经 `wxopen.GetOfficialMaterial` 下载、核验图片并用 `filestorage.Save` 私有存档。`AuditScreenshots` 复核后用 `BrowserURLs` 签发地址 | `ProcessScreenshot`、`EnsureScreenshots`、`ScreenshotCounts`、`ScreenshotRequest`、`ScreenshotItem` |
| **小程序版本流水** | `internal/mpversion/` | `mp_version` 表读写 | `NewRepository`、`Insert`/`GetByID`/`Latest`/`LatestByStage`/`List`/`Count`/`Update`、`Stage*` 六个常量、`ErrNotFound`。无 handler/service |
| **事件下推** | `internal/dispatch/` | 授权方事件下推：管理面（配置读写）+ 数据面（转发器）。**加解密的第二处边界**（第一处是 `systemconfig`） | 管理面 `NewRepository`、`Get`/`Save`/`SaveSecret`/`Delete`、`NewService(store,box)`、`Get`（出掩码）/`Save`（首次创建才出明文）/`SaveForTenant`/`RotateForTenant`/`DeleteForTenant`（`WithTenant` 锁授权方并在事务内复核当前归属）/`SaveAllowPrivate`（平台显式放宽）/`RotateSecret`（出明文一次）/`Delete`/`ResolveDelivery`（出明文，只给转发器，租户快照非空时校验当前归属）、`Store` 接口、`Row`（密文）/`Endpoint`（service 层）/`SaveResult`；数据面 `NewForwarder(ForwarderDeps)` 实现 `callback.ReplyingHandler`、`EndpointResolver` 窄接口、`Sign`（导出供接入方与文档引用）、`DefaultTimeout`、九个 `Header*` 常量；`GenerateSecret`/`MaskSecret`/`ValidateURL`、`ErrNoEndpoint`/`ErrDisabled`/`InvalidURLError`。`public_network.go` 的 `checkPublicSocket` 在租户专用连接池中复核实际拨号地址，两个连接池都禁止跟随重定向。**无 handler.go**（不是 HTTP 入口，与 `mpdev`/`reconcile` 同形） |
| **授权方对账** | `internal/reconcile/` | 微信侧全量 appid 与本地两份列表比对；**并按需把账号信息补齐** | `Diff`（纯函数）、`Compare`、`FetchAllAppIDs`、`Run`（只读）/**`RunAndBackfill`**（写）、**`Backfill`**、`Result`/`Report`/`LocalState`/**`BackfillResult`**/**`BackfillFailure`**、`Lister`/`LocalReader`/**`Refresher`** 接口、`Label*` 三个文案常量。**`admin-cli sync-authorizers`（走 `Run`）与管理端 `/platform/reconcile`（走 `RunAndBackfill`）共用它**。补齐**跳过 LocalOnly**（微信侧查不到的拉必失败，塞进结果只会掩盖真该看的几条）、**单个失败不中断整趟**（对账的价值是把全貌摆出来）、串行不并发（个位数账号，交错日志更难对上）。`Report.Backfill` 是指针：`nil` 表示只读对账，与「补了但一个都没成」区分得开 |

### `internal/bootstrap` 的四条不变量

| 方法 | 读库自愈？ | 用在哪 |
|------|-----------|--------|
| `Initialized()` | **否**（刻意无副作用） | `platform/status`、`setup` 的守卫 |
| `Components(ctx)` / `Ready(ctx)` | **是**（singleflight 去重） | `/inner` 就绪门、**`/api/admin/v1` auth 分组就绪门**、五个 `*Provider` 适配器、管理端重放 |
| `Pipeline()` | **否**（只读原子指针） | `/wx` 两个回调端点 |
| `Assemble(ctx,cred)` | 不读库，直接装入 | `setup.Complete` 写库成功之后 |

1. **未初始化是「否定结果不缓存」的**：`Components` 每次都重新问一遍库，因为别的实例可能刚完成 setup。
   代价是未初始化期间每个请求一次单行表查询——那段时间本来就没有正常流量。
2. **`Components` 剥掉调用方的取消信号**（`context.WithoutCancel` + 自带 10s 超时）：
   singleflight 只跑第一个调用者的函数，那个请求一断连，同一飞行里**所有**等待者都会拿到
   `context.Canceled` 而不是 `ErrNotInitialized`，上层的 `errors.Is` 分流就会误走 500。
3. **`Assemble` 不走 singleflight**，且这一点不可改回去。共用 key 会让 `Assemble` 搭上一次
   正在进行的读库飞行：轻则在**完全没碰过 cred** 的情况下返回 `ErrNotInitialized`（setup 提前失败、
   凭据永不落库，错误与真实原因毫无关系），重则搭车拿到 nil 错误造成「内存跑 A、库里是 B」且再不自愈。
   去重对它也没价值——`build` 是纯 CPU、零 I/O。
4. **`Validate` 只 build 不 Store**，与 `Assemble` 分开：setup 用它在**写库之前**挡掉非法凭据。
   若装配先于写库而写库随后失败，进程就卡在「内存已初始化、库里空白」——
   `Initialized()` 返回 true 让 `Complete` 的守卫拒绝重试、`/setup` 变 404，只能重启才能恢复。

**[注意] `adminapi` 反了本仓通行的依赖方向**：`internal/adminapi` 自己定义了消费接口，
但**同时 import 了 `internal/bootstrap`** 来提供 `FromRegistry` 适配器；
而 `internal/innerapi` 只定义接口、**不 import bootstrap**，适配器由 bootstrap 侧提供
（`bootstrap/providers.go`）。两种做法都能测，但方向不一致是本轮引入的——
**后续新增消费方不要照抄 adminapi 这一侧**，按 innerapi 的方向做（消费方定义接口，提供方写适配器）。

### `internal/authflow` 文件职责

`ExchangeExpected` 供小程序注册使用，校验新 AppID 后才保存凭据。注册客户端位于 `pkg/wxopen/fastregister.go`，不跟随 HTTP 跳转。

| 文件 | 职责 | 可测性 |
|------|------|--------|
| `authurl.go` | 纯字符串构建。**`redirect_uri` 必须 URL 编码**（它自带 query，不编码则 `&` 之后会被授权页当成自己的参数，回调时参数丢一半）；**移动端链接必须以 `#wechat_redirect` 结尾且拼在 `Encode()` 之后** | 完全纯函数 |
| `service.go` | `auth_code` 换授权信息并落库 | 三个窄接口注入 fake，完全可单测 |
| `handlers.go` | 三个授权事件处理器 | 同上 |
| `exchange.go` | `Exchange` 按授权码 SHA-256 摘要用缓存锁串行兑换，授权事件和认领共用十分钟映射。`ReserveClaim` 标记授权码已用于一次浏览器认领 | 回调先到、认领先到、并发、断连、重复认领 |
| `state.go` | `StateRedirect` 生成十分钟 state 并加到回跳地址，`ConsumeState` 取出即删并校验操作人和租户，`ConsumePlatformState` 取回平台操作人绑定的原目标 | 过期、重复、跨租户与跨操作人 |

**[重要] `CompleteAuthorization` 的落库顺序不可调换**：先校验微信返回了 `authorizer_appid` 与
`refresh_token`（任一为空**不写任何东西**直接报错）→ **落 `refresh_token`，失败即整体失败** →
其后 `access_token` 与账号信息的失败**只记 Warn 不中断**。
理由：`refresh_token` **不可再生**（微信不提供查询接口），而"有账号无凭据"的半残记录
看起来像授权成功了、其实用不了。

**`authorized` 与 `updateauthorized` 共用同一处理器**（同一 struct 同一 `Handle`，只有 `kind` 不同），
处理器使用 `Exchange`，授权码已由认领兑换时复用结果。`/inner/auth-callback` 仍直接使用 `CompleteAuthorization`。

**`unauthorized` 用事件自带的 `CreateTime` 而非本地时间**（仅 `<=0` 才回退），重放历史事件时时间才对；
且刻意**不删除** `refresh_token`（商户可能重新授权，流水本身有审计价值）——
其 handler 依赖被收窄成 `AuthorizerStore`，**结构上就够不到** `refresh_token`。

**[重要] `SetAuthStatus` 在缺 `authorizer` 行时补建一条只有状态的最小行**，而非报 `ErrNotFound`。
原因：授权落库时账号信息那一步失败只记 Warn，这类账号只有 `authorizer_token` 行；若这里报错，管线会把取消授权事件标 failed。
（当初这条的后半段是「而 `/wx` 恒返 `success` + 幂等拦截 → "已取消"这个事实永远无处存放」；
**2026-08-17 起微信会重推、幂等也允许重来，所以那个"永远"已经不成立了** ——
但重推只有 3 次约 20 秒，一个必然失败的 `ErrNotFound` 三次都会失败，结论不变：
仍然该补建，而不是靠重推。）令牌服务否则还会继续拿已失效的凭据每 2 小时打一次微信。
补建走先查后写 + 撞唯一键回查转 UPDATE。

**[重要] 三处微信调用都有 40001 作废重取自愈（只重试一次）**：
`ComponentTokenProvider` 因此带 `Invalidate(ctx) error`。
不接这层的话，其它持有同一 appsecret 的系统换发 `component_access_token` 会让本服务缓存里的立刻作废，
这段窗口（最长约 2 小时）里到达的 `authorized` 事件会 40001 失败，
而按上面那条"失败即终态"，**该次授权的 `refresh_token` 就永久拿不到了**。
⚠️ 不要改用 `pkg/wxopen/api.go` 的 `ComponentAPI` facade——它是死代码，
且把 token 放在 `access_token` 查询键上，服务商接口要的是 `component_access_token`。

**管线顺序不可调换**（`callback/pipeline.go`）：先验签再解密——颠倒等于拿未经验证的数据做密码学运算。
AppId 校验用**解密后**返回的 appid，而非外层未签名信封里的 `AppId`。

**[重要] 管线路由有两个命名空间**（`callback/message.go` 的 `routingKey()`）：
服务商全局事件按 `InfoType` 分（`Register`）；**授权方事件没有 InfoType**，
按 `MsgType=event` 里的 `Event` 分，键加 `event:` 前缀（`RegisterEvent`）。
代码审核结果走的是后者 —— 早期只看 `InfoType` 的写法会让它们全部落进「未注册」分支。

**授权方事件的 appid 由管线从 URL 补进 `Message.AuthorizerAppid`**：报文体里根本没有它
（微信把 `$APPID$` 替换在路径上）。`Replay` 因此也要带 `authorizerAppID` 参数，
取自流水行的同名列；为空时代码审核处理器返回 `ErrMissingAppID`，
让人改用「与微信校准」而不是静默成功。

**已注册的处理器**（`bootstrap/assemble.go` 的 `build`，**必须在它返回之前全部注册完**——
管线一旦被 `/wx` 拿到就开始收事件，那时再补注册会漏掉窗口期内到达的推送）：

| 路由键 | 处理器 | 作用 |
|--------|--------|------|
| `component_verify_ticket` | `component.NewTicketHandler` | ticket 落库（S0） |
| `authorized` | `authflow.NewAuthorizedHandler` | 授权码换授权信息并落库 |
| `updateauthorized` | `authflow.NewUpdateAuthorizedHandler` | 同上（权限集变更） |
| `unauthorized` | `authflow.NewUnauthorizedHandler` | 置状态失效 + 记录取消时间 |
| `notify_third_fasteregister` | `mpregistration.Service.Handle` | 授权事件按报文摘要去重，匹配企业或个人任务并兑换授权、核实归属。常规授权晚到时 `internal/authflow/handlers.go` 调 `RecoverAuthorized` 核对。见 `internal/mpregistration/notification.go` |
| `notify_3rd_wxa_auth`、`notify_3rd_wxa_wxverify`、`notify_3rd_wxa_auth_and_icp`、`notify_icpfiling_verify_result`、`notify_apply_icpfiling_result` | `mpfiling.Service.Register`、`Handle` | 微信认证、年审、二合一、核身及备案结果按 InfoType 注册，不新增下游转发。`internal/callback/message.go` 支持单独备案结果的 JSON 明文，按通知内容去重 |
| `event:weapp_audit_success` | `mpdev.NewAuditSuccessHandler`（`RegisterEventAndForward`） | 直接将本地在审版本写为 `audit_ok`，开启自动发布时同时写入 `running` 并异步发布，发布前不再查微信审核状态。无在审记录时查单补录，默认不发布。原事件继续下推 |
| `event:weapp_audit_fail` | `mpdev.NewAuditFailHandler`（`RegisterEventAndForward`） | 驳回 → `audit_fail` + 落原因与截图 media_id，再下推 |
| `event:weapp_audit_delay` | `mpdev.NewAuditDelayHandler`（`RegisterEventAndForward`） | 延后不是终态，只追加备注，**不改 stage**，再下推 |
| **兜底槽位**（`SetAuthorizerFallback`） | `oaclient.Delivery` → `dispatch.Forwarder` | `internal/bootstrap/assemble.go` 装配。公众号实时消息和微信重推先匹配，命中直接回复。未命中、回放、审核和发布事件走原转发器 |

**`RegisterEventAndForward` 的组合语义**（`pipeline.go` 的 `handleAndForward`）：本地处理与下推两步都执行，本地失败也照样下推。任一步普通错误 → `2 failed` + 微信重推；本地成功但下推被跳过 → `3 skipped`，理由前缀「本地已处理；」；下游被动回复丢弃。回放同样两步都跑，租户回放只下推。

**兜底槽位只对 `SourceAuthorizer` 生效**：服务商全局的未知 `InfoType` 不该被投给某个授权方的下游，
那类一律标 `3 skipped`。它的参数类型是 `ReplyingHandler` 而非 `Handler`（支持本地和下游回包），所以 `Register`/`RegisterEvent` 仍收 `Handler`、上表七个处理器一行没改、
管线里也没有任何类型断言。

**[重要] 审核状态不轮询**：上面两个成功/失败事件是微信**推送**的，收到即更新。
不需要定时打微信查审核状态。回调丢失时的补救是管理端的 `POST /authorizers/:appid/sync`
（`mpdev.SyncFromWeixin`）——它只能权威校准**审核**槽位：微信没有提供
「当前线上版本是什么」的查询接口，`get_history_version` 返回的是可回退的历史版本，
所以线上版那一格只把列表交给使用者判断，不做自动回填。

**「授权事件处理失败 = 该次授权永久丢失」已解掉**（2026-08-17，原为待拍板项）。病根是
「落库过就算处理过」+「`/wx` 恒返 `success`」这一对，两条都被改掉了：处理器失败时管线回**空 body**
让微信重推，而 `InsertOrReclaim` 让撞键的重推能复用原来那行 `failed` 重跑一遍。
`QueryAuth` 一次瞬时失败，微信 5 秒后重推同一条 `authorized` 就会真的重试；
`authorization_code` 的 10 分钟有效期对 20 秒的重推窗口绰绰有余。
管理端的 `POST /platform/callback-events/:id/replay` 仍是超出重推窗口后的补救入口。
上线后仍建议对 `info_type in ('authorized','updateauthorized') and status = failed` 配告警
（现在它表示「重推三次都没成」，比以前严重得多）。

**两道幂等**：Redis `SetNX`（主，`wxcp:cbidem:<key>`）+ `callback_event.uk_callback_idem`（兜底）。
`SetNX` 失败时降级继续、由 DB 唯一键判重；它现在还多一个职责——**挡住并发重推**（微信约 5s 一次）。
幂等键构造见 `callback/message.go` 的 `idempotencyKey()`：`msg:`/`ticket:`/`wevt:`/`evt:` 四类，
超 128 字符转 SHA-256。无 MsgId 且带 EventKey 的 CLICK 和 SCAN 对原键与 EventKey 一起取 SHA-256，回放沿用流水中保存的键。

**[重要] DB 那道从「撞键即跳过」改成「撞键即回查」**（`repo.InsertOrReclaim`，2026-08-17）：

| 原行状态 | `InsertMode` | 后续 |
|---|---|---|
| 无（新插入） | `ModeFresh` | 正常处理，`Attempt=initial` |
| `2 failed` 且 CAS 抢到 | `ModeReclaimed` | 复用原行 id 重跑，`Attempt=retry` |
| `2 failed` 但 CAS 没抢到 / `0 received` / `1 succeeded` / `3 skipped` | `ModeSkip` | 什么也不做，回 `success` |

`0 received` 一律跳过：「另一实例正在处理中」与「某实例崩了留下的残行」在这里区分不开，
跳过是安全的一侧（微信 20 秒就放弃重推，等不到任何残行超时窗口）。残行的补救是管理端筛
`status=0` 且 `received_at` 偏早的记录走回放。
**那条 CAS 是全仓唯一允许用 `RowsAffected` 判命中的地方**，理由写在方法注释里
（`WHERE process_status=2` 配 `SET process_status=0` 保证命中必然产生真实变更）。

**[重要] 失败路径的顺序不可颠倒**：`MarkProcessed(failed)` → `mc.Del(幂等键)` → 回 `Retriable`。
反过来会留下一个窗口：重推在这中间到达，`SetNX` 放行（键没了），回查却看到行还是 `received`
→ `ModeSkip`，白白烧掉一次重推机会。按这个顺序，**任何观察到 Redis 键消失的重推，
必然也观察到 DB 行是 `failed`**（与 `token.Refresher.ForceRefresh` 的「先清库再删缓存」同一条论证）。
`Del` 失败只记 Warn 仍返 `Retriable`，代价是本轮重推全卡在 `SetNX`（TTL 5 分钟 > 微信 20 秒窗口），
靠回放补 —— **不为此加重试**：Redis 挂了的时候 `SetNX` 本来就已降级放行，两条降级路径互补。

**[重要] 落库与状态更新一律走 `context.WithoutCancel(ctx)` + 2s 超时**（`pipeline.go` 的 `persistCtx`）。
`Process` 拿的是 `c.Request.Context()`，微信在 5 秒时断连会取消它；若 `MarkProcessed` 跟着被取消，
「微信把我们等超时了」这件事会连一条流水都留不下 —— 而那恰恰是最需要排障的一类失败。
**转发本身不剥取消信号**：微信都不要了，继续打下游没意义。

## 数据表

| 表 | 仓储 | 说明 |
|----|------|------|
| `component_secret` | `internal/component/repository.go` | 服务商级**运行时**凭据（`verify_ticket` / `access_token` 各一行），`(component_appid, kind)` 唯一。`updated_at` 是「最近收到 ticket 的时间」健康信号，`platform/status` 直接读它。`ClearAccessToken` 是人工作废入口，**只清 `access_token` 那一行的值与过期时刻**（清值不删行，id 与 `created_at` 留着）。**与静态配置的 `system_config` 分表**，见下 |
| `callback_event` | `internal/callback/repository.go` | 回调流水 + 第二道幂等。`process_status` **0 收到 / 1 成功 / 2 失败 / 3 跳过**（3 是 2026-08-17 新增，语义「已落库、明确决定不处理」，理由写在 `process_error`——那一格此时存的不是错误）。`payload` **有意落全量明文**（含凭据）支撑审计与重放；`raw_encrypted` 存原始密文供从验签起点重放。两列都**不进列表查询**（`listColumns` 排除），平台单条详情返回明文。`tenant_id` 在授权方回调入库时记录，重推保留原快照，归属读取失败时写 NULL |
| `authorizer_endpoint` | `internal/dispatch/repository.go` | 授权方事件下推配置，`authorizer_appid` 唯一。`secret_enc` 是 AES-256-GCM 密文（主密钥同 `system_config`），但语义相反——它由**本服务生成并签发给下游**，不是微信凭据，所以允许在生成的那一次响应里出明文。**严格逐授权方配，没有全局默认**：没配 = 不转发（流水标 `3 skipped`）。保留 `enabled` 让下游维护窗口能临时停推而不丢密钥。`public_only` 随地址保存。租户写入 `1`，平台普通编辑沿用现值，显式 `allow_private: true` 时可置 `0`。下推配置独立存储，更新微信账号信息时沿用原配置，归属迁走时由归属事务清理 |
| `authorizer_token` | `internal/authorizer/repository.go` | 授权方令牌。**写入只有三个窄方法**：`SaveRefreshToken`（只动 refresh 列）、`SaveAccessToken` 与 `ClearAccessToken`（都只动 access 列）——全覆盖的 `UpsertToken` 已删除，因为"漏带字段静默清空"的形态曾两次发作 |
| `authorizer` | `internal/authorizer/repository.go` | 授权方账号信息与授权状态。`SaveProfile` 更新账号资料，`SyncIdentity` 同步已生效的名称与头像，`mp_name_audit_id` 保存最近改名审核单号（0 表示无），`SetAuthStatus` 更新授权状态和对应时间，`ownership.go` 更新 `tenant_id` 和 `tenant_bound_at`。`raw_info` 保存微信 `authorizer_info` 子对象的解析前快照 |
| `system_config` | `internal/systemconfig/repository.go`、`internal/platformsetting/kv.go` | `singleton='X'` 唯一保留给服务商凭据和初始化。运营配置使用 `singleton=NULL`，按 `config_key` 唯一，记录值和备注。`wechat_callback_origin` 保存微信回调的 HTTPS 根地址，供向导和系统设置生成接收 URL。文件存储配置单独管理。额度等基础 KV 由 CLI 迁移。`integration_origin` 保存下游签名接口的 HTTPS 根地址，由 `sqls/develop/develop.sql` 预置为空。工作台域名四项见 `internal/platformsetting/console.go` 的 `ConsoleOrigins`、`RedirectHosts` 和 `ProjectMCPOrigin`，由 `sqls/develop/develop.sql` 预置 |
| `storage_config` · `storage_file` | `internal/filestorage/repository.go` | 单例配置 `id=-1` 和加密凭据。统一文件记录按 `provider,storage_origin,file_key` 唯一，切换来源后禁止串读 |
| `oa_ai_provider` · `oa_ai_agent` · `oa_ai_role` | `internal/oaedit/{provider_repository,agent_repository}.go` | 提供商连接与加密密钥、Agent 模型和配置引用、五个预置角色的启用指针。对话角色 ID 为 -5，默认停用。 |
| `workspace_project` · `project_member` · `project_authorizer` | `internal/project/project.go` | 项目基础资料、工作空间成员行及微信账号关联。档案在 `workspace_project.profile` 可空 JSON 列。项目图标由 `icon_storage_id` 标识，原 `icon` 保留旧文字。 |
| `workspace_analytics_day` | `internal/analytics/repository.go` | 按空间、AppID、归属版本、类别与统计日保存最近一次成功快照和本次状态。DDL 在 `sqls/release/v0.0.200.sql` |
| `project_node` | `internal/project/files.go` | 目录父子关系、名称、版本、文本或统一 `file_id`。可空 sort_order 记录同级顺序，SaveNode 在项目事务内调用 orderSiblings，未排序项按名称排列。 |
| `project_mcp_token` | `internal/project/tokens.go` | 个人令牌摘要、指纹、成员、版本与吊销时间。`loadTokenGrants` 在同一快照批量读取功能及资源。 |
| `mcp_tokens` | `internal/mcp/{token,token_service,token_repository,permissions}.go` | 平台令牌摘要、指纹、签发人、版本、到期及吊销状态。签发与编辑在令牌事务内按差量维护功能授权。 |
| `mcp_project_grant` | `internal/mcpgrant/repository.go`、`internal/project/tokens.go` | 个人令牌按 `token_id, resource_type, resource_key` 唯一。`project` 对应项目 ID 或 `*`，`authorizer` 对应 AppID 或 `*`。两个通配符互相独立。`Token.AllowsAppID` 结合 `loadAccess` 按当前成员可见账号筛选。`Resources` 批量读取，`SaveResources` 按差量修改。 |
| `mcp_function_grant` | `internal/mcpgrant/repository.go`、`internal/mcp/{token_repository,approval}.go`、`internal/project/tokens.go` | 两端共用，按 `token_kind, token_id, permission_key` 唯一。来源 `personal` 和 `platform` 分开，所有授权账号共用该令牌的功能集合。`Features` / `SaveFeatures`。 |
| `mcp_call_logs` | `internal/mcp/{server,calls}.go` | 记录工具、令牌 ID、目标引用 `target_ref`、结果码、耗时，不保存参数或凭据。成功写入和 `internal/oaedit/configaudit.go` 的审计回调在同一事务提交。 |
| `oa_model` · `oa_model_selection` | `internal/oaedit/{agent_billing,model_repository}.go` | `oa_model` 按提供商和型号保存倍率和计费 ID，旧用量上限列供历史数据兼容。`oa_model_selection` 供旧绑定迁移。 |
| `oa_model_price` | `internal/oaedit/price_repository.go` | 按模型配置保存生效时间、旧版 Token 档及在线规则 `online_config`，在线规则覆盖文本及图片计价。旧模型成本一次迁入负 ID 基准版本 |
| `oa_credit_config` · `oa_credit_wallet` · `oa_credit_entry` | `internal/aicredit/repository.go` | 平台计费启用状态及点值。按工作空间维护可用、冻结和消耗，记录调整与逐次模型结算。旧模型上限字段供历史迁移使用。 |
| `oa_ai_model_access` | `internal/oaedit/model_access_repository.go` | 一次上游模型 HTTP 访问一条，保留运行编号、轮次、访问状态、请求编号和毫秒耗时。独立密文列 `payload_enc` 存放报文详情。 |
| `oa_ai_usage` | `internal/aicredit/{usage_repository,usage_report}.go` | 逐轮模型调用、分类用量及成本。时间以 UNIX 毫秒记录，人民币成本保留 14 位小数，可关联整次点数流水。 |
| `oa_prompt` · `oa_prompt_version` | `internal/oaedit/agent_assets.go` | `oa_prompt.content` 保存人设、工作内容、规则、技能和共享片段的当前正文。`ReadFragments` 由 stage 装载，`PromptSnapshot.assemble` 组装。`oa_prompt_version` 保留升级前的历史。 |
| `mp_version` | `internal/mpversion/repository.go` | 小程序版本流水。一行 = 一次 commit 产生的版本尝试，`stage` 随流程推进。**体验版必须本地记账**：微信有 `POST /wxa/commit` 却**没有**把体验版信息查回来的接口。**刻意不加 `(appid,user_version)` 唯一键**——微信允许用同一版本号反复 commit 覆盖体验版。索引用 `created_at` 而非设计稿写的 `id`（Redis INCR 不保证单调）。`committed` + `audit_id≠0` 表示**审核被撤回后退回体验版**。`FinishAudit` 使旧待发布版变为 `audit_expired`。本次提审的选择和结果由 `auto_release`、`auto_release_status`、`auto_release_error` 保存 |
| `mp_audit_screenshot` | `internal/mpversion/screenshots.go` | 逐图任务及存档。`mp_version` 保存 `AuditEvidence`，`ScreenshotOwnedBy` 核验提审绑定及截图来源。`Ensure` 按账号、版本、审核单和素材摘要去重，`Claim` / `Finish` 校验租约，`ScreenshotStates` 查询，`RetryScreenshot` 对失败图限频重试 |
| `image_job`、`oa_model.image_adapter` | `internal/imagejob/`、`internal/oaedit/agent_billing.go` | `sqls/develop/develop.sql`。按租户、操作人、公众号和请求键幂等，持久化配置快照、上游任务号、执行权、钱包引用和文件结果 `storage_result`。 |
| 公众号运营历史表 | [OA 数据表](oa.md#运营数据表) | 15 张 `official_*` 表由 OA 负责。原库只保留切换前历史快照，服务商计费按 `oa_credit_entry.stages` 的 `async_image` 标记处理到期冻结。 |
| `mp_registration_attempt` | `internal/mpregistration/{repository,direct_store}.go` | 记录注册方式、发起端与身份、加密任务和核实依据、操作记录。公众号来源、票据摘要及直注册在办主体各有唯一约束 |
| `mp_filing_application`、`mp_filing_material` | `internal/mpfiling/` | `active_appid` 唯一占用当前申请，`revision` 防止两端覆盖。加密保存表单和资料详情，`material_refs` 关联资料位，`sending` 保护发送中的引用 |
| `token_audit` | `internal/tokenaudit/repository.go` | 令牌申请审计流水。**append-only、无唯一键、不参与幂等**，因此「先查后写」那条禁令在这里没有适用场景。**绝不落 token 值本身**——与 `callback_event.payload` 的差异要分清：那张表有意存明文是为了支撑**重放**，审计没有重放需求，存了就是纯增加泄露面。`target_appid` 一列通吃两类令牌（服务商令牌填服务商自身 appid），靠 `token_kind` 区分归属，于是「按账号查」不必 union。**刻意不给 `caller` 建索引**：写多读少的表，每条二级索引都摊在每次 INSERT 上，而 caller 基数极低、选择性差。`Prune` 是唯一的删除入口，分批 `DELETE ... LIMIT` 避免大事务锁表（**全仓第二处允许用 `RowsAffected` 的地方**：DELETE 的已变更行数就是已删行数，不存在「已匹配 vs 已变更」的歧义） |
| `admin_user` | `internal/adminuser/repository.go` | 平台管理员账号。`role` 默认 `admin`，`owner_marker` 的唯一索引约束唯一所有者。密码用 bcrypt，状态或密码变更递增 `session_version` |
| `account` | `internal/account/repository.go` | 租户全局账号。手机号唯一，`nickname` 可留空，`tenant_quota` 为 NULL 时使用平台默认值。状态或登录凭据变化时递增 `session_version` |
| `tenant` | `internal/tenant/repository.go` | 租户、owner 与创建者。自助创建占额度，注销释放额度。`identifier` 全平台唯一且只在创建时写入，`remark` 可留空，`developer_mode` 默认关闭 |
| `tenant_member` | `internal/tenant/repository.go` | 账号与租户间的成员关系，记录 owner、admin、user 角色 |
| `tenant_role_permission` | `internal/tenant/repository.go` | 每租户一份 admin 和 user 的角色配置，一行一个权限点 |
| `platform_setting` | `internal/platformsetting/site.go`、`internal/sms/providers.go` | 预置行 `id=-1`。官网和系统设置共用 `system_config.console_origin` 配置键，旧 `console_url` 和额度列供迁移。保存加密的短信供应商配置、平台图标、公众号关注信息。备案字段 `icp_number`、`icp_url`、`police_number`、`police_url`、`police_icon_storage_id`。品牌使用 `public_site_icon_storage_id` 和 `wechat_qrcode_storage_id` |
| `public_site_case` | `internal/platformsetting/cases.go` | 名称、标签、简介、有序文件 ID 数组 `storage_screenshots`、小程序码 `qrcode_storage_id`、`published`、`sort_order`。新增及批量排序共用平台设置行锁 |
| `open_account`、`open_account_binding` | `internal/openaccount/repository.go` | 空间内按 OpenAppID 唯一的分组，按授权方保存归属、绑定版本与核实状态 |
| `mp_login_user` | `internal/openaccount/{mp_login,mp_users}.go` | 内网和签名换码共用 `CollectMPLogin`，`RecordMPLogin` 按空间、小程序、归属版本和 OpenID 累计。`ListMPUsers` 仅关联当前有效绑定的无冲突 UnionID |
| `mp_union_identity` | `internal/openaccount/identity.go` | 按 `(binding_id,openid)` 唯一，保存小程序 UnionID 及冲突标记 |
| `tenant_access_key` | `internal/tenant/access_keys.go` | 工作空间 AccessKey、AES-GCM 加密的 `secret_enc`、有效期、吊销时间、版本与五项兼容期开关。`checkKey` 同一查询读取模式和账号范围，`CheckKeyAction` 按 ID 复核操作 |
| `access_key_authorizer` | `internal/tenant/access_keys.go` | 兼容阶段的密钥 AppID 范围。切换后只查策略绑定，空绑定不回退 |
| `access_key_policy_state`、`access_key_policy`、`access_key_policy_binding` | `internal/tenant/key_bindings.go`、`internal/authorizer/ownership.go` | 数据库切换状态，系统、旧版和自定义策略，按密钥、策略和 AppID 唯一的绑定。迁出账号时一并清理新旧授权 |
| `member_authorizer` | `internal/tenant/assignments.go` | user 的授权方分配 |
| `tenant_invitation` | `internal/tenant/invitations.go` | 手机号邀请和处理状态 |
| `template_project`、`template_project_tenant`、`template_project_source`、`template_project_assignment`、`template_import` | `sqls/develop/develop.sql` | 项目范围、租户分配、项目与开发 AppID 的多对多关联、模板归属与入库记录 |
| `operation_log` | `internal/oplog/repository.go` | 写操作审计，按发生时的租户分页和筛选 |

`authorizer.tenant_id`、`authorizer.tenant_bound_at` 和 `callback_event.tenant_id` 的 DDL 见
`sqls/develop/develop.sql`，归属写入与流水过滤在 P4 接入。

DDL 三个目录：`sqls/develop/develop.sql`（未归档增量，新 DDL 只追加到这里）、`sqls/release/v<版本>.sql`（已冻结增量，存量库升级用）、`sqls/full/v<版本>.sql`（每版完整 schema，新装用；由 `/sql-archive` 按「上一版完整脚本 + 本版增量」拼接，永不手改）。写入一律**先查后写**（项目禁用 `ON DUPLICATE KEY UPDATE`），
并发撞唯一键用 `database.IsDuplicateKey(err, "<索引名>")` 判定后回查转 UPDATE。

## 基础设施

| 模块 | 目录 | 职责 |
|------|------|------|
| 公网地址判定 | `internal/publicnetwork/address.go` | 验证解析后的公网 IP 和拨号目标，供租户事件下推和后台 AI 模型出站复用。 | `IsPublicIP`、`CheckSocket` |
| 配置 | `internal/config/` | `Load()` 读全部 env，读之前先由 `dotenv.go` 的 `loadDotEnv()` 把 `.env` 补进环境（`ENV_FILE` → 可执行文件上一级 → 当前目录，**已有环境变量优先**，坏行报错并只报行号不回显内容）。**服务商四件套不在这里**——只校验 `DB_NAME` 与 `CONFIG_ENCRYPTION_KEY`（必填、hex、64 字符，启动期就校验，否则故障点离病根很远）。`ComponentConfig` 类型仍在本包，但值来自 `system_config`。`DispatchConfig.Timeout` 来自 **`DISPATCH_TIMEOUT_MS`**（默认 3500，**须在 1..5000，越界启动失败**——微信只给 5 秒，配到那之后每条回调都白等一场）。**`AuditConfig`**（`TOKEN_AUDIT_ENABLED`/`_QUEUE_SIZE`(256..65536)/`_BATCH_SIZE`(1..1000 且 ≤ QUEUE_SIZE)/`_FLUSH_MS`(100..10000)，**越界启动失败**——把 QUEUE_SIZE 打错成 40 时兜底会让它安静地跑着并大量丢记录）与 **`OpsConfig`**（`OPS_TOKEN`，**留空即 `/ops` 整组不注册**）。`NewLogger()` slog + lumberjack 轮转，文件不可写时告警回退 stdout |
| 数据库 | `internal/database/` | `Open()` 连接池 + 5s ping；`IsDuplicateKey(err, indexName)` **必须比对索引名**（1062 不区分 PRIMARY 与业务键） |
| 发布 SQL | `internal/sqlscript/` | `Split` 切分 SQL，`Execute` 用同一 MySQL 会话持锁并逐条执行。只跳过单次新增列或索引的对应重复错误。 |
| 缓存 | `internal/cache/` | `Cache` 与 Local/Redis 实现，`New(ctx, cfg)` 构造并探活。`auth_local.go`、`auth_redis.go` 提供按值原子续期 `RefreshIfEqual`（OA 会话代际）、原子消费、条件更新、滑动计数、额度预留和索引会话操作 |
| 租户账号与授权配置 | `internal/config/tenant_auth.go` | `LoadTenantAuth` 读取 `CAPTCHA_PROVIDER` 和 OA 入站凭据。扫码回调按系统设置取首个主机。 |
| 响应助手 | `internal/httpx/envelope.go`、`subcode.go`、`inner.go` | 标准信封入口 `OK`/`Created`/`NoData`/`ErrorL`/`ErrorS`/`Fail`，操作审计用 `Result` 取实际响应码。通用错误子码为 `code*100`。`InnerOK`/`InnerFail` 写兼容信封，并设置 `InnerCodeKey`/`InnerMsgKey` 供令牌审计读取 |
| 操作审计 | `internal/oplog/` | `Middleware` 记录已认证的写操作，`SetActor`/`SetTarget`/`SetDetail` 补充快照，`SetFailure` 标记返回恢复数据的部分失败，`Repository.Append`/`List` 追加与查询。`adminapi.API.write` 使用当前平台账号 ID 与用户名。手机号查看通过 `Writer.Append` 同步追加记录 |
| 上游错误 | `internal/upstreamerr/errors.go` | 共享 `MPFail`、`TokenFail`、`TokenFailStatus`，保留管理端原有子码、状态码和文案 |
| 集成测试库 | `internal/testdb/testdb.go` | `Open` 读取 `WXC_TEST_DSN` 并锁住共享测试库，`IDGen` 为测试构造本地取号器，`Exec` 执行造数与清理 |
| 中间件 | `internal/middleware/` | `RequestID`（透传/生成 `X-Request-ID`）、`Recovery`（panic→500 信封+堆栈）、`AccessLog`（**日志调用在 defer 里**，否则 panic 路径丢日志）、`RequireInitialized(chk, logger)`（`/inner` 就绪门：`ErrNotInitialized`→1005，其余就绪失败→1003 + Error 日志；收 `InitializedChecker` 接口而非 bootstrap 具体类型，签名里不出现具体类型） |
| 版本信息 | `internal/version/` | `Version`/`BuildNum`/`BuildTime` 三个变量由部署脚本用 `-ldflags` 在编译期注入（`scripts/deploy-lib.sh` 的 `stamp_version`），未注入时为 `dev`/`0`/`unknown`；另出 `Info` 快照与 `DisplayBuildTime()`/进程启动时间。当前只被 `cmd/server/main.go` 的启动日志用。**不 import 任何 `internal/` 包**——它被 `cmd/` 与将来的版本端点引用，零依赖才不会在装配顺序里制造环。时区用 `time.FixedZone("CST", +8h)` 而非 `LoadLocation`：部署产物是 `CGO_ENABLED=0` 静态二进制，目标机未必有 tzdata |
| 主键取号 | [公共库 `idgen/`](common.md) | `id = offset + (raw-1)*step`，key `wxcp:idseq:<表名>`，只发正数（负数区间预留系统预置） |
| 微信客户端 | `pkg/wxopen/` | 裸 `Client`（token 当参数，供签发 token 自己用）+ `ComponentAPI` facade（注入 TokenProvider，40001/42001/40014 作废重取**只重试一次**）。代小程序接口在 `wxatemplate.go`（服务商级，4 个）与 `wxadev.go`（授权方级，14 个）——**两族的查询键名都是 `access_token`，只是令牌归属不同**，与 `/cgi-bin/component/*` 那族用 `component_access_token=` 刚好相反。`GetRaw` 供二维码取图片二进制（失败时微信仍回 JSON errcode，先探再当图片用）。**传输层剥离 `*url.Error` 的完整 URL**——否则 query 里的凭据会随任何网络失败进日志。`do` 统一探测响应体里的 `errcode != 0` 并返回 `*APIError`（微信失败是 HTTP 200 带 errcode，不查就会静默拿到全零值） |
| 企业、个人小程序注册 | `pkg/wxopen/direct_registration.go` | `RegisterMiniProgram` 用服务商令牌发起或查询，个人使用新版参数 |
| 小程序认证备案客户端 | `pkg/wxopen/{mp_verification,mp_filing,mp_filing_types}.go` | `GetMPReleaseTime`、`VerifyMiniProgram`、`QueryMiniProgramAuth`、`ApplyFiling`、`GetICPEntranceInfo`、`GetOnlineICPOrder`、`SubmitAuthAndICP`、`QueryAuthAndICP`，以及认证和备案材料上传、核身与字典。单独认证使用 `VerificationResult`。 |
| 公众号菜单客户端 | `pkg/wxopen/official_menu.go` | `Client.GetMenus`、`CurrentMenu`、`CreateMenu`、`AddConditional`、`DeleteConditional`、`DeleteMenu`、`TryMatch`、`MenuTags`。`MenuButton`、`MenuRule` 和 `MenuList` 保留微信历史字段和字符串 ID。`CurrentMenu` 保留手工菜单原文。 |
| 微信加解密 | `pkg/wxcrypto/` | `Sign`/`VerifySignature`（常数时间比较）、`New`/`Decrypt`/`Encrypt`（AES-256-CBC + PKCS7，明文 `random(16)+len(4,大端)+msg+appid`） |
| 静态加密 | [公共库 `secretbox/`](common.md) | AES-256-GCM，供服务商三项密钥在 `system_config` 里静态加密。`New(hexKey)`（主密钥 32 字节 / hex 64 字符）、`Seal`（每次重取随机 nonce，同一明文两次结果必然不同）、`Open`。**任何解密失败一律返回同一个 `ErrDecrypt`**，刻意不区分「密钥错」与「密文坏」——区分等于给攻击者一个预言机。**主密钥格式错误时不 `%w` 包裹底层错误**：`hex.InvalidByteError` 的文本里带着那个非法字节本身，而入参正是根密钥。不 import 任何 `internal/` 包 |

## 入口

| 二进制 | 目录 | 说明 |
|--------|------|------|
| `server` | `cmd/server/` | HTTP 服务。装配顺序：config → logger → DB → cache → idgen → secretbox → systemconfig → **tokenaudit（`newTokenAuditRecorder`）** → `bootstrap.New` → `setup.Prepare` → innerapi → adminapi → userapi（`newUserAPI`）→ **opsapi（`newOpsAPI`，未配 `OPS_TOKEN` 返 nil）** → router。**凭据相关的组件不在 main 里构造**，全部收在 `bootstrap.build`。含 SIGINT/SIGTERM 优雅关闭；**审计 recorder 的 `Close` 排在 `srv.Shutdown` 返回之后**并复用同一个 10 秒预算——那时才没有请求还在往队列里写，drain 才收得干净 |
| `admin-cli` | `cmd/admin-cli/` | 运维 CLI。`sync-authorizers` 需要完成 `/setup`。`migrate-platform-settings` 只装配数据库配置。`execute-sql` 在需要迁移存量 MCP 授权时额外装配 Redis 取号。 |

**[重要] `setup.Prepare` 只在「已初始化但装配失败」时让进程启动失败**（典型原因：`CONFIG_ENCRYPTION_KEY`
被换过，`system_config` 里的密文解不开）。**不能静默降级成未初始化**——那会诱使运维重走 `/setup`，
一走就把本来好好的配置覆盖掉。未初始化则是正常路径：生成初始 token、WARN 打日志并落盘，返回 nil，
服务照常监听端口。多实例下只有抢到 `SetNX` 的那个实例生成 token，其它实例共用同一份摘要做校验
（否则「日志里的 token 只能解锁某一个实例」）。

**admin-cli 子命令**：

| 子命令 | 作用 | 关键限制 |
|--------|------|---------|
| `import-official-ai` | 导入旧环境变量配置。仅在升级 SQL 后、首次切换前运行。 | `AgentRepository.ImportLegacy`，加密保存提供商并幂等预置四个启用 Agent。 |
| `execute-sql --file PATH [--count]` | 执行指定的发布 SQL，记录操作、行号和 MySQL 错误码 | 复用服务的数据库配置。`--count` 仅统计语句数。含共享提示词标记的升级脚本执行后调用 `oaedit.ValidateStoredPrompts`。含 `-- MCP relational grants.` 标记时由 `cmd/admin-cli/{execute_sql,mcp_grants}.go` 的 `migrateMCPGrants` 分令牌迁移历史范围和权限。 |
| `migrate-platform-settings [--rollback \| --from-legacy]` | 手动预置平台 KV，或按指定方向同步两项旧额度 | `cmd/admin-cli/migrate_platform_settings.go`，事务内执行。 |
| `migrate-file-storage [--execute \| --verify] [--server-only]` | 预检、迁移或核验历史文件配置和业务引用 | `cmd/admin-cli/{migrate_file_storage,verify_file_storage}.go`，OA 迁移连接仅由流水线通过 `OA_MYSQL_DSN` 提供。不搬运文件 |
| `sync-authorizers [--dry-run]` | 拉微信侧全量 appid 与本地对账 | **[重要] 能发现"微信有本地无"，但补不回凭据**——`api_get_authorizer_list` 只返回 appid 不返回 `refresh_token`。分页三条终止条件：不足一页 / 返回 0 条 / `maxPages` 安全阀（**耗尽时返回 `nil` 报错，不返回部分结果**，否则对账结论会错得离谱却看不出来） |

**[重要] 对账的"本地有没有"以凭据为判据，不是以账号信息行为判据**：
判据是 `ListAppIDsWithRefreshToken`（`authorizer_token.refresh_token <> ''`），**不是** `ListAppIDs`（`authorizer` 表）。
原因：两张表本来就可能不同步——**账号信息可再生**（拉一次微信即可），**凭据不可再生**。
用账号信息行当判据，遇到「有凭据但缺账号信息」就会误报成"需要商户重新授权"，
而那是本项目最不该发的指令。
授权落库时账号信息那一步失败只记 Warn 不中断，所以 `authorizer` 表可能比凭据表少。

四类输出，前后两类**语义相反，文案刻意写死不可混**：

| 标签 | 含义 | 要不要商户操作 |
|------|------|--------------|
| `[需要商户重新授权]` | 微信有、本地无 `refresh_token` | **要**，且本命令补不回 |
| `[建议核实]` | 本地有 `refresh_token`、微信侧无 | 可能已取消授权但事件丢失 |
| `[可后续补拉账号信息]` | 本地有 `refresh_token` 但缺 `authorizer` 行 | **不要**，拉一次账号信息即可 |
| 两侧都有 | 正常 | — |

## 部署

| 文件 | 职责 |
|------|------|
| CI 部署流水线 | 正式发布检出 `RELEASE_TAG` 指定的注解 tag，配置下发到构建临时目录。`ONLY_ADMIN` 只部署 CLI。流水线由部署环境维护。 |
| `scripts/deploy.sh` | 校验 `wxc_tag` 指向 `HEAD` → 校验配置 → 构建 server 与 admin-cli → `deploy_release_sql` → `deploy_all`。增量取自该 tag，在首台机执行成功后再部署。 |
| `scripts/deploy-lib.sh` | `deploy_all` 按顺序调用 `deploy_to_host`。先检查密钥并用 server.sh stop 摘流停服，再 rsync，start 健康回流并用 status 复核，失败即停止。**`sync_env_file`**：重启前 rsync `.env`（0600）；**`sync_config_dir`**：`wxc_config_dir`（与 `wxc_env_file` 二选一）的顶层文件逐个 rsync 到部署目录（0600，不 `--delete`），`check_config_dir` 构建前校验（只收普通文件、须含 `.env`、拒绝保留名与 `.env.host`）；两者共用 **`guard_master_key`**：**目标机已有主密钥且不同则拒绝覆盖**（比 sha256，`wxc_allow_key_change=1` 放行）；成功后写 `.deployed-rev` 与 `.deployed-config-version` |
| `scripts/server.sh` | 目标机控制脚本（start/stop/restart/status）。启动前 source `.env` 再 source **`.env.host`**（本机专属，如 `GOMEMLIMIT`，部署从不碰）。发布摘流量**可选**，只读本机 **`.lb.conf`**（`LB_CONF_FILE` 可覆盖；不存在即不摘）。未初始化时提示去 `LOG_FILE`（未配则 nohup 日志）grep 初始 token |
| `Dockerfile` / `.dockerignore` | 多阶段构建：`/app/bin/server`（ENTRYPOINT）+ `/app/bin/admin-cli`，`/app/sqls/develop.sql` 供测试迁移 Job 使用。非 root，日志走 stdout，数据卷 `/app/data`（初始 token 落这里），`HEALTHCHECK` 探 `/health`。工作区根 `docker-compose.yml` 用它起体验环境 |

## 开放平台账号装配

- `cmd/server/main.go` 通过 `openaccount.NewRepository/NewService`、`internal/bootstrap/providers.go` 的 `Registry.OpenAccountClient` 装配关系管理和登录采集。`cmd/server/tenant_auth.go` 向用户 API 注入 `OpenGroups`、`OpenAccounts`、`UnionIDs`、`OAUnionID`。
- `pkg/wxopen/open_account.go` 的 `GetOpenAccount`、`CreateOpenAccount`、`BindOpenAccount`、`UnbindOpenAccount` 调用微信。仅 89002 代表未绑定。
- `internal/userapi/oa_integration.go` 的 `oaSnapshot` 为账号、会话、任务和网页换码提供 `open_account`。网页换码前后核对版本。服务商向 OA 签名调用 `POST /internal/oa/unionid`，两端契约测试见 `internal/userapi/unionid_contract_test.go` 和[公众号地图](oa.md)。

## 公众号开放能力的服务商适配

- `internal/authorizer/tenants.go` → `OABinding`：核对账号大小写、类型、当前有效归属及撤权时间，向 OA 提供归属版本，与开放平台绑定版本独立。
- `internal/bootstrap/providers.go` → `OAExchangeWebCode` 复用服务商令牌；`pkg/wxopen/officialoauth.go` 调微信代公众号换码与用户信息，只回身份标识。身份不完整或 OpenID 不一致时，`ErrOfficialOAuthIdentity` 由 `oaOAuthExchange` 映射为 `internal/httpx/subcode.go` 的 `SubOAInvalidIdentity`（50201）。
- `internal/config/tenant_auth.go` / `cmd/server/tenant_auth.go`：`OA_INBOUND_ACCESS_KEY` 与 `OA_INBOUND_ACCESS_SECRET` 成对配置，出站优先使用 `OA_SERVICE_URL`，未配置时使用 K3s 注入的同命名空间 OA Service 地址，官网来源、工作台和公众号网页授权地址由 `internal/platformsetting/console.go` 按请求读取，服务间签名要求 Redis。`/inner` 与工作空间取令牌契约保持兼容。
