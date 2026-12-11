# 管理端侧栏与流水实施计划

> 实施方式为在现有 `develop` 工作树内执行，并先复现、再修复。
> 对应[设计稿](../specs/2026-12-11-admin-sidebar-list-design.md)。

**目标**　右侧长页面滚动时仍可查看登录信息，回调流水每页 10 条并连续编号，项目规则统一列表首列。

**约束**　沿用桌面布局、现有分页接口及组件，使用管理端 `.nvmrc` 指定版本运行质量门控。

## 侧栏与回调流水

- [x] 用本地 Chromium 和模拟数据打开 `/platform/callback-events`。配置 23 条记录，先复现短窗口下退出按钮超出视口，并确认主查询发出 `limit=50` 且表头缺少「序号」。
- [x] 修改 `wx-component-pro-admin/src/app/AppShell.tsx`。给 `aside` 增加 `sticky top-0 h-dvh self-start`，品牌区和底部操作加 `shrink-0`，中间菜单容器加 `min-h-0 flex-1 overflow-y-auto`。
- [x] 修改 `wx-component-pro-admin/src/features/platform/CallbackEventsPage.tsx`。将 `PAGE_SIZE` 改为 `10`，主表增加「序号」首列，用查询响应的 `page.offset + index + 1` 计算行号。继续用业务 ID 作行键。
- [x] 重跑浏览器检查，覆盖视口内的退出入口、页面滚动、菜单独立滚动、三页序号、末页条数和筛选重置。

## 规则与验收

- [x] 在工作区 `CLAUDE.md` 的「前端交互规范」添加规则。表格型列表页的第一列统一为「序号」，无分页列表从 1 开始，分页列表跨页连续编号。根目录 `AGENTS.md` 通过现有符号链接读取同一规则。
- [x] 在 `wx-component-pro-admin` 执行 `npm run typecheck`、`npm run lint`、`npm run test` 和 `npm run build`。检查父仓和管理端的 `git diff --check`，确认代码地图列出的文件及接口签名保持一致。
