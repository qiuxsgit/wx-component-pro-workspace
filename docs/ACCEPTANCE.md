# 验收清单

> 面向验收。按「需要你拍板」→「需要你动手/提供」→「已完成」→「已知缺口」→「存量升级」→「下一步」排列。
> **S0–S3 的提交已推送；管理端计划 A 的提交目前只在本地，未推送**（未获授权）。
>
> 当前状态：**S0 + S1 + S2 + S3 代码层面全部完成**，各自通过逐任务评审与整支最终评审；
> **管理端服务端侧（计划 A）完成并已通过整支最终评审 + 最终修复**——初始化向导、管理员会话、
> `/api/admin/v1` 只读接口。
> 23 个包 `go test` 全绿（262 个测试函数）、`gofmt`/`go vet`/`golangci-lint` 三项零问题、两个二进制可构建。

---

## 一、需要你拍板（5 项）

### 1. [最高优先] Java 侧转发必须透传 `msg_signature`

**唯一一条不改就会让 S0 上线即失效的事，而且要改的是 Java 侧。**

微信两个签名参数**算法不同**：

| 参数 | 算法 | 覆盖密文 |
|------|------|---------|
| `msg_signature` | `SHA1(sort(token, timestamp, nonce, encrypt))` | ✅ |
| `signature` | `SHA1(sort(token, timestamp, nonce))` | ❌ |

**证据**（老服务源码，实地查证）：`WxController.java:86,100` 的 isv 入口**只读 `signature`** 并用三元
`WxUtils.checkSignature` 校验；而同文件 `162-163` 的授权方入口**两个参数都读**——证明微信都发了，只是 isv 入口漏取。

**本服务处置**：只认 `msg_signature`，**不回退**。缺失时记醒目 Error 并拒绝进管线，但仍返 `success`（免微信重推）。

**你要做的**：Java 侧转发时多取一个 `msg_signature` 透传过来（一行）。契约见 `capability-inventory.md §3.2`。

### 2. ~~[新] 授权事件处理失败 = 该次授权永久丢失，要不要为它破例~~ —— **已拍板并实现（2026-08-17）**

> **结论：破例，且规则统一到所有 handler**（不只授权类事件）。
> 实现见 `superpowers/specs/2026-08-17-authorizer-event-dispatch-design.md` §6：
> 处理器失败 → 回**空 body** 让微信重推 + 删幂等键 + `InsertOrReclaim` 让撞键的重推
> 复用原来那行 `failed` 重跑一遍。选「统一到所有 handler」而非「只对授权类破例」的主要理由，
> 就是这条待拍板项 —— 一条规则比两条规则少一处会漂移的地方。
> **这是行为变更，部署即生效**，四类事件的后果见 §七 第 13 条。
>
> 以下原文保留作背景。

**这是 S3 唯一一条我不能替你决定的事，因为它要动一条契约级规则。**

链路：微信推 `authorized`（含 `AuthorizationCode`）→ 验签→解密→**幂等占位 + 落库**→路由到 handler
→ handler 调 `api_query_auth` 换 `refresh_token`。

问题出在顺序：**幂等占位发生在路由之前**，而 `/wx` 端点**恒返 `success`** 让微信不会重推。
所以最后一步一旦失败（微信抖动、令牌恰好失效、库瞬时不可用），这一行已被标 `StatusFailed`、
幂等键已占用，**该商户这次授权的 `refresh_token` 就永久拿不到了**。

补救窗口很窄：`callback_event.payload` 存有完整明文含 `AuthorizationCode`，理论可重放，
但微信授权码约 10 分钟即过期，过窗只能让商户重新授权。

**已做的降低概率的事**（不需你拍板，已实现）：给三处微信调用加了 40001 作废重取自愈，
把最可预期的一类失败从"终态"降成了"自愈"。

**需要你拍板的**：要不要为**授权类事件**破例——失败时释放幂等键 + 返回非 `success` 让微信重推
（微信会重试 3 次）。代价是打破「`/wx` 恒返 `success`」这条规则。我没有擅自改。

**建议上线后配这条告警**（拍板前后都成立，但含义变了 —— 现在它表示「重推三次都没成」，比以前严重得多）：
```sql
SELECT * FROM callback_event WHERE info_type IN ('authorized','updateauthorized') AND process_status = 2;
```

### 3. `callback_event.payload` 里 `Raw` 字段重复存了一份 base64 原文

`Message` 结构体除 `Raw` 外无 json tag，序列化时具名字段以 PascalCase 落库，`Raw` 再以 base64 存一份完整原文。
与「全量落值支撑审计重放」同向，`payload` 是 JSON 列无长度风险，故**未改动**。

**请判断**这份"双保险"是否有意。若是，建议加一行契约声明（"payload 形态即 Go 字段名，永不再改"）——
它是持久化的审计载体，有生产数据后形态就定型了，之后再加 tag 会变成新旧两种形态并存。

### 4. 上线顺序必须严格执行

0. **部署前生成 `CONFIG_ENCRYPTION_KEY`**（`openssl rand -hex 32`），写进每台机各自的 `.env`。
   - **同一套部署的所有实例必须是同一个值**——密文在共享的 `system_config` 表里，值不同的实例
     启动即失败（日志：`setup.Prepare 装配已初始化的系统失败（主密钥是否变更？）`）。
   - **丢失则 `system_config` 里的密文永久不可解**，只能清空该表重走 `/setup`（服务商四件套要重填一遍）。
   - 它属于机器级密钥：**不进仓库、不进任何入库文档**，只在各机 `.env`（gitignored）里。
1. 部署本服务；**首次部署后必须走一遍 `/setup`**：
   - 取初始 token：日志 `grep 'INITIAL SETUP TOKEN'`，或 `cat $SETUP_TOKEN_FILE`
     （生产请填绝对路径，权限 0600，初始化完成后自动删除）。
     多实例下只有抢到锁的那个实例会生成并公布 token，去那台机上取。
   - **初始 token 重启不轮换**（`SetNX` + 30 天 TTL，见「上线须知」第 9 条）。
     token 一旦外泄，重启是空操作，必须 `redis-cli DEL wxc:setup:token` 后重启。
   - 解锁 → 建管理员账号（密码 6–72 **字节**，一个汉字算 3 字节）→ 填服务商四件套。
   - **管理端必须经 HTTPS 访问**：会话 Cookie 带 `Secure`，纯 HTTP 下浏览器不会存，
     表现为解锁看着成功、下一步 `complete` 却回 401。
   - 完成后 `/inner/*` 会从 **1005（系统未初始化）**变成 **1001（等 ticket）**。
     ticket 还不会自己来 —— 见下一步。
   - **四件套填错了怎么办**：向导只能校验 EncodingAESKey 的格式，AppID / AppSecret
     要等 ticket 到了才验得出，而那时 `/setup` 已 404。恢复流程见下面第 6 节。
2. **在 Java 侧打开回调转发**：`/web/etc/wxcms/env.xml` 填 `wx-isv-forward-url`
   （`WxIsvCallbackForwarder`，空值即关闭，是默认状态）。
   - 地址是 `https://<本服务域名>/wx/isv/callback`，**没有 `.do` 后缀**（那是 Java 老服务的
     Spring 遗留）。配错就是一条 ticket 也收不到，而 `/wx` 恒返 `success` 不会给你任何报错。
   - **这一步不能省**：开放平台后台的授权事件接收 URL 此刻还指着 Java，本服务唯一的
     ticket 来源就是这条转发。没有 ticket，后面每一步都是 1001。
   - 确认方式：管理端「平台 → 服务商状态」页的 `ticket_received_at` 出现时间（最长等 10 分钟），
     或直接看 `/inner/component-access-token` 从 `1001` 变 `0`。
3. `./bin/admin-cli import-legacy --schema <老库> --dry-run` 核对数量
   → 去掉 `--dry-run` 正式导入。
   两趟：**凭据**（`refresh_token`，不可再生，必须从老库拿）与**账号信息**
   （昵称/头像/类型/主体/授权状态，管理端左栏靠它才有东西看）。分别报计数。
   **权限集不在其中**——老库那张表没有 appid 列，关联不可靠，留给走微信的补拉
4. `./bin/admin-cli sync-authorizers` 对账，**期望「需要商户重新授权」为 0**
   （若不为 0，说明老库里确实缺那些商户的凭据，此时才是真的要重授）。
   **这条命令是只读的**；若「可后续补拉账号信息」不为 0，去管理端「平台 → 对账」页点一次
   **「对账并补齐」**——那条入口会走微信把账号信息与权限集拉成最新
5. **逐台**绕开负载均衡直接打一次 `/inner`（如 `curl http://<该机IP>:<port>/inner/component-access-token`），
   确认每一台都从 `code:1005` 变成 `1001`/`0`。
   **这一步不能省、也不能只打一次 VIP**：多实例下只有实例 A 在同进程完成了装配，
   B/C 要靠自己的第一个 `/inner` 或管理端请求触发读库自愈；而第 6 步之前 Java 侧还没
   打开开关，**根本没有 `/inner` 流量替你触发**。详见「上线须知」第 7 条。
6. **最后**才在 Java 侧打开 `use-wx-component`

> **`.env` 由 `config.Load()` 自己加载**（2026-08-16 起），所以在哪个目录敲命令都一样：
> 它按 `ENV_FILE` → 可执行文件上一级目录（部署布局 `$APP_DIR/bin/admin-cli` + `$APP_DIR/.env`）
> → 当前目录的顺序找，**已存在的环境变量优先**，文件只补缺的。
> 在此之前 `.env` 只被 `server.sh` source，直接跑 `./bin/admin-cli` 会报
> `config.Load: 环境变量 CONFIG_ENCRYPTION_KEY 必填但为空`，而 `.env` 就躺在旁边。
>
> `admin-cli` 的服务商凭据也从 `system_config` 读，所以第 3、4 步**必须在 `/setup` 完成之后**——
> 未初始化时两个子命令都会直接退出并提示先走 `/setup`。
>
> `import-legacy` 的老库连接**复用本服务的 `DB_HOST/PORT/USER/PASSWORD`，只换 schema**，
> 所以老库必须与本服务库在同一 MySQL 实例上，且该账号对老库有 SELECT 权限。
>
> 导入命令**默认跳过本地已有的 refresh_token、可安全重跑**；只有 `--force` 才覆盖。
> 切换后本服务已在轮换凭据，无条件覆盖会把全量商户的 refresh_token 打回老库陈旧值。

### 5. 是否推送到远端

S0–S3 那批已推送；**管理端计划 A 这一轮的提交只在本地**（子模块 20 个 commit，父仓含指针）。
按仓库规矩「子模块推则指针推、不推则指针不推」，两边保持一致。要推请明示。

---

## 二、需要你动手 / 提供

| 事项 | 为什么 | 不做的后果 |
|------|--------|-----------|
| **Java 侧透传 `msg_signature`** | 见上文 1 | S0 上线即失效 |
| **MySQL / Redis** | 开发机没有，端到端验证全部无法进行 | 见「已知缺口」的优先验证清单 |
| **微信服务商凭据** | 无法做真实链路验证 | 同上 |
| **老库连接信息** | 存量 `refresh_token` 导入需要读老库 | 不导入则存量商户全部要重新授权 |

---

## 三、已完成

### S0（骨架 + 回调接收 + ticket 落库）— 13 个任务

config / cache（Local+Redis+启动期 Ping 探测）/ idgen / database / httpx 双信封 / 中间件 / 优雅关闭；
`wxcrypto` 签名与 AES 加解密；回调管线（验签→解密→AppId 校验→两道幂等→落库→路由→恒返 `success`）；
`component_secret`、`callback_event` 两张表。

### S1+S2（令牌签发与存量接管）— 8 个任务

`pkg/wxopen` 客户端分层；`internal/token` 共享刷新状态机（提前刷新 + 单飞 + 不阻塞，可注入时钟）；
component 与 authorizer 两条令牌链路；两个 `/inner` 接口；`authorizer_token` 表；`admin-cli import-legacy`。

### S3（授权链路 + code2session）— 8 个任务

- `authorizer` 账号表 + 六个窄方法仓储
- `pkg/wxopen` 授权链路四接口（预授权码 / 换授权 / 账号详情 / 列表）+ `code2session`
- `internal/authflow` 新域：授权页链接构建、授权码换信息落库、三个授权事件处理器
- 四个新 `/inner` 接口：`auth-url` / `auth-callback` / `authorizer` / `code2session`
- `admin-cli sync-authorizers` 对账

**补上了老服务的一个真实盲区**：老服务把 `authorized` 与 `updateauthorized` 丢进 else 分支
只打一行日志就丢弃，导致**授权方在微信侧变更权限集时老服务完全感知不到**。现在两者共用同一处理器接进管线。

### 管理端计划 A（服务端侧）— 13 个任务 + 整支最终修复

**最大的一处行为变更：服务商四件套出环境变量、入库。** 换凭据不再需要登服务器改 `.env` 并重启，
改为首次启动走 `/setup` 向导填写，三项密钥 AES-256-GCM 加密存进单行表 `system_config`，
主密钥来自新环境变量 `CONFIG_ENCRYPTION_KEY`。

- `internal/bootstrap` 运行时装配容器：进程可在**未初始化**状态下正常监听端口，
  `/setup` 完成后就地装配、无需重启；多实例下其它实例靠读库自愈（singleflight 保护）
- `admin_user` 表（bcrypt cost 12）+ `internal/adminsession` 会话（缓存存储 + HttpOnly/Secure/SameSite=Strict Cookie）
- `/api/admin/v1` 共 13 个端点：setup 3 个、auth 3 个、authorizers 3 个、platform 4 个（含回调流水查询与重放）
- `/inner` 新增错误码 **1005 系统未初始化**，由 `middleware.RequireInitialized` 就绪门统一短路
- `/wx` 回调路径去掉 Spring 遗留的 `.do` 后缀；管线改为请求时惰性解析，未初始化时记 Error 并**照常回明文 `success`**
- `router.Deps` 从 7 个字段缩成 4 个（`Registry` 已收成窄接口，装配接线本身可测）；
  `admin-cli` 的服务商凭据也改从库取

**整支最终评审后的修复**（7 条，明细见下一节）：`/inner` 就绪门分流服务端故障→1003 +
日志；未初始化时 `/api/admin/v1` 其余端点返 **403**（前端据此跳 setup）；初始化落库改
**insert-only**（跨实例由唯一键裁决）；`Complete` 顺序改为**校验凭据在建管理员之前**；
密码长度上下限（6–72 **字节**）都回 400；`router` 依赖收成接口并补齐装配接线的用例。

**上线前必读**：`CONFIG_ENCRYPTION_KEY` 与 `/setup` 的操作要求见上文「一、4 上线顺序」的第 0、1 步。
**存量环境原地升级另见第六节**，那里有四条不做就会踩的坑。

### 管理端计划 B（前端骨架与只读工作台）

全新 `wx-component-pro-admin`：Node 20 · React 19 · TS · Vite 7 · Tailwind 4 · shadcn/ui（源码在仓内）·
TanStack Query · React Router · Vitest。与 Go 服务**同源**部署，会话是 `HttpOnly`+`Secure` Cookie，
前端不持有任何令牌。

- `src/lib/api.ts` 是**唯一**碰 `fetch` 的地方（ESLint 拦裸 `fetch`）：解信封、401 跳登录、
  **403 跳初始化向导**（未初始化时库里没有管理员账号，跳登录页是死路）
- 初始化三步向导（含按当前 origin 拼出的两个回调地址）、登录、服务商状态、回调流水
- 深色优先的设计令牌，状态语义色只有四种

### 管理端计划 C（代小程序发布全流程，前后端）

**发版脱离微信开发者工具与 `admin-cli`**：模板库取模板 → 上传体验版 → 提审 →
收审核回调 → 发布 → 必要时回退，全在界面里走完。能力清单 §1.4 全部完成。

- 服务端：`internal/mpdev`（业务）+ `internal/mpversion`（`mp_version` 表）+
  `internal/reconcile`（对账逻辑抽出，`admin-cli` 与管理端共用）+
  `pkg/wxopen/wxa*.go`（18 个微信接口）
- **回调管线新增第二个命名空间**：代码审核结果走 `MsgType=event` + `Event`，不是 `InfoType`；
  授权方事件的 appid 由管线从 URL 补进报文（体里根本没有）
- `/api/admin/v1` 新增 21 个端点；`/inner` 新增 2 个（手机号、加密密钥，给下游业务服务）
- 前端六个新页面；三槽位可用操作矩阵抽成纯函数并单测（设计 §13 点名要求）

**审核状态不轮询**：`weapp_audit_success` / `weapp_audit_fail` 是推送事件，收到即更新。
回调丢失时用「版本与发布」页的「与微信校准」补救 —— 它只能权威校准审核槽位，
微信没有「当前线上版本是什么」的查询接口。

---

## 四、评审抓到的真问题（都已修复）

### S0–S2 阶段（12 条，详见上一版记录）

`Incr` 抹掉 TTL / `AccessLog` 在 panic 路径丢日志 / `truncate` 按字节切中文 /
Redis 配错时服务表现完全健康 / 授权事件幂等键退化 / `Invalidate` 只删缓存不管持久化 /
「不阻塞」测试证明不了不阻塞 / `UpsertToken` 全覆盖形态（两次发作，已删除）/
**`component_access_token` 随任何网络失败进日志** / `import-legacy` 无条件覆盖 refresh_token /
`expires_in <= 0` 退化成每请求取号。

### S3 阶段（6 条）

| # | 问题 | 为什么危险 |
|---|------|-----------|
| 1 | **`sync-authorizers` 用错了表** | 见下方专条——这是本轮最重要的一条 |
| 2 | 存量商户取消授权时事件**必然**失败 | `SetAuthStatus` 先查 `authorizer` 行，而存量账号只有 `authorizer_token` 行 → 报 `ErrNotFound` → 事件标 failed → 结合"失败即终态"，**"已取消"这个事实永远无处存放**，令牌服务还会继续拿失效凭据每 2 小时打一次微信。对全部存量账号 100% 必然发生 |
| 3 | 重新授权后 `auth_status` 永远停在 0 | `SetAuthStatus(Authorized,…)` 全仓无生产调用方，`/inner/authorizer` 会对一个完全正常的授权方返回"已取消" |
| 4 | S3 三处微信调用无 40001 自愈 | 自愈机制**已存在却从未接线**。迁移窗口期 Java 侧换发 `component_access_token` 会让本服务缓存里的立刻作废，这段窗口里到达的 `authorized` 事件 → 该次授权的 refresh_token 永久丢失 |
| 5 | 修复 agent 写了个**永不执行**的测试 | 它把测试放在 `//go:build integration` 后面，该标签下的测试在 `go test ./...` 里不执行——当时整个 `internal/authorizer` 包是 `[no test files]`，它报告的"测试通过"是真的，因为那个测试压根没跑 |
| 6 | `QueryAuth` 的请求体字段名无任何断言 | 字段名拼错 = 微信拒绝 = **每一次授权都换不到 refresh_token**，而当时的测试结构永远发现不了（httptest 服务端不看请求内容） |

### 专条：第 1 条差点让全量商户重新授权一遍

> **[后续变化]** 2026-08-16 起 `import-legacy` 两张表都导，下面描述的那个「迁移后
> `authorizer` 表一行都没有」的具体触发条件已不复存在。但**判据本身没变、也不该变**：
> 账号信息可再生、凭据不可再生，两张表随时可能不同步（老库缺账号信息行、更早版本的导入等）。
> 以下保留当时的记录。

`sync-authorizers` 判"本地有没有这个授权方"时查的是 `authorizer`（**账号信息**表），
但存量迁移 `import-legacy` 只写 `authorizer_token`（**凭据**表）。

所以按上面规定的上线顺序跑完 `import-legacy` 之后，`authorizer` 表**一行都没有**，
此时跑对账会输出「以下商户需要重新授权」并列出**全部存量商户**。
运维照单执行，就是让全量商户重授一遍——**恰好是 import-legacy、窄方法仓储、落库顺序、
幂等键设计这一整套工程投入试图避免的那唯一结局**。
而这条命令的定位让它格外危险：它的全部价值就是"告诉你哪些账号没救了"，运维没有第二个信息源去质疑它。

**根因是我写实施计划时把判据写错了表**——设计文档 §8 明明白白写着
「缺 `authorizer_token` 行的账号即需重新授权」，计划却写成了查 `authorizer`。以设计文档为准，已修正：

- 判据改为 `ListAppIDsWithRefreshToken`（`authorizer_token.refresh_token <> ''`）
- 「有凭据但缺账号信息」单列成第三类，文案写死 **`[可后续补拉账号信息] … 凭据完好，无需商户重新授权`**

**这条是逐任务评审结构上抓不到的**——它需要同时知道"对账查哪张表"和"存量导入写哪张表"，
而这两件事分属 Plan 2 和 Plan 3 的不同任务。整支最终评审的价值就在这里。

---

### 管理端计划 A 整支最终评审（7 条，都已修复）

| # | 问题 | 为什么危险 |
|---|------|-----------|
| 1 | **`/inner` 就绪门把服务端故障说成 1005 且不记日志** | `Ready` 除 `ErrNotInitialized` 外还会返回读库失败、主密钥解不开密文导致的装配失败。多实例里某台 `CONFIG_ENCRYPTION_KEY` 配错，它对 Java 侧**永远**回「系统尚未初始化」而服务端零日志——运维去查 `system_config` 发现是好的，病根永远查不出来。现在非哨兵回 1003 + Error 日志 |
| 2 | **未初始化时管理端返 401 而非 403** | 那个状态下库里根本没有管理员账号，401 会把人送去一个永远登不进去的登录页；而 403 是前端唯一能据以跳 setup 向导的信号（设计 §5.1/§11）。就绪门必须排在会话门**前面**，否则 401 先出，403 永远轮不到 |
| 3 | **初始化落库是覆盖写 + 非原子守卫** | 两个实例并发走完向导会交错成「库里存 B、某实例内存跑 A」，且装配后永不自愈，只有重启能修。改成 insert-only：撞 `uk_system_config_singleton` 即返回「已初始化」，**不回查转 UPDATE**。谁先初始化只能由数据库唯一键裁决 |
| 4 | **`router.Deps.Registry` 是具体类型，装配接线完全测不到** | `bootstrap.New` 建的仓储持有 `*sql.DB`，测试一调就 panic，于是 `router_test` 只能传全 nil 依赖验 `/health`——「就绪门有没有挂在 `/inner` 上」「`/wx` 两条路由有没有注册」「resolver 是不是 `Registry.Pipeline`」**一条用例都没有**。收成窄接口后补齐，并对就绪门做了变异验证 |
| 5 | **凭据填错会留下清不掉的管理员账号** | 原顺序是「建管理员 → 校验凭据」，填错时账号已经落库；换个用户名重试就再留一个，而 `admin_user` 既无「只允许一行」约束也无删除端点。改成校验在前 |
| 6 | **超过 72 字节的密码报错指向服务商凭据** | bcrypt 的硬上限，错误经包装落进 default 分支变成 500「请检查服务商凭据是否正确」。而长度数的是**字节**：25 个汉字就会撞上限，中文口令是现实选择。现在有独立哨兵，回 400 且文案指向密码 |
| 7 | **`admin-cli` 吞掉 `ErrNotInitialized` 哨兵** | `fmt.Errorf` 既无格式动词也没 `%w`，哨兵整个丢失 |

**另外删掉了 `adminuser.Count`**：死代码，注释却断言「setup 用它判断是否已建管理员」——
一句没人在守的不变量比没有注释更坏。没改成「真的用它拒绝建第二个账号」，
是因为 `Count` 是非原子读，两个并发 `Complete` 都能读到 0 各建一个，
那正是第 3 条从 `system_config` 上拆掉的写法，不该在隔壁重造一个（见「已知缺口」）。

---

## 五、已知缺口与有环境后的优先验证清单

开发机无 MySQL / Redis / 微信凭据，且项目规则禁止引入 mock 框架，部分代码**未经执行进入仓库**。

**本轮有一项能力解锁**：为了测到"缺账号信息行时补建"这条分支，写了个 stdlib 的最小假驱动
（约 60 行，`database/sql/driver`，无新依赖），把"repository 到底发了哪条 SQL、带了哪些参数"
变成可断言的事实。在此之前 repository 层在无真库环境下完全无法测试。

### 有环境后按此顺序验证（整支最终评审给出，按不可逆程度排序）

| # | 验证什么 | 为什么排这个位置 |
|---|---------|----------------|
| 1 | **`authorized` 推送报文的 XML 字段映射** | 全仓没有任何用例喂过真实授权事件报文。`AuthorizationCode` 的 XML 元素名错一个字母 → 该字段恒空 → **每一次新授权都拿不到 refresh_token 且不可重来**。验证成本极低：从 `callback_event.payload` 捞一条真实事件跑一遍（那里有全量明文，正是为此保留的） |
| 2 | **`api_query_auth` 的请求体字段名** | 后果同级（不可逆）。已补断言，但真环境第一次授权才能最终确认 |
| 3 | **`sync-authorizers` 的对账口径** | 顺序：import-legacy → sync-authorizers → **期望「需要商户重新授权」为 0** |
| 4 | **存量授权方的 `unauthorized` 事件** | 拿一个存量 appid 在微信侧取消授权，看 `callback_event` 状态与 `authorizer` 表是否补建了行 |
| 5 | **`GetAuthorizerInfo` 的 `AccountType` 推断** | 判据是 `MiniProgramInfo` 键在不在。若微信对公众号返回空对象而非省略，**所有公众号会被记成小程序**。可修复（`raw_info` 留了全量原文能回填），故排第 5 |
| 6 | **`/inner/code2session` 端到端** | `bootstrap.Code2Session`（原 `main.go` 的 `wxSessionProvider`）零测试覆盖；`jscode2session` 是本包唯一走 GET、唯一需要 `component_appid` 的接口，少一个参数微信直接返 40013/48001 |
| 7 | **`authorizer` 表的首次真实写入** | 两个 JSON 列、全新的 idgen 序列，整张表在真库里从未插过一行。**注意 `SaveProfile` 失败只 Warn，不会有人被报警叫醒**——第一次授权后要主动 `SELECT COUNT(*) FROM authorizer` 确认 |
| 8 | **同一个 `auth_code` 的双路径消费** | 授权推送事件与 `/inner/auth-callback` 会拿**同一个 auth_code** 各调一次 `api_query_auth`（老服务只走 redirect 一路，事件被丢弃）。需实测微信是否允许二次调用。凭据不会丢（先到的那路已落库），但会持续误导排障 |

### 计划 B / C 的验证清单（同样没有真环境跑过）

| # | 验证什么 | 为什么要专门验 |
|---|---------|--------------|
| 1 | **草稿箱与模板列表的 HTTP 方法** | 能力清单记的是 POST，实现按微信现行文档用了 GET。不通就把 `pkg/wxopen/wxatemplate.go` 里那两个改回 POST —— 一行的事，但不验就不知道 |
| 2 | **`weapp_audit_success` / `fail` 报文的 XML 字段名** | 与上面第 1 条同性质的风险：`SuccTime`/`FailTime`/`Reason`/`ScreenShot` 拼错则字段恒空。审核结果丢一次不致命（有「与微信校准」兜底），但界面会显示成空白 |
| 3 | **一次完整发版** | commit → 二维码扫得开 → 提审 → 收到审核回调 → `mp_version.stage` 变成 `audit_ok` → 发布 → 线上版槽位更新 |
| 4 | **`mp_version` 表的首次真实写入** | 全新表 + 全新 idgen 序列，真库里从未插过一行 |
| 5 | **管理端必须走 HTTPS** | 会话 Cookie 带 `Secure`。纯 HTTP 下浏览器不存这个 Cookie，表现为「登录看着成功、下一个请求就 401」。Chrome/Firefox 对 `localhost` 例外，**Safari 不例外** |
| 6 | **Nginx 要把未知路径回落到 `index.html`** | 否则刷新 `/platform/status` 直接 404。配置片段见 `wx-component-pro-admin/README.md` |
| 7 | **`/wxa/get_qrcode` 的响应形态** | 成功是图片二进制、失败是 JSON —— 已按这个假设实现（先探 Content-Type）。真机确认一次 |

### 其它已登记、不阻塞

- `internal/config/logger.go` 零测试覆盖，而它承载「`LOG_FILE` 不可写时告警回退 stdout，绝不静默无日志」这条要求
- `storeInvalidated` 是进程内标志，多实例下失效不完整；S5 接上 facade 时需改成 Redis 墓碑值方案
- `pkg/wxopen/api.go` 的 `ComponentAPI` facade 是死代码，**且把 token 放在 `access_token` 查询键上**
  （服务商接口要的是 `component_access_token`），不能直接复用。S4 开工时决定收敛方式
- **`admin_user` 没有「只允许一行」的 DB 约束**（`system_config` 有 `singleton` 列 + 唯一键，
  它没有）。设计 §5.3 写的是「一个管理员账号，就一个」，但真正守着这条的只有
  `setup.Complete` 的顺序（校验凭据在建账号之前）与 insert-only 的初始化写入。
  残留窗口：校验通过、账号建好、写 `system_config` 因数据库故障失败，此时换个用户名重试
  会多留一个账号，而没有删除端点能清掉它。
  彻底钉死需要给 `admin_user` 也加 `singleton` 列 + 唯一键（DDL 改动 + 一处 upsert 语义调整），
  **本轮范围外，留待计划 B 做「改凭据/改密码」端点时一并处理**。
  临时清理办法：`DELETE FROM admin_user WHERE username <> '<你在用的>';`
- **`admin-cli` 没有「重置初始化」子命令**。凭据填错的恢复要人工 `DELETE FROM system_config`
  再逐台重启（见第六节 6.5）。做成子命令能少一次手写 SQL 的机会，但「必须重启每一个实例」
  这一步 CLI 也代劳不了，所以本轮没做

---

## 六、存量环境升级（**已经跑着老版本的库/机器**）

前面第一节讲的是**全新部署**。已有 `wx_component_pro` 库、已在跑本服务旧版本的环境，
原地升级要多做四件事，**每一件漏了都会让服务起来但不工作**。

### 6.1 DDL 只能截取执行，不能整份跑

`sqls/develop/develop.sql` 是**开发期全量累积脚本**，里面全是裸 `CREATE TABLE`
（**没有 `IF NOT EXISTS`**）。存量库整份执行会在第一张已存在的表（`component_secret`）
处直接中止，后面的新表一张也建不出来。

`sqls/release/` 目前只有 `.gitkeep`，**没有版本化的 delta 脚本可 diff** ——
所以本轮只能人工截取。本轮新增的是文件末尾两段：

```
CREATE TABLE system_config ( ... );
CREATE TABLE admin_user   ( ... );
```

把这两段单独取出来执行。执行后确认：

```sql
SHOW TABLES LIKE 'system_config';   -- 应有 1 行
SHOW TABLES LIKE 'admin_user';      -- 应有 1 行
SELECT COUNT(*) FROM system_config; -- 应为 0（还没走 /setup）
```

> **2026-09-13 起已改善**：首次归档已完成，截至该日的整份 schema 冻结进
> `sqls/release/v0.0.10.sql`，`sqls/develop/develop.sql` 此后只放**上次归档之后**新增的 DDL。
> 所以存量升级现在就是「跑 `develop.sql` 整份」，不必再从累积脚本里挑。
> 下一轮归档用 `/sql-archive`。

### 6.2 `CONFIG_ENCRYPTION_KEY` 是**两个二进制**的硬启动依赖

`server` 与 `admin-cli` 都在启动时 `secretbox.New(cfg.Security.EncryptionKey)`，
缺失或格式不对（不是 64 字符 hex）**两个都直接起不来**。
存量部署原地升级时忘了往 `.env` 里加，表现是升级后服务根本拉不起来。

- 生成：`openssl rand -hex 32`
- **同一套部署的所有实例必须同值**（密文在共享的 `system_config` 表里）
- 它是机器级密钥：只进各机 `.env`（gitignored），不进仓库、不进任何入库文档

### 6.3 **最要紧的一条**：老的 `COMPONENT_*` 环境变量现在被静默忽略

`COMPONENT_APPID` / `COMPONENT_APP_SECRET` / `COMPONENT_TOKEN` /
`COMPONENT_ENCODING_AES_KEY` 四个变量**已从 `config.Load()` 删除**。
留在 `.env` 里既不会被读取，**也不会报任何错**。

于是「存量库 + 新表建好 + 没走 `/setup`」这个组合是：

- 服务**正常启动、正常监听端口**（未初始化不是启动失败，是刻意的设计）
- 所有 `/inner/*` 返回 **1005**，Java 侧全线报错
- `/wx/*` 仍回明文 `success`，但**回调全部被丢弃**（没有 EncodingAESKey，解都解不开），
  只在日志里留 Error —— 微信侧看不出任何异常，不会重推
- 日志里有 `INITIAL SETUP TOKEN: <token>`

**看到 1005 就是这一条**，去走 `/setup` 把四件套重新填一遍（值与原 `.env` 里的相同）。

### 6.4 升级步骤（按序）

1. 备份库
2. 停服务（或逐台滚动，但**每台都要做完第 3 步再起**）
3. 每台机 `.env` 加 `CONFIG_ENCRYPTION_KEY`（同值）与 `SETUP_TOKEN_FILE`（绝对路径）
4. 执行 6.1 截取出来的两段 DDL（只需在库上执行一次）
5. 启动服务 → `grep 'INITIAL SETUP TOKEN'` 取 token → 走 `/setup` 填四件套
6. **逐台**绕开负载均衡直接打 `/inner` 确认从 1005 变 1001/0（见第一节第 5 步）
7. 老 `.env` 里的四个 `COMPONENT_*` 可以删掉了（留着也无害，只是纯误导）

### 6.5 凭据填错 / 主密钥丢失的恢复流程

向导阶段的校验只证明 `EncodingAESKey` 是 43 位且可 base64 解码。
**AppID / AppSecret 在向导阶段无法校验**——校验需要 `component_access_token`，
它需要 ticket，最长 10 分钟后才到。等发现填错，`/setup/*` 已经 404，
而本轮**没有改凭据的端点**（计划 B 补）。

恢复步骤，**四步缺一不可**：

1. `DELETE FROM system_config;` —— `admin_user` **保留**，管理员账号不必重建
2. **重启每一个实例**。`bootstrap.Registry.cur` 是进程内的 `atomic.Pointer`，
   一旦装配就永不清空：没重启的实例会继续用**旧凭据**跑，且它的 `/setup` 仍是 404。
   **这一步最容易漏，漏了表现为「改完还是老样子」，而且只有部分机器不对，更难查**
3. 新的初始 token 出现在**抢到 `SetNX` 的那台**的日志里 —— 未必还是上次那台
4. 重走向导。**用同一个用户名**，密码会被覆盖；用别的用户名会多留一个删不掉的账号
   （`admin_user` 没有删除端点）

**主密钥（`CONFIG_ENCRYPTION_KEY`）配错与丢失是两回事**：

- **配错**（比如某台机抄错了）：那台**启动失败**，日志
  `setup.Prepare 装配已初始化的系统失败（主密钥是否变更？）`。
  这时该做的是**把主密钥改回来**，不是清表——清表会把好好的配置毁掉
- **真丢了**（所有副本都没了）：密文永久不可解，只能走上面的四步重填

---

## 七、上线须知（行为变更与运维提示）

这几条不需要改代码，但**不知道就会在上线时踩到**：

| # | 变更 | 影响 |
|---|------|------|
| 1 | **日志键 `kind` 改成 `info_type`** | 授权事件处理器的日志键原来是 `kind`，现与管线的 `info_type` 对齐（否则按 `info_type=authorized` 捞日志会漏掉半条链路）。**线上若有按 `kind` 捞日志的看板或告警，需同步改** |
| 2 | **存量已取消账号的 `/inner/authorizer` 从 1002 变成 `code:0` + 空账号信息** | 取消授权事件现在会为缺行的存量账号补建一条只有状态的最小行（否则"已取消"这个事实无处存放）。该行 `nick_name=""`、`account_type=0`，但带 `auth_status:0` 与 `unauthorized_at`——信息量比 1002 更大更真实。**下游若只看 `code` 不看 `auth_status`，会展示一条空白商户** |
| 3 | **`authorized_at` 语义已漂移** | `updateauthorized`（权限集变更）现在也会刷新它，所以该列含义是「**最近一次**授权成功时刻」而非「首次授权时刻」。它经 `/inner/authorizer` 暴露给下游 |
| 4 | ~~**迁移后第一次跑 `sync-authorizers`，第三类会打印全量商户 appid**~~ **[已解决]** | 原因是 `import-legacy` 当时只导凭据、`authorizer` 表迁移后是空的，于是 `[可后续补拉账号信息]` 必然等于全量商户数。**2026-08-16 起 `import-legacy` 同时导账号信息**（老库 `wx_authorizer_info`），这一类正常情况下应为空。若仍有输出，说明那些 appid 在老库账号信息表里也没有，去管理端「对账」页点一次「对账并补齐」即可——**仍然无需商户操作** |
| 5 | **另有三处微信调用没有 40001 自愈** | `authorizer/tokenservice.go`、`bootstrap.Code2Session`、`sync-authorizers`。它们**不会丢不可再生凭据**（授权方令牌下轮重来、code2session 由调用方重试、CLI 重跑即可），所以没纳入本轮修复；但迁移窗口期这三条也会失败最长约 2 小时 |
| 6 | **回调路径去掉了 `.do` 后缀** | 现在是 `/wx/isv/callback` 与 `/wx/isv/app/{appid}/callback`（`.do` 是 Java 老服务的 Spring 遗留）。**Java 侧转发目标、以及将来开放平台后台填的回调 URL，都要按新路径配**——配错就是收不到任何推送，而 `/wx` 恒返 `success` 不会给你任何报错 |
| 7 | **多实例下 `/wx` 的回调丢弃窗口 —— 上线时必须逐台手工触发装配** | `/wx` 只读内存里的管线、**不读库自愈**（`/inner` 与 `/api/admin/v1` 的就绪门才会）。实例 A 完成 `/setup` 后，实例 B 在收到第一个 `/inner`／管理端请求之前会静默丢弃打到自己身上的授权回调。ticket 每 10 分钟一推可自然补齐，**授权事件不会**。<br>**[已修正] 原文写「窗口有界（Java 侧一直在打 `/inner`）」，这条论证站不住**：上线顺序（§一.4）里 `use-wx-component` 是**第 6 步、最后**才打开的，步骤 1–5 期间**根本没有 `/inner` 流量**，滞后实例会一直不装配。<br>**所以上线时必须逐台绕开负载均衡直接打一次 `/inner`，确认每台都从 1005 变成 1001/0**（§一.4 第 5 步）。单实例部署无此问题 |
| 8 | **`GET /platform/status` 的 `initialized` 现在会自愈了** | **[已修正] 原文说它是「唯一不会自愈的端点」，那是加就绪门之前的事**。`/api/admin/v1` 的 auth 分组现在前置了一道走 `Registry.Ready()`（读库自愈）的就绪门，请求进到 `platformStatus` 之前装配已经完成，所以它不会再报出「本机还没装配」这种假阴性。<br>代价是**未初始化时整组返 403**（不是 401，见第 10 条）。handler 内部仍用无副作用的 `Initialized()` 取值，那是刻意的：门已经保证过就绪，值不必再触发一次读库 |
| 9 | **初始 setup token 重启不轮换** | 摘要写缓存用的是 `SetNX` + 30 天 TTL：重启时新 token 生成后会被丢弃，日志打「已由其它实例生成」，**旧摘要继续有效最长 30 天**。这是为多实例正确性做的取舍——日志里那个 token 必须能解锁**任一**实例，否则运维拿 A 机日志里的 token 去打负载均衡会随机落到 B 机而解锁失败。<br>**轮换方式：`redis-cli DEL wxc:setup:token` 后重启**。<br>**[重要] token 若曾外泄**（日志被采集系统抓走、贴进工单、截图发群），**重启是空操作**，必须走上面那条 `DEL`。设计文档 §5.2 原写的是「每次以未初始化状态启动都重新生成，旧值立即作废」，与实现不符，已按实现修订 |
| 10 | **未初始化时 `/api/admin/v1` 其余端点返 403，不是 401** | 未初始化时库里没有管理员账号，回 401 会让前端跳去一个永远登不进去的登录页。现在 auth 分组在会话门**之前**有一道就绪门：未初始化 403（msg 提示先完成初始化），就绪检查本身失败（读库失败、主密钥解不开密文）回 500 并记日志。`/setup/*` 与 `/auth/login` 不受此门影响。<br>**前端契约**：401 跳登录、403 跳 setup 向导 |
| 11 | **管理员密码长度是 6–72 字节，不是「位」** | UTF-8 下一个汉字 3 字节：2 个汉字（6 字节）刚好达标，25 个汉字（75 字节）会超上限。下限 6 只是防手滑兜底，上限 72 是 bcrypt 的硬约束。超限现在回 400 且文案指向密码——修复前它会落进 500「初始化失败，请检查服务商凭据是否正确」，把人指到完全无关的地方 |
| 13 | **[重要] `/wx` 不再恒返 `success` —— 处理器失败时微信会真的重推** | 2026-08-17 的行为变更，**部署即生效**（微信已直推，不需要任何 URL 切换）。上线那一刻起任何 handler 失败都会让微信重推：<br>· `component_verify_ticket` —— 无害（10 分钟一推本就会补）<br>· `authorized` / `updateauthorized` / `unauthorized` —— **正是要修的**（见 §一.2）<br>· `weapp_audit_*` —— 有益（审核结果不再一次失败就永久丢）<br>· 授权方业务消息 —— **正是事件下推的目的**<br>四类都符合预期。**副作用**：`callback_event` 里同一条消息可能出现 `received → failed → received` 的状态往复（那是 `ModeReclaimed` 复用原行，**不会**多一行流水）；按「status=failed 出现次数」做的告警会变敏感 |
| 14 | **新增 `process_status = 3`（跳过）** | 语义「已落库，**明确决定不处理**」：未注册的回调类型、该授权方未配下推地址、下推已停用。以前这些行永远停在 `0 received`，与「刚收到还没处理完」混在一起筛不出来。<br>**`process_error` 在 status=3 时存的不是错误，是决策理由** —— 按 `process_error != ''` 判失败的看板要改成看 `process_status`。<br>`GET /platform/callback-events?status=` 的校验从 `0/1/2` 放宽到 `0..3`（放宽，向后兼容） |
| 12 | **`/inner` 就绪检查失败但不是「未初始化」时返 1003，不再是 1005** | 读库失败、主密钥解不开密文导致的装配失败，以前一律被说成 1005「系统尚未初始化」且**不记日志**。多实例里某台主密钥配错，它对 Java 侧永远回「未初始化」而服务端零线索。现在只有 `ErrNotInitialized` 才回 1005，其余回 1003 并记 Error 日志（含 `request_id`）。**Java 侧若有按 1005 分支的处理，注意这类故障现在走 1003** |

---

## 七之二、事件下推上线后建议配的告警

设计 §9.3。三条都是「查一条 SQL」级别，没有指标体系也能配：

```sql
-- 1) 下游不可用：授权方来源的失败持续出现（现在意味着微信重推三次都没成）
SELECT authorizer_appid, COUNT(*), MAX(received_at)
FROM callback_event
WHERE source = 2 AND process_status = 2 AND received_at > NOW() - INTERVAL 10 MINUTE
GROUP BY authorizer_appid;

-- 2) 有商户漏配下推地址：严格逐授权方配的代价就靠这条兜住
SELECT authorizer_appid, COUNT(*), MAX(received_at)
FROM callback_event
WHERE process_status = 3 AND process_error LIKE '%未配置事件下推地址%'
GROUP BY authorizer_appid;

-- 3) 残行：某实例崩了留下的 received（InsertOrReclaim 对 received 一律跳过，
--    所以这类只能靠回放补，不会被重推自动救回来）
SELECT id, authorizer_appid, info_type, received_at
FROM callback_event
WHERE process_status = 0 AND received_at < NOW() - INTERVAL 5 MINUTE;
```

第 2 条的补救路径：管理端账号区「事件下推」页配好地址 → 回「回调流水」页筛
`status=跳过` + 该 appid → 逐条回放。**业务消息没有授权码那种 10 分钟时效，回放随时可用**，
所以微信已直推期间攒下的那批落进「未注册/未配置」分支的消息可以直接补投。

第 3 条的补救路径同上（回放）。它与第 1 条要分开看：`failed` 是「试过且失败」，
`received` 是「不知道试没试过」。

---

## 八、下一步

| 阶段 | 内容 |
|------|------|
| **管理端计划 B** | 前端工程（`wx-component-pro-admin`）：信息架构、视觉系统、对接 `/api/admin/v1`。同期补服务端的 `GET /platform/auth-url` 与 `POST /platform/reconcile`（后者要把 `admin-cli sync-authorizers` 的逻辑抽成可复用 service） |
| **管理端计划 C** | 小程序版本管理（`mp_version` 表、三槽位状态模型），依赖 S5 |
| ~~**S4**~~ ✅ | 授权方消息通道转发下游 —— 已完成（`internal/dispatch`），见 `capability-inventory.md §1.3` |
| ~~**S5**~~ ✅ | 代小程序开发全流程（提交/审核/发布）—— 已完成，见 `capability-inventory.md §1.4` |
| **S6 剩余一半** | 微信侧回调 URL 已指到本服务 ✅；**Java 侧删转发代码待确认**（属 fast-wx-cms 仓库） |

---

## 附：这一轮的工作方式

S0–S3 的 29 个任务与管理端计划 A 的 13 个任务，全部走同一条流水线：实现 agent → 控制方核对关键点 → 评审 agent（spec 合规 + 代码质量两个结论）
→ 有 Critical/Important 就派修复 → 记进度账本。每个阶段结束做一次整支最终评审（用最强模型）。

**评审真正赚回成本的地方，是"测试看着绿但守不住性质"这一类**——共同点是**断言了结果，
却没断言产生结果的方式**。所以从第二个阶段起，我派发评审时会固定问一句
「这条性质是**如何**被证明的」，而不只是问「有没有测试」。本轮又抓到 3 例，
其中一例是修复 agent 自己写的一个**永不执行的测试**。

**而整支最终评审抓到的那条 Critical，是逐任务评审结构上不可能抓到的**——
它需要同时知道两个分属不同计划的事实。这是"每个任务都通过了"与"整体是对的"之间的差距。

本轮开始要求关键修复必须做**变异验证**（改坏实现，确认测试真的变红，再改回），
四条最终评审 finding 全部按此验证。

进度账本在 `.superpowers/sdd/progress.md`，含每个任务的评审结论、修复过程与裁定理由。
