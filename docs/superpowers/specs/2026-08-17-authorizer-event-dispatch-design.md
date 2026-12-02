# 授权方事件下推 — 设计文档

> 日期：2026-08-17 · 状态：**已评审、已实现**（2026-08-19）
>
> 实施与设计的两处偏差（都是设计没覆盖到的细节，方向未变）：
> 1. **落库失败那一支也要放掉幂等键**。§6.1 只说「回空 body」，§6.3 的删键只写在处理器失败那条路上；
>    但「回空 body 让微信重推」与「幂等允许重来」是一件事的两半 —— 只回空 body 而 Redis 键还在，
>    5 秒后的重推会被 `SetNX` 直接拦住（TTL 5 分钟 > 微信 20 秒窗口），那次重推白烧、事件照样丢。
>    实现里两条路都放键（`pipeline.releaseIdempotency`）。落库失败那支没有 §6.3 的顺序约束 —— 根本没有行可标。
> 2. **「处理器明确决定不处理」需要一个显式载体**。§9.1 要求三种 `status=3` 各写自己的理由，
>    但 `dispatch` 已经 import 了 `callback`（它实现 `ReplyingHandler`），`callback` 不能反向 import
>    `dispatch` 去判 `ErrNoEndpoint` / `ErrDisabled`。实现里在 `callback` 加了 `SkipError{Reason}`，
>    `Reason` 原样进 `process_error`；`dispatch` 把两个哨兵翻成它。
>
> 另外 §3.3 表格里「`docs/code-map/server.md:275-281`」这个引用写错了行号所在文件 ——
> 那段「迁移期内只有服务商全局回调被转发」的文字实际在 `docs/capability-inventory.md:275-281`
> （与同表上一行指的是同一处），已在那里修订。
> 对应能力清单：`docs/capability-inventory.md` §1.3、§3.3「授权方消息转发（本服务 → 下游业务方 HTTP 回调）」
> 覆盖：`wx-component-pro-server` 新域 `internal/dispatch` + 回调管线改造 + `/api/admin/v1` 四个端点；
> `wx-component-pro-admin` 新页签「事件下推」

## 1. 背景与目标

微信直推的授权方消息与事件（公众号私信、关注/取关、菜单点击等）目前落进回调管线的
「未注册处理器」分支：**只落库，不处理，不转发**。下游业务服务拿不到任何业务消息。

本轮把这条通道打通：

- 每个授权方可配置自己的**事件接收地址**与**签名密钥**
- 收到消息 → 验签解密落流水 → **同步**转发给该授权方的下游 → 把下游的回复加密回给微信
- 服务商侧**只记录不处理**业务语义；记录的目的是支撑**回放**

**边界不变**：本服务只做通道。消息内容、自动回复策略、用户体系全部归下游。

## 2. 范围

### 2.1 本轮做

| # | 内容 |
|---|---|
| 1 | 新域 `internal/dispatch`：配置管理（管理面）+ 转发器（数据面） |
| 2 | 新表 `authorizer_endpoint` |
| 3 | 回调管线四处改造：`Delivery` 投递上下文、`ReplyingHandler` 回复接口、兜底处理器槽位、`Process` 返回 `Result` |
| 4 | **重推语义**：处理器失败时回空 body 让微信重推，并让幂等允许重来 |
| 5 | 新状态 `StatusSkipped = 3` |
| 6 | `/api/admin/v1/authorizers/:appid/endpoint` 四个端点 |
| 7 | 管理端新页签「事件下推」 |
| 8 | 修订五处「恒返 success」的既有表述 + 两处已成事实错误的迁移期描述 |

### 2.2 本轮明确不做

| 不做 | 理由 |
|---|---|
| 服务商全局事件（ticket / authorized / updateauthorized / unauthorized）下推 | 它们没有「归属某个授权方的接收地址」这个语义，且本服务是唯一消费方 |
| `weapp_audit_success` / `_fail` / `_delay` 下推 | 服务商自身要消费的事件，已有处理器；下推会给下游制造重复语义 |
| 全局默认接收地址 | 严格逐授权方配（§5.1） |
| 异步投递 / 消息队列 / 自动补偿重试 | 需求明确是同步转发；补偿手段是微信重推 + 人工回放 |
| `/inner` 侧的下推配置写接口 | `/inner` 无鉴权靠网络隔离，开写口等于「进得了内网就能把所有商户的消息改投到自己的地址」 |
| endpoint 配置缓存 | 见 §4.1 |

## 3. 与既有文档的冲突（必须一并修订，否则文档骗人）

### 3.1 「`/wx` 恒返明文 success」不再成立

这句话在仓库里写了五处，本轮之后它有了一个精确定义的例外（§6）。必须同步修订：

| 文件 | 位置 |
|---|---|
| `CLAUDE.md`（父仓） | 「三类端点信封不同」那行 |
| `wx-component-pro-server/CLAUDE.md` | API Conventions 表的 `/wx` 行 |
| `docs/code-map/server.md` | 路由表 📡 注记、第 52–56 行、第 66 行 |
| `docs/capability-inventory.md` | §3.2 的「无论处理结果如何都返回 success」 |

### 3.2 `[待拍板] 授权事件处理失败 = 该次授权永久丢失` 被本轮解掉

`docs/code-map/server.md:333` 那条待拍板项的病根是「落库过就算处理过」+「恒返 success」这一对，
两条都在 §6 被改掉。**整条删除**，并在 §6 的说明里记录它是怎么解的。

### 3.3 迁移期描述已成事实错误

**微信已经改为直推，Java 侧转发已废弃**（2026-08-17 确认）。以下两处不是表述过时，是事实错误：

| 文件 | 现在写的 | 实际 |
|---|---|---|
| `capability-inventory.md §3.2` | 整节按「Java 侧转发原始加密报文」描述当前状态 | 已废弃，微信直推 |
| `docs/code-map/server.md:275-281` | 「迁移期内只有服务商全局回调被转发，授权方回调没有」「审核状态在迁移期不会自动更新」 | 两条都不成立 |

附带结论：`weapp_audit_*` 三个处理器**现在是活的**，代小程序审核状态早已能自动更新；
管理端「与微信校准」从「迁移期唯一手段」降级为「回调丢失时的补救」。
`capability-inventory.md` 的迁移阶段表里 **S6 的「开放平台改回调 URL 到本服务」已完成**；
「Java 侧删转发」属老服务仓库，本文档不下结论，实施时向用户确认后再标。

### 3.4 「加解密的唯一边界」多了一处

`docs/code-map/server.md` 的业务域表把 `internal/systemconfig` 记为「加解密的唯一边界」。
本轮 `internal/dispatch` 也持 `*secretbox.Box`（解 endpoint 密钥）。
改成「`system_config` 的加解密边界」，并在 dispatch 行注明它是第二处。

## 4. 组件与边界

### 4.1 新域 `internal/dispatch/`

分**管理面**与**数据面**两个对象，各自被不同调用方消费：

| 文件 | 出口 | 消费方 |
|---|---|---|
| `model.go` | `Endpoint`、`ErrNoEndpoint`、`ErrDisabled`、`MaskSecret`、`GenerateSecret` | — |
| `repository.go` | `NewRepository`、`Get`/`Save`/`SaveSecret`/`Delete`。**secret 列进出恒为密文** | service |
| `service.go` | `NewService(repo, box)`：`Get`（出掩码）/`Save`/`RotateSecret`（出明文一次）/`Delete`/`Resolve`（出明文密钥，仅给 Forwarder） | adminapi、Forwarder |
| `forwarder.go` | `NewForwarder(ForwarderDeps)`：实现 `callback.ReplyingHandler` | 回调管线 |

**无 `handler.go`** —— 本域不是 HTTP 入口，与 `mpdev` / `reconcile` 同形。

加解密只在 **service 层**一处（与 `systemconfig` 同构），repository 只见密文。

`Forwarder` 依赖窄接口而非整个 Service：

```go
type EndpointResolver interface {
    Resolve(ctx context.Context, appid string) (*Endpoint, error) // 明文 secret
}
```

**刻意不缓存 endpoint**。每条回调一次单行查询 + 一次 AES-GCM 解密不到 1ms，
而缓存会带来「管理端改了地址不生效」这种最难查的运维问题。授权方数量是几十的量级。

### 4.2 回调管线四处改动

```go
// 1. 投递上下文。Message 是「报文解出来的东西」，而这三样是「这次投递的元信息」,
//    塞进 Message 会跟着 payloadJSON() 一起落进 payload 列（自己的 id 出现在自己的
//    payload 里），语义是脏的。单独一个参数传。
type Attempt string
const (
    AttemptInitial Attempt = "initial"
    AttemptRetry   Attempt = "retry"   // ModeReclaimed：微信重推触发的重试
    AttemptReplay  Attempt = "replay"  // 管理端回放
)
type Delivery struct {
    EventID        int64
    IdempotencyKey string
    Attempt        Attempt
}

// 2. 能产生被动回复的处理器。
type ReplyingHandler interface {
    HandleWithReply(ctx context.Context, m *Message, d Delivery) (replyXML []byte, err error)
}

// 3. 兜底处理器。参数类型是 ReplyingHandler 而非 Handler——
//    名字里带 Authorizer 是因为它只对 SourceAuthorizer 生效：
//    服务商全局的未注册事件不该被投给某个授权方的下游。
func (p *Pipeline) SetAuthorizerFallback(h ReplyingHandler)

// 4. Process 返回结构体而非裸 error。
type Result struct {
    Reply     []byte // 已加密封装、可直接写出的回包 XML；空表示回 success
    Retriable bool   // 该失败值得微信重推
}
func (p *Pipeline) Process(ctx context.Context, in Incoming) (Result, error)
```

**`Register` / `RegisterEvent` 仍收 `Handler`，现有 6 个处理器一行不改，管线里没有任何类型断言。**
兜底槽位单独一个字段、单独一个类型 —— 只有它需要回包能力，而它只有一个实现。
将来真有某个已注册处理器要回复时再加断言；现在加等于为一个不存在的场景付结构复杂度。

**`Retriable` 放在 `Result` 里而非用哨兵错误判断**：管线是唯一知道「报文识别到哪一步」的地方，
让它直接给结论。用 `errors.Is` 在 gin handler 里判，等于把这个判断散到两个包。

**加密回包由管线做，不由 gin handler 做**：`timestamp` / `nonce` 在 `Incoming` 里、
`*wxcrypto.Crypto` 在管线里，gin handler 两样都没有。回包用请求里的 `timestamp` / `nonce`；
密文里的 appid 是**服务商 appid**（第三方平台代收代回，两端都用服务商身份）。

回包 XML：

```xml
<xml>
  <Encrypt><![CDATA[...]]></Encrypt>
  <MsgSignature><![CDATA[...]]></MsgSignature>
  <TimeStamp>1755400000</TimeStamp>
  <Nonce><![CDATA[...]]></Nonce>
</xml>
```

`MsgSignature = wxcrypto.Sign(token, timestamp, nonce, encrypt)`。

### 4.3 gin handler

```go
res, err := p.Process(c.Request.Context(), in)
if err != nil { logger.Error(...) }
switch {
case res.Retriable:
    c.Status(http.StatusOK)              // 空 body → 微信判为失败 → 重推
case len(res.Reply) > 0:
    c.Data(http.StatusOK, "application/xml; charset=utf-8", res.Reply)
default:
    c.String(http.StatusOK, "success")
}
```

handler 不做任何「该不该重推」的判断。

## 5. 数据模型

### 5.1 新表 `authorizer_endpoint`

```sql
CREATE TABLE authorizer_endpoint (
  id               BIGINT       NOT NULL,
  authorizer_appid VARCHAR(32)  NOT NULL,
  url              VARCHAR(512) NOT NULL,
  secret_enc       VARCHAR(512) NOT NULL COMMENT 'HMAC-SHA256 共享密钥，AES-256-GCM 密文',
  enabled          TINYINT      NOT NULL DEFAULT 1,
  created_at       DATETIME(6)  NOT NULL,
  updated_at       DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_authorizer_endpoint_appid (authorizer_appid)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='授权方事件下推配置';
```

**严格逐授权方配，没有全局默认。** 没配 = 不转发（流水标 `3 skipped` 并写明原因）。
代价是新商户授权后要人工补一条配置；这个代价用 §7.2 的可观测性兜住。

**单开一张表而不是往 `authorizer` 加列**：`authorizer` 的写入已被刻意收窄成
`SaveProfile` / `SetAuthStatus` 两个窄方法，加列就得开第三个写口；
且下推配置与账号信息的生命周期完全无关（一个由人配置，一个由微信推送驱动）。

**保留 `enabled`**：下游维护窗口需要临时停推而不丢配置。删配置会连带删掉密钥，
下游得重新配一遍。一列换掉一次真实的运维尴尬。

主键走 idgen，无外键，写入先查后写 —— 按 `.claude/rules/coding/database.md`。

### 5.2 `callback_event` 的变更

| 变更 | 内容 |
|---|---|
| 新增 `StatusSkipped int8 = 3` | 语义「已落库，**明确决定不处理**」 |
| `process_status` COMMENT | 改为 `0 收到 / 1 成功 / 2 失败 / 3 跳过`（纯 `ALTER TABLE ... MODIFY COLUMN`，无数据影响） |

加这个状态解决的是一个既有瑕疵：现在「未注册处理器」的报文永远停在 `0 received`，
与「刚收到还没处理完」混在一起，管理端筛不出来。

`/platform/callback-events` 的 `status` 校验从 `0/1/2` 放宽到 `0..3`（放宽校验，向后兼容）。

**不加** `dispatch_status` / `dispatch_duration_ms` 之类的列：
`process_status` + `process_error` 已能表达全部结论。

## 6. 重推与幂等的新不变量

### 6.1 一条规则

> **报文已成功解密、已识别、路由到了处理器、处理器返回错误** → 回**空 body** 让微信重推，
> 且幂等允许重来。**其余一切**仍恒返明文 `success`。

完整展开，没有第五种情况：

| 情形 | 落库 | `process_status` | 给微信 |
|---|---|---|---|
| 缺 `msg_signature` / 系统未初始化 | 否 | — | `success` |
| 验签失败 / 解密失败 / 报文解析失败 | 否 | — | `success` |
| 解出的 AppId 与本服务商不符 | 否 | — | `success` |
| 幂等命中（`ModeSkip`） | 否（已有行） | 不动 | `success` |
| 无处理器（含服务商全局的未知 `InfoType`） | 是 | `3 skipped` | `success` |
| 未配置下推地址 / 已停用 | 是 | `3 skipped` | `success` |
| **处理器返回错误（含转发失败）** | 是 | `2 failed` + 错误原文 | **空 body** |
| 落库本身失败（DB 抖动） | 否 | — | **空 body** |

前六行的共同点：**重推多少次结果都一样**。给微信非 `success` 只换来 3 次白推、
一条用户可见的「该公众号提供的服务出现故障」，以及被刷爆的日志。

「未配置下推地址」归入不重推那一组是刻意的：地址不会在 20 秒的重推窗口里被人配上。
它的补救是 `status=3` 让管理端筛得出来，配好之后用回放补。

### 6.2 幂等的两处改动

**Redis 那道不变**，`SetNX` 仍先拦。它现在多一个职责：**挡住并发重推**
（微信约 5s 一次，上一次可能还在飞）。

**DB 那道从「撞键即跳过」改成「撞键即回查」**：

```go
type InsertMode int8
const (
    ModeFresh     InsertMode = iota // 新插入
    ModeReclaimed                   // 撞键，原行是 failed，复用该行重来
    ModeSkip                        // 撞键，原行是 received/succeeded/skipped
)
func (r *Repository) InsertOrReclaim(ctx context.Context, e *Event) (InsertMode, error)
```

撞 `uk_callback_idem` 后按 `idempotency_key` 回查那一行：

| 原行状态 | 行为 |
|---|---|
| `2 failed` | CAS 抢占 `UPDATE ... SET process_status=0, process_error='', received_at=? WHERE id=? AND process_status=2`。抢到 → `ModeReclaimed`（`e.ID` 回填原行 id）；没抢到 → `ModeSkip` |
| `0 received` | `ModeSkip` |
| `1 succeeded` / `3 skipped` | `ModeSkip` |

**`0 received` 一律跳过**：「另一实例正在处理中」与「某实例崩了留下的残行」在这里区分不开，
跳过是安全的一侧 —— 微信 20 秒就放弃重推，等不到任何残行超时窗口。
残行的补救是管理端筛 `status=0` 且 `received_at` 偏早的记录，走回放。

> **[重要] 这是全仓唯一允许用 `RowsAffected` 判命中的地方**，代码注释里必须写明，否则会被评审当成违规。
> 数据库规范禁它的理由是「驱动返回已变更而非已匹配行数，原值写入得 0 会误报不存在」——
> 而这条 CAS 的 `WHERE process_status = 2` 配上 `SET process_status = 0`
> 保证了**命中必然产生真实变更**，那个前提在此处不成立。

### 6.3 失败路径的顺序不可颠倒

```
1. repo.MarkProcessed(id, StatusFailed, err.Error())
2. mc.Del("wxc:cbidem:" + key)
3. return Result{Retriable: true}
```

**先标库，再删缓存键。** 反过来会留下一个窗口：重推在这中间到达，`SetNX` 放行（键没了），
回查却看到行还是 `received` → `ModeSkip`，白白烧掉一次重推机会。
按这个顺序，**任何观察到 Redis 键消失的重推，必然也观察到 DB 行是 `failed`**。

（与 `token.Refresher.ForceRefresh` 的「先清库再删缓存」是同一条论证：
让两个存储的可见性顺序单向收敛。）

`Del` 失败只记 Warn，仍返 `Retriable: true`。代价是这轮重推会全部卡在 `SetNX`
（TTL 5 分钟 > 微信 20 秒窗口）—— 本次重推机会作废，靠回放补。
**不为此加重试**：Redis 挂了的时候 `SetNX` 本来就已降级放行，两条降级路径互补。

### 6.4 顺带解掉的 `[待拍板]`

`server.md:333` 那条 ——「授权事件处理失败 = 该次授权永久丢失」—— 病根正是本节改掉的两条。
改完之后：`QueryAuth` 一次瞬时失败，微信 5 秒后重推同一条 `authorized`，
`ModeReclaimed` 让它真的重跑一遍。`authorization_code` 的 10 分钟有效期
对 20 秒的重推窗口绰绰有余。

**这是选方案二（规则统一到所有 handler）而不是方案一（只对下推开放）的主要理由。**

### 6.5 这是行为变更，不是纯增量

微信已改为直推（§3.3），所以本轮**部署即生效**，不需要任何 URL 切换。
上线那一刻起，任何 handler 失败都会让微信真的重推：

| 事件 | 重推后果 |
|---|---|
| `component_verify_ticket` | 无害（10 分钟一推本就会补） |
| `authorized` / `updateauthorized` / `unauthorized` | **正是要修的** |
| `weapp_audit_*` | 有益（审核结果不再一次失败就永久丢） |
| 授权方业务消息 | **正是本轮目的** |

四类都符合预期，但部署说明必须写明这是行为变更。

## 7. 转发契约

### 7.1 请求

```http
POST <endpoint.url>
Content-Type: application/xml; charset=utf-8
User-Agent: wx-component-pro/<version>
X-Wxc-Appid:            wx1234567890abcdef        授权方 appid
X-Wxc-Event-Id:         10086                     callback_event.id，字符串
X-Wxc-Idempotency-Key:  msg:24000000123456789     流水行的 idempotency_key
X-Wxc-Msg-Type:         text                      免解 XML 即可路由
X-Wxc-Event:            subscribe                 仅 MsgType=event 时出现
X-Wxc-Delivery:         initial | retry | replay
X-Wxc-Timestamp:        1755400000
X-Wxc-Nonce:            7f3a91c2b4d5e6f0
X-Wxc-Signature:        3b1f...（64 hex）

<xml><ToUserName><![CDATA[gh_xxx]]></ToUserName>...</xml>
```

**Body 是解密后的明文 XML 原文（`Message.Raw`），逐字节原样。**
不重新序列化 —— 那会丢掉 `Message` 结构体没声明的字段，而业务消息的字段集是开放的。

`X-Wxc-Delivery` 直接来自管线状态：`ModeFresh` → `initial`，`ModeReclaimed` → `retry`，
回放 → `replay`。下游据此区分「新消息」与「我可能已处理过」，配合 `X-Wxc-Idempotency-Key` 去重。

**下游必须做幂等。** 既然靠微信重推做补偿，下游就一定会收到重复投递 ——
尤其「下游已处理完但响应超时」这一种。不给它去重依据等于逼它出重复回复。

### 7.2 签名

```
signingString = timestamp + "\n" + nonce + "\n" + hex(SHA256(body))
X-Wxc-Signature = hex(HMAC_SHA256(secret, signingString))
```

`nonce` 是 8 字节 `crypto/rand` 的 hex。**body 进签名的是摘要而非原文**，
下游可以先验完头再决定要不要读体。

下游侧校验（写进接入说明）：常数时间比较 + `|now - timestamp| ≤ 300s`。
防重放由下游配合 `X-Wxc-Idempotency-Key` 去重完成 ——
本服务不做 nonce 存储，那属于下游的状态。

密钥格式 `wxc_ep_` + 64 hex（32 字节 `crypto/rand`），共 71 字符。
掩码形态 `wxc_ep_9f2b••••••••3c7a`（前缀 + 前 4 + 后 4）。

### 7.3 响应解读

读回包上限 **64KB**（与 `maxCallbackBody` 同值），`TrimSpace` 后判：

| 下游返回 | 结论 | 流水 |
|---|---|---|
| `2xx` + 空 body 或 `success`（不分大小写） | 不回复 | `1 succeeded` |
| `2xx` + 以 `<xml` 开头 | 作为被动回复明文，加密回微信 | `1 succeeded` |
| `2xx` + **其它任何内容** | **失败** | `2 failed`，存 body 前 512 字符 |
| 非 `2xx`（含 3xx） | 失败 | `2 failed`，存状态码 + body 前 512 字符 |
| 超时 / 连接失败 | 失败 | `2 failed`，存错误原文 |

第三行是刻意的：下游挂掉时反代常返回 HTTP 200 的错误页或 JSON，
宽容解析会把它当成「处理成功、无需回复」，于是消息静默消失、流水显示绿色 ——
这是最坏的失败模式。**只认两种形状，其余一律算失败。**

### 7.4 超时预算

微信给 5 秒：

```
t=0.00  解密 → 幂等 → 落库                    ~50ms
t=0.05  POST 下游                    超时 3.5s  ← DISPATCH_TIMEOUT_MS，默认 3500
t=3.55  加密 + 签名 + 拼回包                   ~5ms
t=3.56  写响应
        ────────────────────────────────────
        余量 ~1.4s（TLS 握手、DB 抖动）
```

**不做本地重试** —— 重推就是重试，再叠一层会把预算吃光，还让「到底试了几次」说不清。

`http.Client` 固定配置：

```go
Timeout: dispatchTimeout,                       // 整体，含连接与读体
Transport: &http.Transport{
    MaxIdleConnsPerHost: 32,
    IdleConnTimeout:     90 * time.Second,
},
CheckRedirect: func(*http.Request, []*http.Request) error {
    return http.ErrUseLastResponse              // 禁止跟随
},
```

**禁止跟随重定向**：签名头会被原样带到重定向目标（可能是完全不同的主机），
且 POST 跟随 30x 的语义在各实现里本就不一致。3xx 按失败处理，管理员会在流水里看见。

### 7.5 客户端断连时仍要留下证据

`Process` 拿的是 `c.Request.Context()`，微信在 5 秒时断连会取消它。
转发本身**用原 ctx**（微信都不要了，继续打下游没意义），
但**落库与状态更新一律用 `context.WithoutCancel(ctx)` + 2s 超时**。

否则「微信把我们等超时了」这件事会连一条流水都留不下：`MarkProcessed` 跟着被取消，
行永远停在 `received` —— 而这恰恰是最需要排障的那一类失败。
（`bootstrap.Components` 剥离取消信号是同一个套路。）

### 7.6 URL 校验（写入时）

必须能 `url.Parse`、scheme ∈ {`http`, `https`}、Host 非空、无 `user:pass@`、无 fragment、长度 ≤ 512。

**不封杀内网地址** —— 下游本来就大概率在内网，这是功能不是漏洞。
配置入口已在管理员会话之后，能配这个的人本来就能做更多事。
管理端界面对 `http://` 给橙色提示，但不阻止保存。

### 7.7 新环境变量

| 变量 | 默认 | 说明 |
|---|---|---|
| `DISPATCH_TIMEOUT_MS` | `3500` | 单次下推的整体超时（毫秒）。上限受微信 5 秒约束，调大要同步缩减其它环节预算 |

同步更新 `.env.example` 与 `.claude/rules/coding/config.md` 的环境变量清单。

## 8. 管理端接口

新文件 `internal/adminapi/dispatch.go`（四个端点共用一套错误分流，
与 `tokens.go` 同理由：拆开挂会各自漂移）。

| | METHOD | 路径 | 说明 |
|--|--------|------|------|
|🔒| GET | `/authorizers/:appid/endpoint` | `{url, secret_masked, enabled, updated_at}`；未配置返 `data: null` 而非 404 |
|🔒| PUT | `/authorizers/:appid/endpoint` | body `{url, enabled}`。**首次创建时生成密钥并在响应里明文返回一次**：`{..., secret: "wxc_ep_..."}`；后续更新不返回 `secret` 字段 |
|🔒| POST | `/authorizers/:appid/endpoint/secret` | 重置密钥，明文返回一次 |
|🔒| DELETE | `/authorizers/:appid/endpoint` | 删除配置。**不是**停用 —— 停用改 `enabled` |

`appid` 沿用 `^[A-Za-z0-9_-]{1,32}$` 校验。四个端点都在既有的
「就绪门 → 会话门」之后，不新增门。

### 8.1 「明文返回密钥」与铁律的边界

必须在代码注释与本文档里写死，否则将来必被当成漏洞改掉：

> 铁律「任何端点都不返回 token，也不返回服务商三项密钥——连掩码都不返回」针对的是**微信凭据**：
> 它们由微信签发、本服务只是持有者、且有独立的获取途径。
>
> `authorizer_endpoint.secret` 相反 —— 它由**本服务生成、签发给下游**，
> 一次性展示是它唯一的分发方式。不给看等于这个功能没法用。
>
> 边界仍然收死：**只在生成的那一次响应里出明文**，任何 GET 都只出掩码，且永不进日志。

## 9. 错误处理与可观测性

### 9.1 `status=3` 必须写明原因

三种情况共用 `skipped`，靠 `process_error` 区分（这一格此时存的不是错误，是**决策理由**）：

| 场景 | `process_error` |
|---|---|
| 未注册处理器 | `未注册的回调类型: <routing_key>` |
| 未配置下推地址 | `授权方 <appid> 未配置事件下推地址` |
| 下推已停用 | `授权方 <appid> 的事件下推已停用` |

不这么做，`status=3` 会变成「反正不处理」的垃圾桶，排障时看不出是漏配了还是本来就不该处理。

### 9.2 日志

- 转发失败：Error，带 `authorizer_appid` / `event_id` / `delivery` / 耗时 / 错误原文。
  **URL 可以进日志**（管理员配的，不是凭据），**密钥与签名绝不进日志**
- 转发成功：Debug，带耗时与是否有回复
- `ModeReclaimed`：Info，明确记「微信重推触发重试」——否则日志里看不出为什么同一条消息出现两次
- 下游返回 `2xx` + 垃圾 body：Error 时截断到 512 字符，且**不打全量 body**（可能含用户隐私）

### 9.3 建议告警

上线后对以下条件配告警（写进 `docs/ACCEPTANCE.md`）：

- `process_status = 2` 且 `source = 2` 持续出现 → 下游不可用
- `process_status = 3` 且 `process_error` 含「未配置」 → 有商户漏配

## 10. 前端

新页签 `/accounts/:appid/dispatch`「事件下推」，`features/account/AccountDispatchPage`。

**无条件渲染**，不跟 `account_type === 2` 走 —— 现有三个页签是小程序专属，
而下推对公众号与小程序都适用（公众号私信正是主要场景）。

页面三块：

1. **接收地址** — URL 输入 + 启用开关 + 保存。`http://` 时挂橙色提示
   （"密钥与消息明文将以明文传输"），不阻止保存
2. **签名密钥** — 平时只显示掩码 + 「重置密钥」按钮。生成/重置后明文**内联展开在卡片里**
   并配复制按钮，附一句「关闭后无法再次查看」。**不用 toast** ——
   规则里「失败信息不用会自动消失的 toast」的底层理由（重要信息不能自己跑掉）在此同样成立，
   而且这个还要留时间给人复制
3. **最近投递** — 链去 `/platform/callback-events?authorizer_appid=<appid>`，**不做新接口**。
   那个页面已有过滤、详情、回放三件套，复制一份只会分叉

`lib/queries.ts` 加 `useAuthorizerEndpoint`（query）+
`useSaveEndpoint` / `useRotateEndpointSecret` / `useDeleteEndpoint`（三个 mutation，
`onSettled` 作废 `qk.authorizerEndpoint`）。
重置密钥是 mutation 而非 query —— 每次调用都有真实副作用，
做成 query 会被自动重取，等于随机换密钥。

`CallbackEventsPage` 的状态筛选加「跳过」一项。

## 11. 回放

现有 `POST /platform/callback-events/:id/replay` **天然覆盖下推**，只需两处小改：

- `Pipeline.Replay` 在 `p.handlers[route]` 未命中时，若 `source == SourceAuthorizer`
  则落到 fallback，而不是直接返 `ErrNoHandler`
- `Replay` 签名加 `source int8` 与 `eventID int64` 参数（都取自流水行，
  adminapi 那边已读了整行，是免费的），用来构造 `Delivery{Attempt: AttemptReplay}`

回放调的仍是 `HandleWithReply`，但**在 `Replay` 内部显式丢弃回包**并写明理由 ——
一条迟到几小时的被动回复没有任何地方可以送。
让它走一个「碰巧不返回回包」的方法（比如另开一个 `Handle`）反而更脆：
读代码的人看不出回包去哪了，改的人也不知道不能加回去。
转发头带 `X-Wxc-Delivery: replay`，下游可据此决定是否改走客服消息接口补发。

**回放对下推特别有用**：业务消息没有 `authorization_code` 那种 10 分钟时效问题。
微信已直推一段时间，`callback_event` 里已攒着一批落进「未注册」分支的业务消息流水 ——
下推配好之后，这批可以直接回放补投给下游。

## 12. 测试策略

| 层 | 覆盖 |
|---|---|
| `dispatch/forwarder_test.go` | `httptest.Server` 假下游：200+XML / 200+`success` / 200+空 / **200+垃圾** / 500 / 3xx（验不跟随）/ 超时 / 连接拒绝。签名正确性用一份**独立写的**验签函数比对，不复用被测代码 |
| `dispatch/service_test.go` | 密钥加解密往返、掩码形态、URL 校验的通过与拒绝用例 |
| `dispatch/repository_test.go`（`integration`） | 先查后写、撞唯一键转 UPDATE |
| `callback/pipeline_test.go` | fallback 只对 `SourceAuthorizer` 生效、`Result.Retriable` 的**全部 8 种边界**逐条、三种 `InsertMode` 的后续行为、`Delivery.Attempt` 三个值分别在什么路径下产生 |
| `callback/repository_test.go`（`integration`） | `InsertOrReclaim` 撞键后的四条分支 + CAS 并发抢占 |
| `callback/handler_test.go` | `Retriable` → 空 body；`Reply` → XML 回包且 `MsgSignature` 可被 `wxcrypto.VerifySignature` 验过；其余 → `success` |
| `adminapi` | 四个端点的鉴权、密钥只在生成时出明文、GET 只出掩码 |
| 前端 | `AccountDispatchPage` 的三态渲染（未配置 / 已配置 / 刚生成密钥）、`http://` 提示 |

全部 fake / `httptest`，**不真打微信、不真打下游**。

## 13. 交付顺序

| 阶段 | 内容 | 完成标志 |
|---|---|---|
| D1 | `authorizer_endpoint` 表 + `internal/dispatch` 配置管理（repo + service） | 单测过，密钥加解密往返正确 |
| D2 | `callback` 管线改造：`StatusSkipped`、`InsertOrReclaim`、`Delivery`、`Result`、`ReplyingHandler`、`SetAuthorizerFallback`、gin handler 三分支 | 8 种边界的单测全过；**现有 6 个处理器的成功路径逐字节不变**（失败路径按 §6.5 有意改变） |
| D3 | `dispatch.Forwarder` + 装配进 `bootstrap.build` | 假下游端到端跑通，回包能被验签 |
| D4 | `/api/admin/v1` 四个端点 + `Replay` 的 source 参数 | curl 能配置、能回放 |
| D5 | 管理端「事件下推」页 + 状态筛选加「跳过」 | 四项质量门控通过 |
| D6 | 文档修订（§3 全部）+ `/code-map-update` | 五处「恒返 success」与两处事实错误全部改完 |

D2 是唯一有回归风险的一步：它动的是所有回调共用的管线。
`bootstrap.build` 必须在返回前完成 fallback 注册 ——
管线一旦被 `/wx` 拿到就开始收事件，那时再补注册会漏掉窗口期内到达的推送。

## 14. 推后事项（记录在案，不在本轮）

| 事项 | 为什么推后 |
|---|---|
| 下游接入 SDK / 示例代码 | 先把契约跑通；示例可以写进 `docs/` 而不占本轮 |
| 按 `MsgType` 过滤下推（只推 text 不推 event 之类） | 没有实际需求，加了就要设计过滤规则的表达形式 |
| 下推耗时统计 / P99 面板 | `process_error` 够排障；做面板要先有指标体系 |
| 多个下游（一个授权方推给 N 个地址） | 与「同步转发并返回下游回复」根本冲突（谁的回复算数） |
| 服务商全局事件（ticket / 授权三兄弟）下推 | §2.2：没有「归属某个授权方」的语义，且本服务是唯一消费方 |
