# 管理端上传代码弹窗实施计划

> 在当前 `develop` 工作树直接执行。按项目的 `ui-design-workflow`，先进行 Claude 评审，再以 `executing-plans` 执行。

**目标**是实现已确认的[上传代码弹窗设计](../specs/2026-12-06-admin-commit-dialog-design.md)。

**范围**为管理端 `AccountVersionsPage.tsx`、`CommitDialog.tsx`、现有页面测试，以及 `ErrorBanner.tsx` 重试按钮的 `type`。使用 React、Radix Dialog/Select、Tailwind 和 TanStack Query。沿用 `useCodeTemplates`、`useMPCommit`、`slotActions` 和现有提交字段。Node 使用 20.19.4。

## 实现与验证

- [x] 在 `src/features/account/AccountVersionsPage.test.tsx` 使用原有 `stubApi` 和路由测试入口，分别打开空槽位和已有 `trial.user_version` 的上传弹窗。断言 `getByRole('textbox', { name: /扩展配置/ })` 可见、版本说明可编辑、覆盖提示取自当前体验版。用返回空模板的 stub 验证上传按钮禁用。运行 `npm run test -- src/features/account/AccountVersionsPage.test.tsx`，预期新用例在旧界面失败。
- [x] `AccountVersionsPage` 在体验版卡片中传入原上传按钮、`appid` 和 `trialVersion={slots.data.trial?.user_version ?? null}`。`CommitDialog` 按 AppID 挂载，用 `DialogTrigger asChild` 和 `open && <CommitForm … />` 重置草稿和 mutation，复用 Radix 的焦点恢复。`CommitForm` 内调用 `useMPCommit(appid)` 并用 `DialogContent closeDisabled={commit.isPending}` 约束关闭操作。
- [x] 用 `DialogContent` 的局部 `className` 设置 `w-[min(680px,calc(100vw-1.5rem))]`。标题显示「上传代码」和目标 AppID。将 `DialogBody` 和 `DialogFooter` 放入具有 `flex min-h-0 flex-1 flex-col` 的原生 `<form noValidate onSubmit={submit}>`。版本号字段限制展示宽度，版本说明和扩展配置为常驻多行输入。页脚只在 `trialVersion !== null` 时渲染警告，提交按钮标为「上传为体验版」。
- [x] 复用模板排序、回填、骨架、重试和空库提示。已选摘要用 `user_version`、`template_id`、`templateTypeLabel`。选项限宽并保留可换行的 `user_desc` 和 `formatUnixTime(create_time)`。取消和 `ErrorBanner` 重试按钮使用 `type="button"`。上传期间取消、关闭和提交均禁用。`submit` 校验模板 ID、版本号、JSON，以 `aria-describedby` 关联行内说明与错误，聚焦首个无效字段。复用 `buildExtJSON` 的 `JSON.stringify({ ...extra, extAppid: appid })` 和现有 `commit.mutate`，成功关闭，失败在页脚显示 `ErrorBanner`。
- [x] 重跑目标测试，预期新旧用例通过。依次运行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。用 Playwright `page.route` 拦截本地 Vite 页面的 `/api/**`，模拟初始化、会话及版本接口。验证 1200×768 与 390×560、明暗主题、模板回填、覆盖与首次上传、失败保留草稿、延迟请求期间拦截关闭按钮、Escape 和点击遮罩、提交字段、成功关闭及焦点恢复。核对代码地图组件条目与真实挂载方式。

Claude 联合评审指出原生表单中的取消和模板重试按钮会隐式提交，以及取消按钮需要在上传期间禁用。上述步骤已纳入修正，也补充了窄屏错误可见性、模板选项宽度和浏览器验收方式。

实施后的只读评审发现 Radix 忽略 `SelectValue` 的 `className`。在 390 px 浏览器中复现长版本号将下拉箭头挤出边界后，把截断样式移到实际参与布局的元素上。复验通过，模板 ID、类型和下拉箭头仍可见。
