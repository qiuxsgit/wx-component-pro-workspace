# 服务商管理端数据看板实施计划

> **执行技能** `superpowers:executing-plans` 或 `superpowers:subagent-driven-development`。

**目标** 登录默认进入平台看板，账号操作通过工作空间访问，服务商状态在顶栏常驻。

**架构** Go 服务通过管理端会话提供只读聚合。管理端通过 TanStack Query 读取数据，React Router 按工作空间组织现有账号页，ECharts 渲染趋势。

**设计** [服务商管理端布局与数据看板](../specs/2026-12-07-provider-dashboard-design.md)

## 共用约定

- 在当前 `develop` 工作树操作，保护并行改动。
- 看板按北京时间自然日生成 7 或 30 个日期桶。工作空间与账号 ID 使用字符串路由参数。
- 使用现有主题令牌、居中弹窗、登录及初始化门。后台 API 采用已有标准信封。

## 评审重点

- 数据库时区为 UTC 时，北京时间跨日的账号仍落入正确日期。
- 资料错误、类别缺失与订阅号 ID 为 0 有不同含义。存量未识别展示真实数量。
- 取消、重新授权以及工作空间注销后，历史增量仍保留，当前总量正确。
- 不匹配的工作空间与 AppID 不打开账号子页面。旧账号书签、登录回跳和失败状态有明确去向。
- 状态查询与看板互相独立。状态请求失败提供重试，令牌刷新保留确认及结果。

Claude CLI 联合评审已返回。对照源码，工作空间注销会拒绝仍有绑定账号的空间，运维页面没有全局账号详情跳转。按已确认的范围保留工作空间为唯一账号浏览入口。以下步骤明确了分类样本、归属校验、超时及会话轮询行为。接口简表评审附件是实施前的现状，撤销的接口在任务 3 一起移除。

## 任务 1 · 聚合接口与旧管理端授权入口

- [x] 在 `wx-component-pro-server/internal/adminapi/dashboard_test.go` 测试窗口参数、北京时间午夜和资料分类。补一组真实 SQL 集成用例覆盖已注销空间、取消授权、历史授权和空日期桶。
- [x] 运行 `go test ./internal/adminapi -run Dashboard` 并确认新行为尚未实现。
- [x] 在 `internal/adminapi/dashboard.go` 注册并实现 `GET /platform/dashboard?days=7|30`，默认 30，其他值返回 400。返回 `totals` 的 `users`、`workspaces`、`authorizers`，`account_types` 的 `mini_programs`、`mini_games`、`official_accounts`、`service_accounts`、`unknown`，以及按日排序的 `series`，每条包含 `date`、`users`、`workspaces`、`authorizers`。读取 `account`、`tenant`、`authorizer` 和 `authorizer_token`。用 `authorizer_token.created_at` 统计首次授权，取消和重新授权均保留这一列。通过 Go 驱动的 `loc=Local` 按本地存储时间读取，再换算业务日期。分类使用已明确的微信资料字段，缺失归待识别。
- [x] 在 `internal/adminapi/templates.go` 和相关管理端授权处理代码撤销 `GET /platform/auth-url`、`POST /platform/authorizers/claim`。更新仅覆盖旧路由的测试，保留归属迁移与客户侧授权覆盖。原微信回调和内网接口保持现有契约。
- [x] 运行聚合、授权路由和既有 adminapi 单测，检查成功和失败信封。

## 任务 2 · 首页、工作空间路由和顶栏

- [x] 在 `wx-component-pro-admin/src/app/boot.test.tsx` 与工作空间测试覆盖首页默认路由、不匹配的工作空间账号路径、状态弹窗及保留的登录回跳。运行相关 Vitest 用例确认失败。
- [x] 在 `src/app/router.tsx`、`gates.tsx`、`AppShell.tsx` 落地首页、侧栏和兼容跳转。账号 UI 路径采用 `/customers/tenants/:tid/authorizers/:appid`，旧账号路径回工作空间列表。先查询 `GET /tenants/:tid` 的完整授权方列表，确认匹配后才挂载 `AccountLayout` 的账号查询和子页面。此检查用于管理界面导航，底层接口仍按管理员会话鉴权。账号功能内链接复用新路径，保持已有详情操作。
- [x] 在 `src/features/customers/TenantDetailPage.tsx` 增加「查看账号」和返回链，保留成员、角色权限及启停。把 `PlatformStatusPage` 的状态详情迁移至顶栏弹窗，沿用 `usePlatformStatus`、`useRefreshComponentToken` 和失败反馈。状态自动轮询不延长服务端会话，不从正在操作的页面触发全局登录跳转。接口失败与组件异常分别显示。
- [x] 加入 `echarts`，通过 `echarts/core` 引入折线、坐标轴、工具提示及 Canvas 渲染。实现 `src/features/platform/DashboardPage.tsx` 和趋势图组件，`src/lib/queries.ts`、`types.ts` 接入任务 1 的契约。用户、空间、授权总量及授权构成均根据响应渲染。左右方向键调用 ECharts 提示并播报日期和值。切换区间期间保留总量，趋势仅标注实际已返回的数据范围，失败后可重试。主题和尺寸变化时更新实例，卸载时释放。
- [x] 在 `src/styles/tokens.css` 使用确认稿的数据色。删除旧授权和全局账号导航的专属前端代码。运行工作空间、引导、趋势和状态用例。

## 任务 3 · 验证与同步

- [x] 运行服务端格式、vet、lint、测试，以及管理端 typecheck、lint、test、build。并行改动相关的失败单列报告。
- [x] 运行本地管理端，按确认稿检查明暗主题、紧凑布局、7/30 天趋势、状态弹窗与工作空间账号路径。
- [x] 按仓库 `code-map-update` 约定同步管理端和服务端地图，核对各仓改动及子模块指针。

## 验证记录

管理端四项质量检查和 133 个测试通过。服务端格式、vet、lint、单测通过。隔离 MySQL 和 Redis 上的看板及工作空间归属专项集成通过。Chrome 用示例接口数据验证实现页的明暗主题、区间切换、全零日期、键盘交互、状态刷新与重试及账号路径。全量集成仍受已有 `platform_tenants_integration_test.go:405` 参数类型错误阻塞。
