# wx-component-pro 管理端工作台 — 设计文档

> 日期：2026-08-15 · 状态：待评审
> 对应能力清单：`docs/capability-inventory.md` §1.1.1、§1.2、§1.3、§1.4
> 覆盖：`wx-component-pro-admin`（前端全新建立）+ `wx-component-pro-server` 的 `/api/admin/v1` 与初始化改造

## 1. 背景与目标

`wx-component-pro-server` 的 S0–S3 已完成（凭据、令牌、授权链路、回调管线），但**没有任何人机界面**：
授权靠拼 URL，存量导入与对账靠 `admin-cli`，代小程序发布（§1.4）根本还没做。

本轮建立管理端工作台 `wx-component-pro-admin`，把这些操作收进一个界面。

**定位（本轮确认，与既有文档一致但更收紧）**：本服务商**只服务使用者自己的账号**——
当前是 1 个公众号 + 2 个小程序。**没有多租户，没有商户自助台，不引入业务用户体系。**
管理端自身的运维账号是例外，见 §5.3。

## 2. 范围

**本轮做**

| 层 | 内容 |
|----|------|
| 服务端 | 首次启动初始化（setup 向导后端）、管理员会话、`/api/admin/v1` 全部端点、代小程序开发能力（§1.4.1–1.4.4 与 §1.4.6–1.4.18；**§1.4.5 `code2session` 已在 S3 完成，不重做**）、`mp_version` 版本流水、两个审核回调处理器 |
| 前端 | React SPA 全站：setup 向导、登录、账号区五页、平台区五页 |
| 文档 | 新建 `docs/code-map/admin.md`；修订 `capability-inventory.md` §1.1.1/§3.2/§4、`code-map/server.md`、`ACCEPTANCE.md`（见 §3） |

**本轮明确不做**

- **代公众号运营**（§1.5：菜单、素材、草稿箱、模板消息、自动回复）。公众号在本工作台只有
  「概览」和「权限集」两页——不给不存在的能力画壳子。
- 授权方业务消息转发下游（S4，§1.3 的分发链）。回调流水页能**看到**这些消息，但不做转发配置。
- 网页授权 / 粉丝授权（§1.6）。
- 多用户、角色、权限模型。**一个管理员账号，就一个。**
- E2E 测试。自用工具，不值当。

## 3. 与既有决策的冲突（必须一并修订，否则文档骗人）

本轮有三处推翻了已经写进文档或代码的决策。**实施时必须同步改，不是可选项。**

### 3.1 服务商配置从「env 读取」改为「setup 向导填写 + 加密入库」

`capability-inventory.md` §1.1.1 注释写着「本服务直接读配置文件/环境变量即可，**不需要表**」，
§4 把「`WxBizMessageCryptWrapper` 每次从库里查配置重建 → **启动时构造一次，常驻**」列为单服务商模式的简化点。
`internal/config/config.go` 的 `validate()`（约 155–167 行）硬校验四件套，缺一个直接启动失败。

本轮全部推翻。连带改动见 §5.1 与 §5.4。**要改的文档**：`capability-inventory.md` §1.1.1 与 §4。

### 3.2 回调路径去掉 Spring 遗留的 `.do` 后缀

`internal/router/router.go:52` 注册的是 `/wx/isv/callback.do`，而**紧邻的 :54 行
`/wx/isv/app/:appid/callback` 本来就没有 `.do`**——现状本身不自洽。`.do` 是老服务 Spring
`*.do` servlet 映射的遗留，新服务没有理由带。

改为 `POST /wx/isv/callback`。**现在改零成本**：`ACCEPTANCE.md:66`「部署本服务，确认能持续收到 ticket」
仍在待办，Java 侧转发也还是待实现状态（文档里还在催其透传 `msg_signature`）——
**无任何在线调用方依赖此路径，不需要兼容别名**。

**要改的位置**：`router.go:52`、`capability-inventory.md` §3.2 的转发契约、
`code-map/server.md` 微信回调表、`ACCEPTANCE.md:66`。

### 3.3 删除 `.env.example` 里的 `ADMIN_TOKEN`

`.env.example:30` 与 `.claude/rules/coding/config.md` 里的 `ADMIN_TOKEN`（静态 Bearer token）
**没有任何 Go 代码引用**，`config.Config.AdminToken` 字段读进来后从未被使用。
setup 向导 + session 鉴权上线后它是纯误导，一并删除（字段、env 示例、规则文档三处）。

## 4. 交付形态与部署拓扑

```
浏览器 ──> Nginx（单一域名）
            ├── /                 静态文件（wx-component-pro-admin 构建产物）
            ├── /api/admin/v1/*   反代 → Go
            ├── /inner/*          反代 → Go（仅内网来源）
            └── /wx/*             反代 → Go（公网，微信回调）
```

**同源**是这个拓扑的全部意义：不需要 CORS，session 走 Cookie 而非 localStorage 里的 JWT，
从而天然规避 token 被 XSS 读取的问题。

**Go 侧不托管静态文件**，也不引入 `embed`——前端产物独立构建、独立部署，前端改一行不必重编 Go。

技术栈：**React 19 + TypeScript + Vite + Tailwind + shadcn/ui**。
服务端状态用 TanStack Query，**不引入 Redux/Zustand**；路由 React Router；表单 react-hook-form + zod。

## 5. 初始化与鉴权

### 5.1 未初始化状态与运行时装配

`config.Load()` 改造：

| 变量 | 现状 | 改后 |
|------|------|------|
| `COMPONENT_APPID` / `COMPONENT_APP_SECRET` / `COMPONENT_TOKEN` / `COMPONENT_ENCODING_AES_KEY` | 必填，缺则启动失败 | **删除**，改由 setup 向导写入 `system_config` |
| `CONFIG_ENCRYPTION_KEY` | — | **新增必填**，32 字节（hex 编码 64 字符），AES-GCM 主密钥 |
| `SETUP_TOKEN_FILE` | — | 新增，默认 `./data/initial-setup-token` |
| `ADMIN_TOKEN` | 已存在但无人使用 | **删除**（§3.3） |

DB / Redis / 端口 / 日志**仍走 env**——鸡生蛋，必须先连上库才能存 setup 的结果。

新增 `internal/bootstrap` 包，持有一个 `atomic.Pointer[Components]`：

```
Components = { Crypto *wxcrypto.Crypt, Pipeline *callback.Pipeline,
               ComponentToken *token.Service, AuthorizerToken *token.Service, ... }
```

- 启动时读 `system_config`。**已初始化** → 解密四件套、构造全部组件、`Store`。
  **未初始化** → 存 nil，服务照常监听端口。
- `bootstrap.Get()` 在拿到 nil 时**尝试读库自愈装配一次**（`singleflight` 保护）。
  多实例部署下，实例 A 完成 setup 后，实例 B 最迟在下一个请求时自行装配，无需重启。
- `POST /setup/complete` 成功后同进程立即构造并 `Store`。

**未初始化时的对外行为**（必须显式，不能靠 panic 兜）：

| 入口 | 行为 |
|------|------|
| `/wx/*` | **仍恒返明文 `success`**（否则微信重推风暴），但只记一条 Error 日志，不进管线——没有 EncodingAESKey，解都解不开 |
| `/inner/*` | 返回新错误码 **`1005 系统未初始化`** |
| `/api/admin/v1/setup/*` | 可用 |
| `/api/admin/v1/*` 其余 | `403`，信封 msg 提示先完成初始化 |

### 5.2 首次启动初始化（Jenkins 式）

**初始 token**：以未初始化状态启动时，生成 32 字节随机值（hex 编码 64 字符）：

- WARN 级打进日志，格式固定为 `INITIAL SETUP TOKEN: <token>`（便于 `grep`）
- 同时写入 `SETUP_TOKEN_FILE`，权限 `0600`
- 初始化成功后失效并删除文件

**[重要] 重启不轮换初始 token**（本条 2026-08-16 修订，原文写的是「每次以未初始化状态启动
都重新生成，旧值立即作废」，与实现不符——以实现为准）。

摘要写进缓存用的是 `SetNX` + 30 天 TTL：重启时新 token 生成后会被丢弃，日志打
「已由其它实例生成」，**旧摘要继续有效，最长 30 天**。

- **为什么这么设计**：多实例下日志里那个 token 必须能解锁**任一**实例。若各实例各生成各的，
  运维拿着 A 机日志里的 token 去打负载均衡，会随机落到 B 机而解锁失败——
  一个几乎无法自查的故障。共享摘要是这条正确性的代价，取舍成立。
- **要轮换怎么做**：`redis-cli DEL wxc:setup:token` 后重启（顺序不能反，反了会被新一轮
  `SetNX` 立刻补上旧值之外的新值但旧值也还在窗口里）。
- **[重要] token 若曾外泄**（日志被采集系统抓走、贴进工单、截图发群），**重启是空操作**，
  必须走上面那条 `DEL` + 重启。这是本设计里唯一一个「重启解决不了」的凭据。

**三步向导**：

| 步 | 内容 | 端点 |
|----|------|------|
| 1 | 输入初始 token 解锁 | `POST /setup/unlock` → 发放 **15 分钟**的独立 setup session cookie |
| 2 | 创建管理员账号（用户名 + 密码，密码 ≥6 字节） | 前端暂存，随第 3 步一起提交 |
| 3 | 填服务商四件套；页面**只读展示**服务端按实际 host 拼出的两个回调地址供复制 | `POST /setup/complete` |

setup session 与管理员 session 是**两套独立 cookie**，前者绝不能被当作后者使用。

**`POST /setup/complete` 服务端的四步顺序**（每步的位置都有理由，不可调换）：

| 步 | 动作 | 为什么在这个位置 |
|----|------|----------------|
| 1 | **校验凭据**（只 build 不装入） | 凭据非法要在留下**任何**痕迹之前失败——既不写库，也不建账号。放在建账号之后的话，填错一次就留下一个账号；换个用户名重试再留一个，而 `admin_user` 既无「只允许一行」约束也无删除端点 |
| 2 | 建管理员账号（已存在则按用户名覆盖密码） | 必须在写库之前：`initialized_at` 一旦盖上 `/setup` 就 404 了，那时账号还没建成就把人锁在门外 |
| 3 | 写 `system_config`（**insert-only**） | 见下 |
| 4 | 就地装配组件 | 必须在写库之后：装配会 `Store` 进 `Registry`，若抢在写库前而写库随后失败，进程会卡在「内存已初始化、库里空白」，只能重启 |

**第 3 步是 insert-only，不是覆盖写**：直接 `INSERT`，撞 `uk_system_config_singleton`
即返回「已初始化」，**绝不回查转 UPDATE**。因为 complete 开头那道「是否已初始化」的守卫是
非原子读，两个实例并发走完向导会交错成 `写(A) → 写(B) → 装配(B) → 装配(A)`：
该实例库里是 B、内存跑 A，且装配后永不自愈，只有重启能修。
**谁先初始化这件事只能由数据库唯一键裁决**，进程内的读判断在多实例下不成立。

（`system_config` 的**覆盖写**路径保留着，留给将来的「改凭据」端点——
那种场景下「表里已经有一行」是前提而非冲突。两条路径刻意分开。）

**完成后的等待态**：初始化完成 ≠ 服务可用。`component_access_token` 依赖 ticket，
而 ticket 只能等微信推送（最长 10 分钟）。完成页必须显式说明这一点，
该状态之后常驻在「平台 → 服务商状态」页。**不说清楚使用者会以为配错了。**

初始化完成后 `/setup/*` 全部返回 404。

### 5.3 管理员账号与会话

**这与 CLAUDE.md「用户体系、会话签发全部归下游业务服务」的界线**：那条约束针对的是**业务用户**
（微信侧的 openid/unionid、返利用户、邀请关系）。本节的是**运维账号**——管理这个服务本身的人。
边界靠形态兜住：**一张表、一行数据、无角色、无权限位、无邀请关系、不对下游暴露任何接口**。
一旦出现「第二个角色」或「给下游发会话」的需求，说明越界了，必须回头重新设计。

- `admin_user` 表，密码 **bcrypt cost 12**，明文不落任何地方（日志、审计、错误信息均不带）
- session 存 **Redis**，key `wxc:adminsess:<sessionID>`，不建表
- Cookie：`HttpOnly` + `Secure` + `SameSite=Strict` + `Path=/`
- TTL 7 天滑动续期；`POST /auth/logout` 立即删除 Redis 键
- 登录失败按用户名 + IP 限速，10 次/5 分钟；**失败响应不区分「用户名不存在」与「密码错误」**

### 5.4 服务商凭据的加密存储

`app_secret`、`token`、`encoding_aes_key` 三项以 **AES-256-GCM** 加密后入库；`component_appid` 明文
（它不是秘密，且对账日志里要用）。

- 主密钥来自 env `CONFIG_ENCRYPTION_KEY`，32 字节
- **每字段独立随机 nonce（12 字节）**，存储格式 `base64(nonce ‖ ciphertext ‖ tag)`
- 解密只发生在 `bootstrap` 装配时，明文只存在于内存中的 `Components`
- **任何 `/api/admin/v1` 端点都不回传这三项密文或明文**，连掩码后的也不回传；
  界面上永远显示为「已配置」而非部分字符

主密钥丢失的补救路径：解密失败时服务**启动失败并给出明确错误**（不是静默降级到未初始化），
使用者需清空 `system_config` 后重走一遍 setup。这条要写进运维文档。

## 6. 信息架构

**账号为主轴**。左栏常驻账号列表（当前 3 个，故**不做搜索框、不做分页、不做虚拟滚动**），
底部是平台区。选中账号 → 右侧是该账号的分页签。

| 区 | 页面 |
|----|------|
| 账号 · 小程序 | 概览 / **版本与发布** / 审核记录 / 域名与隐私 / 权限集 |
| 账号 · 公众号 | 概览 / 权限集（**只有两页**，理由见 §2） |
| 平台 | 服务商状态 / 授权新账号 / **代码模板库** / 回调流水 / 对账 |
| 无导航 | 登录页 / setup 向导 |

**「代码模板库」归平台区不归账号区**：§1.4.1–1.4.4（草稿箱列表、加入模板库、模板列表、删除模板）
用的是 `component_access_token`，是**服务商级**能力，不属于任何单个授权方。
账号区的发布页只是去**引用**模板库里的条目。

左栏每个账号带一个状态圆点，构成免费的全局健康视图——不必进入账号就知道哪个出了问题。

## 7. 视觉系统

深色优先的工程控制台。全部走 CSS 变量，明色主题同套变量换值。

模态弹出层遵循工作区的[前端交互规范](../../../CLAUDE.md#前端交互规范)。

| 角色 | 值 | 用途 |
|------|-----|------|
| `--bg` | `#0b0c0e` | 页面底 |
| `--surface` | `#111317` | 卡片、表头 |
| `--surface-raised` | `#16191e` | 选中项、悬浮 |
| `--border` | `#1e2127` | 常规分隔 |
| `--border-strong` | `#2a2e36` | 输入框、次级按钮 |
| `--text` | `#f2f4f7` | 正文 |
| `--text-muted` | `#9aa1ab` | 次要信息 |
| `--text-faint` | `#6e757f` | 标签、时间戳 |
| `--accent` | `#5b8cff` | **仅用于可交互元素**，不承载任何状态含义 |

**状态语义色，全站只有这四种，不许扩充**：

| 色 | 变量 | 含义 | 实例 |
|----|------|------|------|
| 绿 | `#4ade80` / bg `#152a1c` / bd `#1d4030` | 正常、通过、已发布 | 授权正常、审核通过、线上运行中 |
| 橙 | `#facc15` / bg `#2a2410` / bd `#463c14` | 需要注意 | 审核中、ticket 超 15 分钟未到、体验版与线上版不一致 |
| 红 | `#f87171` / bg `#2c1417` / bd `#4a2024` | 坏了 | 授权失效需重新授权、审核驳回、回调事件 failed |
| 灰 | `--text-muted` / bg `--surface-raised` | 无、未启用 | 无进行中审核、未配置 |

**排版规则（这是功能不是审美）**：appid、版本号、时间戳、错误码、审核单号一律用等宽字体
（`ui-monospace, "SF Mono", Menlo`）。这些是**要用眼睛逐字符比对**的内容，等宽对齐后差异一眼可见。

**深色补偿**：小程序体验版二维码必须套一块白色卡片（`padding: 3px`，圆角 4px）再显示，
否则深色底上扫码识别率会掉。

## 8. 「版本与发布」页的状态模型

**三个并行槽位，不是线性流程。** 微信侧体验版、审核中、线上版三者互相独立：审核期间可以再传
体验版，线上版与体验版可以长期不同步，审核可以中途撤回。用 stepper 向导会强加一个现实中
不存在的顺序，且中断后回来「我在第几步」只能靠猜。

| 槽位 | 数据来源 | 合法操作 |
|------|---------|---------|
| 体验版 | **本地 `mp_version` 最后一次 commit** | 查看/刷新二维码、提交审核、重新上传 |
| 审核中 | 本地 `stage='auditing'` 的最新行 | 撤回审核 |
| 线上版 | 本地 `stage='released'` 的最新行 | 回退到历史版本 |

**为什么体验版必须本地记账**：微信提供 `POST /wxa/commit` 上传代码，但**没有提供把体验版信息
查回来的接口**——commit 之后版本号、模板 ID、描述微信一概不还。不落库这一格就永远是空的。

**为什么审核状态不轮询**：`weapp_audit_success` / `weapp_audit_fail` 是**回调推送事件**
（`capability-inventory.md` §1.3；S0–S3 设计文档已明确「先落库，等 S5 消费」）。本轮补上这两个
InfoType 的处理器，收到即更新 `mp_version`。**不需要定时打微信查审核状态。**

**每个槽位只渲染它自己合法的操作**，非法操作直接不出现或禁用——例如无进行中审核时
「撤回审核」为禁用态。驳回原因直接进版本历史表那一行，不必点进审核记录页才看得到。

**与微信侧校准**：本地是镜像，微信侧才是真相源。页面提供「与微信校准」动作，调
`GET /wxa/get_latest_auditstatus` 与 `GET /wxa/revertcoderelease?action=get_history_version`
回填审核与线上版本，用于回调丢失时手工补救。

## 9. 数据模型

三张新表。**全部由 Redis idgen 在 INSERT 前取号，`BIGINT` 有符号，DDL 禁 `AUTO_INCREMENT`**
（工作区规范）。写入一律先查后写，撞唯一键用 `database.IsDuplicateKey(err, "<索引名>")` 判定后回查转 UPDATE。
DDL 进 `sqls/develop/develop.sql`。

### 9.1 `system_config` — 服务商配置与初始化标记

单行表。**刻意不复用 `component_secret`**：后者存的是**运行时凭据**（ticket、access_token，
高频轮换、`updated_at` 当健康信号用），本表存的是**静态配置**（人填一次、几乎不变），语义完全不同。

| 列 | 说明 |
|----|------|
| `component_appid` | 明文（非秘密，对账日志要用） |
| `app_secret_enc` / `token_enc` / `encoding_aes_key_enc` | AES-GCM，`base64(nonce‖ct‖tag)` |
| `initialized_at` | 非 NULL 即已初始化 |
| `created_at` / `updated_at` | |

### 9.2 `admin_user` — 管理员账号

| 列 | 说明 |
|----|------|
| `username` | 唯一键 `uk_admin_username` |
| `password_hash` | bcrypt cost 12 |
| `last_login_at` / `last_login_ip` | 排障用 |
| `created_at` / `updated_at` | |

### 9.3 `mp_version` — 小程序版本流水

一行 = 一次 commit 产生的**版本尝试**，`stage` 随流程推进更新。

| 列 | 说明 |
|----|------|
| `authorizer_appid` | 索引 `idx_mp_version_appid (authorizer_appid, id DESC)` |
| `template_id` / `user_version` / `user_desc` / `ext_json` | commit 时的入参快照 |
| `stage` | `committed` / `auditing` / `audit_ok` / `audit_fail` / `released` / `superseded` |
| `audit_id` | 微信审核单号 |
| `audit_reason` / `audit_screenshot` | 驳回原因与截图（来自 `weapp_audit_fail` 事件） |
| `note` | 人可读备注，例如「由 1.5.0 回退而来」 |
| `committed_at` / `audited_at` / `released_at` | |
| `created_at` / `updated_at` | |

**回退的处理**：`POST /revert` 成功后，把目标版本行 `stage` 置回 `released`，
把原 `released` 行置为 `superseded`，并在两行的 `note` 里互相标注。三槽位的查询语句因此不必改。

**不加 `(appid, user_version)` 唯一键**：微信允许用同一版本号反复 commit 覆盖体验版，
加唯一键会把正常操作打成冲突。

## 10. `/api/admin/v1` 接口契约

标准信封 `{code:200, msg, data}`（工作区规范：`/api` 用 `code:200`，`/inner` 用 `code:0`）。
二维码端点是 📡 图片二进制，**不套信封**。

**[重要] 一条铁律，照抄现有 `/inner/authorizer` 的做法：`/api/admin/v1` 任何端点都不返回任何
token，也不返回服务商三项密钥。响应体逐字段显式构造，绝不直接序列化内部结构体**——
`code-map/server.md` 已为这条写明理由：将来给结构体加 token 字段时，直接序列化会静默泄露。

| 组 | 端点 | 鉴权 |
|----|------|------|
| Setup | `GET /setup/status`、`POST /setup/unlock`、`POST /setup/complete` | 初始 token / setup session，**仅未初始化时存在** |
| 会话 | `POST /auth/login`、`POST /auth/logout`、`GET /auth/me` | login 免鉴权，其余需 session |
| 平台 | `GET /platform/status`、`GET /platform/auth-url`、`GET /platform/callback-events`、`GET /platform/callback-events/:id`、`POST /platform/callback-events/:id/replay`、`POST /platform/reconcile` | session |
| 模板库 | `GET /platform/drafts`、`POST /platform/templates`、`GET /platform/templates`、`DELETE /platform/templates/:id` | session |
| 账号通用 | `GET /authorizers`、`GET /authorizers/:appid`、`GET /authorizers/:appid/funcinfo` | session |
| 小程序 | 均挂在 `/authorizers/:appid` 下：`GET /versions`、`POST /commit`、📡`GET /qrcode`、`POST /audit`、`DELETE /audit`、`GET /audits`、`POST /release`、`POST /revert`、`GET+POST /domain`、`GET+POST /privacy`、`POST /sync`（与微信校准） | session |

- `GET /platform/auth-url` 的查询参数与既有 `/inner/auth-url` 一致：`redirect_uri`、`auth_type`、
  `kind`（只认小写 `pc` / `mobile`）。复用 `authflow.BuildAuthURL`，不另起一套。
- `:appid` 沿用现有校验 `^[A-Za-z0-9_-]{1,32}$`
- `POST /platform/reconcile` 复用 `admin-cli sync-authorizers` 的既有逻辑，
  **四类输出标签的文案原样沿用**（`code-map/server.md` 已注明「语义相反，文案刻意写死不可混」）
- 公众号类型的授权方访问小程序端点 → `400`，不静默返回空

## 11. 前端工程结构

```
wx-component-pro-admin/
├── CLAUDE.md              新建（工作区 CLAUDE.md 要求）
├── .claude/rules/         新建
└── src/
    ├── app/               路由 + AppShell（左栏 + 主区）
    ├── components/ui/     shadcn 组件源码（在仓内，可改）
    ├── components/        业务组件：AccountRail / VersionSlots / StatusPill / CallbackTable …
    ├── features/
    │   ├── setup/         初始化向导
    │   ├── auth/          登录
    │   ├── platform/      服务商状态、授权、模板库、回调流水、对账
    │   └── account/       概览、版本与发布、审核记录、域名隐私、权限集
    ├── lib/               api client（信封解包 + 401 跳登录 + 未初始化跳 setup）、hooks
    └── styles/            tokens.css（§7 的变量）+ tailwind 配置
```

`lib/api` 是**唯一**碰 `fetch` 的地方：统一解信封、统一把 `code != 200` 转成异常、
统一处理 401（跳登录）与 403 未初始化（跳 setup）。业务代码不许直接 `fetch`。

**收尾必做**：新建 `docs/code-map/admin.md`，并在工作区 `CLAUDE.md` 的代码导航表里补一行。

## 12. 错误处理与可观测

- **微信上游错误原文不外传**，沿用 `/inner` 的既有做法：只有 `wxopen.APIError`（仅含
  errcode + errmsg，不含凭据）才回传给前端，其它错误只记服务端日志，对外给通用文案。
- 前端错误呈现分两级：**表单/操作级**用行内提示（哪个字段、什么原因），
  **页面级**用顶部条并保留重试入口。**不用会自动消失的 toast 承载失败信息**——
  发布类操作失败的信息必须能留在屏幕上直到使用者处理。
- 所有写操作在服务端记 Info 日志，带 `X-Request-ID`、管理员用户名、目标 appid、动作。
  **不记任何凭据、`js_code`、`session_key`。**
- 建议告警（承接 `code-map/server.md` 的 [待拍板] 项）：
  `callback_event` 中 `info_type in ('authorized','updateauthorized')` 且 `status = failed` 的记录。
  「回调流水」页对这类记录默认高亮置顶。

## 13. 测试策略

**服务端**——沿用 `internal/authflow` 的既有做法：service 层通过窄接口注入 fake 做单测，
handler 层用 `httptest` 断言信封与错误码。额外必须覆盖：

- AES-GCM 加解密往返、**主密钥错误时的失败路径**
- 初始 token 的生成/校验/失效、setup session 与 admin session **不可互换**
- `bootstrap` 未初始化 → 初始化 → 自愈装配三种状态下的对外行为（§5.1 那张表逐行）
- `mp_version` 三槽位查询与回退时的 `stage` 迁移

质量门控不变：`gofmt -l .` + `go vet ./...` + `golangci-lint run` 三项通过。

**前端**——Vitest + Testing Library，只覆盖两件事：

1. **三槽位的可用操作矩阵**——每种状态组合下哪些按钮该亮、该禁用、该消失
2. 表单校验（四件套格式、密码长度、版本号）

**不做 E2E。**

## 14. 交付顺序与验收标志

| 批 | 内容 | 验收标志 |
|----|------|---------|
| 1 | 服务端 setup + 鉴权：`config` 改造、`bootstrap` 包、`system_config` / `admin_user` 表、AES-GCM、session、setup 三接口、登录三接口 | 空库启动 → 日志出初始 token → 用 curl 走完三步 → 重启后已初始化，回调管线正常装配 |
| 2 | 服务端只读接口：`authorizers` 三个、`platform/status`、`callback-events` 三个 | curl 全通，且响应体确认不含任何 token |
| 3 | 前端骨架：Vite + Tailwind + shadcn + §7 tokens + AppShell 布局 + 登录页 + setup 向导 | 浏览器能走完初始化并登录 |
| 4 | 前端只读页：概览、权限集、服务商状态、回调流水 | 三个真实账号数据正确呈现；ticket 等待态可见 |
| 5 | 服务端代小程序写接口 + `mp_version` 表 + 两个审核回调处理器 | 用真实小程序完成一次 commit → 提审 → 审核回调落库 |
| 6 | 前端版本与发布 + 审核记录 + 域名与隐私 | 界面走完一次完整发版并成功上线 |
| 7 | 对账页 + §3 的三处文档修订 + `docs/code-map/admin.md` | 文档与代码一致 |

§3.2 的路径修改（去 `.do`）在**第 1 批一并做掉**——越早越便宜。

**[重要] 这 7 批不应压进一份实施计划。** 本设计横跨服务端改造、服务端新能力、前端全新工程三个
差异很大的领域，单份计划会长到没人能审。建议拆成三份，各自独立走 spec → plan → 实施：

| 计划 | 覆盖批次 | 独立可交付的价值 |
|------|---------|----------------|
| A · 服务端初始化与管理端只读接口 | 1–2 | 服务不再依赖 env 存凭据；`/api/admin/v1` 可被任意客户端调用 |
| B · 前端骨架与只读工作台 | 3–4 | 三个账号的状态在浏览器里看得见 |
| C · 代小程序发布全流程（前后端） | 5–7 | 发版脱离微信开发者工具与 `admin-cli` |

A 必须先行（B 依赖它的接口）；C 依赖 A 的鉴权与 B 的布局。

## 15. 推后事项（记录在案，不在本轮）

- **S4 授权方消息转发下游**。本轮回调流水页只做只读展示，不做转发配置界面。
- **代公众号运营**（§1.5）。若将来新返利业务要用公众号，公众号账号区再从两页扩展。
- **操作审计表**。本轮写操作只记日志不落表；日志够用之前不建表。
- **多管理员与角色**。出现这个需求时必须回头重看 §5.3 的边界论证，而不是直接加表。
- **主密钥轮换**。本轮只支持「丢了就重走 setup」，不做在线换密钥。
