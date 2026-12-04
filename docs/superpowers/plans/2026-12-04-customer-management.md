# 管理端客户管理实施计划

> **实施方式**：先评审设计和计划，评审通过后在当前分支和工作树按任务实施。每项功能先验证测试失败，再实现并验证通过。

**目标**：交付客户账号、租户列表和详情，以及先写审计再显示完整手机号的操作。

**架构**：沿用 Go 管理接口、MySQL 账号资料和操作审计。管理端使用 React、shadcn/ui、TanStack Query 和现有管理端会话。

**设计**：[管理端客户管理设计](../specs/2026-12-04-customer-management-design.md)

## 全局约束

- 沿用 `/api/admin/v1`、管理端会话和标准信封。使用字符串 ID，页面隐藏账号和租户 ID。
- 列表、代建和详情沿用 `phone`、`owner_phone` 字段，响应值默认脱敏。审计日志界面留待后续。
- `POST /accounts/:id/phone` 是唯一返回完整手机号的管理端操作，使用同一管理端会话。
- 服务端先发布，管理端随后发布。更新最终涉及的代码地图。提交时只暂存本任务文件，子模块提交后同步父仓指针。

## 评审重点

- 审计写入失败、缺少审计写入依赖、未登录时都无法取得完整手机号。
- 查看请求返回时，用户可能已更换号码、筛选、页码或页面。迟到响应不能显示旧号码。
- 服务端保存中的 `tenant_quota: null` 和 `0` 是不同业务值。沿用账号 PATCH 每次只修改一个字段的约束。
- 历史账号可能没有昵称和最近登录时间。租户可能没有授权方，权限列表也可能为空。
- 匹配条件内最后一条租户停用后，分页仍应落在有效页。详情返回继续使用原筛选和页码。

### 任务 1 · 服务端脱敏与单个手机号查看

**文件**：服务端 `internal/adminapi/platform_accounts.go`、`platform_account_phone_test.go`、`platform_tenants.go`、`platform_tenants_test.go`、`platform_tenants_integration_test.go`，`internal/oplog/model.go`。

**接口**：`GET /accounts` 补 `nickname`，保留字符串 `account_id` 和脱敏 `phone`。`GET /tenants`、`POST /tenants`、`GET /tenants/:tid` 保留字符串 `owner_account_id` 并返回脱敏 `owner_phone`。详情成员保留字符串 `account_id` 并返回脱敏 `phone`。`POST /accounts/:id/phone` 无请求体，成功信封的 `data` 为 `{phone: string}`。

`PATCH /accounts/:id` 与 `PATCH /tenants/:tid` 的成功分支现有代码均调用 `httpx.NoData`。保留 HTTP 200、`{code:200,data:null}`，更新响应无手机号字段。

- [x] 扩展 `TestTenantOperationsRequireAdmin`，匿名 POST 应返回 HTTP 200、信封 `code:401,subCode:40101`，运行 `go test ./internal/adminapi -run TestTenantOperationsRequireAdmin` 观察新路由报 404。
- [x] 添加无需 MySQL 或 Redis 的 `TestWriteRevealedAccountPhone`。在测试 Writer 的 `Append` 回调内断言响应尚未写入。Writer 缺失或返回错误时校验 HTTP 200、`code:500,subCode:50000` 和响应无明文。成功时校验 `Cache-Control: no-store`、恰好一次 `Append`、操作人、目标账号且审计详情无手机号。路由收到非法 ID 时返回 `code:400`，不触发审计。
- [x] 扩展 `TestPlatformTenantOperations`。列表、详情和代建以 `19958000001` 验证返回 `199****0001`，保留各级字符串账号 ID，账号列表回显昵称。两个 PATCH 校验 `data:null`。所有上述响应均无完整号码。单号接口在目标不存在时返回 `code:404` 且无审计，成功时按请求 ID 查全部 `operation_log`，恰有一条记录且无明文手机号。子管理员会话读取平台设置和查看手机号均返回 HTTP 200、`code:200`。
- [x] 复用 `account.MaskPhone`。实现 `revealAccountPhone(c *gin.Context)`，校验正整数 ID，复用 `Accounts.GetByID`。在管理员鉴权组直接用 `g.POST` 注册。通过 `writeRevealedAccountPhone(c *gin.Context, customer *account.Account, actor oplog.Actor)` 同步写入审计。以当前管理员作为操作人，记录 `ActionPlatformAccountPhoneView` 和目标账号 ID。`Oplog.Append` 成功后返回禁止缓存的明文响应，写入失败或缺少 Writer 时返回失败信封。此路由不使用 `a.write`，避免响应后重复记审计。现有访问日志记录路径和状态，不读取响应内容。审计记录表示请求获准返回号码，浏览器取消时未必显示。
- [x] 运行 `go test ./...`、`gofmt -l .`、`go vet ./...`、`golangci-lint run`。另运行 `go test -tags integration ./internal/adminapi -run TestPlatformTenantOperations -v`，核对实际执行或跳过原因。

### 任务 2 · 管理端 API、导航和手机号操作

**文件**：管理端 `src/lib/api.ts`、`queries.ts`、`types.ts`，`src/app/AppShell.tsx`、`router.tsx`，`src/features/customers/PhoneDisplay.tsx` 与相应测试。

**接口**：`useCustomerAccounts`、`usePlatformTenants`、`usePlatformTenant`、`usePlatformSettings` 读数据，`useUpdateCustomerAccount`、`useCreatePlatformTenant`、`useUpdatePlatformTenant` 执行写入。手机号请求使用 `requestAccountPhone(accountId: string, signal: AbortSignal)`，仅由手机号显示操作调用。

- [x] 在正常路由入口测试 `/customers/accounts`、`/customers/tenants`、`/customers/tenants/:tid` 能见相应标题，详情归入租户管理。按无障碍名称找到眼睛按钮，点开后才请求，失败时提示重试且继续打码。关闭、切换号码和切换范围后清除旧明文，迟到响应不会恢复显示，再次点开重新请求。测试同一账号出现在多个行或区块时，点击只展开所在位置。
- [x] 运行 `npm run test -- src/features/customers src/app/boot.test.tsx`，核对新入口和行为测试先失败。
- [x] 在请求封装内添加 `apiPatch`。列表使用 `limit`、`offset`，账号筛选用 `phone`，租户筛选用 `q`、`status`。仅作废当前操作影响的查询。使用 `PhoneDisplay` 与页面内的 `PhoneDisplayScope`。明文不进入 URL、存储或 TanStack Query 缓存。以显示位置作为展开键，以账号 ID 请求接口。用 `AbortSignal` 撤销旧请求并按当前查看位置处理回包。保持 `fetch` 只在 `api.ts` 使用。
- [x] 在 AppShell 加入可折叠菜单「客户管理」，按顺序放「客户账号」「租户管理」。直达相关页面时展开并选中正确的子项。

### 任务 3 · 客户账号

**文件**：管理端 `src/features/customers/CustomerAccountsPage.tsx` 与 `CustomerAccountsPage.test.tsx`。

- [x] 测试前缀查询和换筛选回首页。校验昵称与空昵称、打码手机号、单一「时间」表头和「从未登录」，账号 ID 不出现在页面文本。验证继承平台默认值时 PATCH `{tenant_quota:null}`，设为 0 时 PATCH `{tenant_quota:0}`，停用 PATCH `{status:0}`。
- [x] 实现客户账号列表、状态确认与额度表单。时间列分行标注最近登录和注册时间。额度校验为 0 到 1000 的整数，`null` 表示继承平台设置。停用时说明已有工作台会话失效。
- [x] 运行 `npm run test -- src/features/customers/CustomerAccountsPage.test.tsx`。

### 任务 4 · 租户列表、详情与交付

**文件**：管理端 `src/features/customers/TenantsPage.tsx`、`TenantDetailPage.tsx` 与测试，父仓 `docs/code-map/admin.md`、`docs/code-map/server.md`、`docs/capability-inventory.md`。

- [x] 测试带筛选和分页打开详情后返回原列表，停用当前页最后一条后落到有效页。验证代建发送 `{name,owner_phone}` 并打开新详情，平台创建方式按 `creator_account_id` 是否为空判断。测试成员、授权方和角色权限的空状态，停用时提交 `{status:0}`。列表和详情均不渲染租户 ID、所有者或成员账号 ID。
- [x] 实现租户筛选、代建、列表启停、详情和详情启停。通过 URL 查询参数保存列表筛选及分页，筛选命中数据减少时校正页码。详情分区只读，查看手机号复用同一组件。
- [x] 运行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。核对同源应用入口、会话和上述验收项，更新服务端与管理端代码地图及工作区清单。

## 验证记录

- Claude Code 评审确认设计可实施。按复审条件核对并记录两个 PATCH 均沿用空响应，补足审计失败、单条记录与脱敏接口的验收。
- 服务端 Go 全量测试、格式检查、vet、lint 通过。平台租户接口集成测试在独立的本地 MySQL 和 Redis 中执行通过。
- 管理端类型检查、lint、95 项测试和构建通过。Chromium 使用合成 API 数据验证三个新路由、时间列、隐藏 ID 和按需查看号码。
