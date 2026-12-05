# 微信工作台账号详情实施计划

> **实施方式** 当前 `develop` 工作树内直接执行。用 `executing-plans` 跟踪任务，`test-driven-development` 验证有行为变化的路径。

**目标** 实现已确认的全宽账号详情原型，将域名和隐私拆为独立页签。

**结构** `AccountDetail` 继续管理详情路由、页头和概览。`AccountTools` 按页签载入既有页面，版本弹窗和设置写入沿用现有实现。

**技术栈** React 19、Ant Design 6、React Router、Vitest、Node 24.22.1。

**设计** [微信工作台账号详情改版](../specs/2026-12-05-console-account-detail-design.md)

## 约束和评审重点

- 保留 `/domain` 深链。`/domain` 和 `/privacy` 分别只请求对应的 API，且仅小程序路由可见。
- 保留权限集页面内容，以及公众号和没有写入权限的成员的现有入口限制。
- 审核中的版本有可能同时存在新的体验版和旧的线上版。保留四槽操作前提和审核结果与发布阶段的区别。
- 域名生效数据缺失时显示「微信未返回」。存在真实生效列表时才做差异标记。
- 隐私更新默认以 `setting_list: null` 保留存量条目。转发更新保留一次性密钥展示和停用、重置、删除各自的含义。
- 保持工作台 1120 px 桌面起步、Ant Design Token 和内置复制交互。使用已有依赖与服务端接口。

## 账号壳与独立配置页

- [x] 在 `wx-component-pro-console/src/pages/Accounts.test.tsx` 增加直接访问 `domain`、`privacy` 的回归测试。断言对应标题及单独接口读取，并验证公众号、无转发权限成员和未知页签回到账号概览。以 `effective: null`、空数组和有差异数据三档核对域名。先运行 `npm test -- src/pages/Accounts.test.tsx`，确认旧代码的交叉读取和隐私地址失败。
- [x] 修改 `src/pages/Accounts.tsx` 的 `AccountDetail`。补齐隐私页签，复用现有参数路由；新增账号页头、返回链接、账号信息和授权管理行。保留现有权限集内容。为刷新、移除保留权限与原有操作结果。
- [x] 修改 `src/pages/AccountTools.tsx` 的 `Section` 联合类型和分发逻辑。让 `src/pages/MPSettings.tsx` 的 `MPSettings` 根据 `section: 'domain' | 'privacy'` 分发到单个编辑器。域名使用三列表格；隐私分组展示设置和条目；成功与错误反馈留在各自页面和弹窗。

## 版本、审核和事件转发

- [x] 以模拟 `/slots`、`/versions` 和 `/audits` 的本地浏览器检查覆盖各栏操作、审核结果文案和反馈展开。先执行当前版本，验证主路径能捕获差异。
- [x] 修改 `src/pages/AccountTools.tsx`。把版本操作放入对应的四栏，提交代码和同步审核位于标题行。版本表保留版本、说明、阶段、创建时间和分页。审核表使用审核结果，保留审核单号并以内联展开显示驳回详情。保留 `VersionAction`、体验二维码及现有 API。
- [x] 修改 `src/pages/Dispatch.tsx`。未配置使用当前页空态。已配置拆出接收配置及签名密钥管理，保留启停、一次性密钥和危险确认。编辑失败保留表单；删除成功返回空态。
- [x] 修改 `src/styles.css`，仅以账号详情相关类实现全宽对齐、四栏和分组行。使用 Ant Design Token 并保留现有键盘焦点。

## 验证与交付

- [x] 按 `code-map-update` 更新父仓 `docs/code-map/console.md`，记录两个独立配置页和对应文件。
- [x] 从 `wx-component-pro-console` 使用 Node 24.22.1 执行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。在父仓和子仓运行 `git diff --check`。
- [x] 启动本地工作台，对照确认稿验证 1120、1440、1800 px 视口。用模拟账号验证权限、返回列表、页签和配置请求隔离、版本弹窗、审核反馈、失败保留隐私草稿、`setting_list: null`、转发停用、重置一次性密钥和删除后回到空态。联合评审用同一版设计和计划，复核会影响交付的问题。

## 评审与验证结果

Claude 联合评审后补齐四栏权限、空态和接口验证，复审通过。独立代码审阅确认了重新提审可能继承前一次审核时间，已增加回归验证并修正展示。

工作台类型检查、Lint、27 项测试和构建通过。模拟接口的浏览器验证覆盖全部改版页、1120、1440 和 1800 px，以及配置写入、失败保留草稿、弹窗焦点和一次性密钥。
