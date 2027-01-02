# 微信服务商功能总览

本工作区采用单服务商模式，覆盖微信开放平台允许第三方平台为公众号、服务号、小程序、小游戏代实现的能力。服务商面向多个租户，授权方终端用户体系、业务规则和业务会话由下游服务负责。

## 子仓库清单

| 子仓库 | 功能清单 | 内容 |
| --- | --- | --- |
| 服务端 | [GitHub](https://github.com/qiuxsgit/wx-component-pro-server/blob/master/FEATURES.md) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-server/blob/master/FEATURES.md) | 微信接口、回调、下游接入及运维能力 |
| 管理端 | [GitHub](https://github.com/qiuxsgit/wx-component-pro-admin/blob/master/FEATURES.md) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-admin/blob/master/FEATURES.md) | 管理页面、操作流程和权限提示 |
| 公开站 | [GitHub](https://github.com/qiuxsgit/wx-component-pro-public/blob/master/FEATURES.md) · [Gitee](https://gitee.com/qiuxsgit/wx-component-pro-public/blob/master/FEATURES.md) | 客户页面、能力说明和接入资料 |
| 微信工作台 | [代码地图](code-map/console.md) | 工作空间、成员、微信账号和公众号工作台入口 |
| 公众号服务端 | [仓库职责](../wx-component-pro-oa-server/README.md) · [服务协作约定](oa-integration.md) | 首版开放接口：密钥、网页授权、身份兑换与 JS-SDK；素材、草稿、发布、菜单、自动回复及生图文章关联 |
| 公众号管理前端 | [仓库职责](../wx-component-pro-oa-web/README.md) | 公众号运营、密钥管理和接口文档，入口见[公众号代码地图](code-map/oa.md) |
| 公众号微信内网页 | [仓库职责](../wx-component-pro-oa-h5/README.md) | 微信用户网页授权、公众号内置业务页面 |
| 公共 Go 库 | [仓库职责](../wx-component-pro-common/README.md) | 访问密钥协商与签名、凭据加密、主键取号，服务商已接入 |

## 实施顺序

| 优先级 | 范围 | 首批工作 |
| --- | --- | --- |
| P0 | 服务商公共基础 · 已有 | 票据、令牌、授权、权限集、对账、回调转发、审计和小程序基础发版。 |
| P1 · 1 | 小程序 | 打通注册、基本信息、类目、认证、备案，再补域名、体验成员、灰度和审核配额。 |
| P1 · 2 | 公众号（订阅号） | 自定义菜单、素材、草稿与发布、消息与用户管理。 |
| P1 · 3 | 服务号 | 复用公众号通用能力，补网页授权、JS-SDK、模板消息、订阅通知和客服等，按账号类型和权限集核对。 |
| P1 · 4 | 小游戏 | 首先验证第三方授权、账号识别、登录、回调及发版链路，再接小游戏专属接口。 |
| P2 | 上述四类能力的后续批次 | 补齐四类账号可授权的专项能力，例如数据分析、卡券、小程序插件与云开发、小游戏开放数据和对局服务。 |

四类账号的共用接口先实现一次，再按主体、认证状态和权限集验证各自适用范围。

## 最近完成

- [x] **小程序代码审核驳回截图**（2027-01-01）。回调或同步确认驳回后，将可核验归属的截图异步保存至私有存储。微信工作台和管理端的「版本与发布」「审核记录」支持预览、缩放、下载和单图重试；历史记录保留素材 ID 且能核实原提审归属时按需补取。上线需先由流水线执行增量 SQL，核对[文件存储跨域配置](deployment.md)并用真实微信驳回单验收。

- [x] **公众号关联小程序**（2026-12-31）。公众号工作台支持查看关系、发起和解除申请，菜单编辑器可直接申请，发布失败时说明原因并定位可核实的未关联按钮。微信权限集 33，工作空间写权限 `oa.miniprogram.manage`。已做本地模拟验证，待[真实微信确认](oa-integration.md#公众号关联小程序)。

- [x] **三类微信通知**（2026-12-30）。管理端、微信工作台和公众号工作台按账号类型支持模板管理及单人测试。工作空间密钥可分别开启[单条微信通知代发](integration.md#单条微信通知代发)，取令牌直发流程不变。受理不代表送达，结果未知不重发。本地模拟验证版本为服务商 `aaa126e`、OA Server `eade0b4`、管理端 `0.1.0 cf62c12`、微信工作台 `a65e3e3`、OA Web `3f36e0e`。待[流水线和真实微信验收](oa-integration.md#通知发布与验收)。

- [x] **公众号和服务号基本信息**（2026-12-29）。微信工作台和管理端在账号详情查看资料、修改头像与简介。需微信账号服务权限集 3，工作台修改另需所有者或 `oa.profile.manage`，新空间管理员默认开启。修改后回读微信资料与额度，名称只读。已通过本地模拟验证，真实微信联调待完成。

- [x] **小程序认证与备案**（2026-12-27）。微信工作台和管理端可接续办理微信认证、年审、备案和二合一申请，跟踪核身、商家支付、审核和补件。办理时上传的证件自动保存到工作空间资料库，客户可按权限删除。在办申请结束前暂缓移除账号和迁移。上线需配置[服务商电话与私有存储](deployment.md#小程序认证与备案)。真实微信和存储联调待完成。

- [x] **小程序基本信息管理**（2026-12-26）。管理端和微信工作台独立页签支持名称检测、改名、查询审核结果、头像裁剪、简介、搜索设置、主体与认证查询。工作台修改需 `mp.profile.manage`，新空间管理员默认开启，已有空间由所有者分配。真实微信联调待完成。

- [x] **个人 MCP 小程序发版**（2027-01-03）。[独立授权](integration.md#小程序发版)支持开发草稿查询及入库并提交，模板提交、草稿提交、提审及在审自动发布设置可按令牌免确认。旧令牌不扩权，手动正式发布和回退保留确认。服务端 v0.0.360 和工作台已部署，增量配置已执行。已核对旧令牌工具列表，真实微信发版联调待验。

- [x] **MCP 授权分表**。两端共用功能授权表，工作台的项目与微信账号按资源逐条授权。同一令牌下各账号共用功能权限，保留成员和微信实时校验。见[授权表升级](deployment.md#mcp-授权表升级)。

- [x] **三端 MCP 日常管理与高影响操作**（2026-12-24）。[个人 MCP](integration.md#工作台操作确认) 支持项目和账号维护、小程序提交审核与发布回退、配图与写作、运营设置、公众号发布和群发。[平台 MCP](integration.md#平台管理-mcp) 支持令牌、客户、回调、额度、配置、存储、Agent 维护。高影响操作由签发人登录确认，真实环境联调待验。

- [x] **MCP 分模块授权和平台稿单篇保存**（2026-12-24）。[工作空间个人入口](integration.md#工作空间个人-mcp)按授权提供项目、工作空间、小程序查询和公众号运营。页面和 MCP 共用单篇保存，整组推送到微信草稿箱由本人复核所有篇目和变化。[平台入口](integration.md#平台管理-mcp)新增管理诊断。两个入口按令牌和实时权限注册工具。数据库升级和真实微信联调待验证。

- [x] **统一文件存储**（2026-12-24）。在「平台设置 → 文件存储」配置 GFS V2 或阿里云 OSS。官网、项目、公众号草稿及生图使用统一文件 ID。历史配置和引用通过 [admin-cli 一次性迁移](deployment.md#文件存储)。已通过本地模拟和数据库验证，真实存储与微信端待联调。

- [x] **工作台地址管理**。系统设置统一维护官网来源、公众号网页授权地址、两个工作台地址、授权回跳主机和个人 MCP 来源。后两项留空时跟随微信工作台。详见[工作台域名迁移](oa-deployment.md#独立工作台域名)。

- [x] **开放平台账号与 UnionID**（2026-12-26）。工作空间可管理多个账号，同步已有关系、代注册、手填接入、绑定、解绑、本地命名，并引导管理员在微信完善邮箱。所有者可删除没有绑定或待核实关系的本地开放平台账号记录，保留历史身份和操作日志。工作空间密钥可独立授权[单人查询](integration.md#查询单个用户的-unionid)。换绑隔离旧映射，真实微信联调待完成。
- [x] **工作空间访问密钥策略**（2026-12-31）。[按策略绑定账号](integration.md#按账号绑定权限策略)，同一操作显式拒绝优先。取令牌、换码、身份查询、三类代发和消息跳转分别授权。工作台可从「绑定策略」查看、增删策略绑定并调整各自账号范围，[个人 MCP](integration.md#个人-mcp-管理访问密钥策略) 按可管账号增删。无流量窗口随本版增量[迁移并切换](integration.md#兼容与切换)，真实微信验收另行核对。
- [x] **工作空间访问密钥**（2026-12-17）。工作台支持多份密钥、账号多选、有效期和吊销。所有者可授权管理员配置，业务服务通过 [AccessKey 和 HMAC-SHA256 签名获取微信账号令牌](integration.md#工作空间访问密钥)。

- [x] **小程序服务类目**（2026-12-17）。管理端和微信工作台支持查询类目及额度、添加、上传资质、查看审核结果、驳回补件和删除。工作台写入需 `mp.category.manage`，已有空间可由所有者分配。代码提审可选择微信返回的二、三级类目。主营类目由小程序管理员登录微信公众平台设置。

- [x] **小程序代注册**（2026-12-30）。工作台和管理端在客户工作空间内发起企业（含个体工商户）、个人、复用公众号主体注册，共享查询记录与核验进度。管理员需单独分配 `mp.registration.manage`。补授权还需账号授权权限。平台可核实直注册结果不明的申请。已完成模拟微信和本地 MySQL 验证，真实微信联调待完成。

- [x] **服务商管理端数据看板与工作空间导航**（2026-12-07）。首页展示注册用户、工作空间、当前授权及其类型构成，提供三项新增趋势。服务商状态在全局顶栏，微信账号通过所属工作空间查看。
- [x] **微信工作台首次使用引导**（2026-12-04）。没有可用工作空间时，可创建空间或处理邀请。创建支持选填备注和全局唯一标识，留空时自动生成标识。服务端 `aca42c0`，工作台 `0.1.0`（`37f6505`）。
- [x] **平台管理员**（2026-12-04）。首次初始化设立唯一所有者。所有者可添加、停用和恢复管理员并重置密码，管理员可使用平台业务功能。服务端 `01ddc86`，管理端 `56a3bc4`。

- [x] **公众号开放平台首版**（2026-12-18）。微信工作台统一登录与账号切换、公众号开放密钥、代公众号网页授权经 H5 回跳、PKCE 身份兑换、JS-SDK 页面签名。真实微信环境需单独验收。[服务协作](oa-integration.md) · [协议](oa-web-authorization.md) · [部署与验收](oa-deployment.md)。

## 待实现能力

- [ ] **租户、客户账号**（正在开发，2026-12-04）。管理端「客户管理」下可查询、代建和启停租户，查看成员、授权方和角色权限，查看客户账号昵称并管理账号状态和自助建租户额度。手机号默认脱敏，所有已登录的管理端用户均可点击查看完整号码，每次查看均须先成功写入审计。
- [ ] **微信工作台通知**（后续批次）。所有角色均可收到加入其他工作空间的邀请提醒。顶栏在工作空间切换器左侧显示铃铛，鼠标悬浮查看最近 5 条未读通知。点击「查看全部通知」进入通知管理页。

## 待定

| 范围 | 状态 |
| --- | --- |
| 视频号 | 待定 |
| 带货助手 | 待定 |
| 微信小店 | 待定 |

## 清单记录方式

- 各子仓用 `- [x]` 标记已实现项，并记录完成日期和对应版本，用 `- [ ]` 标记计划项。涉及多个子仓的功能按各仓的交付分别勾选。
- 服务端版本用构建可追溯的 Git 提交号，管理端和公开站用 `package.json` 版本加 Git 提交号。继承功能的日期取原项目可核验的完成记录，同时记录首次包含该能力的 pro 版本。
- 勾选表示该子仓已实现。微信真环境的验证结果见 [验收清单](ACCEPTANCE.md)。

微信官方文档 · [第三方平台 API](https://developers.weixin.qq.com/doc/oplatform/openApi/) · [公众号权限集](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/product/offical_account_authority.html) · [公众号开发指南](https://developers.weixin.qq.com/doc/subscription/guide/) · [服务号开发指南](https://developers.weixin.qq.com/doc/service/guide/) · [小程序权限集](https://developers.weixin.qq.com/doc/oplatform/Third-party_Platforms/2.0/product/miniprogram_authority.html) · [小游戏服务端文档](https://developers.weixin.qq.com/minigame/dev/api-backend/)

---

以下保留原有服务端基线、对外契约和实施阶段，供现有设计和验收文档引用。

> 已实现项的微信接口路径和 HTTP 方法记录本服务实际的调用方式。个别接口的方法与微信文档存在出入、
> 尚未在真环境确认的，登记在 `ACCEPTANCE.md` §五。

---

## 0. 项目定位

本服务**提供微信服务商通道**：票据与令牌、授权链路、回调收验签解密、代小程序开发，
以及把授权方的业务消息转发给下游。本服务提供租户账号与会话、成员权限、授权方归属、模板可见性、回调隔离和平台管理接口。授权方终端用户、业务邀请关系、返利和业务会话归下游服务。

下游通过两条路径使用本服务：

1. **`/inner/*` 内网接口** —— 取令牌、授权链接、账号信息、code2session 等，契约见 §3.1。
2. **事件下推** —— 本服务把授权方的业务消息同步转发给该授权方配置的接收地址，见 §1.3。

---

## 1. 服务端能力基线

### 1.1 服务商基础设施 · 已完成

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

### 1.2 授权管理 · 已完成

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

**其它授权相关接口**（见服务端计划）：

| 微信接口 | 用途 |
|---|---|
| `POST /cgi-bin/component/api_get_authorizer_option` | 获取授权方选项 |
| `POST /cgi-bin/component/api_set_authorizer_option` | 设置授权方选项 |

### 1.3 回调接收 · 已完成

> 服务端在 `internal/callback`（收验签解密幂等落库路由）+ `internal/dispatch`（转发下游），
> 管理端界面在「回调流水」页与账号区的「事件下推」页。

两个回调入口，均由微信直推（契约见 §3.2）：

| 路径 | 用途 |
|---|---|
| `POST /wx/isv/callback` | 服务商全局：ticket 推送、新增 / 更新 / 取消授权事件、小程序认证与备案通知 |
| `POST /wx/isv/app/:appid/callback` | 代授权方接收消息与事件：公众号规则命中时本地回复，未命中继续转发。审核和发布结果处理后转发 |

公众号 / 小程序的直连模式（非服务商，appid+secret）**不做**。

**服务商全局回调按 `InfoType` 路由**。凭据和授权事件包括 `component_verify_ticket`、`authorized`、`updateauthorized`、`unauthorized`。
`authorized` 与 `updateauthorized` 共用同一处理器——不处理后者的话，授权方在微信侧变更权限集时本服务是感知不到的。

认证、年审、二合一、核身和单独备案结果由 `internal/mpfiling` 接收，按原任务或账号向微信查单。具体事件和处理入口见[回调处理器清单](code-map/server.md)。这些通知不下推给客户业务服务。单独认证、年审查单失败时，仅使用与原账号、任务和提交时间匹配的微信支付完成通知恢复已支付、审核中。最终结果仍需查单核实。平台 MCP 可独立授权 [单条回调脱敏解码](integration.md#平台管理-mcp)。

**全网发布检测**已在服务商侧实现。五组专用号的授权事件保留流水，跳过正式授权和对账。按 AppID 和原始 ID 匹配后，直接处理公众号加密被动回复以及两类账号的客服消息。详见[全网发布接入说明](wechat-platform-setup.md#6-全网发布)。

普通授权方消息处理链：

```
验签 → 解密 → AppId 校验 → 两道幂等（Redis SetNX + DB 唯一键）→ 落流水
     → 按 Event 路由 → 公众号自动回复匹配 → 未命中则转发下游 → 将本地或下游的回复加密回包
```

| 事件 | 归属 |
|---|---|
| `weapp_audit_success` / `weapp_audit_fail` / `weapp_audit_delay`（代码审核结果） | **服务商侧**（`internal/mpdev`） |
| 公众号与服务号的自动回复规则命中 | 本地生成被动回复，不重复转发 |
| 未命中规则的消息、取关、模板消息发送结果等 | **业务侧**，转发给下游 |

> 公众号自动回复按账号配置。未配置、总开关关闭或没有启用的规则命中时，继续走下游业务服务。

**这条通道已经打通**（2026-08-17，`internal/dispatch`）：

- 每个授权方在管理端配自己的**接收地址**与**签名密钥**（表 `authorizer_endpoint`，密钥 AES-256-GCM 存）
- 收到消息 → 验签解密落流水 → 未命中自动回复 → **同步** POST 给该授权方的下游 → 把下游的回复加密回给微信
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

### 1.4 代小程序基础开发 · 已完成

> 服务端在 `internal/mpdev` + `pkg/wxopen/wxa*.go`，管理端界面在 `wx-component-pro-admin`
> 的「版本与发布 / 审核记录 / 域名 / 隐私 / 代码模板库 / 服务商域名」等页面。
> §1.4.14 / §1.4.15 走 `/inner/mp/user-phone`、`/inner/mp/user-encrypt-key`（调用方是下游业务服务，不是人）。

服务商级接口（用 `component_access_token`）：

| # | 能力 | 微信接口 | 状态 |
|---|---|---|---|
| 1.4.1 | 获取草稿箱列表 | `POST /wxa/gettemplatedraftlist` | ✅ 已完成 |
| 1.4.2 | 草稿添加到代码模板库 | `POST /wxa/addtotemplate` | ✅ 已完成 |
| 1.4.3 | 获取代码模板列表 | `GET /wxa/gettemplatelist` | ✅ 已完成 |
| 1.4.4 | 删除代码模板 | `POST /wxa/deletetemplate` | ✅ 已完成 |
| 1.4.5 | 小程序登录 code2session | `GET /sns/component/jscode2session`<br>（带 `component_appid` query） | ✅ 已完成 |
| 1.4.22 | 服务商服务器域名、业务域名与校验文件 | `POST /cgi-bin/component/{modify_wxa_server_domain,modify_wxa_jump_domain,get_domain_confirmfile}` | 已实现。两类测试版分别编辑，可一次确认发布至全网，待真实微信联调 |

授权方级接口（用 `authorizer_access_token`）：

| # | 能力 | 微信接口 | 状态 |
|---|---|---|---|
| 1.4.6 | 上传代码并生成体验版 | `POST /wxa/commit` | ✅ 已完成 |
| 1.4.7 | 获取体验版二维码 | `GET /wxa/get_qrcode` | ✅ 已完成 |
| 1.4.8 | 提交审核 | `POST /wxa/submit_audit` | ✅ 已完成 |
| 1.4.9 | 撤回代码审核 | `GET /wxa/undocodeaudit` | ✅ 已完成 |
| 1.4.10 | 查询指定审核单状态 | `POST /wxa/get_auditstatus` | ✅ 已完成 |
| 1.4.11 | 查询最近一次审核单状态 | `GET /wxa/get_latest_auditstatus` | ✅ 已完成 |
| 1.4.12 | 手动发布或按审核单自动发布 | `POST /wxa/release` | ✅ 两端均可在提审时选择或在审期间修改。开启后，审核通过通知直接触发当前在审版本发布。手动同步查到该单通过也可触发。失败保留待发布并显示原因，不自动重试。已通过模拟微信测试，真实微信联调待验证。 |
| 1.4.13 | 版本回退 / 查历史版本 | `GET /wxa/revertcoderelease` | ✅ 已完成 |
| 1.4.14 | 获取用户手机号 | `POST /wxa/business/getuserphonenumber` | ✅ 已完成 |
| 1.4.15 | 获取用户加密密钥 | `POST /wxa/business/getuserencryptkey` | ✅ 已完成 |
| 1.4.16 | 设置 / 获取隐私协议、上传补充文件 | `POST /cgi-bin/component/setprivacysetting`<br>`POST /cgi-bin/component/getprivacysetting`<br>`POST /cgi-bin/component/uploadprivacyextfile` | ✅ 已完成 |
| 1.4.17 | 修改服务器域名 | `POST /wxa/modify_domain` | ✅ 已完成 |
| 1.4.18 | 获取生效的服务器域名 | `POST /wxa/get_effective_domain` | ✅ 已完成 |
| 1.4.19 | 微信认证、年审、认证改名与原单重填 | `/wxa/sec/{wxaauth,queryauth,reauth,uploadauthmaterial,authidentitytree}`、`/wxa/getversioninfo` | 已实现，商家自付，待微信联调 |
| 1.4.20 | 单独备案、查询备案状态和备案号、核身与材料上传 | `/wxa/icp/{apply_icp_filing,get_icp_entrance_info,get_online_icp_order,create_icp_verifytask,query_icp_verifytask,upload_icp_media}` 和备案字典 | 已实现，待微信及真实存储联调 |
| 1.4.21 | 认证与备案二合一 | `/wxa/sec/{submit_auth_and_icp,query_auth_and_icp}` | 已实现，认证通过后继续跟踪备案，补件沿用原流程，待微信联调 |
| 1.4.23 | 小程序业务域名设置和生效查询 | `POST /wxa/setwebviewdomain`、`POST /wxa/get_effective_webviewdomain` | 已实现。与服务器域名均支持从服务商选择和就地登记，待真实微信联调 |
| 1.4.24 | 小程序订阅消息，公共库选用、查看、删除和发送 | `/wxaapi/newtmpl/*` · `/cgi-bin/message/subscribe/send` | 已实现，权限集 18，待微信联调 |

### 工作空间数据分析

- [x] **个人 MCP 只读统计**（2026-12-30）。[11 个主题工具](integration.md#工作空间统计查询)覆盖小程序访问与来源、留存、页面、画像、公众号阅读与关注、广告收益、账期和同步状态。可独立授权按项目筛选，无需开放项目资料。查询本地统计，旧令牌不新增权限。工具说明种子待流水线执行，生产联调待验。

控制台「数据分析」按项目和账号查看小程序访问、来源、留存、页面和画像，结合公众号阅读与关注变化生成规则洞察。仅采集微信已有统计。小程序广告收益可单独授权，查看访问效率另需访问分析权限。自营广告从微信 `/publisher/stat` 读取广告汇总、单元明细、广告位清单和结算记录。代运营收益独立展示小程序分账收入，入口由平台系统设置控制，默认隐藏。两类结算按半月展示账期与付款状态，金额单位待核实。看板按数据类别排除明确无权限的账号，保留同步详情。服务端按当前账号归属同步，重新授权可向微信回补近 60 天可用数据。已实现，待部署流水线和真实微信联调。

### 1.5 代公众号与服务号运营

内容、菜单和回复在公众号工作台管理。运营接口和数据由公众号服务端承接。其余基础运营接口的拆项和优先级见[服务端功能清单](../wx-component-pro-server/FEATURES.md)。文章模板由下游业务服务负责。

- [x] [公众号运营工作空间](oa-integration.md#运营工作空间)（2026-12-31）。按成员可见账号统筹周月排期和近期表现。单号内容管理包含文章库、创作看板、微信草稿、素材库和发布记录，选题独立归属一个号，存量多号选题首次编辑时按号分离。编辑器核对微信整组后可发到手机、发布或群发。计划日不触发发送，实际定时和改期支持未来一个月内的五分钟整档。已做本地模拟验证，真实微信验收与[生产调度切换](deployment.md#87-公众号定时发布与群发)待上线。
- [x] 公众号运营入口迁移（2026-12-20）。新标签页进入公众号工作台，覆盖素材、草稿、发布、菜单、自动回复、写作助手和生图。服务商保留通用鉴权、令牌、模型、点数与微信回调通道。
- [x] 工作台桌面改版和项目档案（2026-12-18）。项目侧栏、快捷操作、可调宽和横向滚动的目录树。六项档案支持工作台与个人 MCP 读写，整项目授权提供给写作助手，局部引用不附带档案。
- [x] 工作空间项目资料库与写作助手（2026-12-18）。项目与成员分配、Markdown/TXT 和真实图片、个人 MCP、结构化反问、对话授权及管理端提示词配置。
- [x] 公众号和服务号自动回复（2026-12-17）。工作台按账号管理关键词、关注、菜单点击、扫码和消息类型规则，支持文字、图片、语音、视频和单条图文链接。可测试匹配并拖拽排序。[匹配和转发规则](integration.md#51-哪些消息会转发)

| # | 能力 | 微信接口 | 状态 |
|---|---|---|---|
| 1.5.1 | 默认与个性化菜单、工作空间草稿、发布核对、标签与客户端匹配 | `/cgi-bin/menu/{create,get,delete,addconditional,delconditional,trymatch}` · `/cgi-bin/get_current_selfmenu_info` · `/cgi-bin/tags/get` | 服务端、工作台已实现，真实微信联调待完成 |
| 1.5.2 | 粉丝同步、备注、双向关联标签、关注与取关 | `/cgi-bin/user/{get,info,info/batchget,info/updateremark}` · `/cgi-bin/tags/*` · `subscribe`、`unsubscribe` | 已实现，真实微信联调待完成 |
| 1.5.3 | 永久图片、视频、语音和历史图文，正文图片上传 | `POST /cgi-bin/media/uploadimg` · `POST /cgi-bin/material/{add_material,batchget_material,get_material,del_material}` | 服务端、工作台已实现，真实微信联调待完成 |
| 1.5.4 | 多篇草稿组、独立编辑和实时预览 | `POST /cgi-bin/draft/{add,update,delete,batchget,get}` | 服务端、工作台已实现，真实微信联调待完成 |
| 1.5.5 | 认证服务号模板消息，按编号添加、查看、删除和发送 | `/cgi-bin/template/{api_add_template,get_all_private_template,del_private_template}` · `/cgi-bin/message/template/send` | 已实现，权限集 7、100、101 任一，待微信联调 |
| 1.5.6 | 从微信草稿公开发布、定时、删除和记录 | `POST /cgi-bin/freepublish/{submit,get,batchget,getarticle,delete}` · `PUBLISHJOBFINISH` | 服务端、工作台已实现，真实微信联调待完成 |
| 1.5.7 | 图文 AI 编辑、初稿编排、手工微调 | 工作台 `POST .../content/ai`，外接兼容模型 | 服务端、工作台已实现，本地模拟通过，真实模型联调待完成 |
| 1.5.8 | 平台草稿暂存、版本化推送、发布后锁定及按篇复制 | 工作台平台稿接口与微信草稿、发布接口 | 服务端、工作台已实现，模拟微信和本地数据库流程通过，真实微信联调待完成 |
| 1.5.9 | AI 封面和正文配图、报价及取回 | 服务商统一生图，支持 Seedream、OpenAI 兼容与 ToAPIs。OA 关联文章资产，外部 CronJob 补偿异常任务 | 服务端、工作台已实现，本地模拟通过，真实存储和图片模型联调待完成 |
| 1.5.10 | 在线模型成本与 AI 点数 | 按供应商和型号配置倍率与版本。文本支持时段、服务、用量档，图片支持按张或 Token | 服务端、管理端已实现，本地计费测试通过，真实用量回执待核对 |
| 1.5.11 | 图文内小程序卡片、小卡片、图片和文字入口、公众号名片 | 复用平台稿和微信草稿接口，保存后核对微信回读 | 已完成本地编辑和模拟回读验证，真实微信保留与跳转效果待联调 |
| 1.5.12 | AI 模型访问记录 | 管理端按运行或请求编号查文本请求与回复。生图请求参数和完整提示词加密保存，图片调用保留状态和错误详情。平台 MCP 可独立授权按 ID 查看单条生图或查图详情 | 服务端、管理端已实现，新增生图详情已通过本地模拟测试，真实上游待验证 |
| 1.5.13 | 微信稿手机预览、全量和标签群发、认证服务号名单分批群发、定时恢复、群发设置、删除 | `/cgi-bin/message/mass/{preview,sendall,send,get,delete,speed/get,speed/set}` · `MASSSENDJOBFINISH` | 已实现，模拟微信与本地集成测试通过，真实微信联调待完成 |
| 1.5.14 | 公众号概览、图文阅读与分享、群发批次统计 | `/datacube/{getbizsummary,getarticletotaldetail,getarticleread,getarticleshare}` 及群发回执 | 已实现，真实微信联调待完成 |
| 1.5.15 | 认证服务号订阅通知，公共库选用、查看、删除和发送 | `/wxaapi/newtmpl/*` · `/cgi-bin/message/subscribe/bizsend` | 已实现，权限集 89，待微信联调 |

**几个微信接口的坑，实现时注意**：

- `/cgi-bin/template/get_all_private_template` 的响应编码不规范（见过按 `ISO-8859-1` 解码才正确的情况），直接按 UTF-8 解可能乱码，实现时先实测。
- `/wxa/get_qrcode` 返回的是图片二进制而不是 JSON，不能走通用的 JSON 响应解析。
- `/sns/component/jscode2session` 需要额外带 `component_appid` 查询参数。
- `/cgi-bin/media/uploadimg` 和 `/cgi-bin/material/add_material` 是 multipart 上传，走独立的请求构造路径。

### 1.6 网页授权与开放平台账号

OA 服务提供授权入口和业务码兑换，`wx-component-pro-oa-h5` 承接微信回跳，服务商负责代公众号换码和核实开放平台关系。

| 能力 | 微信接口 | 状态 |
|---|---|---|
| 服务商代公众号网页授权换 token | `GET /sns/oauth2/component/access_token?grant_type=authorization_code` | 已实现 |
| 创建、核实、绑定和解绑 | `POST /cgi-bin/open/{create,get,bind,unbind}` | 已实现 |
| 小程序登录与用户列表 | [签名换码](integration.md#小程序登录换码)与内网换码共用统计，工作台按账号查看 OpenID、当前可用 UnionID、首次记录、最近换码及次数 | 已实现 |
| 单个用户 UnionID 查询 | 服务商 `POST /api/v1/integration/unionid`，公众号映射缺失时由 OA 按权限调用 `/cgi-bin/user/info` | 已实现 |

---

## 2. 数据边界

本服务的表清单与各表约束见 `code-map/server.md`「数据表」。这里只记**哪些东西不进本服务**：

- **授权方上不挂业务字段**：推广位 PID、公众号与小程序之间的业务关联等，一律归下游。
- **收到消息不建用户**：回调链路里不创建、不登录任何业务用户。
- **`code2session` 返回 `openid` / `unionid` / `session_key`**：服务商按已核实的绑定版本积累小程序非空身份映射，OA 保存网页授权和粉丝映射。授权方终端用户体系和业务会话归下游服务。
- **租户管理**：`/api/v1` 提供账号登录、租户创建、成员与权限管理、授权方认领与操作，并按租户范围开放模板和审计查询。`/api/admin/v1` 提供平台账号管理、代建租户、状态与额度配置、授权方归属管理、模板分配和操作审计。回调流水的查询和重放由平台管理端提供。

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
- 专用公众号的 `QUERY_AUTH_CODE:` 检测消息正常应答为空，客服调用结果单独记录。
- 其余回调沿用以下应答规则。
  报文已解密、已识别、路由到处理器后**处理器返回错误**时回**空 body** 让微信重推（最多 3 次）；
  本地规则命中或下游给了被动回复时回加密 XML 回包；其余一切（验签/解密失败、AppId 不符、幂等命中、
  无处理器、未配下推地址、下推已停用）仍返 `success` —— 那些重推多少次结果都一样。

---

## 4. 单服务商模式的设计取舍

本服务运行一个第三方平台，由多个租户共享这套服务商基础设施：

- 服务商配置是单行表 `system_config`，只有一份
- `component_access_token` 无参；`authorizer_access_token` 只需授权方 appid
- 服务商 client 单例；授权方 client 按授权方 appid 缓存
- 租户身份和成员关系独立存储
- 加解密组件**初始化完成后构造一次并常驻**（`internal/bootstrap`）。未初始化时进程照常监听端口，组件为 nil；
  `/setup` 完成后就地装配，无需重启。多实例下其它实例在下一个 `/inner` 或管理端请求时读库自愈

---

## 5. 明确不做

以下归下游业务服务，或根本不在本服务范围内：

- **业务**：客户体系、订单、钱包、提现、返利计算、邀请上下级
- **电商渠道对接**
- **微信支付**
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
