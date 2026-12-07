# 小程序隐私保护指引多版本实施计划

> 执行使用 executing-plans。验收依据为[确认设计稿](../specs/2026-12-07-miniprogram-privacy-versions-design.md)。

**目标**是在管理端和微信工作台的小程序隐私页查看微信返回的现网版与开发版。

**约束**为沿用当前工作树、现有微信接口和账号权限，按桌面布局验证。

## 1. 服务端版本读取

- [x] 扩展 `internal/adminapi/mp_test.go` 覆盖省略、现网、开发和非法版本。扩展 `internal/userapi/authorizers_test.go` 的真实路由矩阵，验证只增加 GET，归属与成员分配仍受检查。先运行 `go test ./internal/adminapi ./internal/userapi`，确认待实施用例失败。
- [x] `pkg/wxopen/wxadev.go` 的读取支持 `1` 和 `2`，从 `internal/mpdev/settings.go` 到 `internal/adminapi/mp.go` 透传版本。省略 `privacy_ver` 时读取开发版，其他值返回参数错误。保存及其前后回读显式使用开发版。
- [x] `internal/adminapi/tenant_authorizers.go` 注册成员可读取的 `GET /privacy`，复用同一查询处理器与工作台作用域。现有保存接口仍由管理端会话和写操作审计处理。运行 `go test ./pkg/wxopen ./internal/mpdev ./internal/adminapi ./internal/userapi`。

## 2. 管理端

- [x] `src/lib/queries.ts` 读取当前选中版本，按 AppID 和版本隔离查询、错误状态、缓存和重试。保存结果只更新开发版。用 `src/features/account/PrivacyEditor.test.tsx` 覆盖默认现网、切换开发版、两版内容和编辑入口隔离。
- [x] 用现有 Tabs、卡片、错误反馈和居中编辑弹窗展示隐私版本。展示微信更新时间、条目用途、缺少开发版代码的原因及版本入口。开发版保存回读为空时显示重新查询提示。
- [x] 运行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。

## 3. 微信工作台

- [x] 在 `src/pages/Accounts.tsx` 为小程序增加隐私页签，复用 `/privacy` 深链。
- [x] 在 `src/pages/MPSettings.tsx` 通过 `useRequest` 查询选中版本，使用现有面板和 Ant Design Tabs、Loading、RequestError。两版只读，显示服务商维护说明和开发版空状态。
- [x] 使用 Node 24 执行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。

## 4. 验收和代码地图

- [x] 在本地运行两个实际页面，以映她的现网三条和开发版空状态模拟微信返回。核对桌面布局、键盘切换、互相隔离的错误处理、工作台深链和只读入口。验证管理端保存、保存错误、保存回读为空和重新查询。
- [x] 同步 `docs/code-map/server.md`、`admin.md`、`console.md` 的路由和数据流。执行服务端 Go 检查与三仓 diff 检查。


## 评审和验证记录

- 联合评审核对了工作台查询权限、管理端写入权限、版本隔离和回读反馈。工作台路由只注册 GET，沿用当前账号归属及成员分配规则。管理端保存及其权限、审计仍走现有写入接口。
- 实现复审标记了工作台版本入口的路径疑问。工作台请求层加上 `/api/v1`，浏览器路由直接使用 `/tenants/:tid/authorizers/:appid/versions`。Chrome 实际点击进入版本页并验证选中状态，随后从账号页签返回隐私页。
- 服务端格式检查、`go vet ./...`、`golangci-lint run` 和 `go test ./...` 通过。管理端 134 个用例、工作台 42 个用例通过，两端类型检查、lint 和构建通过。
