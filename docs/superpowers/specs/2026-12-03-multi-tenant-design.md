# 多租户核心模型 设计

日期：2026-12-03

2026-12-04 范围更新。回调流水列表、详情和重放仅通过平台管理端提供。下文描述 `v0.0.20-20261203` 的原始租户回调契约，现行入口见[微信工作台设计](2026-12-03-customer-console-v1-design.md)与[服务端代码地图](../../code-map/server.md#租户侧接口前缀-apiv1)。

## 目标

pro 版从「单服务商、单运维账号」改为面向多租户：华翠仍是唯一的第三方平台，租户把自己的公众号、服务号、小程序授权给华翠代管。租户有自己的成员（owner / admin / user）和可配置的权限；平台运营方在管理端查看所有租户并代租户操作，代操作留痕。

本文覆盖**服务端**的核心模型、租户接口 `/api/v1`、平台管理端 `/api/admin/v1` 的改动。

## 已定决策

| 项 | 决定 |
|----|------|
| 服务形态 | 一个 Go 服务。新增 `/api/v1` 租户接口组，与 `/api/admin/v1` 并列，两组共用 `authorizer`、`mpdev`、`mpversion`、`dispatch`、`token` 等业务域 |
| 服务商 | 仍是唯一一个。`system_config`、ticket、服务商令牌、`/wx/isv/callback` 不动 |
| 账号 | 全局账号 `account` + 成员关系 `tenant_member`，一个人可以属于多个租户 |
| 角色 | owner（唯一持有者）/ admin / user |
| 数据范围 | owner、admin 看本租户全部授权方；user 只看被分配的授权方（`member_authorizer`） |
| 操作权限 | 代码里固定一份权限点清单；owner 拥有全部；admin、user 的权限**按租户配置**，一行一个权限；每个权限点有授予上限 |
| 授权方归属 | 已归属且未失效的授权方不能被别的租户认领，迁移由平台人工处理；归属失效后允许别的租户认领 |
| 平台账号 | 多个 `admin_user`，权限相同；所有写操作记 `operation_log`，租户能看到代操作记录 |
| 登录 | 手机号 + 阿里云短信验证码，可选设置密码；发短信前先过人机验证 |
| 人机验证 | 可替换组件 `internal/captcha`，第一版为服务端生成的图形验证码；阿里云验证码 2.0 价格（每天 10 元起）对初期不划算，留作以后替换 |
| 租户开通 | 用户自助创建，受「每人最多创建几个租户」限制（全局值 + 按账号覆盖）；设为 0 即只能由平台代建 |
| 成员加入 | 按手机号邀请，对方确认后加入，7 天有效，不发短信 |
| 代码模板 | 本地记录可见性：通用（所有租户可见）或专用（只对分配的租户可见）；微信侧新出现的模板默认专用、不分配 |
| `/inner` | 从 pro 中整组删除，**作为独立任务**，不在本设计的实施范围内。租户 API 密钥不做 |
| 隔离方式 | 在 API 层统一校验租户、归属、分配和权限，业务层 service 不感知租户（方案一） |
| 信封 | 沿用现有标准信封（`code:200`、HTTP 语义码、HTTP 状态恒 200）。**所有错误响应都带 `subCode`**（5 位，前三位等于 `code`，`xx00` 为通用码）；现有接口只加字段、`code` 不变 |

## 范围

**本设计包含**：数据模型与 SQL、权限模型、租户接口、平台管理端接口改动、授权归属链路、账号与短信与人机验证、审计。

**不包含，另行设计**：

1. 租户端前端：放在公开站里还是新开一个 SPA，页面怎么组织。
2. 管理端前端的新页面（租户、账号、平台账号、模板可见性、归属迁移、平台设置）。本设计只定接口。
3. 删除 `/inner`（独立任务）。

pro 尚未初始化、库里没有业务数据，本次不涉及存量数据迁移。

## 1. 数据模型

沿用现有约定：主键 `BIGINT` 有符号、由 Redis idgen 在 INSERT 前取号，禁 `AUTO_INCREMENT`；时间列 `DATETIME(6)`；不建外键；每张表带 `created_at`、`updated_at`（下表省略）。DDL 进 `sqls/develop/develop.sql`。

### 1.1 新增表

| 表 | 字段 | 约束与说明 |
|----|------|-----------|
| `account` | `phone VARCHAR(20)`、`password_hash VARCHAR(128) NOT NULL DEFAULT ''`、`tenant_quota INT NULL`、`status TINYINT`（1 正常 / 0 停用）、`last_login_at`、`last_login_ip` | `uk(phone)`。租户侧全局账号，与平台侧 `admin_user` 分开。`password_hash` 为空表示没设过密码。`tenant_quota` 为 NULL 时用全局值 |
| `tenant` | `name VARCHAR(64)`、`owner_account_id`、`creator_account_id BIGINT NULL`、`status TINYINT`（1 正常 / 0 停用 / 2 已注销） | `idx(owner_account_id)`、`idx(creator_account_id)`。`creator_account_id` 为 NULL 表示平台代建，不占任何人的创建额度 |
| `tenant_member` | `tenant_id`、`account_id`、`role TINYINT`（1 owner / 2 admin / 3 user） | `uk(tenant_id, account_id)`、`idx(account_id)`。owner 在这张表里也有一行，与 `tenant.owner_account_id` 在同一事务里维护 |
| `tenant_role_permission` | `tenant_id`、`role TINYINT`（只有 2、3）、`permission_key VARCHAR(64)` | `uk(tenant_id, role, permission_key)`。一行一个权限，行存在即拥有。创建租户时按代码默认值写入 |
| `member_authorizer` | `tenant_id`、`account_id`、`authorizer_appid VARCHAR(32)` | `uk(tenant_id, account_id, authorizer_appid)`、`idx(authorizer_appid)`。只对 user 生效 |
| `tenant_invitation` | `tenant_id`、`phone`、`role TINYINT`（2、3）、`inviter_account_id`、`status TINYINT`（0 待处理 / 1 已接受 / 2 已拒绝 / 3 已撤回）、`expires_at` | `idx(phone, status)`、`idx(tenant_id, status)`。过期在读取时按 `expires_at` 判断，不跑定时任务 |
| `template_visibility` | `template_id BIGINT`、`visibility TINYINT`（1 通用 / 2 专用） | `uk(template_id)`。没有记录的模板按「专用、未分配」处理 |
| `template_tenant` | `template_id`、`tenant_id` | `uk(template_id, tenant_id)`、`idx(tenant_id)` |
| `platform_setting` | `tenant_quota_default INT`（默认 1）、`sms_daily_limit INT`（默认 500） | 单行表。和 `system_config` 分开：后者存凭据，只允许插入 |
| `operation_log` | `actor_type TINYINT`（1 平台账号 / 2 租户成员）、`actor_id`、`actor_name VARCHAR(64)`、`tenant_id BIGINT NULL`、`authorizer_appid VARCHAR(32) NOT NULL DEFAULT ''`、`action VARCHAR(64)`、`detail JSON NULL`、`result TINYINT`（1 成功 / 0 失败）、`error_code INT NOT NULL DEFAULT 0`、`request_id`、`ip` | `idx(tenant_id, created_at)`、`idx(actor_type, actor_id, created_at)`。`actor_name` 在写入时快照（平台用户名或手机号脱敏），之后账号改名不影响历史记录 |

### 1.2 修改的表

- **`authorizer`** 加 `tenant_id BIGINT NULL`（NULL = 未归属）、`tenant_bound_at DATETIME(6) NULL`（最近一次建立归属的时刻），加 `idx(tenant_id)`。`tenant_bound_at` 用来判断归属是否失效，见 §5。
- **`callback_event`** 加 `tenant_id BIGINT NULL` 和 `idx(tenant_id, received_at)`。在写入流水的那一刻取该授权方**当时**的归属租户。租户查流水按这一列过滤，不按授权方当前归属关联查询，所以授权方迁走之后，新租户看不到旧租户那段时间的明文。`mp_version` 不加此列，版本记录跟着授权方走。
- **`admin_user`** 加 `status TINYINT NOT NULL DEFAULT 1`（1 正常 / 0 停用）。

### 1.3 Redis（前缀 `wxcp:`）

| key | 内容 | 过期 |
|-----|------|------|
| `wxcp:captcha:<id>` | 图形验证码答案 | 2 分钟，校验一次即删 |
| `wxcp:sms:code:<scene>:<phone>` | 短信验证码 + 已输错次数 | 5 分钟 |
| `wxcp:sms:cd:<phone>` | 发送冷却 | 60 秒 |
| `wxcp:sms:day:<phone>:<yyyymmdd>`、`wxcp:sms:ip:<ip>:<yyyymmddhh>`、`wxcp:sms:total:<yyyymmdd>`、`wxcp:captcha:ip:<ip>:<yyyymmddhhmm>` | 限频计数 | 到对应时间窗口结束 |
| `wxcp:pwdfail:<phone>` | 密码连续错误次数 | 1 小时 |
| `wxcp:pwdcheck:<phone>` | 同手机号的密码验证锁 | 30 秒 |
| `wxcp:usess:<sid>` | 租户用户会话（账号 ID） | 7 天，滑动续期 |
| `wxcp:usess:idx:<account_id>` | 该账号的全部会话 ID（Set） | 跟随最长的会话 |
| `wxcp:authstate:<state>` | 授权链接的一次性 state：`{tenant_id, actor_type, actor_id}` | 10 分钟，认领时取出即删 |
| `wxcp:authcode:<sha256(auth_code)>` | `authorized` 事件处理时记下的 auth_code → appid 映射 | 10 分钟 |
| `wxcp:authcode:<sha256(auth_code)>:claimed` | 平台与租户浏览器认领共用的已使用标记 | 10 分钟 |

租户用户会话 Cookie 名为 `wxcp_user_session`，和平台侧 `wxcp_admin_session` 分开。**当前操作的是哪个租户由 URL 里的 `:tid` 决定，不存在会话里**，同一浏览器的两个标签页可以分别操作两个租户。

## 2. 权限模型

新建 `internal/tenantperm` 包，持有权限点清单和判定逻辑。清单是代码里的一张固定表，每项包含 `key`、名称、授予上限、admin 默认值、user 默认值。

### 2.1 owner 专属（不进入配置）

转让 owner、注销租户、修改角色权限、邀请或移除 admin、修改任何成员的角色。

### 2.2 所有成员固定拥有（不设权限点）

在自己可见的授权方上：查看基本信息、权限集、版本槽位、版本流水、审核记录、可回退版本、体验版二维码、服务器域名、隐私设置，查看本租户可用的模板列表。查看租户信息、成员列表、权限清单与本租户的角色权限配置。

### 2.3 可配置的权限点

| permission_key | 含义 | 授予上限 | admin 默认 | user 默认 |
|----------------|------|:-:|:-:|:-:|
| `tenant.update` | 修改租户资料 | admin | ✅ | — |
| `member.manage` | 邀请或移除 user、撤回发给 user 的邀请 | admin | ✅ | — |
| `member.assign` | 给 user 分配授权方 | admin | ✅ | — |
| `authorizer.authorize` | 发起授权新账号 | admin | ✅ | — |
| `authorizer.unbind` | 解除授权方的归属 | admin | ✅ | — |
| `oplog.view` | 查看本租户的操作日志 | admin | ✅ | — |
| `mp.code.commit` | 选模板提交代码 | user | ✅ | ✅ |
| `mp.audit` | 提审、撤回审核、与微信校准审核状态 | user | ✅ | ✅ |
| `mp.release` | 发布、回退线上版本 | user | ✅ | ❌ |
| `mp.domain` | 修改服务器域名 | user | ✅ | ❌ |
| `mp.privacy` | 修改隐私设置 | user | ✅ | ❌ |
| `dispatch.manage` | 事件下推的地址、开关、签名密钥 | user | ✅ | ❌ |
| `callback.view` | 查看回调流水（含明文 payload） | user | ✅ | ❌ |
| `callback.replay` | 回放回调 | user | ✅ | ❌ |
| `token.refresh` | 手动刷新授权方令牌 | user | ✅ | ❌ |

「—」表示授予上限是 admin，user 不能被配置这一项；「❌」表示可以配给 user，只是默认不给。

### 2.4 判定规则

一次租户请求按顺序检查，任何一步不通过即返回，不继续往下：

1. 已登录且账号未停用 → 否则 `40101`。
2. `:tid` 对应的租户存在且未注销，当前账号是其成员 → 否则 `40401`（不区分「租户不存在」和「你不是成员」）。
3. 租户未停用 → 否则 `40302`。
4. 授权方级接口：`:appid` 的 `authorizer.tenant_id` 等于 `:tid` → 否则 `40401`。
5. 授权方级接口且角色是 user：`member_authorizer` 里有这条分配 → 否则 `40401`。未分配的授权方对 user 来说等同于不存在。
6. 接口声明的权限：owner 直接通过；`owner` 专属接口对非 owner 返回 `40301`；可配置权限点查 `tenant_role_permission` → 否则 `40301`。

**每次请求都查库**，第一版不加缓存。移除成员、改权限、停用租户、迁移归属都在下一次请求时生效。

租户写操作完成参数校验后，在向微信或回放管线发起操作前复核授权方归属，防止归属已经迁走的旧请求发起新操作。读取下推配置时，查询同时匹配授权方和当前租户。

### 2.5 保存角色权限

`PUT /tenants/:tid/roles/:role/permissions` 只有 owner 能调，body `{permissions: [...]}` 整组覆盖。服务端校验：

- `role` 只能是 `admin` 或 `user`。
- 每个 key 必须在清单里，且授予上限允许授给这个角色；任何一项不合法则整个请求返回 `40004`，不做部分保存。
- 在一个事务里删除该角色的旧行并插入新行。

### 2.6 成员与角色的约束

- 每个租户有且只有一个 owner。owner 不能退出租户，只能先转让。转让目标必须是现有成员；转让后原 owner 变为 admin。`tenant.owner_account_id` 与两行 `tenant_member.role` 在同一事务里更新。
- 修改角色只有 owner 能做，只能在 admin 和 user 之间切换。user 改为 admin 时删除他的 `member_authorizer` 记录。
- 持有 `member.manage` 的 admin 只能邀请 user、移除 user、撤回发给 user 的邀请。邀请 admin、移除 admin 只有 owner 能做。
- 平台账号不受本节约束，拥有全部权限，但所有写操作记 `operation_log`。

## 3. 信封

沿用现有标准信封，HTTP 状态恒为 200。**所有错误响应都带 `subCode`**，用来在同一个 `code` 下区分具体原因。成功响应不变，不带 `subCode`。

```json
{"code":403,"subCode":40302,"message":"租户已停用","requestId":"..."}
```

- `subCode` 是 5 位整数，**前三位等于 `code`**，后两位是序号。**`xx00` 是该大类的通用码**（`40000` 参数错误、`40100` 未认证、`40300` 禁止访问、`40400` 不存在、`40900` 状态冲突、`42900` 过于频繁、`50000` 服务内部错误），`01` 起是具体原因。
- 新增 `httpx.ErrorS(c, subCode, message)`，`code` 由 `subCode / 100` 推出，调用方只传一个数，不会写出前后不一致的一对。
- 现有的 `httpx.ErrorL(c, code, message)` 和 `httpx.Fail(c, code, message, err)` 签名不变，自动填 `code × 100` 作为 `subCode`。所以**一个调用点都不改，所有现有错误也立刻带上通用子码**；需要具体原因的地方改用 `ErrorS`。
- `subCode` 字段不加 `omitempty`，错误响应里恒有。对现有接口这是只加字段、不改 `code` 的向后兼容改动；管理端前端不读它，不受影响。断言整段 JSON 的现有测试要补上这个字段。
- 子码常量集中定义在 `internal/httpx/subcode.go`，一个码只有一处定义，业务代码不写裸数字。
- 前端先看 `code` 做大类处理（如 `401` 跳登录），需要区分时再看 `subCode`。
- 范围：`/api/admin/v1`、`/api/v1`、`/ops` 共用 `internal/httpx`，三组一起生效。`/wx`、`/health` 不变；`/inner` 另行删除，不处理。

### 3.1 子码表

**新功能**

| subCode | 含义 |
|---------|------|
| `40001` | 图形验证码错误或已过期 |
| `40002` | 短信验证码错误或已过期 |
| `40003` | 授权链接已失效，请重新发起授权（state 无效、过期或不属于本租户） |
| `40004` | 权限点超出该角色的授予上限 |
| `40101` | 未登录或会话已过期 |
| `40102` | 用户名、手机号或密码错误（租户侧未注册、没设过密码也返回这个） |
| `40301` | 没有权限 |
| `40302` | 租户已停用 |
| `40303` | 账号已停用（租户账号和平台账号共用） |
| `40304` | 系统尚未初始化 |
| `40401` | 资源不存在。**其他租户的租户 ID、appid、流水 ID，user 未被分配的授权方，对本租户不可见的模板，一律返回这个码**，不让人借此探测别人的数据 |
| `40901` | 已达到可创建租户数上限 |
| `40902` | 租户名下仍有授权方，不能注销 |
| `40903` | owner 不能退出租户，请先转让 |
| `40904` | 邀请已过期或已处理 |
| `40905` | 该手机号已是本租户成员 |
| `40906` | 该手机号已有待处理的邀请 |
| `40907` | 授权方已被其他租户管理 |
| `40908` | 不能停用自己，或不能停用最后一个可用的平台账号 |
| `42901` | 请求过于频繁（图形验证码按 IP 限频、平台登录限频） |
| `42902` | 短信发送过于频繁（手机号冷却、每日上限、IP 上限） |
| `42903` | 今日短信额度已用完（全平台 `sms_daily_limit`） |
| `42904` | 密码错误次数过多，已锁定 1 小时 |

**现有接口细化**（`code` 和 `message` 都不变，只是把通用子码换成具体子码）

| subCode | 含义 | 现在的位置 |
|---------|------|-----------|
| `40005` | 微信接口返回错误，`message` 带 `errcode` 和 `errmsg` | `mpFail`、`tokenFailStatus` 等处的 `*wxopen.APIError` 分支 |
| `40006` | 该授权方不是小程序 | `mpFail` |
| `40101`、`40102`、`42901` | 会话无效；用户名或密码错误；登录尝试过于频繁 | 管理员会话门、`adminapi/auth.go` |
| `40304` | 系统尚未初始化 | `adminapi/api.go` 就绪门、`mpFail`、`tokenFailStatus` |
| `40909` | 尚未收到 `component_verify_ticket`，暂时签不出服务商令牌 | `tokenFailStatus` |
| `40910` | 本地缺少该授权方的 `refresh_token`，需商户重新授权 | `tokenFailStatus` |
| `40911` | 尚未上传过代码，没有可提审的体验版 | `mpFail` |
| `40912` | 已有进行中的审核 | `mpFail` |
| `40913` | 当前没有进行中的审核 | `mpFail` |
| `40914` | 没有审核通过待发布的版本 | `mpFail` |
| `40915` | 该流水无法重放（未保存密文、系统未初始化、重放失败） | `adminapi/platform.go` |
| `40916` | 手机号已有账号，注册验证码通过后返回 | `userapi/auth.go` |

其余现有错误（一般参数校验、`404`、`500` 等）使用通用码 `xx00`。`mpFail` 和 `tokenFailStatus` 现在是 `adminapi` 包内私有的，实施时挪到 `adminapi` 和 `userapi` 都能引用的小包里，两边共用。

## 4. 租户接口（前缀 `/api/v1`）

实现放在新包 `internal/userapi`，结构与 `internal/adminapi` 对齐。路径中的 `:tid` 是租户 ID，按字符串处理。

### 4.1 账号级（只需登录，或无需登录）

| METHOD | 路径 | 鉴权 | 说明 |
|--------|------|------|------|
| GET | `/auth/captcha` | 无 | `{provider, captcha_id, image}`，见 §6.2 |
| POST | `/auth/sms-code` | 无 | body `{phone, scene, captcha_id, captcha_value}`，`scene` 取 `register`、`login` 或 `reset_password` |
| POST | `/auth/register` | 无 | body `{phone, code, password, nickname?}`。验证注册短信后创建账号并签发会话，手机号重复返回 `40916` |
| POST | `/auth/login/sms` | 无 | body `{phone, code}`。通过登录验证码后自动为未注册手机号创建无密码账号，随后签发会话 |
| POST | `/auth/login/password` | 无 | body `{phone, password}`。未注册、没设过密码、密码错误一律 `40102` |
| POST | `/auth/password` | 无 | body `{phone, code, new_password}`，用 `reset_password` 场景的验证码设置或重置密码。成功后销毁该账号所有会话 |
| POST | `/auth/logout` | 登录 | |
| GET | `/auth/me` | 登录 | `{account_id, phone, has_password}` |
| GET | `/tenants` | 登录 | 我加入的租户：`{tenant_id, name, status, role}` |
| POST | `/tenants` | 登录 | body `{name}`。按 §6.4 检查额度；创建者成为 owner，同时写入 admin、user 的默认权限 |
| GET | `/invitations` | 登录 | 发给我这个手机号、待处理且未过期的邀请 |
| POST | `/invitations/:id/accept`、`/invitations/:id/decline` | 登录 | 邀请的 `phone` 必须等于当前账号手机号，否则 `40401` |

### 4.2 租户级（前缀 `/tenants/:tid`）

| METHOD | 路径 | 权限 | 说明 |
|--------|------|------|------|
| GET | `` | 成员 | 租户信息，外加**我的角色和我拥有的权限点列表**，前端据此决定显示哪些按钮 |
| PATCH | `` | `tenant.update` | body `{name}` |
| DELETE | `` | owner | 注销。名下仍有授权方时返回 `40902`。成功后 `status=2`，删除成员、角色权限、邀请、`template_tenant` 行；`operation_log` 保留 |
| POST | `/transfer` | owner | body `{account_id}` |
| POST | `/leave` | 成员 | owner 调用返回 `40903` |
| GET | `/members` | 成员 | |
| PATCH | `/members/:account_id` | owner | body `{role}` |
| DELETE | `/members/:account_id` | 见 §2.6 | 目标是 user 需 `member.manage`，目标是 admin 需 owner。同时删除其 `member_authorizer` 行 |
| GET | `/invitations` | `member.manage` | |
| POST | `/invitations` | 见 §2.6 | body `{phone, role}`。`role=admin` 需 owner。已是成员 `40905`，已有待处理邀请 `40906` |
| DELETE | `/invitations/:id` | 见 §2.6 | 撤回 |
| GET / PUT | `/members/:account_id/authorizers` | `member.assign` | PUT body `{appids: []}` 整组覆盖。目标必须是 user；每个 appid 必须属于本租户，否则 `400` |
| GET | `/permission-catalog` | 成员 | 权限点清单：key、名称、授予上限 |
| GET | `/roles/:role/permissions` | 成员 | |
| PUT | `/roles/:role/permissions` | owner | 见 §2.5 |
| GET | `/authorizers` | 成员 | user 只返回分配给自己的 |
| GET | `/templates` | 成员 | 通用模板 + 分配给本租户的专用模板 |
| GET | `/auth-url` | `authorizer.authorize` | 参数同管理端。生成 state 存入 Redis，拼进 `redirect_uri` 的查询参数。`redirect_uri` 的主机必须在配置项 `USER_AUTH_REDIRECT_HOSTS` 的白名单内 |
| POST | `/authorizers/claim` | `authorizer.authorize` | body `{state, auth_code}`，见 §5 |
| GET | `/callback-events`、`/callback-events/:id` | `callback.view` | 按 `callback_event.tenant_id` 过滤；user 还要按分配关系过滤 |
| GET | `/oplog` | `oplog.view` | 本租户的操作日志，分页，可按操作人、授权方、时间筛选 |

### 4.3 授权方级（前缀 `/tenants/:tid/authorizers/:appid`）

与管理端 `/api/admin/v1/authorizers/:appid/*` 一一对应，调用同一批 service：

| 路径 | 权限 |
|------|------|
| GET ``、`/funcinfo`、`/slots`、`/versions`、`/audits`、`/history-versions`、`/qrcode`，GET `/domain`、`/privacy` | 成员（受 §2.4 的归属与分配检查） |
| GET `/endpoint` | `dispatch.manage`。`secret_masked` 恒为掩码 |
| POST `/commit` | `mp.code.commit`。服务端校验模板对本租户可见，否则 `40401` |
| POST、DELETE `/audit`，POST `/sync` | `mp.audit` |
| POST `/release`、`/revert` | `mp.release` |
| POST `/domain` | `mp.domain` |
| POST `/privacy` | `mp.privacy` |
| PUT、DELETE `/endpoint`，POST `/endpoint/secret` | `dispatch.manage` |
| POST `/callback-events/:id/replay` | `callback.replay`。流水的 `tenant_id` 必须等于本租户且 `authorizer_appid` 等于路径 appid。租户可重放业务下推。本地审核类回调缺少可用于关联原版本的标识，租户重放返回 `40915` |
| POST `/token/refresh` | `token.refresh` |
| DELETE `/ownership` | `authorizer.unbind`。见 §5.4 |

租户保存的下推地址使用公网策略，转发器在实际连接时校验解析出的目的地址。平台普通编辑沿用原策略，显式提交 `allow_private: true` 时可放宽租户设置的限制，供运维配置批准的内网地址。

### 4.4 路由注册约束

租户路由组不用 Gin 原生的 `GET`/`POST`，统一走 `reg(method, path, perm, handler)`。`perm` 必须是清单里的 key，或特殊值 `PermMember`、`PermOwner`、`PermCustom`（由 handler 自己按 §2.6 判定，如移除成员、邀请）。传空值或不存在的 key **在启动时 panic**。`reg` 同时决定这个接口挂哪些检查（账号级、租户级、授权方级）和是否写审计（§7）。

## 5. 授权方归属

### 5.1 建立归属的链路

1. 租户成员调 `GET /tenants/:tid/auth-url`（或平台账号调 `GET /api/admin/v1/platform/auth-url?tenant_id=`）。服务端生成 32 字节随机 `state`，写 `wxcp:authstate:<state>`，把 `state` 拼进 `redirect_uri` 的查询参数，再用现有的 `authflow.BuildAuthURL` 生成授权链接。微信授权页不透传自定义参数，只能靠 `redirect_uri` 带回来。
2. 授权方管理员扫码确认。微信同时做两件事：浏览器跳回 `redirect_uri?state=...&auth_code=...`；服务商回调推送 `authorized` 事件。两者到达的先后不确定。
3. `authorized` 事件处理器照旧用事件里的 `AuthorizationCode` 换授权信息并落库，**不碰 `tenant_id`**。新增一步：把 `sha256(auth_code) → appid` 写入 `wxcp:authcode:*`。
4. 前端回跳页调 `POST /tenants/:tid/authorizers/claim`（平台侧调 `POST /api/admin/v1/platform/authorizers/claim`），body `{state, auth_code}`：
   - 用 `GETDEL` 取出 state。state 不存在，或租户、操作人类型、操作人 ID 任一不符，返回 `40003`。平台侧的 state 记录的 `tenant_id` 可以为空，此时认领只确认授权完成，保留当前归属。
   - 先查 `wxcp:authcode:*` 得到 appid；查不到（事件还没到），就调 `CompleteAuthorization` 用 `auth_code` 换授权信息并落库，从结果里取 appid。
   - 进入归属事务前，平台与租户认领共用一次性授权码标记，同一个授权码只能进入一次认领事务。微信授权事件继续查询兑换映射。
   - 按 §5.2 判定后，在一个事务里写 `authorizer.tenant_id` 和 `tenant_bound_at`。

授权事件和认领共用授权码映射，并按授权码摘要串行兑换。映射命中时直接使用已落库的授权结果。签名回调初次协调时遇到 Redis 故障，可继续由数据库幂等兜底；刷新凭据已落库时，缓存写入失败只记日志。联调用拒绝重复兑换的微信替身覆盖两种到达顺序、并发和缓存故障。真实微信对同一 `auth_code` 的重复兑换行为单列验收。

### 5.2 冲突判定

设认领方是租户 B，授权方当前的 `tenant_id` 为 X：

| X | 结果 |
|---|------|
| NULL（未归属） | 归属 B |
| 等于 B | 允许，刷新 `tenant_bound_at` |
| 是租户 A，且 `unauthorized_at > tenant_bound_at`（A 建立归属之后发生过取消授权） | 归属失效，改为 B，并按 §5.3 清理 |
| 是租户 A，其他情况 | 返回 `40907`「该账号已被其他租户管理，请联系平台」，归属不变 |

第三行用时间比较而不是看 `auth_status`：到 B 认领时，`authorized` 事件很可能已经把 `auth_status` 改回 1 了。

平台侧认领遇到第四行同样返回 `40907`，平台要迁移请走 §8.3 的迁移接口，这样迁移总有一条明确的审计记录。

### 5.3 归属变更时的清理

归属从 A 变为 B、或变为 NULL 时，在同一事务里删除该授权方的 `member_authorizer` 行和 `authorizer_endpoint` 配置。`callback_event` 和 `operation_log` 不动，它们记录的是写入时的租户。

租户修改、删除下推配置或重置密钥时，持有同一授权方行锁并复核当前租户，防止已通过 API 校验的旧请求在归属变更后写回配置。

有租户快照的正常回调、微信重推与租户重放，在解析下推地址时复核快照租户仍拥有授权方。归属变化后，旧流水不会发送到新租户配置的地址。平台显式重放沿用平台权限。

### 5.4 租户解除归属

`DELETE /tenants/:tid/authorizers/:appid/ownership` 把 `tenant_id` 置为 NULL 并按 §5.3 清理。这只是解除本系统里的归属，**微信侧的授权关系不变**，令牌照常刷新；要彻底取消授权，需要授权方在自己的公众平台后台操作。前端确认弹窗要写明这两点。

## 6. 账号、短信与人机验证

### 6.1 会话与密码

- 租户用户会话存 Redis，7 天滑动续期，Cookie `wxcp_user_session` 设 `HttpOnly`、`Secure`、`SameSite=Lax`。新包 `internal/usersession`，结构参照 `internal/adminsession`。
- 每个会话 ID 同时加入 `wxcp:usess:idx:<account_id>`，账号停用或重置密码时据此销毁该账号全部会话。会话 ID 绑定签发时的密码哈希版本，鉴权以 MySQL 当前版本为准，密码更新提交后即可拒绝旧会话。
- 密码 bcrypt cost 12，长度 6–72 字节，与平台侧一致。同一手机号密码连续错 10 次锁定 1 小时（`42904`）；短信登录成功不清除这个计数，锁定只影响密码登录。
- 手机号只接受中国大陆 11 位手机号（`^1[3-9]\d{9}$`），入库前不做格式变换。

### 6.2 人机验证（`internal/captcha`）

```go
type Verifier interface {
    // Challenge 生成一次挑战，返回给前端渲染的数据。
    Challenge(ctx context.Context) (Challenge, error)
    // Verify 校验并作废这次挑战。clientIP 供限频与外部服务使用。
    Verify(ctx context.Context, id, value, clientIP string) error
}
```

- 由环境变量 `CAPTCHA_PROVIDER` 选择实现，第一版只有 `image`。测试用假实现。
- `GET /auth/captcha` 返回 `{provider:"image", captcha_id, image}`，`image` 是 base64 PNG。以后接入阿里云验证码 2.0 时返回 `{provider:"aliyun", ...}`，`/auth/sms-code` 的 `captcha_value` 改放 SDK 凭证、`captcha_id` 留空，接口形状不变。
- 图形验证码：4 位，字符集去掉 `0 O 1 l I`，不区分大小写。候选库 `github.com/mojocn/base64Captcha`，实施时确认维护状态。答案存 `wxcp:captcha:<id>`，2 分钟过期，**校验一次即删除，不论对错**。
- `GET /auth/captcha` 按 IP 每分钟最多 30 次（`42901`），防止塞满 Redis。

### 6.3 短信（`internal/sms`）

- 短信通过 `Sender` 接口发送，首版接入阿里云。管理员在「短信供应商」配置 AccessKey ID、AccessKey Secret、签名和模板，并维护启用顺序。配置加密保存，查询只返回凭据配置状态，更新时凭据留空保留原值。旧 `ALIYUN_SMS_*` 环境变量已停止读取。
- `POST /auth/sms-code` 的检查顺序：参数 → 人机验证（`40001`）→ 手机号冷却 60 秒、每天 10 次、IP 每小时 20 次（`42902`）→ 全平台当日计数是否达到 `sms_daily_limit`（`42903`，同时记一条 Error 日志）→ 预留额度并发送。每个手机号按管理端顺序独立轮换已启用且配置完整的供应商，每次请求选一家。供应商确认成功后写验证码，明确拒绝时退回额度。请求结果不确定时保留预留额度与冷却。
- 验证码 6 位数字，5 分钟有效，**输错 5 次作废**，校验成功即删除。注册、登录和重置密码的验证码互不通用。
- `reset_password` 通过参数与人机验证后，接口统一返回受理成功。已注册且正常的账号由后台发送，发送过程仍检查冷却和额度。

### 6.4 租户创建额度

用户可创建的租户数 = `account.tenant_quota`（非 NULL 时）否则 `platform_setting.tenant_quota_default`。已创建数 = `tenant` 中 `creator_account_id` 为该账号且 `status` 不为 2 的行数。已创建数 ≥ 额度时返回 `40901`；额度为 0 即只能由平台代建。计数与插入在同一事务里，对 `account` 行加 `SELECT ... FOR UPDATE` 防止并发超额。

## 7. 审计（`operation_log`）

- 新包 `internal/oplog`。由 `reg` 包装器（租户侧）和管理端写接口的同类包装器在 handler 执行完之后写入，**只记写操作**，GET 不记。登录、登出、发短信不记。
- `action` 记权限点 key；owner 专属操作和平台专属操作用固定 key（如 `tenant.transfer`、`tenant.delete`、`role.permissions.update`、`platform.tenant.disable`、`platform.ownership.move`），一并定义在 `internal/oplog` 里。
- `detail` 由 handler 通过 `oplog.SetDetail(c, map)` 主动填写摘要，如 `template_id`、`user_version`、成员手机号（脱敏为 `138****0000`）。包装器不自动序列化请求体，所以密钥、密码、验证码从结构上进不了这个字段。
- `tenant_id` 取操作发生时授权方所属的租户（租户侧就是 `:tid`）。`result` 取自响应是否成功，`error_code` 记响应的 `subCode`。
- 平台重放的操作审计使用重放时的授权方归属，原回调流水仍按接收时的快照归档。
- 写入失败只记 Error 日志，**不改变接口返回**。这时微信侧的操作可能已经执行，返回失败会让用户重复操作。
- 租户在 `/oplog` 看到平台代操作时，操作人显示为「平台运营（`actor_name`）」。

## 8. 平台管理端改动（`/api/admin/v1`）

现有授权方级接口路径不变，写接口统一加审计。

### 8.1 平台账号

| METHOD | 路径 | 说明 |
|--------|------|------|
| GET / POST | `/admin-users` | 列表、新建 `{username, password}` |
| PATCH | `/admin-users/:id` | `{status}` 或 `{password}`。不能停用自己、不能停用最后一个可用账号（`40908`）；停用时销毁其全部会话 |

`/setup` 向导仍创建第一个平台账号，流程不变。登录时 `status=0` 的账号返回 `40303`。

### 8.2 租户与账号

| METHOD | 路径 | 说明 |
|--------|------|------|
| GET | `/tenants` | 分页，按租户名或 owner 手机号搜索，按状态筛选 |
| GET | `/tenants/:tid` | 租户详情：成员、名下授权方、两个角色的权限配置 |
| POST | `/tenants` | 代建 `{name, owner_phone}`。手机号未注册时先建一个没有密码的账号；`creator_account_id` 为 NULL，不占额度 |
| PATCH | `/tenants/:tid` | `{status}`，停用或恢复（只在 0 和 1 之间切换） |
| GET | `/accounts` | 租户侧账号列表，按手机号搜索 |
| PATCH | `/accounts/:id` | `{tenant_quota}`（可为 null）或 `{status}`。停用时销毁其全部会话 |
| GET / PUT | `/platform/settings` | `{tenant_quota_default, sms_daily_limit}` |

### 8.3 授权方

- `GET /authorizers` 返回所属租户 `{tenant_id, tenant_name}`，支持 `tenant_id` 筛选，`tenant_id=none` 表示未归属。
- `PUT /authorizers/:appid/ownership`：body `{tenant_id}`（可为 null），强制迁移，不受 §5.2 限制，按 §5.3 清理。前端确认弹窗写明事件下推配置会被删除。
- `GET /platform/auth-url` 新增可选参数 `tenant_id`，配套新增 `POST /platform/authorizers/claim`，见 §5.1。

### 8.4 模板

- `GET /platform/templates` 的每一项增加 `visibility`、`tenant_ids`。
- `PUT /platform/templates/:id/visibility`：body `{visibility, tenant_ids}`。`visibility=1` 时忽略并清空 `tenant_ids`。
- 删除模板（现有 `DELETE /platform/templates/:id`）时同时删除本地的可见性与分配记录。

### 8.5 停用的影响范围

租户停用：租户级接口返回 `40302`，`GET /tenants` 列表里仍能看到它。账号停用：无法登录，已有会话失效。两种情况下，名下授权方的令牌刷新、回调接收、事件下推都**照常运行**，平台代操作也照常可用。

## 9. 对现有业务域的改动

方案一的前提是 service 签名基本不变，下面是例外：

| 位置 | 改动 |
|------|------|
| `internal/authorizer` | repository 增加按 `tenant_id` 列表、按 appid 取 `tenant_id`、带 `tenant_bound_at` 的归属读写，以及 §5.3 的事务清理 |
| `internal/callback` | 写流水时通过 `TenantOf(ctx, appid) (*int64, error)` 取当时的归属租户。授权方路径与解密后的消息类型和 appid 一致时才写 `tenant_id`。服务商全局事件即使误投授权方路径也写 NULL。查询失败记 Warn 并写 NULL，继续接收。租户接口展示处理状态摘要，完整下游诊断仅供平台查看 |
| `internal/authflow` | `authorized` 处理器增加 `wxcp:authcode` 映射写入；新增认领逻辑（§5.1、§5.2） |
| `internal/mpdev` | 新增模板可见性的 repository 与查询；`commit` 前的可见性校验放在 `userapi` 层，`mpdev` 本身不感知租户 |
| `internal/adminuser` | 支持多账号与 `status` |
| `internal/httpx` | `ErrorL`、`Fail` 自动填通用子码；新增 `ErrorS` 与 `subcode.go`（§3） |
| `internal/adminapi` | `mpFail`、`tokenFailStatus` 挪到共享小包供 `userapi` 复用，并按 §3.1 换成具体子码；会话门、登录、就绪门、重放的错误换成具体子码。`code` 与 `message` 不变 |

新包：`tenant`（租户、成员、邀请、角色权限的数据访问）、`tenantperm`（权限清单与判定）、`account`、`usersession`、`userapi`、`captcha`、`sms`、`oplog`、`platformsetting`。各包按现有 `handler/service/repository/model` 分层，只有 API 层的 `userapi` 不带 repository。

## 10. 测试

- **越权矩阵**：三种角色 × 每个权限点 × 已分配 / 未分配 × 本租户 / 其他租户的 appid，断言返回码。用表驱动测试，从权限清单和路由注册表自动生成用例，新增接口自动进入矩阵。
- **全路由跨租户扫描**：遍历 `reg` 注册的所有授权方级路由，用其他租户的 appid 请求，断言都是 `40401`。
- **路由注册**：`perm` 为空或不在清单里时 panic。
- **角色权限保存**：给 user 配 `member.manage` 返回 `40004` 且不做部分保存；非 owner 调用返回 `40301`。
- **成员约束**：admin 邀请 admin、移除 admin、改角色均返回 `40301`；owner 退出返回 `40903`；转让后原 owner 变 admin。
- **归属判定**：§5.2 四种情况；事件先到与认领先到两种顺序；state 重复使用、跨租户使用返回 `40003`；迁移后旧租户的成员分配与下推配置被删除、新租户查不到旧流水。
- **短信与验证码**：图形验证码只能用一次，短信受冷却、每日、IP 和全平台额度限制。验证码输错 5 次作废，注册、登录和重置密码的验证码互不通用。`reset_password` 对未注册手机号不发短信。
- **额度**：全局值、按账号覆盖、额度 0、并发创建不超额。
- **会话**：账号停用、重置密码后旧会话失效；租户停用后租户接口返回 `40302`、令牌与回调不受影响。
- **审计**：写接口成功和失败都有记录；`detail` 不含密钥；审计写入失败不影响响应。
- **信封**：每个错误响应都有 `subCode` 且 `subCode / 100 == code`（对 `httpx` 三个助手做单测，再对 `adminapi`、`userapi` 的路由抽样断言）。
- **现有接口回归**：`/api/admin/v1` 现有测试全部通过，`code` 与 `message` 不变；断言整段 JSON 的用例补上 `subCode`。
- 服务端质量门控 `gofmt -l .`、`go vet ./...`、`golangci-lint run`。

## 11. 需要同步修改的文档

- `docs/capability-inventory.md`：§4「无租户概念，授权方 appid 即主键」与 §5「明确不做：多租户后台」改为本设计的结论。
- `wx-component-pro-server/FEATURES.md`、根目录 `CLAUDE.md` 的项目定位一段（「用户体系……全部归下游业务服务」）。
- `wx-component-pro-server/CLAUDE.md` 的「边界」一段（「用户体系……全部归下游业务服务」）。
- 每个实施阶段收尾自动执行 `code-map-update`，登记本阶段的结构性改动。

## 12. 建议的实施顺序

1. 数据模型与 SQL、`tenantperm`、`tenant`、`account`。
2. 短信、人机验证、租户会话、账号级接口。
3. 租户级与授权方级接口、`reg` 注册约束、越权测试矩阵。
4. 归属链路（认领、冲突判定、清理）与 `callback_event.tenant_id`。
5. 平台管理端改动与审计。
6. 文档同步。

