# 微信工作台顶栏实施计划

> 执行时使用 `superpowers:executing-plans` 或 `superpowers:subagent-driven-development` 跟踪下面的步骤。

**目标** 将用户确认的 B 版应用到微信工作台顶栏，保留已有会话、工作空间和通知行为。

**实现** 调整工作空间顶栏的现有 JSX 和 CSS，沿用 Ant Design 的 `Button`、`Avatar` 和 `Dropdown`。空间外顶栏共用 `AccountIdentity` 与 `NotificationTrigger`。

**技术栈** Node 24、React 19、Ant Design 6、Vite 7、Vitest。

**设计** [微信工作台顶栏设计](../specs/2026-12-05-console-header-design.md)

## 约束

- 在父仓和工作台现有 `develop` 工作树执行。布局使用 52px 顶栏、34px 控件、8px 圆角和 1120px 桌面起步。样式沿用现有主题 Token。
- 保留 `/tenants/:tid/notifications`、`/notifications`、`/tenants`、账号与安全路由、创建工作空间和退出登录回调。

## 实施与验收

涉及 `wx-component-pro-console/src/workspace.tsx`、`src/ui.tsx`、`src/pages/Spaces.tsx`、`src/styles.css` 和身份渲染测试 `src/ui.test.tsx`。沿用 `AccountIdentity({ account }: { account: Account })` 和 `NotificationTrigger({ to }: { to: string })`。

- [x] 给 `AccountIdentity` 添加静态渲染测试。用含 emoji 的昵称断言头像保留完整首字符、同时展示昵称和脱敏手机号。空白昵称时断言用户图标和单行手机号。两种情况下均断言原始手机号未进入 DOM。运行 `npm test -- src/ui.test.tsx`，旧版应因缺少头像而失败。
- [x] 在 `src/ui.tsx` 将身份图标换成 27px `Avatar`，用 `Array.from(nickname)[0]` 取首字符，沿用现有脱敏和昵称去空格逻辑。铃铛固定为 34px 方形，沿用 `aria-current`。运行 `npm test -- src/ui.test.tsx src/pages/Spaces.test.tsx`，两组测试通过。
- [x] 在 `WorkspaceShell` 用 flex 操作组替换顶栏 `Space`。依次摆放铃铛、切换器、`aria-hidden` 分隔线和账号。切换器显示 `ApartmentOutlined`、空间名称与小箭头。对详情和列表名称分别 `trim()` 后取第一个非空值，最终回退到「工作空间」。给触发按钮完整 `title`，无障碍名称为「切换工作空间，当前为{名称}」。复用现有菜单回调和禁用条件，通过 `selectedKeys` 和勾选图标标记当前 `tid`。用 `popupRender` 在账号操作上方复用 `AccountIdentity`，身份块为普通文字。两处设置 `placement="bottomRight"`、`autoFocus`、`aria-haspopup="menu"`，用 `open` 和 `onOpenChange` 同步 `aria-expanded`。
- [x] 在 `src/styles.css` 使用现有主题变量实现控件、图标盒、选中、悬停、聚焦和省略样式。34px 高的控件压缩纵向内边距，保持两行文字居中。工作空间触发文字上限 176px，账号昵称上限 118px。空间菜单宽度上限 288px、高度上限 320px，长名称可省略并显示 `title`，菜单可纵向滚动。保留品牌的收缩和省略。`EntryHeader` 继续直接展示账号和退出按钮，复用相同尺寸和对齐。
- [x] 用 Chrome 打开真实 `npm run dev` 页面对照 B 版，使用本地服务或浏览器内的演示响应覆盖两类入口。验证 1120px、1280px 与窄窗口，长空间和品牌名截断、菜单内长名称、20 个以上空间滚动、长昵称、无昵称、当前空间和停用项。断言触发按钮的完整无障碍名称，检查详情加载、空名称和失败时的回退。键盘走完两处菜单和铃铛，检查方向键跳过身份块、Escape 回焦、通知选择态、账号菜单操作及退出确认。点选可用空间并检查路由和最近使用记录，打开空间列表及创建弹窗。截图保存在 `.superpowers/brainstorm/console-header/`。
- [x] 在 Node 24 运行 `npm run typecheck`、`npm run lint`、`npm test`、`npm run build` 和 `git diff --check`，全部退出 0。检查代码地图涉及的入口、接口和核心类型。按父仓指针约定处理本次提交和对应文档。

## Claude 联合评审

Claude CLI 完成业务、UI 和计划联合评审，结论为无阻塞项。计划补入完整无障碍名称、空名称回退、身份块语义、菜单展开焦点、长列表和首字符测试。用实际浏览器核对路由与回调，保留现有手机号约束与当前空间选中行为。

## 实现复核

- 独立代码复核提出两项无障碍问题。当前空间的菜单项通过 `aria-current` 标记，重复激活通知铃铛会把焦点移回通知标题。两项均已在实际页面验证。
- Chrome 通过演示 API 响应走完两种桌面宽度、两个下拉、长名称和长列表、通知入口、创建空间入口、账号与安全和退出登录。截图存于本地原型目录。
- Node 24 的类型检查、Lint、Vitest 15 项测试、生产构建和差异检查均通过。构建提示主包超过 500 kB，浏览器保留已有的 Ant Design List 弃用提示。
