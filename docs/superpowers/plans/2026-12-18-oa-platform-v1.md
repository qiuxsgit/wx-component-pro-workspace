# 公众号开放平台 v1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans or superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 从微信工作台进入公众号工作台；在首版独立部署组件中签发密钥、兑换网页身份和签名 JS-SDK 页面。

**Architecture:** 独立部署 OA Server、OA Web 与 OA H5；运营端同源复用服务商主机 Cookie，由 OA 向服务商实时验权。授权域同源托管 H5 和 OA 授权路由，OA 向服务商代换码、向微信取 JS-SDK 票据。

**Tech Stack:** Go 1.25.7、Gin、database/sql、MySQL 8、Redis、公共 Go 库；Node 24、pnpm、Vite、TypeScript、React 19、Ant Design 6；H5 用 Vite + 原生 TypeScript。

**Spec:** [协作约定](../../oa-integration.md) · [网页授权与 JS-SDK 协议](../../oa-web-authorization.md)

## Global Constraints

- 在现有 `develop` 工作树开发；不自动提交、推送、部署，不新建分支或工作树。用户授权提交时按子模块与父仓顺序同步指针。
- 保持既有服务商接口和历史公众号内容、菜单、自动回复行为。不部署新网关，不引入独立用户系统。
- 服务间、运营会话、接入方密钥相互隔离。生产 HTTPS；HMAC-SHA256、时间偏差 300 秒、Redis 原子 nonce 去重 601 秒。
- OA 数据库 `wxcp_oa`、Redis `wxcp:oa:`、取号 `wxcp:oa:idseq:`，MySQL 有符号 BIGINT 主键、前端使用字符串。无真实密钥、凭据日志或硬编码 AI 提示词。
- 至少验证纯 Go/Node 测试和构建，另测真实 MySQL/Redis；微信官方环境与模拟分开记录。默认不模拟浏览器交互。

## 本地交付记录

- 已实现任务 1–5 的功能、独立工程和部署配置。真实微信与浏览器交互验收待执行。
- 任务 2–4 的复核新增归属版本守卫：失效归属不能签发/兑换，重新绑定后旧密钥不能恢复，幂等同空间确认不换版本。运营会话成功核验后续期同一 Cookie。
- OAuth 和 JS-SDK 使用模拟微信；额外以 MySQL 8 和 Redis 7 验证凭据存储、身份大小写、UnionID 合并、原子消费和票据并发刷新。OA 前端容器已验证，OA Go 服务使用本地公共模块交叉编译 Linux，干净环境构建依赖公共模块先发布。

## Review Focus

- 微信拒绝可能只有 state：H5 不提交伪造 code，OA 仍验证绑定并返回 `access_denied`（任务 4）。
- 两个标签页并行：使用各自 host-only Cookie，错误浏览器不消耗 state（任务 4）。
- 权限撤销与页面切换：延迟请求不覆盖新账号，403 不跳登录，不重提写请求（任务 2–3）。
- 有效 JS-SDK 缓存不能在解绑后继续授权；原始 URL 编码参与签名（任务 5）。
- 交换失败不能消费别人的码；当次 UnionID 缺失不回填历史值（任务 4）。

---

### Task 1: 三个组件的独立构建与运行入口

**Files:** OA Server `go.mod`、`cmd/server/main.go`、`internal/httpapi/{router.go,router_test.go}`、`Dockerfile`、`.env.example`；OA Web `index.html`、`src/main.tsx`、`src/routes{,.test}.ts`；OA H5 `h5/oauth/callback/index.html`、`src/callback{,.test}.ts`、`src/main.ts`；两个前端的 Vite、TS、ESLint、pnpm、Nginx 与容器配置，各仓 README/CLAUDE。

**Interfaces:** Go `httpapi.New(check func(context.Context) error) *gin.Engine` 提供 `GET /health`；Web `parseRoute(path: string): Target | null` 和 `oaPath(target: Target): string`，`Target={tid:string,appid:string,page:'overview'|'access-keys'|'docs'}`；H5 `readCallback(search: string): Callback | null`，`Callback={state:string,code?:string,appid?:string}`。

- [ ] RED：`TestHealth` 验证就绪为 200、依赖异常为 503、两者均非缓存且不返回底层错误。Web `routes.test.ts` 测试 64 位 ID 无损保留、未知路径不得进入；H5 `callback.test.ts` 测试成功、仅 state 拒绝、重复参数无效。
- [ ] 运行 `go test ./internal/httpapi` 和 `pnpm test`，预期缺相应入口/实现。
- [ ] GREEN：服务只暴露探活，使用 Go HTTP 超时和优雅退出；Web 桌面壳仅展示阶段可用状态，路由静态部署在 `/oa/`；H5 在固定回跳路径提供最小移动页面，无第三方资源。只有任务 4 接通完成接口后才开放授权入口。配置 Nginx 静态及反代占位、禁记授权回跳日志。不得在 `go.mod` 写本地替换。
- [ ] 运行各仓 `git diff --check`、Go `go test ./... && go vet ./... && golangci-lint run`、前端 `pnpm typecheck && pnpm lint && pnpm test && pnpm build`；验证 `dist/h5/oauth/callback/index.html` 存在。暂未接入的接口不得返回模拟成功。

### Task 2: 服务间鉴权、会话和运营入口

**Files:** 服务商 `internal/userapi/{api,scope,auth,oa_integration}.go`、`internal/tenantperm/perm.go`、`cmd/server/tenant_auth.go`、`internal/config/config.go`；OA `internal/provider/{client,model}.go`、`internal/httpapi/operator.go`；工作台 `src/workspace.tsx`、`src/pages/Accounts.tsx`、`src/lib/oaEntry.ts`；OA Web `src/lib/api.ts`、`src/Workbench.tsx`。

**Interfaces:** HMAC POST `/api/v1/internal/oa/{session,account,authorizer-token}`。`session` 接收 `{session,tenant_id,appid}`，返回 `{operator_id,session_max_age,binding,can_manage_keys,accounts:[{appid,name,type}]}`。`account`、`authorizer-token` 接收 `{tenant_id,appid,capability,binding?}`，能力限定 `oauth`、`jssdk`；`account` 返回 `binding` 及服务商 AppID，`authorizer-token` 仅允许 `jssdk` 且须匹配绑定版本，返回 `{access_token}`。OA 运营端 `GET /api/oa/v1/tenants/:tid/authorizers/:appid/context`。两个方向配置独立凭据；本批不转发微信消息，不挂无消费者的入站业务路由。

- [ ] RED：服务商测试 `TestOAIntegrationScope` 覆盖非法签名/重用 nonce/工作空间密钥不能调服务端点/跨租户、非公众号、撤权与缺权限集 4 拒绝；`TestOAOperatorScope` 覆盖失效会话、有权账号过滤与目标密钥权限。前端测试 `/oa-entry` 只接受结构化目标，403 不走登录。
- [ ] 运行服务商 `go test ./internal/userapi ./internal/tenantperm` 和两个前端 `pnpm test`，先见缺失行为，再实现。
- [ ] GREEN：复用服务商会话、归属和角色校验与令牌提供器；仅配置完整入站密钥时挂内部路由。共享 Redis 失败关闭；签名客户端拒绝跟随重定向或记录含敏感值的错误。控制台 `/oa-entry` 从现有登录恢复，重新核验目标才浏览到 `/oa/…`。OA Web 以 `tid+appid` 为读取键，切换取消上一请求，支持返回微信工作台。
- [ ] 重跑测试和质量门控；既有 `/api/v1/integration/authorizer-access-token` 合约测试不变；拒绝操作时不调用令牌服务。

### Task 3: OA AccessKey 创建、列表、吊销和接入文档

**Files:** OA Server `internal/openkey/{model,repository,service,handler,auth}.go`、`sqls/init.sql`、`internal/httpapi/operator.go`；OA Web `src/pages/{AccessKeys,Docs}.tsx`、`src/lib/accessKeys.ts`。

**Interfaces:** `GET/POST /api/oa/v1/tenants/:tid/authorizers/:appid/access-keys`、`POST .../access-keys/:id/revoke`；create 读 `{name,oauth,jssdk,callback_url,allowed_origins,expires_at,client_public_key}`，回 `{id,access_key,server_public_key}`；机器鉴权输出从密钥表读取的 `Key{ID,TenantID,AppID,OAuth,JSSDK,CallbackURL,AllowedOrigins}`，不信任调用方提交的账号。Repository 按 `(tenant_id, appid, id)` 吊销，写入记录操作人。

- [ ] RED：`TestOpenKeyLifecycle` 验证 P-256/HKDF 互通且服务端只回公钥；覆盖能力组合、密文、过期、吊销、跨空间及错 AppID。`TestOpenSignature` 覆盖原始正文、nonce 不重复、坏签名不占 nonce、共享存储错误拒绝。前端验证原账号的延迟结果不覆盖切换后的列表或显示一次性密钥。
- [ ] 运行 `go test ./internal/openkey`、`pnpm test`，预期受保护端点及派生功能缺失。
- [ ] GREEN：校验固定 HTTPS 回调和精确 HTTPS 来源，分别按权限要求；拒绝未登记来源、重复请求字段、用户信息与回调查询、片段。MySQL `oa_access_key` 用公共 idgen 取号、AES-GCM 密文；新密钥不可编辑，配置变化时重建并吊销旧密钥。UI 沿用工作台 P-256/HKDF、序号、居中弹窗、局部错误和一次性明文。文档页面随开放路由启用更新。
- [ ] Go 和 Web 质量门控，带 MySQL、Redis 的集成测试验真实 SQL 和 nonce 原子性。

### Task 4: 微信授权、H5 落地与一次性身份兑换

**Files:** 服务商 `pkg/wxopen/officialoauth.go`、`internal/userapi/oa_integration.go`、`internal/bootstrap/providers.go`；OA `internal/weboauth/{model,service,store,handler,identity}.go`、`sqls/init.sql`；H5 `src/{callback,main}.ts`、`docker/nginx.conf.template`；OA Web `src/pages/Docs.tsx`。

**Interfaces:** `POST /api/v1/internal/oa/oauth-exchange` 接收 `{tenant_id,appid,code,binding}`，只回 `{openid,unionid}`。开放协议按设计路径和 JSON；H5 同源 `POST /oauth/wechat/complete` 接收 `{state,code?,appid?}` 并读取 `redirect_url`，无 code 意味用户拒绝。Redis 短期记录：ticket 60s、state 600s、业务码 60s；绑定字段按设计；比对后原子消费。

- [ ] RED：`TestOAuthFlow` 用模拟微信、两个接入方及真实 Redis 验证独立标签页、错误浏览器不消耗 state、合法拒绝、微信 AppID 不符、权限中途撤销。`TestExchangeOnce` 使用 RFC 7636 向量，错误 PKCE 或另一把密钥不消耗、并发仅一次。`TestIdentityUnionID` 覆盖大小写、补齐、缺失保持但返回 null、冲突和保存失败。H5 测试 URL 先清理、只提交一次、不自行拼接回跳。
- [ ] 运行 Go、H5 聚焦测试，确认缺实现（测试不调用真实微信）。
- [ ] GREEN：服务商以现有组件凭据换码、核对 OpenID，只回标识。OA 使用绑定 Cookie，先校验后消费 state，核验密钥与归属，按 `(appid,openid)` 区分大小写写档案并以当次身份快照签发业务码；返回完整 redirect_url。H5 清理地址栏后提交；失败结果未知则提示从原入口重来。应用和代理禁缓存，不记凭据、完整查询、响应或身份字段。
- [ ] 重跑聚焦和全量测试、手动检查代理配置中回跳路径日志及响应头；微信真机单独记录。

### Task 5: JS-SDK 签名与部署/验收

**Files:** OA Server `internal/jssdk/{handler,service,ticket}.go`、`internal/httpapi/router.go`、部署样例；OA Web `src/pages/Docs.tsx`；父仓 `docs/code-map/{README,oa,server,console,common}.md`、`docs/capability-inventory.md`、`ACCEPTANCE.md`。

**Interfaces:** `POST /jssdk/sign` 输入 `{url}`，输出 `{appId,timestamp,nonceStr,signature}`；向服务商单独核验活跃授权。按 AppID 和归属版本缓存、按微信 `expires_in` 安全提前刷新，共享 Redis 锁再次检查缓存；微信 GET `/cgi-bin/ticket/getticket?type=jsapi&access_token=…`。

- [ ] RED：`TestSignOfficialVector` 使用微信官方 SHA-1 `0f9de62fce790f9a083d5c99e95740ceb90c27ed`；`TestSignScopeAndCache` 验证共用票据、查询顺序/编码进入签名、来源按主机/端口匹配、有效缓存下撤权拒绝、并发只刷新一次。
- [ ] 运行 `go test ./internal/jssdk` 见缺实现。
- [ ] GREEN：只解析 URL 来核验源，不重写原始待签地址、不访问目标页，不下发票据。公开接口拒绝含 `#`，调用方按协议取 URL 去片段后的字符串。部署文档说明独立组件反代路径、TLS、微信域名、路由可见性、公共模块发布先后及本地构建。
- [ ] 跑 OA 和受影响的服务商/工作台门控及容器构建；运行 code-map-update，按实际结果登记能力。`TestAgentLifecycle` 若仍失败照实报告、不改无关逻辑。生产微信联调待授权并单独记录。
