# 复用公众号主体注册小程序实施计划

> 按用户选定的方式使用 `superpowers:subagent-driven-development` 或 `superpowers:executing-plans`，依次实现和核对各任务。

**目标** 在微信工作台发起代注册，并查看独立的注册、平台授权和微信认证结果。

**架构** 工作台复用添加账号弹窗、会话及空间内账号更新机制。服务端以共享 MySQL 保存尝试和结果，接入微信快速注册接口，并复用授权凭据兑换和归属事务。

**技术栈** Go 1.25.7、Gin、MySQL 8.0、Redis idgen、React 19、Ant Design 6、Node 24。

**设计** [业务与 UI 确认稿](../specs/2026-12-06-mini-program-registration-design.md)

## 约束

- 在父仓、服务端和工作台现有 `develop` 上工作。保留既有电脑与扫码授权、会话、`/inner` 及 `/wx` 契约。
- API 按租户侧标准信封返回，租户及尝试 ID 以字符串传输。复用 `authorizer.authorize` 检查和审计。
- 使用 840px 添加账号弹窗的现有卡片和 560px 主体选择弹窗。新小程序默认未认证。第三方平台须已全网发布并具备微信产品文档要求的权限集。
- 微信凭据及一次性参数不记日志，不放入响应或浏览器持久存储。发起响应中的官方跳转 URL 仅携带本次回跳 state。

## 接口与状态

以下路由相对 `/api/v1/tenants/:tid`，统一要求有效会话及 `authorizer.authorize`。尝试查询与提交以 `tenant_id + account_id + id` 查找，跨空间或他人记录与不存在时一致。

| 路由 | 请求与响应 |
| --- | --- |
| `GET /mini-program-registration-sources` | 返回 `{items:[{appid,nick_name,service_type}]}`，前端本地搜索。 |
| `POST /mini-program-registrations` | `{source_appid,return_origin,acknowledge_attempt_id?}`。标准信封 `data={attempt,url}`，或 `data={conflict:{kind,attempt_id}}`。等待或处理中用 `kind=active`，待核对或待授权用 `kind=review_required`。仅返回冲突尝试编号和类型。仅对发起人返回 `own_attempt=true`，详情仍仅发起人可见。 |
| `GET /mini-program-registrations/latest` | 返回本人在该空间最近的尝试或 `null`。结果页有直接深链。 |
| `GET /mini-program-registrations/:attempt_id` | 返回该尝试的最新结果。 |
| `POST /mini-program-registrations/:attempt_id/confirm` | `{state,ticket}`。先核对尝试、会话、state 和主体，再提交微信。重复确认返回当前尝试。 |
| `POST /mini-program-registrations/:attempt_id/cancel` | 仅发起人可取消等待扫码的尝试，取消与进入处理原子互斥。处理已经开始时返回当前状态。 |

`attempt` 包含 `id`、`source_appid`、`source_name`、`status`、`verification`、`expires_at`，以及可选的 `appid`、`request_id`、`message` 与 `recovery`。日期用 RFC 3339。认证状态为 `unknown`、`unverified` 或 `verified`。有 AppID 的尝试代表微信已返回创建结果。状态由以下事实导出。

| 状态 | 含义与后续 |
| --- | --- |
| `awaiting_confirmation` | 等待扫码，尝试发起后 10 分钟内可使用。同一来源公众号同时只允许一笔等待或处理中尝试。 |
| `processing` | 已原子取得一次调用权。数据库时间加 60 秒是处理截止，服务进程的写入和微信调用预算不超过 45 秒。 |
| `succeeded` | 已创建并成功绑定原空间，可查看小程序。 |
| `partial` | 微信已创建且 AppID 已知。未取得凭据时 `recovery=authorize_existing`，引导已有账号授权。凭据已存但绑定未完成时 `recovery=contact_platform`，引导平台核对归属。结果页提供 AppID 复制。 |
| `failed` | 微信明确拒绝创建，或提交前已确认无法继续。展示对应原因。 |
| `expired` | 扫码确认前已超过有效期，可重新发起。 |
| `cancelled` | 发起人在微信提交前取消，旧链接不能再创建。 |
| `unknown` | 已提交但服务端无法确认是否创建。禁止再次消费该尝试和 ticket。提示核对微信进度并提供尝试编号。 |

已过处理截止的 `unknown` 或未解决的 `partial` 继续保留来源槽位。同一来源的下一笔必须提交与当前槽位匹配的 `acknowledge_attempt_id`，同事务接替槽位，前一笔结果仍可查询。其他来源可正常发起。带 AppID 的部分成功可通过只读查验当前授权有效、归属仍为发起空间后显示为成功。再次发起时，`Start` 在取得来源槽位的事务中复核该条件并接替已解决的槽位。查询结果仅执行读取。

## 评审与回归重点

1. 微信可能在客户端断连或超时后完成创建。重复回跳、刷新、并发及服务重启须保护注册名额。
2. 发起后账号失权、空间停用、来源转移或撤销授权时，旧回跳不能启动注册。
3. 已有新 AppID 时，兑换失败、AppID 不符和归属冲突应报待授权，保留注册结果供排查。
4. 回跳参数、微信返回携带的凭据和原始错误消息不能进入 Nginx、Go 日志、审计和结果页。
5. 原标签页退出或切换空间后，固定回到发起空间。按 AppID 通知同一空间账号刷新，从其他空间读取结果失败。

### 任务 1 · 接入微信注册和指定 AppID 的现有兑换

**文件** `wx-component-pro-server/pkg/wxopen/fastregister.go`、`fastregister_test.go`、`internal/authflow/{service,exchange,claim_test}.go`、`internal/bootstrap/providers.go`。

**接口** `(*wxopen.Client).FastRegisterMiniProgram(ctx context.Context, token, ticket string) (wxopen.FastRegistration, error)`。返回 `AppID`、`AuthorizationCode` 和 `Verified *bool`。增加 `(*authflow.Service).ExchangeExpected(ctx context.Context, code, expectedAppID string) (string, error)` 及 Registry 的对应委托。

- [x] 写 `TestFastRegisterMiniProgram`，用 `httptest` 核对一次 POST、`access_token` 查询键和仅含 `ticket` 的请求体。覆盖官方表格布尔值、示例字符串布尔值、缺失值、明确微信错误、超时、无效 JSON 和只有 AppID 无授权码的响应。写 `TestExchangeExpectedRejectsMismatchedAppID`，断言微信返回和缓存返回不匹配时不继续写新凭据或归属。
- [x] 运行 `go test ./pkg/wxopen ./internal/authflow -run 'FastRegisterMiniProgram|ExchangeExpected'`，现有代码应因接口尚未定义而失败。
- [x] 复用底层 `PostJSON`，确保该注册调用无业务自动重试。用阶段区分「微信明确拒绝」和响应不明，保留已知 AppID。对外映射微信错误码，避免将原始响应或 `errmsg` 传给上层日志。布尔字段支持 `true/false` 与 `"true"/"false"`。
- [x] 复用现有兑换锁和排序。新增校验放在读缓存返回与 `SaveRefreshToken` 前，避免注册链路修改无关授权方凭据。原 `Exchange`、授权事件和 `/inner` 调用继续使用原行为。注册分支的兑换上限为 20 秒，并受外层处理截止约束。因 Redis 拿锁失败或缓存读取失败且已明确未请求微信时，可以在原预算内重试锁或读取。兑换已发出时沿用现有去重及失效令牌处理。
- [x] 运行 `go test ./pkg/wxopen ./internal/authflow ./internal/bootstrap`，注册字段、错误映射输入及旧授权链测试通过。

### 任务 2 · 持久化尝试并接入空间 API

**文件** `wx-component-pro-server/internal/mpregistration/{model,repository,service}.go`、`internal/userapi/{api,mp_registration}.go`、`internal/authorizer/tenants.go`、`cmd/server/{tenant_auth,main}.go`、`sqls/develop/develop.sql` 及相邻测试。

**接口** 注册域提供 `ListSources(ctx, tenantID)`、`Start(ctx, actor, sourceAppID, returnOrigin, acknowledgeAttemptID)`、`Latest(ctx, actor)`、`Get(ctx, actor, attemptID)`、`Confirm(ctx, actor, attemptID, state, ticket)`、`Cancel(ctx, actor, attemptID)`，由用户 API 传入已验证的租户和操作者。通过 `Registry.AuthorizerTokenProvider()` 获取来源公众号令牌。回跳地址为 `/tenants/:tid/mini-program-registration/:attempt_id`。

- [x] 补 `TestRegistrationSources`、`TestRegistrationConfirmScope`、`TestRegistrationConfirmStates` 和 MySQL 的 `TestRegistrationDurableConfirm`。覆盖普通成员、其它租户、非发起人、权限撤回、停用、缺资料、授权失效、缺权限集 27、来源非公众号、来源迁移、相同 ticket 不同尝试、取消与确认竞争、两个确认并发、处理时间边界、他人创建后的旧确认扫描票、失联后他人发起冲突、旧确认编号不能越过新槽位、人工修复后只读反映成功和进程中断。对微信调用次数与 AppID 归属作断言。分别执行下方目标测试，接口尚未定义是预期失败。
- [x] 加 `mp_registration_attempt`，含 idgen 主键、来源 AppID 和名称快照、空间 ID、操作者 ID、state 摘要、可空唯一 ticket 摘要、状态、结果 AppID、认证状态、恢复指引、请求 ID、截止时间及时间戳。用 `(tenant_id, account_id, id)` 索引取最新结果，用 `(source_appid, created_at)` 供平台按来源和时间查验，用可空唯一 `active_source_appid` 管理槽位。按数据库时间规范化逾期状态。取消、明确失败、扫码前已过期或成功可释放槽位。等待和处理中禁止接替，未解决的 `unknown` 或 `partial` 需要精确匹配的确认编号，接替和新建在同一事务完成。迟到的真实结果只更新自己的尝试，写入仅限原 `processing` 或 `unknown`，不动更新的槽位。
- [x] 候选与写请求共用资格判断。以服务器保存的资料为准，要求有效授权、公众号类型、`verify_type_info.id=0` 和权限集 27。用已保存的微信资料正文区分缺失字段与值为 0 的微信认证，历史资料缺失时提示重新授权更新资料。只选本空间账号，当前权限上限为管理员，无普通成员分配分支。实时认证、权限、主体类型和额度由微信接口裁决。
- [x] 发起时生成 32 字节随机 state，保存 SHA-256 摘要。校验 `return_origin` 是无用户名、路径、查询和 fragment 的根源地址，主机在 `USER_AUTH_REDIRECT_HOSTS` 内，正式环境 HTTPS。服务端按尝试构造固定回跳地址。官方链接使用 `component_appid`、来源 `appid`、`copy_wx_verify=0` 和 URL 编码的 `redirect_uri`。
- [x] 确认时先复核权限、主体及 state，取来源令牌，再以 `status=awaiting_confirmation AND expires_at > CURRENT_TIMESTAMP(6)` 条件更新取得调用权并写入 ticket 摘要。写入处理截止并按数据库时钟计算 60 秒。已处理的同一尝试返回结果，重复 ticket 不能取得调用权。进入处理后使用独立于浏览器断开的 45 秒总预算。注册 HTTP 最多 10 秒，兑换最多 20 秒，归属事务最多 5 秒，剩余时间用于落库。部署按大于 60 秒的确认响应等待时间核对，代理 504 和前端断网均先 GET 尝试。请求发出后服务端无自动重试。处理截止后未持久化 AppID 显示 `unknown`，已保存则显示 `partial`，两种状态都保留来源槽位待核对。取消用同一行状态条件，不能改写已进入处理的尝试。
- [x] 微信成功且有合法 AppID 时先保存创建结果和认证状态，再用内存中的授权码通过 `ExchangeExpected` 换取凭据并记录凭据已获。调用归属事务前重新校验账号状态、工作空间权限和来源归属。只有绑定成功才写 `succeeded`。缺少授权码、兑换失败或 AppID 不符显示「前往已有账号授权」，授权成功而归属失败显示联系平台。存储阶段异常使用请求 ID 和已知 AppID 记录脱敏事件。明确失败须有提交前证据或微信明确的错误码。覆盖微信返回 61057 时将本次判为明确失败并提示「微信还有一笔注册正在处理，请稍后再试」。其余结果不明。读结果时按当前有效授权和归属反映已人工恢复的尝试，后续仍调用原有权限检查。
- [x] 在 `userapi` 注册全部接口。现有审计中间件记录 `mp.registration.start`、`mp.registration.confirm`、`mp.registration.cancel`。审计详情只含尝试 ID、来源 AppID、结果分类和请求 ID。部署资料提供按尝试 ID 或来源与时间读取记录的只读 SQL。已有凭据的归属冲突走管理端现有授权方归属维护，未取得凭据时由账号管理员重新授权。
- [x] 运行 `go test ./internal/mpregistration ./internal/userapi ./internal/authorizer`。以本地 MySQL 和 Redis 按仓内的 integration 约定执行 `go test -tags integration ./internal/mpregistration -run TestRegistrationDurableConfirm`，断言真实并发只有一个更新赢得创建权，重启服务后结果仍可读取。验证开发迁移可重复部署。

### 任务 3 · 落地已确认的工作台流程

**文件** `wx-component-pro-console/src/pages/{Accounts,MiniProgramRegistration}.tsx`、`src/lib/miniProgramRegistration.ts`、`src/{main,workspace}.tsx`、`src/styles.css`、相邻测试、`docker/nginx.conf.template`。父仓 `docs/{code-map/console,code-map/server,capability-inventory,deployment}.md` 和对应功能清单。

- [x] 写 `captureRegistrationReturn` 和注册页面交互回归，覆盖初次读取立即清除查询、字符串长 ID、重复挂载、空列表和重试、来源选择、发起失败、切换空间、明确失败、部分成功、结果不明、浏览器后退与结果页刷新。运行 `npm test -- src/lib/miniProgramRegistration.test.ts src/pages/MiniProgramRegistration.test.tsx`，现有代码应因尚未定义入口而失败。
- [x] 使用 `AuthorizationDialog` 增加注册入口，按确认稿实现 560px 主体弹窗、按名称及 AppID 筛选、焦点、读取状态与确认。提示资格不足的账号不会列出。同步打开新标签，清除 `opener` 后再导航到微信，发起失败关闭空白页并保留原窗口选择。等待期间显示进度和取消，关闭或切换空间停止该页轮询。重新打开从 latest 读回。选择另一个小程序时保留旧结果深链。遇 `review_required` 时在弹窗保留主体、显示冲突尝试编号，勾选「我已核对上一笔注册结果」后才允许提交返回编号发起新尝试。等待或处理中的冲突显示查看进度或联系发起人。
- [x] 在应用挂载前捕获固定回跳路径的 `state/ticket` 并替换 URL，参数仅存当前页面内存。把 attempt ID 留在结果路径，已登录且工作空间验证成功后才 POST。短暂网络故障可在仍持有票据的当前页面显式恢复同一尝试。无票据的刷新或深链只 GET 结果。当会话过期时保留干净的结果路径供重登，从那里查看进度，凭证已丢失时提示等待现有尝试过期再重新发起。导航挂回跳路由且排除账号高亮。
- [x] 弹窗和回跳页共用结果内容，覆盖全部状态。沿用 `Typography.Text` 的 `copyable` 复制 AppID，账号尚无昵称时沿用现有 AppID 回退。回跳不调用会写最近空间偏好的 `open`。结果页提供关闭本页与返回发起工作台，移除原型演示控件。新窗口确认成功后由主请求发布一次现有 `notifyAuthorized(tid, appid)`。断连、504、GET 和浏览器后退通过尝试查询恢复状态。原窗口等待时用轮询确认终态，必要时静默重读本空间侧栏，保证主请求页面退出后成功仍能显示。
- [x] 在工作台 Nginx 关闭回跳路径的访问日志，并在该 HTML 的响应上设置 `Referrer-Policy: no-referrer`，防止应用执行前的同源资源请求或错误页携带查询串。部署反代及前置网关也过滤回跳查询和 Referer。验证回跳页面加载的第一个资源请求、Go 路径日志、代理访问日志、审计及浏览器后退历史均不含凭据。
- [x] 运行 Node 24 的 `npm run typecheck`、`npm run lint`、`npm test` 和 `npm run build`，并运行服务端 `gofmt -l .`、`go vet ./...`、`golangci-lint run` 和 `go test ./...`，按仓要求全部通过。用实际运行的工作台在 1120px、1440px 模拟微信回票，覆盖原确认稿和跨标签授权刷新。记录真实微信联调实际结果或环境缺项。
- [x] 按代码地图维护技能更新并核对服务端、工作台地图。只勾选本批交付的复用主体注册。若提交子模块，按父仓规则同步对应指针与文档。

## Claude 联合评审

首轮评审提出处理时限、同主体跨成员去重、部分成功恢复、等待中取消、成员范围和结果页验收等问题。已核实普通成员无法获得 `authorizer.authorize`，回跳页可避开最近空间偏好的写入。修改后补充等待、取消、同主体确认、两种部分成功、空列表和回跳页截图。

Claude 复审结论为「通过，可以开工」。复审后的细节已落实为事务内接替已恢复的槽位、61057 在途提示与回归，以及冲突编号展示。Chrome 中的 1120px 和 1440px 原型检查已通过，包括键盘筛选、失败重试、重新打开进度、取消、核对确认和成功跳转。真实微信联调仍按指定主体单独验收。


## 实现复核与验证

- 独立代码复核发现权限核对与取得调用权、归属事务之间存在竞争窗口。复核后在两处事务中锁定并检查空间、操作者、角色权限和来源。绑定时检查新账号仍有效授权，资料读取失败时仍保留正确的小程序类型。禁止注册 POST 跟随 HTTP 重定向。
- MySQL 8.0 和 Redis 集成测试通过。覆盖并发确认、同票据跨尝试复用、过期、取消、微信在途拒绝、待确认后的来源冲突、权限在事务前撤回和归属前取消授权。开发 SQL 通过 `admin-cli execute-sql` 重复执行。
- Chrome 以 1120px、1440px 运行实际工作台并拦截微信响应。验证弹窗选择、无候选和重试、进度恢复、回跳清理、取消与同主体核对、其他空间隔离，以及确认请求收到 504 后后台完成并刷新原空间。已核对 Nginx 回跳响应及确认接口超时配置。
- 服务端格式、Go vet、golangci-lint、Go 单测，以及工作台 Node 24 类型检查、ESLint、34 项测试和构建均通过。当次真机微信注册尚未执行，等待指定测试主体。
