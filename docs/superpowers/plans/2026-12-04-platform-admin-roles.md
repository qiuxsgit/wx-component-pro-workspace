# 平台管理员实施计划

> **给执行者**：按任务使用 `superpowers:executing-plans`，或在获准委派时使用 `superpowers:subagent-driven-development`。使用复选框记录步骤。

**目标**　在管理端交付唯一的总管理员和多个子管理员。总管理员管理管理员账号，两个角色都可使用现有平台业务功能。

**架构**　在 `admin_user` 保存固定角色，并从现有会话鉴权已读取的账号取角色。初始化使用一个 MySQL 事务写入账号和服务商配置。管理端复用现有请求层、会话和表格组件。

**技术栈**　Go 1.25.7、Gin、MySQL 8.0、Redis、React 19、TypeScript、TanStack Query、Tailwind CSS、Vitest。

**设计**　[平台管理员设计](../specs/2026-12-04-platform-admin-roles-design.md)

## 全局约束

- 在现有 `develop` 分支与工作树执行。各子仓单独暂存任务文件，子仓提交后立刻在父仓同步对应指针。父仓推送跟随子仓。本计划不触发远端推送或部署。
- `owner` 是唯一且启用的总管理员，`admin` 是默认子管理员。创建接口固定写子管理员，更新接口仍只接收状态或密码。停用保留账号和审计记录。
- Redis 继续生成有符号 BIGINT 主键。前端只使用字符串 ID。密码按 UTF-8 字节计算，范围为 6–72，管理员用户名去掉首尾空白后为 1–64 个 Unicode 字符。密码与哈希不进接口响应和审计。
- 保留 `/api/admin/v1` 信封和现有 Cookie。权限不足为 `40301`，系统未初始化为 `40304`，无效会话为 `40101`，停用总管理员为 `40908`。
- 服务端先完成任务 1–3，再作为一组提交，避免只交付迁移或部分权限。管理端任务 4–5 也一起提交。

## 重点验证

| 情况 | 预期 | 任务 |
| --- | --- | --- |
| 存量有两个管理员，其中仅一个启用 | 迁移不猜测所有者，由部署人员按原初始化记录明确指定 | 1 |
| 同名或异名初始化请求同时提交，或账号写入中途失败 | 恰有一次提交。失败者无法改写已有密码、配置或遗留账号状态 | 2 |
| 清空服务商配置后用子管理员用户名尝试恢复 | 拒绝。使用现任总管理员恢复时保留子管理员的角色、状态及会话 | 2 |
| 重置密码后 Redis 清理失败，或者停用后再次恢复 | 旧 Cookie 仍被拒绝，新登录以数据库状态和会话版本为准 | 3 |
| 总管理员退出后子管理员在同一页面登录，或收到权限不足信封 | 不显示管理员数据，也不跳到初始化向导 | 4–5 |

## 文件分工

| 位置 | 职责 |
| --- | --- |
| 服务端 `sqls/develop/develop.sql`、`internal/adminuser/{model,repository}.go` | 角色、唯一索引、存量回填和账号状态更新 |
| 服务端 `internal/setup/{service,repository}.go`、`internal/systemconfig/{service,repository}.go`、`cmd/server/main.go` | 初始化事务、凭据加密和装配 |
| 服务端 `internal/adminsession/middleware.go`、`internal/adminapi/{auth,admin_users,setup}.go` | 读取角色、接口鉴权、身份响应与恢复提示 |
| 管理端 `src/lib/{api,types,queries}.ts`、`src/app/{gates,router,AppShell,SessionBridge}.tsx` | 请求和会话、导航、深链权限 |
| 管理端 `src/features/platform/PlatformAdminUsersPage.tsx` | 列表及添加、重置密码、停用和恢复操作 |
| 父仓 `docs/{capability-inventory,deployment}.md`、`docs/code-map/{server,admin}.md` | 开发记录、升级与恢复、代码地图 |

## 任务 1 · 账号角色和存量迁移

**文件**　服务端 `sqls/develop/develop.sql`、`internal/adminuser/{model,repository}.go`、`internal/testdb/schema_integration_test.go`、`internal/adminuser/repository_integration_test.go`、`internal/sqlscript/split_test.go`。

**接口**　增加 `type Role string`、`RoleOwner Role = "owner"`、`RoleAdmin Role = "admin"` 和 `User.Role Role`。现有 `Create(ctx context.Context, username, passwordHash string) (*User, error)` 仍是普通开账号入口，返回 `RoleAdmin`。

- [ ] **写迁移用例。** 在 `TestMultiTenantSchemaPresent` 检查 `admin_user.role`、生成列 `owner_marker` 与唯一索引 `uk_admin_user_owner`。仓储用例 `TestAdminRoleDefaultsAndOwnerUnique` 创建两个默认子管理员，断言两者的 `Role == RoleAdmin`。将其中一个设为总管理员，再尝试把另一个设为总管理员，断言第二次更新命中该唯一索引。在 `internal/sqlscript/split_test.go` 用实际新增列和索引语句验证分类分别是 `AddColumn`、`AddColumn` 和 `AddIndex`。
- [ ] **运行红灯。** 在服务端子仓用带已应用当前开发 SQL 的专用 MySQL 测试库运行 `go test -v -tags integration ./internal/adminuser ./internal/testdb -run 'TestAdminRoleDefaultsAndOwnerUnique|TestMultiTenantSchemaPresent'`。应看到缺角色类型、字段或索引。给测试进程提供现有 `WXC_TEST_DSN`，有跳过时继续准备测试库。
- [ ] **增加可重跑的迁移。** 在 `develop.sql` 用三条独立 ALTER 分别执行 `ADD COLUMN role VARCHAR(8) NOT NULL DEFAULT 'admin'`、`ADD COLUMN owner_marker TINYINT GENERATED ALWAYS AS (CASE WHEN role = 'owner' THEN 1 ELSE NULL END) VIRTUAL`、`ADD UNIQUE KEY uk_admin_user_owner (owner_marker)`。用生成列的常规唯一索引，保持项目的 MySQL 8.0 版本范围。回填用 `JOIN (SELECT MIN(id) AS id FROM admin_user HAVING COUNT(*) = 1) AS only_user` 找唯一记录，并要求 `status = 1`、`role = 'admin'`、`system_config.singleton = 'X'` 且 `initialized_at IS NOT NULL`。只更新角色列，保留账号 ID、密码、状态和会话版本。
- [ ] **接入账号模型。** 在公共扫描列和 `scanUser` 加入角色，通过 `GetByUsername`、`GetByID`、`List` 返回数据库值。普通 `Create` 使用列默认值，返回模型显式设为 `RoleAdmin`。
- [ ] **运行绿灯并核对升级。** 应用更新后的开发 SQL，重跑红灯命令和 `go test ./internal/sqlscript`。用隔离测试库核对正式基线加开发 SQL 的路径。按用例准备空库、已初始化且仅一位启用管理员、已初始化且仅一位停用管理员、已初始化且有两位管理员但仅一位启用。对应所有者数量应为 0、1、0、0。通过 `go run ./cmd/admin-cli execute-sql --file sqls/develop/develop.sql` 重跑同一文件，确认已有所有者及会话版本不变。

## 任务 2 · 原子初始化和凭据恢复

**文件**　新增服务端 `internal/setup/repository.go`、`internal/setup/repository_integration_test.go`。修改 `internal/setup/{service,service_test}.go`、`internal/systemconfig/{service,repository}.go`、`internal/adminuser/{model,repository}.go`、`internal/adminapi/{setup,setup_test}.go`、`cmd/server/main.go`。

**接口**

- `systemconfig.Service.PrepareInit(cred config.ComponentConfig) (*Row, error)` 用现有加密逻辑生成待插入行。现有 `Init` 继续使用同一逻辑。
- `systemconfig.Repository.CreateInTx(ctx context.Context, tx *sql.Tx, row *Row) error` 与现有 `Create` 共用 insert-only SQL、取号和唯一键错误映射。
- `adminuser.Repository.InitializeOwner(ctx context.Context, tx *sql.Tx, username, passwordHash string) error` 使用调用方传入的事务完成首次建所有者、遗留账号停用或恢复时仅更新所有者密码。恢复时用户名未匹配现任所有者则返回 `adminuser.ErrOwnerRequired`。
- 新的 `setup.Repository` 用 `NewRepository(db *sql.DB, users *adminuser.Repository, config *systemconfig.Repository) *Repository` 装配，实现 `Initialize(ctx context.Context, username, passwordHash string, row *systemconfig.Row) error`。由 `setup.Deps.Store` 注入其接口，替换当前 `Users` 注入。

- [ ] **写失败用例。** `TestInitializeCreatesOnlyOneOwner` 同时以相同及不同用户名提交，断言只有一组账号与配置成功提交，成功者的哈希不被覆盖。 `TestInitializeRollsBackConfigOnAccountFailure` 通过取号器注入管理员插入失败，断言 `system_config` 行回滚，重试成功。 `TestInitializeDisablesOtherLegacyAdmins` 复用同名遗留账号，断言该 ID 成为启用的总管理员，其他启用账号变为停用且 `session_version` 增一。 `TestRecoverConfigKeepsAdminAccess` 预置总管理员与子管理员，错误用户名失败且配置保持空，正确用户名恢复，只有总管理员密码和会话版本改变。补测 handler 把 `ErrOwnerRequired` 映射为 `400`，文案为「请使用现任总管理员账号恢复服务商配置」。
- [ ] **运行红灯。** `go test -v -tags integration ./internal/setup ./internal/adminapi -run 'TestInitialize|TestRecoverConfig|TestSetupComplete'` 应因缺事务行为或新接口失败。
- [ ] **实现事务。** `Complete` 保留密码校验和凭据校验，先用 `PrepareInit` 生成密文行，再调用 `Store.Initialize`。由 `setup.Repository` 开启并提交事务。先用 `CreateInTx` 插入配置取得单行唯一键，再把同一事务传给 `InitializeOwner`。按 `owner_marker = 1` 加 `FOR UPDATE` 查所有者。已有所有者时，按数据库用户名规则核对是否为同一 ID，只更新其密码和会话版本，子管理员记录不参与该分支。没有所有者时，锁定并升级同名旧账号，或经 Redis 取号新建，再停用其他启用遗留账号并递增版本。普通账号更新锁定目标行后拒绝停用 `owner`，不靠剩余启用人数判断。任一步失败回滚，配置唯一键冲突映射到 `setup.ErrAlreadyInitialized`。提交后才装配 Registry 和清理初始令牌。
- [ ] **打通正常入口。** 在 `cmd/server/main.go` 共享账号和配置仓储实例，注入 `setup.Repository`。更新向导服务的测试替身和旧初始化顺序注释。保留既有 setup Cookie 及错误处理，新增恢复错误提示。
- [ ] **运行绿灯。** 重跑红灯命令并确保真实 MySQL 用例没有跳过。再运行 `go test ./internal/setup ./internal/systemconfig ./internal/adminapi` 验证向导和配置生命周期。

## 任务 3 · 管理员接口鉴权与会话失效

**文件**　服务端 `internal/adminsession/middleware.go`、`internal/adminapi/{api,auth,admin_users,setup_test,subcode_test,admin_users_integration_test}.go`、`internal/adminuser/{model,repository,repository_integration_test}.go`、`internal/httpx/subcode.go`。

**接口**　新增 `adminsession.Role(c *gin.Context) adminuser.Role`。登录和 `/auth/me` 成功时返回 `{username,role}`。`GET /admin-users` 返回 `{items: [...]}`，`POST /admin-users` 返回单个账号摘要。两者的账号摘要均增加 `role`，保留字符串 ID、状态和现有时间字段。`PATCH /admin-users/:id` 成功继续返回 `data: null`。

- [ ] **补接口红灯用例。** 重写 `TestPlatformAdminUsers` 中的账号准备和权限断言，显式设置 `RoleOwner`。断言登录和 `/auth/me` 分别返回两个正确的角色。子管理员请求三个管理端点均返回 `40301`，请求 `/auth/me` 与正常业务端点成功。带 `role:"owner"` 创建的账号仍为 `admin`。存在其他正常管理员时停用总管理员仍返回 `40908`。保留现有的 Redis 清理失败与历史会话用例，补上恢复后旧 Cookie 仍返回 `40101`，以及总管理员本人重置密码后旧 Cookie 失效。
- [ ] **运行红灯。** 用 `WXC_TEST_DSN` 与 `WXC_TEST_REDIS_ADDR` 运行 `go test -v -tags integration ./internal/adminapi -run TestPlatformAdminUsers`。现有代码应在角色字段或子管理员权限断言处失败。
- [ ] **锁定唯一管理入口。** `adminsession.Require` 在已加载的数据库账号上取角色，写入请求上下文的 `admin_role` 供 `adminsession.Role` 读取，沿用现有 Redis 格式。登录从签发前重读的账号返回角色。`registerAdminUsers` 的三个端点挂在总管理员鉴权组，权限不足时中止并返回 `httpx.SubForbidden`。继续用现有 `oplog.SetDetail` 在创建与更新中写入字符串 `admin_user_id`，保留现有操作结果审计和只包含安全摘要的响应。
- [ ] **更新状态约束。** `Repository.Update(ctx context.Context, id int64, status *int, hash string) (*int64, error)` 锁定目标账号，拒绝停用 `owner` 并保持 `40908`。同步 `adminapi.UserStore` 和测试替身的签名。替换旧的最后一个可用账号全表扫描和并发测试，改测总管理员不可停用与正常状态变更。状态真变化或密码重置时递增版本，继续提交后清理旧版 Redis 会话。修改相关单测的角色样本和精确响应字段断言。
- [ ] **验证服务端并提交。** 重跑红灯命令。`go test ./...` 和 `go test -v -tags integration ./internal/adminuser ./internal/setup ./internal/adminapi ./internal/testdb` 均通过后，确认 `gofmt -l .` 无输出、`go vet ./...` 和 `golangci-lint run` 通过。仅暂存任务 1–3 文件，提交服务端，然后在父仓同步服务端指针。

## 任务 4 · 管理端会话、错误码与请求层

**文件**　管理端 `src/lib/{api,api.test,types,queries}.ts`、`src/app/{gates,router,SessionBridge,boot.test}.tsx`。

**接口**　`type AdminRole = 'owner' | 'admin'`。`AuthIdentity` 包含 `username: string` 与 `role: AdminRole`。`PlatformAdminUser` 包含 `id: string`、`username`、`role`、`status: 0 | 1`、`last_login_at: IsoTime | null`、`last_login_ip: string`、`created_at: IsoTime` 和 `updated_at: IsoTime`。`usePlatformAdminUsers()` 查询列表。`useCreatePlatformAdminUser()` 接收 `{username,password}`。`useUpdatePlatformAdminUser()` 接收 `{id, patch: {status: 0 | 1} | {password: string}}`。成功时两个写操作刷新列表查询。

- [ ] **更新失败用例。** `api.test.ts` 用 `{code: 403, subCode: 40301}` 断言 `ApiError.subCode === 40301` 且 `onNotInitialized` 未被调用。标准请求与二维码错误响应均覆盖这项行为。将原有未初始化用例信封补为 `subCode: 40304`，继续断言跳转。`boot.test.tsx` 用登录成功返回 `role: 'owner'` 验证 Query 缓存中的身份包含角色，页面门可以读取该角色。
- [ ] **运行红灯。** `npm run test -- src/lib/api.test.ts src/app/boot.test.tsx` 应在权限不足分流或角色透传处失败。
- [ ] **接入契约。** 在标准信封与 `ApiError` 保留 `subCode`。在标准请求、二维码错误响应和引导路由改用 `code === 403 && subCode === 40304` 识别未初始化，继续用 `401` 处理未登录，保留 `silentSession`。让 `RequireSession` 的子函数接收完整 `AuthIdentity`，从 `router.tsx` 继续向现有外壳传递 `identity.username`。增加 `apiPatch<T>(path: string, body: unknown, opts?: RequestOptions): Promise<T>` 和以上三个 hook，正常登录继续用响应填充 `qk.me`，退出或失效时避免保留上一身份的管理员数据。
- [ ] **运行绿灯。** 重跑红灯命令，确认初始化、登录、权限以及网络错误分流均通过。

## 任务 5 · 平台管理员页面

**文件**　新增管理端 `src/features/platform/PlatformAdminUsersPage.tsx` 和 `PlatformAdminUsersPage.test.tsx`。改动 `src/app/{AppShell,router,boot.test}.tsx`。页内复用 `PageHeader`、`Card`、`Table`、`StatusPill`、`Dialog`、`Button`、`ErrorBanner` 与 `formatTime`。

**接口**　`PlatformAdminUsersPage({ identity }: { identity: AuthIdentity })`。受保护路由 `/platform/admin-users` 仅为总管理员渲染该组件并发起列表请求。子管理员打开深链时显示「没有权限管理平台管理员」。

- [ ] **写失败用例。** `boot.test.tsx` 验证总管理员能看到入口，子管理员深链没有管理员列表请求。页面用例验证五列表头、总管理员不可停用、子管理员显示「停用」或「恢复」、添加和密码重置发送正确的 JSON。提交 72 UTF-8 字节的密码成功向 API 发起请求，75 字节在表单内报错。提交失败保留对话框及错误，重置本人密码成功后跳登录并清空缓存。同一浏览器切换角色后不显示上一位管理员列表。
- [ ] **运行红灯。** `npm run test -- src/app/boot.test.tsx src/features/platform/PlatformAdminUsersPage.test.tsx` 应因页面、入口或操作缺失失败。
- [ ] **实现页面与入口。** 以现有管理端及租户管理设计为基准，沿用 `AppShell`、深色默认主题、右侧页头主按钮、卡片表格、状态胶囊及确认弹窗。仅总管理员在「平台」导航显示入口。列表单行约 36 px，数据列左对齐，操作列表头及按钮组右对齐，重置密码按钮在各行对齐。窄屏在表格内横向滚动。时间使用 `Mono`，缺值显示「未登录」。添加表单收集用户名和初始密码，重置收集新密码，停用确认提示旧会话失效。失效或重置本人后回登录页。普通失败用持久错误反馈。「停用」和其确认按钮使用 `--bad`，「恢复」和其确认按钮使用 `--warn`。
- [ ] **验证管理端并提交。** 重跑红灯命令。`npm run typecheck`、`npm run lint`、`npm run test`、`npm run build` 全部通过后，在 Chrome 按租户管理设计对照导航、页头、操作列和状态胶囊，并检查窄屏滚动、明暗操作配色和键盘焦点。仅暂存任务 4–5 文件，提交管理端，然后在父仓同步管理端指针。

## 任务 6 · 升级说明、代码地图和验收

**文件**　父仓 `docs/deployment.md`、`docs/code-map/{server,admin}.md`、`docs/capability-inventory.md`。按仓库要求应用 `.claude/skills/code-map-update/SKILL.md`。

- [ ] **写升级与恢复说明。** 记录先暂停旧版管理员管理请求，再执行服务端增量 SQL、确认恰有一位启用的所有者、升级服务端并发布管理端。回滚到旧版服务端时保留迁移列，三个账号管理端点继续暂停，直到恢复角色鉴权版本。列出存量核实 ID 与手工设置步骤，以及向导用现任总管理员恢复服务商配置的步骤。校正部署手册的 `admin-cli` 子命令列表，注明 `execute-sql` 也可在初始化之前运行。
- [ ] **同步地图和验收。** 更新角色、会话字段、状态与权限码、事务装配、管理端路由及 hooks。把代码地图的「保护最后一个正常账号」更新为保护唯一总管理员。在测试环境按唯一总管理员、子管理员深链、停用后恢复登录、本人重置密码和配置恢复走一遍，同时确认租户和工作台入口仍使用原有权限。完成验证后再将能力清单的「正在开发」改为已实现，并记录对应子仓提交。
- [ ] **提交并复核。** 只暂存本次验收文档和本任务推进的子仓指针。用 `git diff --check`、各仓 `git status --short --branch` 和父仓 `git submodule status` 检查提交及指针。

## 实施验证

- 服务端 `01ddc86`、管理端 `56a3bc4`。Go 单测、格式检查、Vet、Lint 和管理端 103 项测试、类型检查、Lint、构建通过。
- 本功能的 MySQL 8.0 和 Redis 7 集成用例通过。使用全量基线验证空库及三种存量账号组合，再重跑本次角色迁移。旧 `nickname` 增量带 `ALGORITHM=INSTANT`，开发 SQL 整份重跑时在该既有语句返回重复列错误。
- Chrome 通过真实接口验证初始化、两类角色登录、权限拒绝和子管理员租户访问，并复查明暗主题、操作配色、36 px 行高、窄屏表格滚动和弹窗焦点恢复。最终评审发现的跨标签权限变化已覆盖列表与写入返回 `40301` 的两个回归用例。
- 服务端全量集成仍有一处既有客户手机号审计覆盖失败。该用例要求对尚未通过 ID 校验的揭示请求计入审计，客户账号揭示实现只对有效请求写入同步审计。
