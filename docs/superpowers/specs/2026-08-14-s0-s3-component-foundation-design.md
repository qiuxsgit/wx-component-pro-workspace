# wx-component-pro S0–S3 服务商地基 — 设计文档

> 日期：2026-08-14 · 状态：待评审
> 对应能力清单：`docs/capability-inventory.md` §1.1、§1.2、§1.3（部分）、§1.4.5、§3.1–3.3
> 覆盖迁移阶段：**S0 → S3**，外加 `code2session`

## 1. 背景与目标

老服务 `fast-wx-cms`（Java）把微信服务商能力和淘客返利业务耦合在一起。本服务 `wx-component-pro-server` 用 Go
重写服务商部分，**只做微信服务商通道**：票据与令牌、授权链路、回调收验签解密。用户体系、邀请关系、
返利计算、会话签发全部归下游业务服务。

本轮目标：把服务商地基做到「Java 侧可以断粮」——即 Java 打开 `use-wx-component` 开关后，
它调微信 API 所需的全部 token 都由本服务签发，且新授权也在本服务落库。

## 2. 范围

**本轮做**

| 阶段 | 内容 |
|------|------|
| 骨架 | config / database / cache / httpx / middleware / router / idgen / `/health` |
| S0 | 回调入口（验签 + 解密 + AppId 校验 + 幂等 + 落库）、`component_verify_ticket` 接收与持久化 |
| S1 | `component_access_token` 签发/缓存/续期 + `GET /inner/component-access-token` |
| S2 | 存量导入 + `authorizer_access_token` 刷新 + `GET /inner/authorizer-access-token` |
| S3 | 预授权码、授权页链接、`auth_code` 换授权信息、授权方信息落库、`authorized`/`updateauthorized`/`unauthorized` 事件、授权方列表对账 |
| 附加 | `POST /inner/code2session` |

**本轮明确不做**

- **授权方业务消息转发给下游**（§1.3 的分发链）。`/wx/isv/app/:appid/callback` 端点本轮建起来，
  完成收 → 验签 → 解密 → 幂等 → 落库，但**不转发下游、不做被动回复**，一律回 `success`；
  `weapp_audit_success` / `weapp_audit_fail` 先落库，等 S5 做代小程序发布时再消费。
- 代小程序开发全流程（§1.4.6–1.4.18）、代公众号运营（§1.5）、网页授权（§1.6）。
- 返利业务、电商渠道、微信支付、后台管理——永不迁入本服务。

## 3. 关键约束（查证老服务代码所得，非推测）

来源：`fast-wx-cms/fast-wx-cms-server/src/main/java/com/qiuxs/fastwxcms/wx/client/WxcUtils.java`
与 `RedisWxComponentAccessTokenProvider.java`。

1. **Java 侧不缓存本服务返回的 token**。`getAccessTokenFromWxComponent()` 每次调微信前都实时
   HTTP 打本服务一次。⇒ `/inner/*-access-token` 是**高频热路径**，本服务必须自己扛缓存，
   绝不能每次转手去问微信。
2. **Java 侧没有任何 40001/42001 失效重试**（全仓 grep 无命中）。拿到什么就用什么，失败就是业务失败。
   ⇒ 本服务发出去的 token 必须「随时问、随时有效」，宁可提前刷新也不能发陈旧 token。
3. **调用不带任何鉴权头**，且 `code != 0` 即抛异常、`msg` 进错误信息。
   ⇒ `/inner/*` 保持无鉴权（靠网络隔离，不对公网暴露），信封固定 `{code, msg, data}`，`code:0` 为成功。
4. Java 侧开关是两步：先配 `wx-component-url` 并确认本服务能收到 ticket，再开 `use-wx-component`。
   反过来会让 Java 直接断粮。

## 4. 架构与模块边界

工作区含两个 **git submodule**：`wx-component-pro-server`（Go 服务端，跟踪 `develop`）+
`wx-component-pro-admin`（管理端前端，跟踪 `master`，尚未开始）。下述路径均为服务端子模块内相对路径。
Go 版本 **1.25.7**。

```
wx-component-pro-server/
├── cmd/server/           入口：装配依赖，优雅关闭
├── cmd/admin-cli/        运维 CLI：import-legacy / sync-authorizers / prune-callback-events
├── internal/
│   ├── config/           环境变量装载（含服务商四件套）
│   ├── database/ cache/  MySQL 连接池 · Cache 接口(local/redis) + 分布式锁
│   ├── httpx/            标准信封助手 + inner 信封助手
│   ├── middleware/       RequestID / Recovery / AccessLog
│   ├── router/           路由装配
│   ├── component/        服务商域：ticket 落库、component_access_token 签发
│   ├── authorizer/       授权方域：账号信息、权限集、authorizer_access_token 刷新
│   ├── authflow/         授权链路：预授权码、授权页 URL、auth_code 换授权、对账
│   ├── callback/         回调入口：验签 → 解密 → AppId 校验 → 幂等 → InfoType 路由
│   └── innerapi/         /inner/* 接口层
└── pkg/
    ├── wxopen/           微信开放平台 HTTP 客户端
    ├── wxcrypto/         消息加解密 + 签名校验
    └── idgen/            Redis 取号
```

依赖方向：`handler → service → repository / wxopen`。业务域之间只通过接口互相依赖，不直接引用对方的 repository。

### 4.1 微信客户端分层（避免循环依赖）

签发 token 本身也要调微信接口，若客户端强制要求 token 就会形成环。`pkg/wxopen` 因此分两层：

- **`wxopen.Client`（裸层）**：token 作为显式参数或干脆不需要 token 的调用。
  `component.TokenService` 用它调 `api_component_token`。
- **`wxopen.ComponentAPI` / `wxopen.AuthorizerAPI`（facade 层）**：构造时注入 `TokenProvider` 接口，
  调用时自动取 token、自动处理失效重试。业务域一律用这层。

```go
// pkg/wxopen —— 接口定义在消费方
type TokenProvider interface {
    ComponentToken(ctx context.Context) (string, error)
    AuthorizerToken(ctx context.Context, appID string) (string, error)
}
```

`component.TokenService` + `authorizer.TokenService` 共同实现 `TokenProvider`，由 `router.New` 装配注入。
`wxopen` 不 import 任何 `internal/` 包。

### 4.2 transport 层职责

统一收在 `wxopen` 的 transport，业务域不重复实现：

- 注入 token（facade 层）
- 微信错误码 → `wxopen.APIError{ErrCode, ErrMsg}`
- **失效自愈**：收到 `40001` / `42001` / `40014` 时作废对应 token 缓存、强制刷新、**重试原请求一次**（只一次，避免打爆微信）
- 特例处理（来自能力清单 §1.5 的踩坑记录）：`/wxa/get_qrcode` 返回图片二进制而非 JSON；
  `/sns/component/jscode2session` 需额外带 `component_appid`；`/cgi-bin/template/get_all_private_template`
  响应是 ISO-8859-1。前两项本轮涉及，第三项等 S5+ 再处理。

## 5. token 机制：提前刷新 + 单飞，不阻塞

`component_access_token` 与 `authorizer_access_token` 共用同一套状态机。

**存储**：Redis 为准（`wxc:comp:token`、`wxc:authz:token:<appid>`），MySQL 兜底持久化。

**读路径**：

| 缓存状态 | 行为 |
|---------|------|
| 剩余有效期 > 10 分钟 | 直接返回 |
| 剩余 ≤ 10 分钟且未过期 | **返回旧 token（仍有效）**，同时异步抢锁刷新，**不阻塞调用方** |
| 已过期 / 未命中 | 抢锁同步刷新（拿到锁后双检）；没抢到锁的短暂退避重试后重读缓存 |

**刷新锁**：`SET wxc:lock:<key> <rand> NX EX 30`，释放用 Lua 脚本比对 value 后删除（防误删他人锁）。

**MySQL 兜底**：Redis 整体丢失时从 MySQL 读回；仍在有效期内可直接使用。`component_access_token`
还能靠最新 ticket 重新签发，`authorizer_access_token` 则靠 `refresh_token` 重新换取——
所以 **`refresh_token` 的唯一真相源是 MySQL，不能只放 Redis**。

选择理由：约束 3.1/3.2 决定了热路径不能阻塞、也不能发陈旧 token。后台定时刷新方案需要选主且重启有窗口期；
懒刷新方案在过期瞬间会让所有请求堵在锁上，微信接口一慢就连锁拖垮 Java 侧。

## 6. ticket 与冷启动

- 微信每 10 分钟向服务商全局回调推 `component_verify_ticket`，有效期 12h。
- 落 `component_secret`（`kind='verify_ticket'`）并同步写 Redis。
- **冷启动硬要求**：无 ticket 时 `GET /inner/component-access-token` 必须返回 `code=1001`、
  `msg="component_verify_ticket 尚未就绪"`，**绝不返回空 token 假装成功**。Java 侧会抛异常，
  运维能立刻定位；返空 token 会让故障沉默地散布到所有微信调用上。
- 健康信号：`component_secret.updated_at` 即「最近一次收到 ticket 的时间」。超过 ~30 分钟未更新
  等价于微信停推（授权事件 URL 配错 / 转发挂了），日志需能看出来。

## 7. 回调管线

两个端点共用同一条管线：

- `POST /wx/isv/callback.do` — 服务商全局（ticket、授权事件）
- `POST /wx/isv/app/:appid/callback` — 授权方消息与事件（本轮只落库）

```
读原始 body
  → 验签（msg_signature/signature + timestamp + nonce + encrypt）
  → AES 解密（EncodingAESKey）
  → 解析 XML
  → 校验解出的 AppId == 配置的 COMPONENT_APPID，不等则忽略并返 success
  → 幂等：Redis SETNX（TTL 5min）+ callback_event 唯一键兜底
  → 落库 callback_event
  → 按 InfoType / MsgType 路由 handler
  → 无论处理成败，返回明文 "success"（失败只记 slog.Error）
```

**InfoType 路由表**（补上了老服务丢弃的两个事件）：

| InfoType | 处理 |
|----------|------|
| `component_verify_ticket` | 落库 + 写缓存 |
| `authorized` | 新增授权 → 拉取授权方信息并落库 |
| `updateauthorized` | 更新授权 → 刷新账号信息与权限集 |
| `unauthorized` | 置授权状态失效 + 记录取消时间 |
| 其它 | 落库 + `slog.Warn`，不报错 |

**幂等键构造**：有 `MsgId` 用 `msg:<msgId>`；ticket 推送用 `ticket:<createTime>`；
其余事件用 `evt:<appid>:<fromUser>:<createTime>`。

**两种来源同一套逻辑**：过渡期由 Java 侧转发原始加密报文（`Content-Type: text/xml`，
带原 query 参数），将来在开放平台把授权事件 URL 直接改成本服务地址——**端点代码一行不用改**。

## 8. 授权链路（S3）

- `GET /inner/auth-url?redirect_uri=&auth_type=` → `api_create_preauthcode` 取预授权码 →
  拼 `componentloginpage` URL（PC 扫码 / 移动端两种形态，`auth_type` 1 公众号 / 2 小程序 / 3 全部）
- `POST /inner/auth-callback`（`auth_code`）→ `api_query_auth` 换授权信息 → `api_get_authorizer_info`
  拉账号详情 → 落库 `authorizer` + `authorizer_token`
- **对账**：`admin-cli sync-authorizers` 用 `api_get_authorizer_list` 拉全量已授权账号，与本地比对。
  注意微信**不提供**查 `refresh_token` 的接口，对账只能补齐账号信息；缺 `authorizer_token` 行的
  账号即「需重新授权」，不额外加标记位。

## 9. 数据模型

全新设计，**不沿用老库表结构**。老库 7 张表是多租户 + 宽表时代的产物，单服务商模式下收敛为 4 张。

通用约定：`ENGINE=InnoDB` · `CHARSET=utf8mb4` · `COLLATE=utf8mb4_unicode_ci` · 无外键 ·
主键 `BIGINT NOT NULL`（**有符号，禁止 UNSIGNED**，负数区间预留给系统预置/特殊语义记录，idgen 只发正数）·
无 `AUTO_INCREMENT` · 时间列 `DATETIME(6)`。

### 9.1 `component_secret` — 服务商级单例凭据

```sql
CREATE TABLE component_secret (
  id              BIGINT       NOT NULL,
  component_appid VARCHAR(32)  NOT NULL COMMENT '防呆：换服务商 appid 后不会读到残留凭据',
  kind            VARCHAR(32)  NOT NULL COMMENT 'verify_ticket | access_token',
  value           VARCHAR(512) NOT NULL,
  expires_at      DATETIME(6)  NULL COMMENT 'access_token 为微信给的过期时刻；ticket 为收到时间 +12h',
  created_at      DATETIME(6)  NOT NULL,
  updated_at      DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_component_secret (component_appid, kind)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

**不做 ticket 历史表**：ticket 每 10 分钟推一次，做流水就是每天 144 行、却永远只读最新一行。
当前值覆盖写在此，历史排障靠日志；「多久没收到 ticket」看 `updated_at` 即可。

### 9.2 `authorizer` — 授权方账号

```sql
CREATE TABLE authorizer (
  id               BIGINT       NOT NULL,
  appid            VARCHAR(32)  NOT NULL,
  account_type     TINYINT      NOT NULL DEFAULT 0 COMMENT '1 公众号 / 2 小程序',
  nick_name        VARCHAR(128) NOT NULL DEFAULT '',
  head_img         VARCHAR(512) NOT NULL DEFAULT '',
  user_name        VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '授权方原始 ID',
  alias            VARCHAR(64)  NOT NULL DEFAULT '',
  principal_name   VARCHAR(128) NOT NULL DEFAULT '' COMMENT '主体名称',
  service_type     TINYINT      NOT NULL DEFAULT 0,
  verify_type      TINYINT      NOT NULL DEFAULT 0,
  func_ids         JSON         NULL COMMENT '权限集，如 [1,2,4,15]',
  raw_info         JSON         NULL COMMENT 'api_get_authorizer_info 原文快照',
  auth_status      TINYINT      NOT NULL DEFAULT 1 COMMENT '1 已授权 / 0 已取消',
  authorized_at    DATETIME(6)  NULL,
  unauthorized_at  DATETIME(6)  NULL,
  created_at       DATETIME(6)  NOT NULL,
  updated_at       DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_authorizer_appid (appid),
  KEY idx_authorizer_status (auth_status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

合并了老库的 `wx_authorizer_info` + `wx_authorizer_info_mp_info` + `wx_authorization_info_func_info` 三张：

- **权限集用 JSON 列而非独立表**：查询模式只有「按 appid 取全部」，从没有「按 func_id 反查授权方」。
  独立表纯属多一次查询；真要反查，MySQL 8 的 JSON 多值索引也能补。
- **小程序扩展信息用 `raw_info` 快照 + 提取高频字段成列**：微信的 `MiniProgramInfo` 嵌套且会加字段，
  宽表每次都要改 DDL；快照方案在微信加字段时零改动。

### 9.3 `authorizer_token` — 授权方令牌（与账号刻意分表）

```sql
CREATE TABLE authorizer_token (
  id                       BIGINT       NOT NULL,
  authorizer_appid         VARCHAR(32)  NOT NULL,
  access_token             VARCHAR(512) NOT NULL DEFAULT '',
  expires_at               DATETIME(6)  NULL,
  refresh_token            VARCHAR(512) NOT NULL DEFAULT '',
  refresh_token_updated_at DATETIME(6)  NULL,
  created_at               DATETIME(6)  NOT NULL,
  updated_at               DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_authorizer_token_appid (authorizer_appid)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

不并进 `authorizer` 的理由：token 每 2 小时刷一次而账号信息几乎不变，合表会让高频 UPDATE 一直打在宽行上
（行锁 + binlog 体积全为几十字节的 token 买单）。分开后热路径只碰这张窄表。
`refresh_token` 为空或无此行 = 需重新授权。

### 9.4 `callback_event` — 回调流水 + 幂等兜底

```sql
CREATE TABLE callback_event (
  id               BIGINT       NOT NULL,
  source           TINYINT      NOT NULL COMMENT '1 服务商全局 / 2 授权方',
  authorizer_appid VARCHAR(32)  NOT NULL DEFAULT '',
  info_type        VARCHAR(64)  NOT NULL DEFAULT '',
  msg_type         VARCHAR(64)  NOT NULL DEFAULT '',
  idempotency_key  VARCHAR(128) NOT NULL,
  raw_encrypted    TEXT         NULL COMMENT '原始密文',
  payload          JSON         NULL COMMENT '解密后全量内容，含 ticket 等凭据，有意为之（审计+重放）',
  process_status   TINYINT      NOT NULL DEFAULT 0 COMMENT '0 收到 / 1 成功 / 2 失败',
  process_error    VARCHAR(512) NOT NULL DEFAULT '',
  received_at      DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_callback_idem (idempotency_key),
  KEY idx_callback_received (received_at),
  KEY idx_callback_appid_received (authorizer_appid, received_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

`uk_callback_idem` 是 Redis SETNX 之外的**第二道幂等**——Redis 丢键也不会重复处理。
表会持续增长，配 `admin-cli prune-callback-events --before <date>` 清理。

**[重要] `payload` 无条件落全量解密内容**（含 `component_verify_ticket` 等凭据），
这是**明确的产品决定**：完整流水才能支撑审计与故障重放。不要以"凭据不应入库"为由做脱敏或选择性落值。
`raw_encrypted` 与 `payload` 并存是有意的——前者支持从验签/解密起点完整重放，后者支持直接重放业务处理，
代价是同一份信息存两遍，可接受。数据留存期由 `prune-callback-events` 控制。

## 10. `/inner` 接口契约

信封固定 `{"code":0,"msg":"","data":{...}}`，`code != 0` 即失败。**无鉴权**，不对公网暴露。

| 方法 | 路径 | 说明 |
|------|------|------|
| GET | `/inner/component-access-token` | **已有契约，不可改**：`data.token` |
| GET | `/inner/authorizer-access-token?appid=` | **已有契约，不可改**：`data.token` |
| GET | `/inner/authorizer?appid=` | 授权方账号信息 |
| POST | `/inner/code2session` | `{appid, js_code}` → `openid` / `unionid` / `session_key`，**不建用户、不发会话、不碰邀请码** |
| GET | `/inner/auth-url?redirect_uri=&auth_type=` | 授权页链接 |
| POST | `/inner/auth-callback` | `auth_code` → 落库授权方 |

错误码（固定小集合，不复用 HTTP 码以免与 `code:0` 语义混淆）：

| code | 含义 |
|------|------|
| 0 | 成功 |
| 1001 | `component_verify_ticket` 尚未就绪 |
| 1002 | 授权方不存在或未授权 |
| 1003 | 微信接口调用失败（`msg` 带微信 errcode/errmsg） |
| 1004 | 参数错误 |

## 11. 存量导入（S2 硬前置）

`admin-cli import-legacy --schema <老库schema名>`：host / port / user / password 全部复用
`config.Load()` 已有的那套，**只传 schema 名**，内部换库名再开一个连接。

映射：老库 `wx_authorizer_info` + `wx_authorizer_info_mp_info` + `wx_authorization_info_func_info`
→ 新库 `authorizer`；老库 `wx_authorization_info` → 新库 `authorizer_token`。
按 `appid` 幂等 upsert，可重复执行。

**为什么是硬前置**：微信不提供查 `refresh_token` 的接口（只有授权推送和 `api_query_auth` 会给），
`api_get_authorizer_list` 只返回 appid 列表。不导入就意味着存量授权方全部要重新授权一遍。
必须在 Java 侧打开 `use-wx-component` **之前**跑完。

## 12. 错误处理与可观测

- 微信 API 错误统一 `wxopen.APIError{ErrCode, ErrMsg}`；`40001/42001/40014` 触发 token 自愈并重试一次。
- **日志中凭据一律脱敏**：`access_token` / `refresh_token` / `verify_ticket` / `AppSecret` / `EncodingAESKey`
  在日志中只留前 4 位 + 长度，也不进错误信息。**注意边界**：脱敏只针对日志与错误信息；
  `callback_event.payload` 是**有意保留全量明文**的审计与重放载体，见 §9.4。
- 关键可观测信号进日志：ticket 最近更新时间、token 刷新次数与失败数、回调收到数 / 验签失败数 / 幂等命中数。

## 13. 测试策略

| 对象 | 方式 |
|------|------|
| `wxcrypto` | 微信官方文档的测试向量做表驱动，覆盖加密、解密、签名校验 |
| `wxopen` | `httptest` 起假微信，覆盖正常响应、`40001` 自愈重试、非 JSON 响应（二进制） |
| token service | fake TokenRepo + fake wxopen：「剩余 <10min 返回旧 token 并触发刷新」「并发只刷一次」「无 ticket 报 1001」 |
| 回调管线 | 表驱动喂各 InfoType 报文，断言落库内容与路由结果；含 AppId 不匹配、重复投递 |
| repository | `//go:build integration`，真 MySQL + Redis |

不引入 mock 框架，一律 fake/stub 实现接口（见 `.claude/rules/coding/go.md`）。

## 14. 交付顺序与验收标志

| # | 内容 | 验收标志 |
|---|------|---------|
| 1 | 骨架：config/db/cache/httpx/middleware/router/idgen + `/health` | 服务能起、`/health` 返真实状态码 |
| 2 | `wxcrypto` + 回调入口 + ticket 落库（S0） | Java 侧开转发后，本服务能持续收到并落库 ticket |
| 3 | `component_access_token` 签发 + `/inner/component-access-token`（S1） | Java 侧可开 `use-wx-component`，token 走本服务 |
| 4 | 存量导入 + `authorizer_access_token` + `/inner/authorizer-access-token`（S2） | Java 侧全部 API 调用的 token 都来自本服务 |
| 5 | 授权链路 + 三个授权事件 + 对账（S3） | 新授权账号只在本服务落库 |
| 6 | `code2session` | 下游小程序登录可走本服务 |

## 15. 推后事项（记录在案，不在本轮）

- 授权方业务消息转发给下游（含被动回复的同步/异步取舍）——下一轮单独设计。
- 代小程序开发全流程（§1.4.6–1.4.18）与 `weapp_audit_*` 事件的实际消费。
- `wx-component-pro-admin` 管理端前端。
- `/inner` 是否加共享密钥鉴权——当前决定靠网络隔离；若将来需要公网暴露，需与 Java 侧同步改造。
