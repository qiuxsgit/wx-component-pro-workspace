# 多租户核心模型 设计

日期：2026-12-03

## 目标

pro 版从「单服务商、单运维账号」改为面向多租户：华翠仍是唯一的第三方平台，租户把自己的公众号、服务号、小程序授权给华翠代管。租户有自己的成员（owner / admin / user）和可配置的权限；平台运营方在管理端查看所有租户并代租户操作，代操作留痕。

本文覆盖**服务端**的核心模型、租户接口 `/api/v1`、平台管理端 `/api/admin/v1` 的改动，以及两组接口的信封切换。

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
| 信封 | `/api/admin/v1`、`/api/v1`、`/ops` 统一为 `code:0` 成功、负数系统失败、正数业务失败，HTTP 状态恒 200 |

## 范围

**本设计包含**：数据模型与 SQL、权限模型、租户接口、平台管理端接口改动、授权归属链路、账号与短信与人机验证、审计、信封切换（含管理端前端 `src/lib/api.ts` 的适配）。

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
- **`callback_event`** 加 `tenant_id BIGINT NULL` 和 `idx(tenant_id, id)`。在写入流水的那一刻取该授权方**当时**的归属租户。租户查流水按这一列过滤，不按授权方当前归属关联查询，所以授权方迁走之后，新租户看不到旧租户那段时间的明文。`mp_version` 不加此列，版本记录跟着授权方走。
- **`admin_user`** 加 `status TINYINT NOT NULL DEFAULT 1`（1 正常 / 0 停用）。

### 1.3 Redis（前缀 `wxcp:`）

| key | 内容 | 过期 |
|-----|------|------|
| `wxcp:captcha:<id>` | 图形验证码答案 | 2 分钟，校验一次即删 |
| `wxcp:sms:code:<scene>:<phone>` | 短信验证码 + 已输错次数 | 5 分钟 |
| `wxcp:sms:cd:<phone>` | 发送冷却 | 60 秒 |
| `wxcp:sms:day:<phone>:<yyyymmdd>`、`wxcp:sms:ip:<ip>:<yyyymmddhh>`、`wxcp:sms:total:<yyyymmdd>`、`wxcp:captcha:ip:<ip>:<yyyymmddhhmm>` | 限频计数 | 到对应时间窗口结束 |
| `wxcp:pwdfail:<phone>` | 密码连续错误次数 | 1 小时 |
| `wxcp:usess:<sid>` | 租户用户会话（账号 ID） | 7 天，滑动续期 |
| `wxcp:usess:idx:<account_id>` | 该账号的全部会话 ID（Set） | 跟随最长的会话 |
| `wxcp:authstate:<state>` | 授权链接的一次性 state：`{tenant_id, actor_type, actor_id}` | 10 分钟，认领时取出即删 |
| `wxcp:authcode:<sha256(auth_code)>` | `authorized` 事件处理时记下的 auth_code → appid 映射 | 10 分钟 |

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

1. 已登录且账号未停用 → 否则 `1001`。
2. `:tid` 对应的租户存在且未注销，当前账号是其成员 → 否则 `1004`（不区分「租户不存在」和「你不是成员」）。
3. 租户未停用 → 否则 `2101`。
4. 授权方级接口：`:appid` 的 `authorizer.tenant_id` 等于 `:tid` → 否则 `1004`。
5. 授权方级接口且角色是 user：`member_authorizer` 里有这条分配 → 否则 `1004`。未分配的授权方对 user 来说等同于不存在。
6. 接口声明的权限：owner 直接通过；`owner` 专属接口对非 owner 返回 `1002`；可配置权限点查 `tenant_role_permission` → 否则 `1002`。

**每次请求都查库**，第一版不加缓存。移除成员、改权限、停用租户、迁移归属都在下一次请求时生效。

### 2.5 保存角色权限

`PUT /tenants/:tid/roles/:role/permissions` 只有 owner 能调，body `{permissions: [...]}` 整组覆盖。服务端校验：

- `role` 只能是 `admin` 或 `user`。
- 每个 key 必须在清单里，且授予上限允许授给这个角色；任何一项不合法则整个请求返回 `1003`，不做部分保存。
- 在一个事务里删除该角色的旧行并插入新行。

### 2.6 成员与角色的约束

- 每个租户有且只有一个 owner。owner 不能退出租户，只能先转让。转让目标必须是现有成员；转让后原 owner 变为 admin。`tenant.owner_account_id` 与两行 `tenant_member.role` 在同一事务里更新。
- 修改角色只有 owner 能做，只能在 admin 和 user 之间切换。user 改为 admin 时删除他的 `member_authorizer` 记录。
- 持有 `member.manage` 的 admin 只能邀请 user、移除 user、撤回发给 user 的邀请。邀请 admin、移除 admin 只有 owner 能做。
- 平台账号不受本节约束，拥有全部权限，但所有写操作记 `operation_log`。

## 3. 信封

`/api/admin/v1`、`/api/v1`、`/ops` 共用 `internal/httpx`，统一改为：

- 成功：`{"code":0,"data":...}`
- 失败：`{"code":<非 0>,"message":"...","requestId":"..."}`
- HTTP 状态恒为 200。`/health` 豁免（保留真实状态码），`/wx` 无信封，均不变。

`code` 的含义：

- **负数**：系统级失败，不是用户操作的问题，重新提交也没用，需要找平台运营。前端统一展示「系统异常」加 `requestId`。
- **正数**：业务失败，`message` 可以直接展示给用户。

| code | 含义 |
|------|------|
| `0` | 成功 |
| `-1` | 服务内部错误（读库失败、主密钥解不开密文等）。只能经 `httpx.Fail` 写出，必须记真实 err |
| `-2` | 系统尚未初始化 |
| `1001` | 未登录或会话已过期 |
| `1002` | 没有权限 |
| `1003` | 参数错误 |
| `1004` | 资源不存在。**其他租户的租户 ID、appid、流水 ID 一律返回 `1004`**，不让人借此探测别人的数据 |
| `1005` | 请求过于频繁 |
| `2001` | 图形验证码错误或已过期 |
| `2002` | 短信验证码错误或已过期 |
| `2003` | 短信发送过于频繁（冷却、每日上限、IP 上限） |
| `2004` | 今日短信额度已用完（全平台 `sms_daily_limit`） |
| `2005` | 手机号或密码错误 |
| `2006` | 密码错误次数过多，已锁定 1 小时 |
| `2007` | 账号已停用 |
| `2101` | 租户已停用 |
| `2102` | 已达到可创建租户数上限 |
| `2103` | 租户名下仍有授权方，不能注销 |
| `2104` | owner 不能退出租户，请先转让 |
| `2201` | 邀请已过期或已处理 |
| `2202` | 该手机号已是本租户成员 |
| `2203` | 该手机号已有待处理的邀请 |
| `2301` | 授权方已被其他租户管理 |
| `2302` | 授权链接已失效，请重新发起授权 |
| `2303` | 该模板对本租户不可用 |
| `2401` | 不能停用自己，或不能停用最后一个可用的平台账号 |
| `2501` | 当前状态不允许该操作（原 409 的场景：没有可提审的体验版、已有进行中的审核、流水无密文无法重放等），`message` 写具体原因 |
| `3001` | 调用微信接口失败，`message` 带 `errcode` 和 `errmsg` |
| `3002` | 服务商票据或令牌暂未就绪，请稍后再试 |

**现有管理端代码的对应关系**：`400 → 1003`、`401 → 1001`、`403（未初始化）→ -2`、`404 → 1004`、`409 → 2501`、`429 → 1005`（登录限频可细化为 `2006`）、`500 → -1`。新增常量放在 `internal/httpx/codes.go`，业务代码不写裸数字。`httpx.OK` / `Created` / `NoData` 都写 `code:0`，`Created` 不再单独区分。

**管理端前端**：`src/lib/api.ts` 按新 code 判断，`1001` 跳登录、`-2` 跳初始化向导，其余负数统一展示系统异常加 `requestId`，正数展示 `message`。`api.ts` 的单元测试同步改写。失败信息仍不用会自动消失的 toast。

## 4. 租户接口（前缀 `/api/v1`）

实现放在新包 `internal/userapi`，结构与 `internal/adminapi` 对齐。路径中的 `:tid` 是租户 ID，按字符串处理。

### 4.1 账号级（只需登录，或无需登录）

| METHOD | 路径 | 鉴权 | 说明 |
|--------|------|------|------|
| GET | `/auth/captcha` | 无 | `{provider, captcha_id, image}`，见 §6.2 |
| POST | `/auth/sms-code` | 无 | body `{phone, scene, captcha_id, captcha_value}`，`scene` 取 `login` 或 `reset_password` |
| POST | `/auth/login/sms` | 无 | body `{phone, code}`。手机号未注册时**自动注册**，不单独做注册接口 |
| POST | `/auth/login/password` | 无 | body `{phone, password}`。未注册、没设过密码、密码错误一律 `2005` |
| POST | `/auth/password` | 无 | body `{phone, code, new_password}`，用 `reset_password` 场景的验证码设置或重置密码。成功后销毁该账号所有会话 |
| POST | `/auth/logout` | 登录 | |
| GET | `/auth/me` | 登录 | `{account_id, phone, has_password}` |
| GET | `/tenants` | 登录 | 我加入的租户：`{tenant_id, name, status, role}` |
| POST | `/tenants` | 登录 | body `{name}`。按 §6.4 检查额度；创建者成为 owner，同时写入 admin、user 的默认权限 |
| GET | `/invitations` | 登录 | 发给我这个手机号、待处理且未过期的邀请 |
| POST | `/invitations/:id/accept`、`/invitations/:id/decline` | 登录 | 邀请的 `phone` 必须等于当前账号手机号，否则 `1004` |

### 4.2 租户级（前缀 `/tenants/:tid`）

| METHOD | 路径 | 权限 | 说明 |
|--------|------|------|------|
| GET | `` | 成员 | 租户信息，外加**我的角色和我拥有的权限点列表**，前端据此决定显示哪些按钮 |
| PATCH | `` | `tenant.update` | body `{name}` |
| DELETE | `` | owner | 注销。名下仍有授权方时返回 `2103`。成功后 `status=2`，删除成员、角色权限、邀请、`template_tenant` 行；`operation_log` 保留 |
| POST | `/transfer` | owner | body `{account_id}` |
| POST | `/leave` | 成员 | owner 调用返回 `2104` |
| GET | `/members` | 成员 | |
| PATCH | `/members/:account_id` | owner | body `{role}` |
| DELETE | `/members/:account_id` | 见 §2.6 | 目标是 user 需 `member.manage`，目标是 admin 需 owner。同时删除其 `member_authorizer` 行 |
| GET | `/invitations` | `member.manage` | |
| POST | `/invitations` | 见 §2.6 | body `{phone, role}`。`role=admin` 需 owner。已是成员 `2202`，已有待处理邀请 `2203` |
| DELETE | `/invitations/:id` | 见 §2.6 | 撤回 |
| GET / PUT | `/members/:account_id/authorizers` | `member.assign` | PUT body `{appids: []}` 整组覆盖。目标必须是 user；每个 appid 必须属于本租户，否则 `1003` |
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
| POST `/commit` | `mp.code.commit`。服务端校验模板对本租户可见，否则 `2303` |
| POST、DELETE `/audit`，POST `/sync` | `mp.audit` |
| POST `/release`、`/revert` | `mp.release` |
| POST `/domain` | `mp.domain` |
| POST `/privacy` | `mp.privacy` |
| PUT、DELETE `/endpoint`，POST `/endpoint/secret` | `dispatch.manage` |
| POST `/callback-events/:id/replay` | `callback.replay`。流水的 `tenant_id` 必须等于本租户且 `authorizer_appid` 等于路径 appid |
| POST `/token/refresh` | `token.refresh` |
| DELETE `/ownership` | `authorizer.unbind`。见 §5.4 |

### 4.4 路由注册约束

租户路由组不用 Gin 原生的 `GET`/`POST`，统一走 `reg(method, path, perm, handler)`。`perm` 必须是清单里的 key，或特殊值 `PermMember`、`PermOwner`、`PermCustom`（由 handler 自己按 §2.6 判定，如移除成员、邀请）。传空值或不存在的 key **在启动时 panic**。`reg` 同时决定这个接口挂哪些检查（账号级、租户级、授权方级）和是否写审计（§7）。

## 5. 授权方归属

### 5.1 建立归属的链路

1. 租户成员调 `GET /tenants/:tid/auth-url`（或平台账号调 `GET /api/admin/v1/platform/auth-url?tenant_id=`）。服务端生成 32 字节随机 `state`，写 `wxcp:authstate:<state>`，把 `state` 拼进 `redirect_uri` 的查询参数，再用现有的 `authflow.BuildAuthURL` 生成授权链接。微信授权页不透传自定义参数，只能靠 `redirect_uri` 带回来。
2. 授权方管理员扫码确认。微信同时做两件事：浏览器跳回 `redirect_uri?state=...&auth_code=...`；服务商回调推送 `authorized` 事件。两者到达的先后不确定。
3. `authorized` 事件处理器照旧用事件里的 `AuthorizationCode` 换授权信息并落库，**不碰 `tenant_id`**。新增一步：把 `sha256(auth_code) → appid` 写入 `wxcp:authcode:*`。
4. 前端回跳页调 `POST /tenants/:tid/authorizers/claim`（平台侧调 `POST /api/admin/v1/platform/authorizers/claim`），body `{state, auth_code}`：
   - 用 `GETDEL` 取出 state；不存在、或 state 里的 `tenant_id` 与路径不符，返回 `2302`。平台侧的 state 记录的 `tenant_id` 可以为空，表示「不归属任何租户」，此时认领只确认授权完成、不写归属。
   - 先查 `wxcp:authcode:*` 得到 appid；查不到（事件还没到），就调 `CompleteAuthorization` 用 `auth_code` 换授权信息并落库，从结果里取 appid。
   - 按 §5.2 判定后，在一个事务里写 `authorizer.tenant_id` 和 `tenant_bound_at`。

> 实施时先验证同一个 `auth_code` 能否重复调 `api_query_auth`。`wxcp:authcode` 映射保证事件先到时认领不需要再换一次；事件后到时，事件处理器会再换一次，如果微信不允许重复使用，该事件会失败重推，最终标 failed。这种情况下 `refresh_token` 已经由认领那一步落好，不影响使用，但要在实现里把这种失败识别出来、标成 `3 skipped` 并写明原因，免得触发「授权事件失败」告警。

### 5.2 冲突判定

设认领方是租户 B，授权方当前的 `tenant_id` 为 X：

| X | 结果 |
|---|------|
| NULL（未归属） | 归属 B |
| 等于 B | 允许，刷新 `tenant_bound_at` |
| 是租户 A，且 `unauthorized_at > tenant_bound_at`（A 建立归属之后发生过取消授权） | 归属失效，改为 B，并按 §5.3 清理 |
| 是租户 A，其他情况 | 返回 `2301`「该账号已被其他租户管理，请联系平台」，归属不变 |

第三行用时间比较而不是看 `auth_status`：到 B 认领时，`authorized` 事件很可能已经把 `auth_status` 改回 1 了。

平台侧认领遇到第四行同样返回 `2301`，平台要迁移请走 §8.3 的迁移接口，这样迁移总有一条明确的审计记录。

### 5.3 归属变更时的清理

归属从 A 变为 B、或变为 NULL 时，在同一事务里删除该授权方的 `member_authorizer` 行和 `authorizer_endpoint` 配置。`callback_event` 和 `operation_log` 不动，它们记录的是写入时的租户。

### 5.4 租户解除归属

`DELETE /tenants/:tid/authorizers/:appid/ownership` 把 `tenant_id` 置为 NULL 并按 §5.3 清理。这只是解除本系统里的归属，**微信侧的授权关系不变**，令牌照常刷新；要彻底取消授权，需要授权方在自己的公众平台后台操作。前端确认弹窗要写明这两点。

## 6. 账号、短信与人机验证

### 6.1 会话与密码

- 租户用户会话存 Redis，7 天滑动续期，Cookie `wxcp_user_session` 设 `HttpOnly`、`Secure`、`SameSite=Lax`。新包 `internal/usersession`，结构参照 `internal/adminsession`。
- 每个会话 ID 同时加入 `wxcp:usess:idx:<account_id>`，账号停用或重置密码时据此销毁该账号全部会话。
- 密码 bcrypt cost 12，长度 6–72 字节，与平台侧一致。同一手机号密码连续错 10 次锁定 1 小时（`2006`）；短信登录成功不清除这个计数，锁定只影响密码登录。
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
- `GET /auth/captcha` 按 IP 每分钟最多 30 次（`1005`），防止塞满 Redis。

### 6.3 短信（`internal/sms`）

- `Sender` 接口 + 阿里云实现，测试用假实现。`ALIYUN_SMS_ACCESS_KEY_ID`、`ALIYUN_SMS_ACCESS_KEY_SECRET`、`ALIYUN_SMS_SIGN_NAME`、`ALIYUN_SMS_TEMPLATE_CODE` 从环境变量读（经 `internal/config`），不进 git、不打日志。
- `POST /auth/sms-code` 的检查顺序：参数 → 人机验证（`2001`）→ 手机号冷却 60 秒、每天 10 次、IP 每小时 20 次（`2003`）→ 全平台当日计数是否达到 `sms_daily_limit`（`2004`，同时记一条 Error 日志）→ 调阿里云 → 成功后才累加计数并写入验证码。
- 验证码 6 位数字，5 分钟有效，**输错 5 次作废**，校验成功即删除。`login` 与 `reset_password` 两个场景的验证码互不通用。
- `reset_password` 场景下手机号未注册时，接口照常返回成功但不发短信，不透露手机号是否注册过。

### 6.4 租户创建额度

用户可创建的租户数 = `account.tenant_quota`（非 NULL 时）否则 `platform_setting.tenant_quota_default`。已创建数 = `tenant` 中 `creator_account_id` 为该账号且 `status` 不为 2 的行数。已创建数 ≥ 额度时返回 `2102`；额度为 0 即只能由平台代建。计数与插入在同一事务里，对 `account` 行加 `SELECT ... FOR UPDATE` 防止并发超额。

## 7. 审计（`operation_log`）

- 新包 `internal/oplog`。由 `reg` 包装器（租户侧）和管理端写接口的同类包装器在 handler 执行完之后写入，**只记写操作**，GET 不记。登录、登出、发短信不记。
- `action` 记权限点 key；owner 专属操作和平台专属操作用固定 key（如 `tenant.transfer`、`tenant.delete`、`role.permissions.update`、`platform.tenant.disable`、`platform.ownership.move`），一并定义在 `internal/oplog` 里。
- `detail` 由 handler 通过 `oplog.SetDetail(c, map)` 主动填写摘要，如 `template_id`、`user_version`、成员手机号（脱敏为 `138****0000`）。包装器不自动序列化请求体，所以密钥、密码、验证码从结构上进不了这个字段。
- `tenant_id` 取操作发生时授权方所属的租户（租户侧就是 `:tid`）。`result` 和 `error_code` 取自响应信封的 `code`。
- 写入失败只记 Error 日志，**不改变接口返回**。这时微信侧的操作可能已经执行，返回失败会让用户重复操作。
- 租户在 `/oplog` 看到平台代操作时，操作人显示为「平台运营（`actor_name`）」。

## 8. 平台管理端改动（`/api/admin/v1`）

现有授权方级接口路径不变，写接口统一加审计。

### 8.1 平台账号

| METHOD | 路径 | 说明 |
|--------|------|------|
| GET / POST | `/admin-users` | 列表、新建 `{username, password}` |
| PATCH | `/admin-users/:id` | `{status}` 或 `{password}`。不能停用自己、不能停用最后一个可用账号（`2401`）；停用时销毁其全部会话 |

`/setup` 向导仍创建第一个平台账号，流程不变。登录时 `status=0` 的账号返回 `2007`。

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

租户停用：租户级接口返回 `2101`，`GET /tenants` 列表里仍能看到它。账号停用：无法登录，已有会话失效。两种情况下，名下授权方的令牌刷新、回调接收、事件下推都**照常运行**，平台代操作也照常可用。

## 9. 对现有业务域的改动

方案一的前提是 service 签名基本不变，下面是例外：

| 位置 | 改动 |
|------|------|
| `internal/authorizer` | repository 增加按 `tenant_id` 列表、按 appid 取 `tenant_id`、带 `tenant_bound_at` 的归属读写，以及 §5.3 的事务清理 |
| `internal/callback` | 写流水时通过一个窄接口 `TenantOf(ctx, appid) (*int64, error)` 取当时的归属租户。只对 `SourceAuthorizer` 的报文填 `tenant_id`；服务商全局事件（ticket、授权事件）恒为 NULL，租户看不到。查询失败只记 Warn 并写 NULL，不影响收回调 |
| `internal/authflow` | `authorized` 处理器增加 `wxcp:authcode` 映射写入；新增认领逻辑（§5.1、§5.2） |
| `internal/mpdev` | 新增模板可见性的 repository 与查询；`commit` 前的可见性校验放在 `userapi` 层，`mpdev` 本身不感知租户 |
| `internal/adminuser` | 支持多账号与 `status` |
| `internal/httpx` | §3 的信封与错误码 |

新包：`tenant`（租户、成员、邀请、角色权限的数据访问）、`tenantperm`（权限清单与判定）、`account`、`usersession`、`userapi`、`captcha`、`sms`、`oplog`、`platformsetting`。各包按现有 `handler/service/repository/model` 分层，只有 API 层的 `userapi` 不带 repository。

## 10. 测试

- **越权矩阵**：三种角色 × 每个权限点 × 已分配 / 未分配 × 本租户 / 其他租户的 appid，断言返回码。用表驱动测试，从权限清单和路由注册表自动生成用例，新增接口自动进入矩阵。
- **全路由跨租户扫描**：遍历 `reg` 注册的所有授权方级路由，用其他租户的 appid 请求，断言都是 `1004`。
- **路由注册**：`perm` 为空或不在清单里时 panic。
- **角色权限保存**：给 user 配 `member.manage` 返回 `1003` 且不做部分保存；非 owner 调用返回 `1002`。
- **成员约束**：admin 邀请 admin、移除 admin、改角色均返回 `1002`；owner 退出返回 `2104`；转让后原 owner 变 admin。
- **归属判定**：§5.2 四种情况；事件先到与认领先到两种顺序；state 重复使用、跨租户使用返回 `2302`；迁移后旧租户的成员分配与下推配置被删除、新租户查不到旧流水。
- **短信与验证码**：图形验证码只能用一次；短信冷却、每日、IP、全平台额度四种拒绝；验证码输错 5 次作废；两个场景的验证码不互通；`reset_password` 对未注册手机号不发短信。
- **额度**：全局值、按账号覆盖、额度 0、并发创建不超额。
- **会话**：账号停用、重置密码后旧会话失效；租户停用后租户接口返回 `2101`、令牌与回调不受影响。
- **审计**：写接口成功和失败都有记录；`detail` 不含密钥；审计写入失败不影响响应。
- **信封**：所有错误码的 HTTP 状态都是 200；管理端前端 `api.ts` 按新码跳转与展示。
- 服务端质量门控 `gofmt -l .`、`go vet ./...`、`golangci-lint run`；管理端 `typecheck`、`lint`、`test`、`build`。

## 11. 需要同步修改的文档

- `docs/capability-inventory.md`：§4「无租户概念，授权方 appid 即主键」与 §5「明确不做：多租户后台」改为本设计的结论。
- `wx-component-pro-server/FEATURES.md`、根目录 `CLAUDE.md` 的项目定位一段（「用户体系……全部归下游业务服务」）。
- 根目录 `CLAUDE.md` 与 `wx-component-pro-server/CLAUDE.md` 中「`/api` 标准信封 `code:200`」的描述。
- 结构性改动较多，实施完成后运行 `/code-map-update`。

## 12. 建议的实施顺序

1. 信封切换（服务端 `httpx` + 管理端 `api.ts`），单独提交，先让两端在新信封下跑通。
2. 数据模型与 SQL、`tenantperm`、`tenant`、`account`。
3. 短信、人机验证、租户会话、账号级接口。
4. 租户级与授权方级接口、`reg` 注册约束、越权测试矩阵。
5. 归属链路（认领、冲突判定、清理）与 `callback_event.tenant_id`。
6. 平台管理端改动与审计。
7. 文档同步。

