# 多租户 P3–P5 Implementation Plan

> 使用 SDD 逐项实施。每项包含失败用例、最小实现、验证、独立规格和代码审查。父仓和子模块在当前分支、当前工作树开发。

**Goal:** 完成租户接口、授权归属和平台管理端的服务端交付。

**Architecture:** 按[多租户设计](../specs/2026-12-03-multi-tenant-design.md)在 API 层集中实施判定链，在已有业务域复用微信操作。跨表不变量在 SQL 事务内维护。审计记录操作时的租户，回调流水保留接收时的归属。

**Tech Stack:** Go 1.25.7、Gin、MySQL 8.0、Redis、现有 wxopen 客户端。

## 全局约束

- P3 是租户与授权方级接口，P4 是归属、模板可见性和流水隔离，P5 是平台后台 API。管理端前端 UI、租户端前端、删除 `/inner` 各有独立范围。
- `/api/admin/v1` 既有路径、响应码、文案继续兼容。`/inner`、正常微信回调、运维接口遵循既有约定。新增 ID 始终按字符串进出 HTTP。
- 租户边界拒绝按 §2.4 顺序，资源跨租户时返回 `40401`。写审计按 §7，审计失败只记日志。不存在可配权限时授予上限由 `tenantperm.Normalize` 校验。
- 在真实隔离 MySQL、Redis 测试事务、持久化与并发，微信 API 用 fake。全量 `go test -tags integration ./...`、`gofmt -l .` 无输出、`go vet ./...`、`golangci-lint run`。
- SQL 遵守现有规则，取号在事务前。跨域变更锁租户行后再锁授权方行。业务写入以现有表为基础，新增 DDL 追加未归档增量。
- 只暂存任务文件和相关父仓地图，子模块提交后同步父仓指针。只做本地提交。收尾执行 `code-map-update`。
- 权限判定和库内事务先建好，再挂入口。未装配归属快照、模板可见性和外部状态的接口，在 P4 接齐之后注册。

### Task 1: P3 成员、邀请及授权方分配数据层

**文件** `internal/tenant/members.go`、`invitations.go`、`assignments.go` 与对应集成测试。共享模型与错误放 `internal/tenant/model.go`。

**接口**

- `Delete(ctx, tenantID, ownerID int64) error`、`TransferOwner(ctx, tenantID, ownerID, targetID int64) error`、`Leave(ctx, tenantID, accountID int64) error`、`SetMemberRole(ctx, tenantID, ownerID, targetID int64, role tenantperm.Role) error`、`RemoveMember(ctx, tenantID, actorID, targetID int64) error`。
- `Invitation` 含 ID、TenantID、TenantName、Phone、Role、InviterAccountID、Status、ExpiresAt、CreatedAt、UpdatedAt。状态 `InvitationPending/Accepted/Declined/Revoked` 为 0/1/2/3。
- `ListInvitations(ctx, tenantID int64) ([]Invitation, error)`、`ListPendingInvitations(ctx, phone string) ([]Invitation, error)`、`Invite(ctx, tenantID, inviterID int64, phone string, role tenantperm.Role) (*Invitation, error)`、`RevokeInvitation(ctx, tenantID, actorID, invitationID int64) error`、`RespondInvitation(ctx, invitationID, accountID int64, phone string, accept bool) (*Invitation, error)`。已核实收件人后，结果或失败提示携带实际租户 ID，供账号级入口写审计。
- `ListMemberAuthorizers(ctx, tenantID, accountID int64) ([]string, error)`、`ReplaceMemberAuthorizers(ctx, tenantID, accountID int64, appIDs []string) error`、`HasMemberAuthorizer(ctx, tenantID, accountID int64, appID string) (bool, error)`。
- 哨兵 `ErrOwnerCannotLeave`、`ErrInvitationClosed`、`ErrAlreadyMember`、`ErrInvitationPending`、`ErrTenantHasAuthorizers`、`ErrForbidden`、`ErrInvalidAssignment`，找不到或不属于本租户使用已有 `ErrNotFound/ErrNotMember`。

- [x] 先写 MySQL 测试覆盖转让两条成员行同时变化、被降级后权限限制、owner 不能退出、拒绝注销仍有授权方、注销清理和留存审计、重复/过期邀请、同手机号并发接受、跨租户分配拒绝与整组覆盖。编译初次应缺少上述接口。
- [x] 对每个租户的成员、邀请、分配和注销写入先锁租户行。Transfer 使用两行成员角色和租户 owner 一同提交，user 提升时清其授权方分配。Delete 标注销并清成员、角色权限、邀请、模板分配和成员授权方分配，保留操作审计。
- [x] 7 天邀请期，仅待处理且未过期为可接受状态。向本租户成员、已有可用邀请的手机号拒绝重复操作。接受者手机号必须与邀请相同，写成员和处理状态原子提交。非 owner 撤回 admin 邀请或移除 admin 拒绝。
- [x] 分配前锁定目标授权方，校验每个 appid 与租户一致且目标成员是 user。拒绝一项时整组保留。替换和上级迁移遵守租户行→授权方行的锁顺序。
- [x] 执行真实 `go test -count=1 -tags integration ./internal/tenant` 和 Go 门控，通过后独立审查。

### Task 2: P3 操作审计通用组件

**文件** `internal/oplog/`、`internal/httpx/envelope.go`、对应测试。

**接口**

- `httpx.Result(c *gin.Context) (code, subCode int, ok bool)` 读取本请求已写的标准信封结果。`OK/Created/NoData/ErrorL/ErrorS/Fail` 填写结果，原 JSON 不变。
- `oplog.Actor{Type, ID, Name}` 的 Type 按 schema 为 `ActorPlatform=1`、`ActorTenant=2`。`oplog.Target{TenantID *int64, AppID string}` 可在请求内更新。记录含 Actor/Target、Action、Detail、Result、ErrorCode、RequestID、IP、CreatedAt。Result 为成功 1/失败 0。
- `oplog.Middleware(writer Writer, action string, resolve func(*gin.Context) (Actor, Target), logger *slog.Logger) gin.HandlerFunc` 捕获已认证 actor 和初始目标，执行 handler 后读取结果和 `SetTarget(c, Target)`、`SetDetail(c, map[string]any)`。验证码验证成功后可以用 `SetActor(c, Actor)` 补操作人。只有 POST/PUT/PATCH/DELETE 写审计，未知操作人直接跳过。
- `oplog.Filter` 支持 ActorType、ActorID、AppID、From、To、Limit、Offset，平台账号与租户账号的相同 ID 可以区分。稳定的固定动作 key 在 oplog 单一位置定义。`Append` 和 `List` 无需感知 Gin。

- [x] 写测试证明标准信封的成功和失败码在同一个请求可获得，响应格式不变。写操作中间件仅收显式摘要，记录脱敏操作人、租户、目标、请求 ID、IP、subCode。记录失败时保留原响应。
- [x] 实现 `oplog.Record/Filter`、`NewRepository(db,ids)`、`Append(ctx,Record) error` 和 `List(ctx,tenantID,Filter) ([]Record,int,error)`；按租户、操作人、授权方、时间过滤，时间倒序分页。JSON detail 只取 handler 提供的摘要。
- [x] 实现 `oplog.Middleware(writer, actorResolver, logger)`、`SetDetail`、`SetTarget`；在合法认证后的写路由挂载，允许 handler 为新建租户补目标。使用独立短上下文写审计。验证 MySQL 写读与失败路径。

### Task 3: P3 路由判定链和成员管理 API

**文件** `internal/userapi/`、`cmd/server/tenant_auth.go`，依赖任务 1–2。

**接口与校验**

- `reg` 接收 HTTP 方法、相对路径、`tenantperm.Key`、固定动作和 handler。按路径的 `:tid` 与 `:appid` 判断作用域。支持 `PermMember/PermOwner/PermCustom`，其余必须在清单里。所有注册的租户路径都可在路由表读取，用同一批定义生成矩阵测试。
- 每次请求独立检查账号和角色。账号先由 P2 会话门检查。租户 ID 为正 int64 字符串，查租户和成员后拒绝停用。授权方路径再查当前归属及 user 分配，最后检查权限点或 owner 特例。未知租户、成员、授权方以及未分配授权方均返回 40401。
- owner 角色权限覆盖在持租户行锁时再核对当前 owner；已通过请求鉴权的原 owner 也不能覆盖转让后的配置。
- `ErrOwnerCannotLeave/ErrTenantHasAuthorizers/ErrInvitationClosed/ErrAlreadyMember/ErrInvitationPending` 分别用 P1 的 40903/40902/40904/40905/40906；`ErrForbidden` 用 40301；名称、角色名和分配参数格式错误用 40000；角色权限清单无效项用 40004。
- 详情的 `permissions` 为清单顺序，owner 拿全部。邀请与成员响应使用显式 DTO，租户视图的他人手机号使用 `account.MaskPhone`。审计记录时不拷贝原请求体。账号级接受、拒绝使用仓储返回的邀请补租户目标。
- 审计中间件在账号认证后挂载。已确认成员关系才附加租户目标，已确认归属才附加 appid，避免把跨租户探测当成对目标租户的正常操作。

- [x] 用表驱动测试锁定 §2.4 判定顺序以及 §4.4 对空或未知权限的启动失败。每端点注册声明权限，按路径约定选择登录、租户或授权方检查。
- [x] 实现 §4.1 邀请收件、接受和拒绝，§4.2 租户详情、更新、注销、转让、退出、成员、邀请、角色权限、授权方分配、操作审计查询。统一子码转换，owner 特权和目标角色对照 §2.5–2.6，空列表回数组。
- [x] 将审计注入真实路由，租户自助创建及验证码验证后的改密也产生审计。验证 P2 九条端点路线保持可用、变更下一请求可见、分页与权限清单。

### Task 4: P3 授权方范围与现有服务复用

**文件** `internal/userapi/`、`internal/adminapi/`、`internal/authorizer/`、装配与测试。

**接口与边界**

- `authorizer.Repository.TenantOf(ctx, appID)` 供路由和回调取归属，返回已找到未归属的 nil 与真正不存在的错误。`ListProfilesForTenant(ctx context.Context, tenantID int64, accountID *int64)` 以租户为必需条件，accountID 非 nil 时再加分配过滤。
- 从既有管理端 handler 只公开授权方级的有限路由描述供复用，保留参数校验、业务调用和响应 DTO。把 `mpFail` 和 `tokenFailStatus` 的错误映射提到同一个窄共享包。租户路由声明权限并调用注册器，使用独立的授权方 handler 集合，租户刷新通过操作审计记录主体。
- 模板提交将在已解析 template_id 与调微信之间加入可见性回调。授权方回放要求快照租户和当前 appid 同时匹配，留到任务 6。租户列表只在查询层过滤后构造响应。
- 租户保存事件下推地址时标记公网策略，在转发实际连接时校验解析后地址。`authorizer_endpoint.public_only` 默认 0，租户写入为 1。平台普通编辑保留已有策略，显式 `allow_private: true` 才可放宽租户设置的限制。测试覆盖公网策略、平台普通编辑与显式放宽、旧平台端点和不跟随重定向。

- [x] 先写全路由跨租户扫描以及角色、权限、分配矩阵，验证不可达时底层服务不调用。
- [x] 增加 authorizer 按租户和成员分配查询、归属读取。将 §4.3 的资料、模板提交、提审、发布、域名、隐私、事件下推与令牌端点接到现有业务服务和共享错误映射。同租户 user 始终需要对应分配。管理员路由与结果保持兼容。
- [x] 需要模板校验、按快照回放的路由随任务 6 接齐，禁止以扩大旧业务查询范围的方式临时开放。测试覆盖释放前的已接端点和管理端兼容性。

### Task 5: P4 授权状态和归属事务

**文件** `internal/authflow/`、`internal/authorizer/`、租户归属 handler、配置和装配。

**接口与边界**

- 用统一授权码兑换入口串行同一摘要，成功后缓存 appid。微信新增授权事件和认领都从这一入口走；已由认领完成的晚到事件可跳过重复兑换。旧 `/inner/auth-callback` 保留原行为。Redis 在实际兑换前故障时，签名授权事件可沿用原有落库处理；凭据已提交后映射写入失败只记日志。测试使用拒绝二次兑换的微信替身覆盖到达顺序、并发及缓存故障。
- state 里保存 `TenantID`（平台确认时可以为空）、ActorType 与 ActorID，GETDEL 后验证三者。租户回跳地址验 HTTP(S) 和精确 hostname 白名单，拒绝 URL userinfo。`USER_AUTH_REDIRECT_HOSTS` 增加到服务端环境示例，由工作区 Compose 透传。后台授权链接保留原查询参数和响应结构。
- 归属变更事务先锁目标租户，再锁授权方。按 `unauthorized_at > tenant_bound_at` 判断旧归属已失效；解除归属检查当前租户；平台强制迁移不经同意判定。变化时清成员分配和下推配置。接口返回原归属与新归属，供后台挂显式审计目标。

- 授权码已经安全写入刷新令牌但读取微信资料失败时，沿用现有授权流程的降级语义。认领可在确实缺少本地授权方行时补最小授权状态，再建立归属；资料由已存在的刷新链路补齐。
- 归属与下推配置的并发操作使用同一授权方行锁。在保存、删配置或重置密钥前复核租户当前归属，验证已通过 API 检查的旧租户请求也不能在迁移清理完成后写回配置。

- [x] 先测 state 一次性、租户与操作人绑定、非法回跳主机、事件早到/晚到、已有归属冲突、重新授权归属失效和清理回滚。微信用 fake。
- [x] 实现 `USER_AUTH_REDIRECT_HOSTS` 白名单、TTL 10 分钟 state、SHA-256 授权码映射。事件和认领共用映射与短锁防止重复兑换；同一个 auth_code 是否可二次调真实微信单列验收。
- [x] 实现同租户重认领、跨租户冲突、解除归属，以及平台强制迁移的数据接口。写归属和清成员分配、下推配置在同一提交。旧审计与流水留存。接入租户授权链接、认领、解除路由。

### Task 6: P4 模板可见性与回调快照

**文件** `internal/mpdev/`、`internal/callback/`、`internal/userapi/`、`internal/bootstrap/` 与测试。

- 模板列表从微信读取模板信息，按本地可见性和租户分配过滤。commit 解析 ID 后先查可见性，不可见统一返回 `40401`。为平台提供批量读取、整组保存和删除可见性配置的数据方法。
- 只对授权方路径且解密后属于授权方消息的报文，在首次写入流水时记录租户归属。查询失败记 Warn 后写 NULL。平台全局事件即使误投授权方路径也写 NULL。微信重推保留原快照。租户详情返回本租户流水的明文，分页使用同一快照和当前 user 分配条件。租户侧诊断给处理结果摘要，完整下游响应仅供平台查看。重放额外要求路径 appid 与快照流水 appid 一致，并经过授权方当前归属校验。
- 对已有租户快照的转发，解析地址时要求快照租户仍拥有授权方。这样旧流水的微信重推或租户重放不会用到新租户地址。平台主动重放和空快照的既有行为沿用原路径。

- [x] 先测模板默认专用无分配、通用或分配后可见、不可见模板提交拒绝；真实 MySQL 测试迁移前后的回调快照、列表与详情、重放权限。失败查询不阻塞回调落库。
- [x] 实现模板本地可见性与分配读写，租户列表与 commit 的可见性检查。回调写入按 appid 记录发生时租户，平台全局事件为空。租户列表、详情与重放过滤同一快照，user 同时按当前成员分配过滤。
- [x] 将全部 §4.2–4.3 路径纳入权限注册表，扫路由和跨租户矩阵，验证旧管理端回调行为。

### Task 7: P5 平台管理员账号

**文件** `internal/adminuser/`、`internal/adminsession/`、`internal/adminapi/auth.go`、平台账号 handler、装配和测试。

**兼容约束**

- 修改平台账号密码或状态时推进数据库会话版本。保留现有 Cookie 名和安全属性，旧格式会话视作初始版本。新会话格式须能与旧用户名存值明确区分。状态、版本在后续认证时从数据库核对。按账号与旧版本清理缓存会话索引，数据库版本负责 Redis 清理失败时的失效保证。复用原子续期，避免并发请求重新写回已登出的会话。
- 停用事务锁住参与计数的平台账号，禁止停用自己和最后一个 active。管理员更新密码后已有会话进入失效状态。平台写路由审计使用标准信封与真实操作人。

- [x] 先测多账号创建、停用账号登录 40303、拒绝停用自己或最后一个可用账号、改密/停用后原会话失效、初始化账号和既有入口。
- [x] 使用同一事务处理平台管理员最后一个可用账号的并发约束。按账号索引使旧会话无法继续认证，兼顾旧 Cookie 契约。新增 §8.1 管理员列表与编辑，启用平台写接口审计。

### Task 8: P5 平台租户、账号和设置

**文件** `internal/adminapi/`、`internal/tenant/`、`internal/account/`，依赖任务 1–3、7。

- 租户侧账号在状态变化时推进数据库会话版本。旧会话视作初始版本，继续使用自助账号现有 Cookie。停用后清理旧版本会话，清理失败不会在恢复账号后重新接受旧会话；延迟清理也不会影响恢复后签发的会话。
- 账号额度的显式 JSON null 表示清除覆盖，缺少字段保持原值。租户与账号的状态只接收 0、1。平台设置整组更新，校验 P1 的取值范围。

- [x] 先测平台代建且不占创建额度、租户分页搜索、账号筛选、状态与额度的局部更新、全局设置、停用撤销会话。
- [x] 实现 §8.2 全部端点，租户详情显式输出成员、授权方与角色权限。平台操作写审计。停用的影响范围按 §8.5。

### Task 9: P5 平台归属、模板和操作审计收尾

**文件** `internal/adminapi/`、装配及父仓文档。

- 平台授权回跳保留原查询参数并附加 state。平台与租户认领已完成兑换后，客户端断连时仍在限时上下文中完成归属事务。平台重放按当前授权方归属记录本次操作审计，原流水快照继续用于租户流水查询。
- 总审查补齐认领授权码单次使用、迁移后旧请求的操作准入与下推查询，以及租户状态修改失败的审计范围。租户重放覆盖业务下推，本地审核类回调返回 `40915`。部署切换覆盖回调与两组 API。

- [x] 先测平台 authorizers 返回归属并筛选、迁移清理、带租户/空租户授权认领、模板通用/专用切换和删除清理，含租户读取平台写审计。
- [x] 接入 §8.3–8.4 全部端点，覆盖既有平台写接口审计。保留成员审计、回调快照、下游兼容。完成 §11 文档、FEATURES、代码地图、完整鉴权矩阵和独立总审查。
