# 微信工作台账号侧栏与添加授权实施计划

> 实施时用 `superpowers:subagent-driven-development` 或 `superpowers:executing-plans` 逐项执行本计划。

**目标** 将单独的微信账号总表替换为侧栏导航，同时让添加弹窗的六个授权按钮直接可用。

**实现** 工作空间外壳共享账号读取和弹窗入口，侧栏只负责分组、选中和展开。沿用账号详情路由与授权请求，使用同工作空间现有广播通道刷新账号。

**技术栈** Node 24、React 19、Ant Design 6、Vite 7、Vitest。

**设计** [微信工作台账号侧栏与添加授权设计](../specs/2026-12-06-console-account-sidebar-design.md)

## 全局约束

- 在当前父仓和工作台 `develop` 分支及工作树执行，禁止新建分支或工作树。所有 API、服务端权限、数据表和授权回跳地址沿用现有契约。
- 桌面视口最小 `1120px`，侧栏 `168px`，添加授权弹窗 `840px`。走现有 Ant Design 主题变量，沿用居中弹窗。AppID 在详情中保留 `Typography.Text copyable`，侧栏链接内只展示文本。
- `authorizer.authorize` 控制添加和重新授权。失效账号保留导航入口。当前工作空间及成员分配取服务端响应。

## 评审重点

- 旧公众号类数据和选中第四条时，账号仍可通过折叠态导航，且每组最多 3 条。由任务一静态渲染和浏览器验证覆盖。
- 手动展开、深链进入、切换页签和切换空间分别验证焦点、选中项和状态范围。由任务一浏览器验证覆盖。
- 旧表入口、移除后回退和电脑授权回跳保持正确 `tid`，成功打开实际 `appid`。由任务一浏览器验证覆盖。
- 六个按钮向两条链路发送正确的 `auth_type`，电脑请求失败能再发起，关闭或二维码终态时停止轮询。由任务二请求断言覆盖。
- 成功广播只刷新同一工作空间，原标签页的侧栏和当前账号详情能够看到更新。由任务二跨标签和同标签状态验证覆盖。

### Task 1 将账号列表置于导航

**文件** 工作台 `src/workspace.tsx`、`src/pages/Accounts.tsx`、`src/pages/ScanCode.tsx`、`src/lib/useRequest.ts`、`src/styles.css`、`src/pages/Accounts.test.tsx`，新增 `src/AccountNavigation.tsx` 和针对分组的静态渲染测试。

**接口** `useWeChatAccounts(id: string | null)` 保留 `[请求结果, 重试]`，仅在已取得当前工作空间详情时调用列表接口。`AccountNavigation` 接收工作空间 ID、`WeChatAccount[]`、可选当前 AppID，负责分组与展开，外壳负责组头和请求状态。`Workbench` 从外壳接收同一请求结果、重试和弹窗打开回调，`AccountDetail` 接收 `onReauthorize(account)` 与 `onRemoved()`。

- [x] 在 `src/AccountNavigation.test.tsx` 添加 `每组最多显示三条并保留当前账号` 和 `缺少 service_type 的账号仍可访问`。用 `MemoryRouter` 与 `renderToStaticMarkup` 断言有 4 个小程序时折叠显示前两条加已选第四条，第三条隐藏并显示「查看更多（1）」，服务号独立计数，旧公众号类和长名称的可访问文本保留。运行 `npm test -- src/AccountNavigation.test.tsx`，旧代码应因缺组件或缺分组失败。
- [x] 实现 `AccountNavigation`。按 `wechatType` 和已有接口顺序分组，通过真实 `Link` 跳账号详情；严格按外壳传入的 AppID 写入 `aria-current`。类型的展开状态仅存于其导航组件实例。可展开按钮使用 `aria-expanded` 和 `aria-controls`，用 `event.detail === 0` 区分键盘展开并聚焦第一个新显示条目，收起后保留按钮焦点。补齐样式和标题、圆点与名称截断规则。
- [x] 在 `WorkspaceShell` 的工作台与其他菜单之间接入账号分组，区块标题及有权时的「＋」常驻以支持首次添加。外壳用 `useMatch('/tenants/:tid/authorizers/:appid/*')` 提取账号并排除 `return`，把 AppID 传给导航。同一份列表供工作台首页使用。给 `useRequest` 添加显式选项，使账号列表和详情在同路径后台重取时保留上次成功值；首次加载、换路径和重取终态继续沿用现有状态。添加和重新授权对话框提升至外壳，由导航「＋」、工作台快捷入口或详情共同打开。保留现有 `WorkspaceShell key={tid}` 及账号请求对工作空间详情成功状态的依赖。
- [x] 精确匹配旧总表路由 `authorizers`，改为到当前工作台的 `replace` 跳转。移除旧表组件、样式、`state.authorized` 和该页成功提醒。保留 `/authorizers/return`、账号详情和所有子页。失败的回跳结果提供工作台链接，电脑版成功结果链接到 `authorizerPath(tid, appid)`。扫码结果接入现有返回字段 `appid?: string`，改用「查看账号」进入对应详情，缺少 AppID 时「完成」关闭弹窗。账号概览增加权限内的「重新授权」，移除详情返回按钮和工作台「查看全部」。删除成功调用 `onRemoved` 刷新列表并回工作台，失败留在确认弹窗原位。
- [x] 运行 `npm test -- src/AccountNavigation.test.tsx src/pages/Accounts.test.tsx src/lib/authorization.test.ts`。启动本地 Vite，用浏览器接管同源演示 API，验证角色、加载、空、失败重试、展开、键盘、深链、移除、旧地址与空间切换。分别检查 `/authorizers`、`/authorizers/`、`/authorizers/return?…`、`/authorizers/:appid/versions`，再在弹窗打开时通过浏览器历史切换工作空间。工作台和侧栏共用一次账号请求。补验无权工作空间的旧表地址和授权回跳，保留工作空间错误提示，并断言不读取账号列表、不发送认领请求。

### Task 2 将添加弹窗改成三个并排的授权入口

**文件** 工作台 `src/pages/Accounts.tsx`、`src/pages/ScanCode.tsx`、`src/lib/authorization.ts`、`src/styles.css`、`src/lib/authorization.test.ts`，父仓 `docs/code-map/console.md`。

**接口** 单个 `AuthorizationDialog` 继续由外壳挂载，通过 `account: WeChatAccount | null` 区分重新授权和添加。`authorizationType(kind)` 为小程序返回 `2`，其余现有公众号类类型返回 `1`。扫码通过 `onSuccess(appid?: string)` 通知刷新，用户点「查看账号」时再通过 `onReturn(appid: string)` 进入详情。`notifyAuthorized(tid: string, appid?: string)` 发布带 AppID 的刷新通知。

- [x] 在 `src/lib/authorization.test.ts` 断言 `authorizationType('小程序') === 2`，`authorizationType('公众号')`、`authorizationType('服务号')` 和 `authorizationType('公众号类')` 均为 `1`。运行 `npm test -- src/lib/authorization.test.ts`，旧代码应因缺少映射入口失败。
- [x] 添加 `authorizationType`，在按钮回调中直接传入当前类型。添加模式使用并排三列卡片及 Ant Design 的应用、文章、客服图标，每列横向放「电脑授权」和「微信扫码」，无障碍名称包含号种。保留工作空间名称与创建账号链接。重新授权仍展示已知账号的两种方式。电脑授权仍同步打开空白新标签后请求现有 auth-url，提交中仅触发按钮 loading，其余入口 disabled，失败关空白页并保留错误和重试。关闭弹窗或切换空间时取消未完成的取链接请求并关闭等待中的空白页。扫码进入现有 `ScanCode`，全程沿用被点击入口的 `auth_type`。
- [x] 在 `src/lib/authorization.ts` 共用现有 `wechat-authorization:<tid>` 通道。一次电脑认领或一次扫码成功只通过独立发送实例发布一次含 AppID 的成功事件；同页及其他同空间标签页的监听实例各刷新一次账号导航，详情只刷新命中 AppID 的账号。不再额外调用本页列表刷新。扫码轮询通过 `useEffectEvent` 调用成功通知，外壳重渲染不会重新发起扫码。打开状态直接传给 `ScanCode`，关闭即触发清理并 abort 当前请求，`afterClose` 只清理弹窗自身。保留扫码成功提示和任务一的详情入口。
- [x] 用 Chrome 在 1120px 与 1440px 对照确认稿，验证图标、两按钮同行和弹窗标题、关闭及第一个授权按钮的焦点顺序。通过 Ant Design Modal 的 `focusable.focusTriggerAfterClose` 恢复原触发焦点。拦截六个操作的请求核对 `2/1/1`。延迟电脑授权链接和扫码 GET 响应，关闭弹窗后断言请求取消、没有下一次轮询及迟到的成功通知。覆盖弹窗被浏览器拦截、接口拒绝、扫码成功/失败/过期和电脑认领成功及失败。用同租户与异租户标签页验证一次成功只触发一次同空间刷新，独立的两次授权各刷新一次，当前分组和焦点保留，扫码过程中外壳刷新不增加发码请求，扫码成功能打开实际账号。
- [x] 在 Node 24 运行 `npm run typecheck`、`npm run lint`、`npm test`、`npm run build` 和 `git diff --check`。按代码地图维护技能更新并核对工作台导航、兼容入口和授权路径。若提交工作台，按父仓规则立即同步子模块指针并带上本设计和计划。

## Claude 联合评审

Claude CLI 联评后，计划补入同路径重取保留内容、按实际 AppID 刷新详情、扫码取消时终止请求、稳定的扫码成功回调、空账号区块常驻、独立广播实例去重和旧地址的权限验收。源码核实 `WorkspaceShell` 已按工作空间 ID 重挂，扫码成功响应已返回 AppID。修订版经 Claude CLI 复审，无开工阻塞项。

改造前用 Node 24 运行了现有账号详情和授权回跳测试，两组共 13 项通过。

## 实现复核

- 独立复核发现浏览器后退会重复发布认领成功，离开回跳页后完成的认领未发布通知，以及已打开的权限集未同步刷新。用 Chrome 复现后，将通知绑定到认领请求本身，并按匹配的 AppID 刷新当前权限集。回归场景全部通过。
- Chrome 在 1120px 和 1440px 对照确认稿，使用同源模拟反馈验证导航、键盘焦点、老地址、移除、六个授权入口、取消、失败重试、成功跳转和工作空间刷新范围。截图存于 `.superpowers/sdd/2026-12-06-console-account-sidebar/`。
- Node 24 类型检查、Lint、Vitest 29 项测试、生产构建和差异检查通过。构建仍有已有的主包超过 500 kB 提示。代码地图和工作台开发规范已同步。
