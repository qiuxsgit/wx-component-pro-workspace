# 令牌申请审计（token_audit）设计

> 2026-09-12 · 状态：设计定稿
> 目标：回答「**谁**在**什么时候**申请了**哪个账号**的 `access_token`」。

## 1. 背景与边界

本服务当前有四个会导致令牌被取用或轮换的入口：

| 入口 | 分组 | 现状 |
|------|------|------|
| `GET /inner/component-access-token` | `/inner` 🔑 | 无鉴权靠网络隔离，Java 老服务已在调用，**信封契约不可改** |
| `GET /inner/authorizer-access-token?appid=` | `/inner` 🔑 | 同上 |
| `POST /platform/component-token/refresh` | `/api/admin/v1` 🔒 | 管理员人工作废并立即重取 |
| `POST /authorizers/:appid/token/refresh` | `/api/admin/v1` 🔒 | 同上 |

四个入口**都不留痕**。令牌一旦交给下游就脱离本服务的视野，出事时既说不清是谁取走的，也说不清取走的是哪一刻的值。本设计补上这条流水。

**不在范围内**：令牌本身的生命周期管理（已由 `internal/token` 承担）、下游拿到令牌后的行为、业务侧的用户与权限（那些归下游业务服务）。

## 2. 关键决策

| # | 决策 | 理由 |
|---|------|------|
| D1 | 「谁」= **可选 `X-Caller` 请求头**，缺省记 `unknown` + 来源 IP | `/inner` 的信封契约不可改，但**加一个可选头是纯加法**：Java 老服务不改也照常工作，只是审计里显示 `unknown`，之后再推动它带上。给 `/inner` 上鉴权则要所有下游同步发版，代价与收益不匹配 |
| D2 | 粒度 = **每次 HTTP 请求一行**（全量流水） | 「某时某刻谁拿走了 wxXXX 的令牌」是审计的本体。窗口聚合会抹平 `request_id` 与单次失败原因，恰好丢掉排障最需要的部分 |
| D3 | 覆盖**四类事件**：inner 成功、inner 失败、管理端人工作废、本服务向微信取号 | 「有人反复来取某个已取消授权账号的令牌」是最值得看的信号，只记成功会漏掉它 |
| D4 | 写入路径 = **中间件采集 + 内存队列 + 后台批量落库** | 热路径只多一次 channel send；DB 抖动与令牌接口彻底解耦。代价是审计**尽力而为**（见 §5.3） |
| D5 | 清理 = **`/ops` 接口 + 外部定时任务**，保留 **30 天** | 保留期写在定时任务配置里，比藏进服务端默认值更容易审计 |
| D6 | `/ops` 是**新开的顶层组**，不复用 `/inner` | `/inner` 是只读取数的业务口，prune 是写删口，安全等级不同。`/inner` 无鉴权意味着任何能触达内网的东西都能抹掉审计数据——而审计数据的价值恰恰在于不能被随意抹掉 |
| D7 | **绝不落 token 值本身** | 与「任何端点都不返回 token」是同一条铁律。注意与 `callback_event.payload` 的差异：那张表有意存明文是为了支撑**重放**；审计表没有重放需求，存了就是纯增加泄露面 |

## 3. 数据表 `token_audit`

DDL 进 `sqls/develop/develop.sql`。主键由 Redis idgen 在 INSERT 前取号，`BIGINT` 有符号，**不用 `AUTO_INCREMENT`**。

| 列 | 类型 | 说明 |
|---|---|---|
| `id` | `BIGINT NOT NULL` | idgen 取号，key `idseq:token_audit` |
| `caller` | `VARCHAR(64) NOT NULL DEFAULT ''` | `X-Caller` 头 / 管理员用户名 / `system`；下游未带头时为 `unknown` |
| `caller_kind` | `TINYINT NOT NULL` | 1 下游服务 · 2 管理员 · 3 本服务自身 |
| `client_ip` | `VARCHAR(45) NOT NULL DEFAULT ''` | 45 = IPv6 最长文本长度 |
| `user_agent` | `VARCHAR(255) NOT NULL DEFAULT ''` | 下游未带 `X-Caller` 时的辅助线索 |
| `token_kind` | `TINYINT NOT NULL` | 1 服务商令牌 · 2 授权方令牌 |
| `target_appid` | `VARCHAR(32) NOT NULL DEFAULT ''` | **令牌归属账号**：授权方 appid；服务商令牌填服务商自身 appid |
| `action` | `TINYINT NOT NULL` | 1 取用 · 2 人工作废重取 · 3 向微信取号 |
| `result_code` | `INT NOT NULL DEFAULT 0` | 0 成功；`/inner` 填 1001–1004；管理端填 HTTP 状态码；**-1 结果未知**（handler panic，记录写在中间件 defer 里仍会落） |
| `fail_reason` | `VARCHAR(255) NOT NULL DEFAULT ''` | 已脱敏的失败描述，**不含凭据** |
| `request_id` | `VARCHAR(64) NOT NULL DEFAULT ''` | 与访问日志对得上 |
| `created_at` | `DATETIME(6) NOT NULL` | 亚毫秒精度（对齐仓内既有表）：同一秒内会有几十上百条 |

索引：

```
PRIMARY KEY (id)
KEY idx_token_audit_created (created_at)
KEY idx_token_audit_appid_created (target_appid, created_at)
```

**[重要] 刻意不给 `caller` 建索引。** 这是张写入远多于读取的表，每条二级索引都摊在每次 INSERT 上；而 `caller` 基数极低（就那么几个下游服务），选择性差。按 caller 筛选时靠时间段索引缩小范围后回表过滤足够。

**[重要] 「哪个账号」只用 `target_appid` 一列**，靠 `token_kind` 区分归属。服务商令牌没有授权方概念，那一行填服务商自身 appid——于是「按账号查」这一个查询通吃两类令牌，不必 union。

本表 **append-only、无唯一键**，不涉及幂等，因此「先查后写」那条禁令在这里没有适用场景。

## 4. 新域 `internal/tokenaudit/`

```
model.go       Record / 枚举常量 / ListFilter
recorder.go    Recorder 接口 + Async 实现（队列 + worker + flush + 丢弃计数）
repository.go  BatchInsert / List / CountByFilter / Prune
middleware.go  gin 中间件，只挂两个令牌路由
```

### 4.1 `Recorder` 接口

```go
// Recorder 收一条审计记录。
//
// [重要] 刻意不收 ctx、不返回错误：
//   - 不收 ctx —— 调用方的 ctx 随时可能被取消（微信 5 秒断连那类），
//     审计记录不该跟着死。与 callback/pipeline.go 的 context.WithoutCancel 同一条论证。
//   - 不返回错误 —— 在语法层面堵死「审计失败连累令牌接口」，调用点想处理也没得处理。
type Recorder interface {
	Record(r Record)
}
```

落库时 flush 自己用 `context.WithoutCancel` + 独立超时。

### 4.2 idgen 保持不动

批量 flush 里**循环调 `Next` 取 N 个号**，不加 `NextN` / `IncrBy`。发号公式 `offset + (raw-1)*step` 一旦要支持批量就得在两处保持同步，是典型的容易写错处；当前量级下 Redis INCR 不是瓶颈。真成了瓶颈再加，`Recorder` 接口不用变。

## 5. 写入管道

### 5.1 配置

全部对齐 `DISPATCH_TIMEOUT_MS` 的「越界即启动失败」做法。

| 环境变量 | 默认 | 范围 | 说明 |
|---|---|---|---|
| `TOKEN_AUDIT_ENABLED` | `true` | — | `false` 时装配 no-op Recorder，采集点代码一行不改 |
| `TOKEN_AUDIT_QUEUE_SIZE` | 4096 | 256–65536 | |
| `TOKEN_AUDIT_BATCH_SIZE` | 200 | 1–1000 | |
| `TOKEN_AUDIT_FLUSH_MS` | 1000 | 100–10000 | |

### 5.2 worker

`select` 三路：来记录就攒，攒够批就落，ticker 到点就落（buf 空则不打 DB），收到 done 就 drain 完再落。

### 5.3 三条必须写进代码注释的决定

- **`Record` 非阻塞**：`select { case ch <- r: default: dropped++ }`。队列满就丢，永不阻塞热路径。
- **丢弃计数只在 flush 节奏上报**：WARN 一行带累计条数然后归零。不是每丢一条报一次——队列满通常意味着 DB 已经在挣扎，此时每条一行日志是雪上加霜。
- **flush 失败就丢掉这一批**，不重试、不回队列。回队列会在 DB 持续故障时形成正反馈：队列永远满 → 丢得更多 → 日志刷屏。

这三条合起来即 D4 的代价：**审计是尽力而为，不是强一致**。进程 `kill -9` 会丢队列里未落库的那一批；正常重启由 §5.4 覆盖。

### 5.4 生命周期

`Close` **不关闭 channel**，只发 done 信号 + drain + 最后一次 flush。关了 channel 的话任何漏网的 `Record` 会 panic，而 panic 在一个审计组件里是完全不可接受的失败模式。

挂在 `cmd/server/main.go` 优雅关闭段、**`srv.Shutdown` 返回之后**——先关 HTTP 保证没有请求还在写，再关 recorder。顺序反了就会有请求写进正在收尾的 worker。

## 6. 四个采集点

| # | 位置 | caller_kind | action | 身份来源 |
|---|---|---|---|---|
| 1 | `GET /inner/component-access-token` | 1 下游 | 1 取用 | `X-Caller` 头，缺省 `unknown` + IP |
| 2 | `GET /inner/authorizer-access-token` | 1 下游 | 1 取用 | 同上 |
| 3 | `adminapi/tokens.go` 两个 refresh | 2 管理员 | 2 人工作废重取 | 会话里的用户名 |
| 4 | `token.Refresher` 取号出口 | 3 本服务 | 3 向微信取号 | `system` |

### 6.1 采集点 1、2：中间件，不动 handler

中间件在 `c.Next()` 之后读结果码。**结果码的拿法**：给 `httpx.InnerOK` / `InnerFail` 各加一行 `c.Set(httpx.InnerCodeKey, code)`。

理由：`authorizerAccessToken` 有四个返回分支，让 handler 各自 `c.Set` 迟早漏掉新增的那个；埋在信封函数里所有 inner handler 自动带上，而 `httpx` 本来就收 `*gin.Context`，不引入新依赖。

`target_appid` 由中间件自己取：授权方口读 query，服务商口调 `ComponentAppID()`。两条路由挂两个配置不同的中间件实例。

**[重要] 1005（系统未初始化）不进审计。** `middleware.RequireInitialized` 是挂在整个 `/inner`
**组级**最前的，未初始化时它在路由级中间件之前就短路了——审计中间件根本不会执行。
这不是缺陷：未初始化时本就没有任何令牌可发，那是部署态问题而非取用行为，
排障线索由该中间件自己的日志承担。因此 `result_code` 的 `/inner` 取值范围是 1001–1004。

### 6.2 采集点 4：`token` 包不认识 tokenaudit

`internal/token` 是 component 与 authorizer **共用**的通用包，它不知道自己在刷谁的令牌；而它的价值恰恰在于能用纯 fake 单测。所以给 `token.Config` 加一个可选回调：

```go
// OnRefresh 在一次真实取号结束后触发（成功与失败都触发）。为 nil 即不触发。
// 由两个 TokenService 在构造时注入 —— 只有它们知道这个 Refresher
// 刷的是哪一类令牌、哪个 appid。
OnRefresh func(expiresAt time.Time, err error)
```

纯函数类型，fake 起来就是个闭包。触发点放 `refreshSync` 出口——`refreshAsync` 与 `ForceRefresh` 都经它。

### 6.3 管理员点一次作废会落两行，这是有意的

`ForceRefresh` 也走 `refreshSync`，所以采集点 3 记「管理员申请了作废」、采集点 4 记「令牌确实向微信重取了」，两者可能一成一败。

也正因如此，`action = 3` 命名为**「向微信取号」而非「自动刷新」**：它同时覆盖提前刷新和人工触发的那次取号，叫「自动」会与采集点 3 的行对不上账。

## 7. 管理端列表接口

`GET /api/admin/v1/token-audit` 🔒，挂进 `adminapi/tokens.go`——那个文件已经是「令牌」这个主题的家，审计与两个作废端点是同一件事的两面。`Registry` 加 `TokenAuditRepo()` 适配器，对齐 `CallbackRepo()`。

形态照 `/platform/callback-events`：`limit` / `offset` + `CountByFilter` 出 `total`，`id` 出**字符串**（BIGINT 超出 JS 安全整数范围）。

筛选：`caller` · `target_appid` · `token_kind` · `action` · `result`（只分成功/失败两档，不暴露具体 code）· `start` / `end`。

**[重要] `start`/`end` 有默认值（最近 24 小时），不传不等于查全表。** 这是与 `/platform/callback-events` **刻意的不一致**：那张表量级小两三个数量级，本表无时间下界的 offset 深翻页就是全表扫。该注释必须写在代码里，否则下一个人会「顺手统一」掉。

## 8. `/ops` 组（新建 `internal/opsapi/`）

`POST /ops/token-audit/prune`，**标准信封 `code:200`**（它不是给 Java 老服务的兼容口，没有历史包袱）。

| 项 | 决定 |
|---|---|
| 鉴权 | `X-Ops-Token` 头 vs 环境变量 `OPS_TOKEN`，`subtle.ConstantTimeCompare` |
| 未配 `OPS_TOKEN` | **整组不注册**，对齐 `router.Deps` 那套「为 nil 就不注册」的语义 |
| `days` | **必传、无默认值**，范围 1–3650，越界 400 |
| 删除方式 | `DELETE ... WHERE created_at < ? LIMIT 1000` 循环，到影响行数为 0 或触及单次上限 100 万行为止 |
| 响应 | `{deleted, truncated}`；`truncated: true` = 没删完，下次再调 |
| 就绪门 | 不挂——prune 不碰任何凭据 |
| 鉴权失败 | 401，**只记 IP + request_id，不记 token 正文** |

「未配就不注册」比「未配就放行」安全，也比「未配就 500」诚实：路由压根不存在，扫都扫不到。

分批删是为了避免大事务锁表——这张表是全库最大的表，一次性 `DELETE` 30 天前的全部数据会长时间持锁。

### 8.1 公网暴露与缓解

`/ops` 会随管理端一起暴露在公网 HTTPS 上（定时任务从外部直连）。除 `OPS_TOKEN` 外，Nginx 层应再加两道：

- 限速（该接口每天只该被调用一次，限到个位数 req/min 绰绰有余）
- 若定时任务出口 IP 固定，加 IP 允许列表

## 9. 前端「令牌流水」页

`wx-component-pro-admin` 平台区新增一页，形态对齐「回调流水」：筛选栏 + 列表 + 分页。

- 路由 `/platform/token-audit`，导航项加在平台区
- 时间段默认最近 24 小时，与后端默认一致
- `id` / `target_appid` 一律当**字符串**，禁止 `Number(id)`
- 状态语义色只用绿（成功）/ 红（失败）
- 失败信息不用会自动消失的 toast 承载
- 枚举文案与状态色进 `src/lib/enums.ts`，与既有 `processStatusView` 同一套路

## 10. 错误处理汇总

| 失败 | 处理 |
|---|---|
| 队列满 | 丢弃 + 计数，flush 时 WARN 一次 |
| flush / idgen 取号失败 | Error 日志（条数 + 首条 caller/appid）+ 整批丢，不重试 |
| 中间件本身 | 不解析 body、不反射，没有可 panic 的动作；`Recovery` 仍在外层兜底 |
| ops token 未配 | 整组不注册 |
| ops token 不符 | 401，只记 IP + request_id |
| prune SQL 失败 | 500 标准信封，已删的批次不回滚（每批独立事务，本就是幂等的按时间删） |

## 11. 测试策略

| 文件 | 覆盖 |
|---|---|
| `tokenaudit/recorder_test.go` | fake repo + 手动时钟：攒批落、ticker 落、队列满丢弃计数、`Close` drain+flush、flush 失败不回队列 |
| `tokenaudit/middleware_test.go` | httptest + fake recorder：五种结果码、`X-Caller` 有无、两种 `target_appid` 来源 |
| `tokenaudit/repository_test.go` | 照 `callback/repository_test.go` 的路子只测 `buildFilter` 的 WHERE 与参数一一对应 |
| `token/refresher_test.go` | 新增 `OnRefresh` 触发断言（成功与失败各一） |
| `opsapi/*_test.go` | 未配不注册、401、`days` 越界 400、分批删与 `truncated` |
| `adminapi/tokens_test.go` | 列表筛选、时间段默认值、`id` 出字符串 |
| 前端 Vitest | 筛选参数拼装与空态 |

## 12. 清理定时任务

保留 **30 天**。外部定时任务（mcp，`https://mcp.example.com/mcp`）每天调一次：

```
POST https://<管理端域名>/ops/token-audit/prune
X-Ops-Token: <OPS_TOKEN>
Content-Type: application/json

{"days": 30}
```

`truncated: true` 时说明单次上限用尽，次日那次会接着删；若持续 `truncated` 说明日增量已超过 100 万行，届时应重新评估保留期或改用分区表按天 DROP。

工作区根 `.mcp.json` 已配好 mcp（`Authorization: Bearer ${WX_COMPONENT_MCP_TOKEN}`）。

## 13. 收尾

新增了业务域、数据表、`/ops` 顶层组、管理端接口与前端路由——**结构性改动明确成立**，完工时需运行 `/code-map-update` 同步 `docs/code-map/server.md` 与 `admin.md`。
