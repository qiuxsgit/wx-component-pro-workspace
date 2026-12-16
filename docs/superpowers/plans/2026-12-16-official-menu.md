# 公众号自定义菜单 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在工作台完成多套菜单的共享编辑、微信发布、下线和匹配核对。

**Architecture:** Go 在 internal/officialmenu 管理草稿和发布状态，pkg/wxopen 封装接口，userapi 负责工作空间鉴权。与现有官方内容共用微信 Client、profile 和 token provider。React 只编辑工作副本，微信操作引用服务端草稿版本和线上摘要。

**Tech Stack:** Go 1.25.7、database/sql、MySQL 8、Redis idgen、Gin、React 19、Ant Design 6、Vitest。

**Spec:** ../specs/2026-12-16-official-menu-design.md

## Global Constraints

- 当前 develop 工作树。隔离既有写作和小程序变更，按路径提交子仓并同步父仓，默认不推送。
- 顶栏 52px、侧栏 168px、桌面最小宽 1120px。按已确认原型使用拖拽、四组图标单选按钮、行内匹配条件。
- 所有 ID 在接口上为字符串，令牌和测试 OpenID 不入日志。只用模拟微信验证破坏性操作。

## Review Focus

Claude 联合评审后细化下列约束，覆盖后文同名步骤。

- Task 2 使用 official_menu_workspace 的 (tenant_id, appid) 唯一索引。首次读不存在时先在事务外插入空行，只捕获指定业务唯一键竞争，然后事务内 SELECT FOR UPDATE。单独的 official_menu_pending 表以 appid 唯一，存 owner tenant_id、idgen 主键和 Pending JSON，创建与草稿版本核对同一短事务。所有写入和核对使用同一个 AppID Redis 锁（随机令牌、持有时间长于整次请求硬超时、按令牌释放），进程退出后挂起行继续阻止重复写入。跨空间只返回待核对 ID 与转移提示，新空间发布者确认最新线上摘要后只能明确解除，不得读旧空间快照或自动清理旧菜单。测试并发默认草稿、重复绑定、跨空间阻断与解除。
- Task 3 核实 internal/tenant/repository.go 在建空间时复制权限，HasPermission 查询 tenant_role_permission。存量不回填，权限由所有者配置。
- Claude 复审确认跨空间互斥、首次并发创建、存量权限三项阻塞已解决。同步修改 internal/tenant/repository_integration_test.go 的默认管理员权限数量断言。
- Task 4 复用原型的指针事件和键盘拖动，不新增库。子项仅同父排序，避免误改层级。展示请求按需刷新，写入前直接核对微信。
- 联调核实权限集 100、手工菜单前置、默认发布对个性化的影响。首版个性化仅接受 menu/get 返回的 API 默认菜单。默认发布有个性化时在确认列出风险并回读比对，缺失时提示待核对。

1. 微信返回字符串和超长数字 ID，精度不变。
2. menu/get 没有结果时仍可能存在手工菜单，不能当空白覆盖。
3. 两名成员同时创建默认草稿，只能一份成功。
4. 新版已建而旧版删除超时，不能重复创建或删错。
5. 拖动父项时正在编辑其子项，名称、动作和预览应跟随。

---

### Task 1 微信客户端与菜单模型（server）

Files: pkg/wxopen/official_menu.go、official_menu_test.go，internal/officialmenu/model.go、model_test.go。
Interfaces: wxopen.MenuButton、MenuRule、Menu、MenuList，officialmenu.Draft、State、Pending。微信菜单按 button、sub_button、matchrule、menuid 的原字段编码，使用 OfficialID。

- [x] 在 TestOfficialMenuEndpoints 用 httptest 断言 GET menu/get、get_current_selfmenu_info、menu/delete、tags/get 和 POST menu/create、addconditional、delconditional、trymatch。断言大整数、46003、非零 errcode、无 ID 及缺字段回包均按语义处理。TestMenuValidation 断言 16/60 字节、3×5、互斥分支、12 种动作和两项规则边界。
- [x] 跑 go test ./pkg/wxopen ./internal/officialmenu -run Menu 看失败。
- [x] 为 Client 添加 GetMenus、CurrentMenu、CreateMenu、AddConditional、DeleteConditional、DeleteMenu、TryMatch、MenuTags，接收 ctx 和 token，用现有 JSON 助手。区分只读历史结构和可编辑结构。实现 validate(d Draft, publish bool) error，暂存允许未填完，发布仅接收白名单动作及相应字段。
- [x] 重跑以上测试通过，核对只读未知字段和手工菜单展示不损失内容。

### Task 2 草稿与发布（server）

Files: internal/officialmenu/{repository,service,publish}.go 及对应测试、sqls/develop/develop.sql。
Interfaces: New(db,ids,content) 创建 Service，Scope 包含 TenantID、AppID、Actor、Recheck。State 包含 drafts、pending，Live 包含 menu、conditionalmenu、manual、revision。Draft 含 id、version、name、kind(default/conditional)、button、matchrule、menuid、published_version、updated_by、updated_at。操作携带 id、version、revision、menuid、action 和核对用 pending_id。

- [x] TestDraftConflict 断言同账号两次首次默认保存、过期修改/删除、跨租户、绑定冲突。TestMenuPublish 断言无权限不出站、线上已改、默认前置、只删除指定 ID、超时、旧 ID 缺失、用户主动解除与清空后保留草稿。先跑 go test ./internal/officialmenu 观察失败。
- [x] 按空间和账号唯一保存一行 official_menu_workspace，JSON 存每套草稿和挂起操作，用 idgen 分配主键、草稿和操作 ID。短事务锁定行读改写，校验草稿版本，避免持锁请求微信。存储接口允许测试以内存替身模拟原子更新。导入从实时线上选择指定目标，重新核对摘要，服务端持有绑定，禁止通过普通保存更改。权限集 15 用于菜单，2 或 100 用于标签。
- [x] 发布、删除、核对使用 AppID 互斥，执行时重查归属、权限、线上摘要和版本。发送前持久化 Pending（含 ID、目标、快照、旧 ID 集合、阶段），先建后删，落新 ID 后才删旧 ID。未确认结果不重试，明确拒绝可恢复。核对仅允许发布者针对当前 pending_id 和最新线上摘要执行核实、保留两套、清理旧版、明确解除。新账号归属不泄漏旧空间数据。
- [x] 跑 go test ./internal/officialmenu，按项目集成测试方式验证 MySQL 事务和冲突。

### Task 3 工作台 API（server）

Files: internal/userapi/{api,official_menu,official_menu_test}.go、internal/tenantperm/{perm,perm_test}.go、cmd/server/tenant_auth.go。
Interfaces: /api/v1/tenants/:tid/authorizers/:appid/menu 下 GET /drafts → State，GET /live → Live，GET /tags → {tags}，POST /match {user_id} → {button}，POST /save、/import、/discard、/publish、/remove、/resolve → State。保存传 Draft；其他传操作对象。remove 明确区分 clear 和 delete。导入或发布确认绑定 revision。

- [x] TestOfficialMenuScope 模拟真实路由断言无账号分配、跨空间、小程序、无写请求头、仅编辑与仅发布的权限矩阵和审计。先跑 go test ./internal/tenantperm ./internal/userapi -run 'Menu|Permission'。
- [x] 注册 oa.menu.manage 和 oa.menu.publish，owner 全权、默认管理员开启、成员可授予。reg 保护路由，标签和匹配校验任一权限，写操作校验 X-Workspace-Request，登录成员身份注入服务。错误用统一信封。装配后重跑测试，检查日志不含敏感值。

### Task 4 编辑器（console）

Files: src/lib/officialMenu.ts、officialMenu.test.ts，src/pages/officialMenu/{MenuEditor,MenuTree,ActionFields,MenuPreview}.tsx、menu.css。
Interfaces: MenuEditor 接收 draft、readOnly、onChange、workspace、account，MenuPreview 接收按钮和当前选择。模型同 Task 2，编辑态索引不进微信报文。
- [x] Vitest 在 moveMenu 测试中断言父项移动带全组且选中子项跟随、跨父项拒绝、原位无变化。断言动作重选、清理字段、字节计数和两项均不限禁止发布。跑 npm test -- officialMenu 观察失败。
- [x] 实现同级指针和键盘拖拽、蓝色插入线、树与手机联动、紧凑图标单选、两项内联选择器和素材/图文/小程序选择。父项转换和删除居中确认，选中项和预览联动，首错聚焦。重跑测试。

### Task 5 工作台集成与验收

Files: console/src/pages/Accounts.tsx、src/pages/officialMenu/{MenuPage,MenuDialogs}.tsx、src/lib/api.ts、相关测试，工作区能力清单与代码地图。
- [x] 先测账号入口、请求头、角色按钮、未保存、失败后输入保留和核对选项，npm test -- officialMenu 验证失败。
- [x] 复用现有 :detail 路由和权限结构，接入 Task 3。独立加载草稿与线上，切换、导入、删除、发布、匹配和核对用版本及条件保护。BrowserRouter 下验证离开提示和浏览器刷新，测试未知结果和失效授权。
- [x] 跑 npm run typecheck、npm run lint、npm test、npm run build，服务端 gofmt -l、go vet、golangci-lint run 和 go test，隔离并记录已有无关问题。以本地实际前端和隔离的测试响应验证 1120px、1440px 及设计文档的各路径。
- [x] 更新 docs/code-map/{server,console}.md、docs/capability-inventory.md、server/FEATURES.md。只在通过验证后按任务文件提交，核对父仓指针和并行改动。

## 验收与上线准备

- 在隔离 MySQL 上重复执行新增表的 DDL，验证首次并发保存、账号转移和待核对状态。发布环境需先应用 `sqls/develop/develop.sql` 中的 `official_menu_workspace` 和 `official_menu_pending` 两张表。
- 使用实际工作台、Go 路由和本地模拟微信验证默认菜单与个性化菜单。覆盖导入、编辑冲突、重复发布拦截、匹配、手工菜单保护、下线、清空、创建回执丢失和删除旧版失败后的核对。检查了 1120px 和 1440px 桌面布局、3×5 菜单、键盘与鼠标拖拽、切换页面与退出登录提醒。
- 新工作空间管理员默认获得两项权限。存量工作空间由所有者在「团队 → 角色权限 → 公众号菜单」按需授予管理草稿和发布下线权限。
- 未写入真实微信菜单。正式联调需使用已授权的测试公众号核对菜单权限集 15、标签权限集 2 或 100、手工菜单和默认菜单发布对个性化菜单的实际影响。
