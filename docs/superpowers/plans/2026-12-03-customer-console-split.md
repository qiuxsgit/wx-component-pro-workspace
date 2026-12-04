# 客户控制台拆分 Implementation Plan

> **For agentic workers:** 按任务实施并用通过的验证命令核对。使用当前工作树。

**Goal:** 将客户操作集中到独立的控制台，并从官网进入。

**Architecture:** 公开站独立生成 Astro 静态页面。客户控制台用独立 React SPA 产物和同源租户 API。现有 Go 服务负责会话和授权方归属。

**Tech Stack:** Node 24、React 19、Ant Design 6、TypeScript 5.9、Vite 7、Nginx。

**Spec:** [公开站与客户控制台拆分](../specs/2026-12-03-customer-console-design.md)

本计划覆盖拆站、账号类型补充、已有账号的电脑授权和完整微信扫码。公众号和服务号的注册入口链接到微信公众平台，完成后回工作台授权。复用公众号主体代注册按独立任务接入服务端能力并单独验收。扫码发起、回调和结果查询属于本计划新增的服务端接口。

本地测试和 Compose 验证是开发验收。DNS、HTTPS、实际短信和真实微信授权属于环境验收。真实授权域名切换依赖管理端及 `/inner/auth-url` 在用调用方完成适配；此前可在测试环境单独验证工作台。

本批次同时接入管理端「短信供应商」。阿里云 AccessKey、签名和模板在管理端录入，服务端加密入库。每个手机号按管理端顺序独立轮换已启用且配置完整的供应商。首版只接入阿里云，升级后需在管理端重新录入并启用原有配置。

## 全局约束

- 生产域名从部署配置注入。微信开发资料只配置一个授权发起页域名，拆站后使用控制台域名。发起页和两条微信回跳均使用该域名，`USER_AUTH_REDIRECT_HOSTS` 用于服务端校验。
- 客户 API 路径前缀 `/api/v1`，BIGINT ID 在前端使用字符串。账号类型使用 `account_type` 与 `service_type`。
- 控制台发布目录与公开站独立。生产 TLS 在站点入口处理。页面错误提供持久提示。

## 核对重点

- 刷新深链接可恢复原页面，且会话恢复使用服务器状态。
- API 信封在 HTTP 200 中返回业务错误时，界面按 `code` 处理。
- 切换租户会刷新账号数据。电脑回跳按发起路径认领一次，微信扫码按服务端记录认领一次。两条路径的结果都回到发起租户。
- 官网的空配置与正式外链构建均通过，独立前端构建包含 `noindex`。

### Task 1 · 官网静态入口（初版地址配置由 Task 7 替换）

- [x] 构建并确认未设置 `SITE_CONSOLE_URL` 时不显示导航入口。
- [x] 在 `src/config/site.ts`、`src/components/Header.astro`、`.env.example`、`Dockerfile` 接入可选外链。验证两种构建状态。

### Task 2 · 租户账号列表类型

- [x] 在服务端 `internal/authorizer/tenants.go` 的 `ListProfilesForTenant` 查询中返回数据库已有的 `service_type`，由 `internal/userapi/authorizers.go` 随列表条目输出。保留现有管理端列表契约与租户分配过滤。
- [x] 补 `internal/userapi/authorizers_test.go` 的响应断言和 `internal/authorizer/tenants_integration_test.go` 的实际读取断言，覆盖 `service_type` 为 `0` 的订阅号和为 `2` 的服务号。运行 `go test ./internal/userapi ./internal/authorizer` 及 `go test -tags integration ./internal/authorizer -run '^TestTenantAuthorizerQueries$'`，集成测试使用已初始化的测试库。

### Task 3 · 微信工作台与电脑授权

- [x] 在已登记的 `wx-component-pro-console` 子模块 `master` 上建立前端包。接入 API 客户端、短信和密码登录、会话、选择及创建工作空间、个人邀请。进入工作空间后按有效角色展示首页。在微信账号页实现类型页签、名称或 AppID 搜索、状态筛选和添加账号。公众号和服务号的创建入口打开微信公众平台。
- [x] 「开始授权」调用现有 `GET /tenants/:tid/auth-url`，传入 `kind=pc` 和同域回跳路径 `/tenants/:tid/authorizers/return`。从控制台打开新标签页承载微信授权和回跳，保留来源信息。
- [x] 回跳入口从路径和查询参数读取本次授权信息，替换当前历史记录清除 `state`、`auth_code`，然后调用原租户的 `POST /tenants/:tid/authorizers/claim`。在页面级按 `state` 共用一次认领请求，避免组件重复挂载导致二次提交。授权成功后通知同一工作空间的已打开页面刷新账号列表，回跳页提供原工作空间的微信账号列表入口。沿用服务端已有的权限、一次性 `state` 和归属冲突校验。
- [ ] 用前端测试覆盖信封业务错误、字符串租户 ID、登录过期、路径租户与当前选中租户不同、查询参数清理、重复挂载、刷新和后退。用 `1440 × 768` 的桌面视口核对列表密度和原位状态反馈。运行控制台 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。

### Task 4 · 微信扫码与跨设备认领

以下租户接口路径省略 `/api/v1` 前缀。

| 接口 | 用途 |
|---|---|
| `POST /tenants/:tid/authorizers/scan-attempts` | 校验 `authorizer.authorize`，接收账号 `auth_type`，返回 `attempt_id`、微信授权 `url`、`expires_at` |
| `GET /auth/wechat/scan/callback` | 微信回调入口，接收 `state` 和 `auth_code`，消费授权后跳转到无授权参数的简短结果提示 |
| `GET /tenants/:tid/authorizers/scan-attempts/:attempt_id` | 按原租户和发起人查询 `status`，成功附 `appid`，失败返回可呈现的业务提示 |

- [x] 在服务端 `internal/userapi/scan.go` 及路由注册中接入发起、回调与查询。二维码链接使用微信内授权入口，回跳地址由部署配置生成。将本次尝试及一次性 `state` 关联到发起账号和租户，按微信预授权码和平台有效期设置过期时间。状态取 `pending`、`processing`、`succeeded`、`failed` 或 `expired`。
- [x] 回调通过绑定记录复核原账号状态、租户状态和 `authorizer.authorize`，原子取得一次处理权，复用授权换码、归属检查及审计。重复回调读取已保存的结果，处理中返回等待提示。结果页无需控制台会话，且不显示租户或账号详情。桌面查询须由发起人持原租户权限，且以发起接口返回的尝试 ID 查询。
- [x] 前端用返回的 `url` 直接生成二维码，显示在独立的居中扫码弹窗。固定位置显示扫码、结果和过期状态，过期可获取新码。关闭弹窗、离开页面或得到终态时停止轮询。成功时刷新发起租户列表。「开始授权」和「微信扫码」使用同级主要按钮样式。
- [ ] 覆盖无手机会话、跨租户或跨账号查询、权限在扫码前撤回、过期、重复回调及同一 AppID 已由其他租户认领。运行 `go test ./internal/authflow ./internal/userapi` 和控制台测试。用真实微信扫码核对手机授权及桌面反馈。

### Task 5 · 部署及联调

- [x] 提供客户控制台的 Docker 构建、Nginx 配置和 Compose 入口。在 `docs/deployment.md` 与 `docs/wechat-platform-setup.md` 登记 HTTPS、控制台同源反代、官网构建变量及唯一授权发起页域名。确认电脑回跳深链接和扫码回调能路由到各自入口，授权码和 `state` 不写入访问日志。
- [ ] 核对管理端及 `/inner/auth-url` 的实际授权入口和来源域名。需要继续使用的入口统一从控制台域名发起并接收微信回跳，通过各自业务会话取回结果。切换前按既有接口契约回归验证，确认各入口都能在目标域名完成授权。
- [ ] 执行官网 `npm run typecheck`、`npm run lint`、`npm run build`，控制台四项质量门控，服务端 `gofmt -l .`、`go vet ./...`、`golangci-lint run` 及 Compose 配置校验，更新代码地图。使用微信开发资料测试版，让测试公众号和小程序各完成一次电脑授权与微信扫码，记录授权结果、发起租户与回跳域名，再切换现网开发资料。

### Task 6 · 官网会话状态

- [x] 测试官网来源允许规则、未登录、脱敏响应和退出后失效。通过工作台的 `GET /api/v1/auth/site-session` 复用工作台会话，只对 `USER_AUTH_PUBLIC_ORIGINS` 中列出的来源提供跨域读取。
- [x] 官网 `Header.astro` 使用现有样式令牌，按状态显示登录入口或账号图标和脱敏手机号。官网保持静态构建，浏览器加载、切回页面或从历史缓存恢复时检查工作台会话。
- [x] 在本地浏览器验证两个站点的会话与导航切换、手机宽度和未配置工作台时的静态构建。同步部署配置说明与代码地图。

### Task 7 · 官网工作台地址

- [x] 在 `platform_setting` 存储工作台地址。管理端经受保护的 `/platform/public-site` 接口读写，写入审计。官网同源 `/api/public/v1/site` 只返回公开地址且禁止缓存。
- [x] 在管理端平台区提供「官网设置」，校验工作台站点地址。官网顶栏在浏览器中读取，按最新地址检查登录态，留空时隐藏入口。移除构建期地址变量。
- [x] 验证地址保存与清空、匿名和已登录导航更新、异常地址拒绝、数据库升级与公开站反代。更新部署说明和代码地图。
