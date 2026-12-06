# 注册小程序独立页实施计划

> **For agentic workers:** Use `superpowers:executing-plans` to implement and verify the tasks below.

**Goal:** 在独立的注册小程序页面发起注册、查看分步进度和历史结果。

**Architecture:** 服务端沿用持久化尝试表与现有权限，增加分页读取。工作台使用同一个页面展示发起和单笔结果，复用现有回跳地址。

**Tech Stack:** Go、Gin、MySQL、React 19、Ant Design 6、Vitest。

**Spec:** [注册小程序独立页设计](../specs/2026-12-06-mini-program-registration-page-design.md)

## Global Constraints

- 延续 `authorizer.authorize`，仅显示本人在当前工作空间发起的尝试。
- 使用当前工作树和分支，保留微信回跳地址、凭证清理及现有 `/latest` 接口。
- 使用 Ant Design 6，桌面最小宽度 1120px，无数据库迁移。

## Review Focus

- 越权、空结果和页边界由服务端验证。处理中的已创建记录以及补授权后的结果在列表和详情中对齐。
- 发起、取消、微信回跳与轮询可能交错。路由切换按尝试编号隔离，回跳仅确认匹配的编号，列表看到的状态需要及时刷新。
- 单笔记录可能属于其他页。详情按 ID 独立读取，分页不改变已打开的详情。

### Task 1 · 注册记录读取

- [x] 在 `internal/userapi/mp_registration_test.go` 验证 GET 路由沿用权限、验证 `limit` 和 `offset`，传递当前成员与空间，返回字符串编号。
- [x] 在 `internal/mpregistration/repository_integration_test.go` 覆盖分页、其他成员及空间隔离、过期状态和已补授权结果。
- [x] 在 `internal/userapi/mp_registration.go` 添加 GET `/tenants/:tid/mini-program-registrations`，`limit` 默认 10、范围 1 到 100、`offset` 非负，返回 `{items,total}`。
- [x] 在 `internal/mpregistration/{model,repository,service}.go` 把已有 `created_at` 纳入 `Attempt` 和共享扫描字段，覆盖单笔、最近一笔、发起响应和历史。实现 `List(ctx, actor, limit, offset) ([]Attempt, int64, error)`，按 `created_at DESC, id DESC` 排序。在逐项解析现时状态前释放查询游标。
- [x] 运行 `go test ./internal/userapi ./internal/mpregistration` 与可用的 MySQL 集成测试。

### Task 2 · 同页注册工作台

- [x] 扩充 `src/pages/MiniProgramRegistration.test.tsx`，验证四步的等待、注册成功而未加入、已加入但未认证、已过期及结果待确认。
- [x] 在 `src/workspace.tsx` 使用 `mini-program-registration/:attemptId?`，维持回跳深链接，侧栏按权限展示。在 `src/pages/Accounts.tsx` 替换嵌入式注册弹窗为页面入口。
- [x] 在 `src/pages/MiniProgramRegistration.tsx` 将现有来源选择和发起移动到页面，按 `attemptId` 隔离详情本地状态，复用确认、轮询、取消、冲突与恢复操作。取消使用服务端响应。根据可确认状态渲染四步，详情状态变化、发起与跨页授权事件刷新注册历史。
- [x] 在 `src/lib/miniProgramRegistration.ts` 补全读取类型和路径，页面用 Ant Design 记录表格与受控分页，在 `src/styles.css` 调整流程面板、详情、记录区和焦点样式。
- [x] 在本地运行工作台，用模拟 API 验证发起、按记录查看、分页、回跳编号匹配、确认请求中切换记录、取消和列表状态同步、成功结果与无权限。检查 1120px、1440px、键盘焦点与独立的空和错误状态。

### Task 3 · 核对接口和质量门控

- [x] 按 `code-map-update` 更新 `docs/code-map/{console,server}.md`，在能力清单补充独立页。
- [x] 服务端通过 `gofmt -l`、`go vet ./...`、`golangci-lint run`、`go test ./...` 及注册相关 MySQL 集成测试。工作台使用 Node 24 通过 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。

全量 MySQL 集成检查中，`internal/adminapi` 的既有测试仍按旧签名调用 `UpdatePassword`，`internal/tenant` 的既有测试仍断言管理员默认权限数为 13。注册相关集成测试通过。
