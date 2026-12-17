# 公开站与微信工作台展示微信公众号 Implementation Plan

> 按 executing-plans 在当前 develop 工作树逐项执行与验证。

**Goal** 管理员维护一张二维码，官网页脚、联系页和工作台左下角共用。

**Architecture** 扩展 platform_setting、官网设置的局部更新和 GFS 直传。两个展示端复用站点配置请求，图片成功加载后才显示。

**Tech Stack** Go、MySQL 8、GFS、React 19、Ant Design 6、Astro 6、Vitest。

## 全局约束

遵循[设计](../specs/2026-12-17-public-site-wechat-design.md)。名称 64 字，引导语 80 字，缺省分别为「微信公众号」「微信扫码关注公众号」。PNG、JPEG 最大 512 KB，平台图标保持 PNG。文件 ID 用字符串，不删除存储文件，不改登录和授权。

### 1. 服务端配置与图片校验

- [x] 在 `internal/gfs/client_test.go` 和 `internal/adminapi/platform_tenants_integration_test.go` 覆盖目录不符、格式、大小、凭证混用、同次保存两图、局部更新、清空和公开回读。先运行 `go test ./internal/gfs ./internal/adminapi` 确认缺少二维码支持。
- [x] 在 `sqls/develop/develop.sql` 追加 platform_setting 的名称、引导语、文件 ID 与来源列，默认空串。在 `internal/platformsetting/site.go` 读写并按来源签名，保留未传字段。
- [x] 在 `internal/adminapi/public_site.go`、`internal/gfs/client.go` 扩展 upload-token，按用途和格式限制签名路径及回读校验。PUT 接受以下增量，清除时仅传空文件 ID。

  ```json
  {"wechat_name":"示例","wechat_guide":"扫码关注","wechat_qrcode_file_id":"9007199254740993","wechat_qrcode_upload_ticket":"ticket"}
  ```

- [x] 使用隔离测试库复跑集成测试。检查 `gofmt -l .`、`go vet ./...`、`golangci-lint run`。

### 2. 管理端编辑与预览

- [x] 在 `src/features/platform/PublicSitePage.test.tsx` 模拟 GFS 上传 JPEG 并验证 PUT 保留字符串 ID，清除后断言 `wechat_qrcode_file_id === ''`。用 `npm run test -- PublicSitePage` 验证缺少入口。
- [x] 扩展 `src/lib/types.ts`、`src/lib/queries.ts`、`src/features/platform/settingsSchema.ts` 与 `src/features/platform/PublicSitePage.tsx`。二维码和图标分别保留草稿和凭证，共用一次保存，失败保留预览并支持重试。
- [x] 执行 `npm run typecheck && npm run lint && npm run test && npm run build`。

### 3. 公开站展示

- [x] 在 `src/components/Footer.astro` 和 `src/pages/contact.astro` 增加默认隐藏的共用关注区。构建前后分别执行 `grep -c data-wechat dist/contact/index.html`，确认联系页有两处标记。
- [x] 在 `src/components/Header.astro` 使用站点配置的 `wechat_qrcode_url`，加载成功后填充名称及引导语，独立于工作台地址。在 `src/styles/global.css` 处理联系卡片和页脚布局。
- [x] 执行 `npm run typecheck && npm run lint && npm run build`。浏览器检查空配置、图片失败、仅二维码和完整配置，检查窄屏溢出。

### 4. 工作台关注入口

- [x] 在 `src/ui.test.tsx` 覆盖有图与无图的按钮状态，先执行 `npm run test -- src/ui.test.tsx` 确认缺失。
- [x] 扩展 `src/lib/api.ts`、`src/ui.tsx` 的现有品牌请求。独立加载二维码，`src/workspace.tsx` 在 nav 后放按钮，点击打开居中弹窗。`src/styles.css` 限制滚动区域为导航。
- [x] 执行 `npm run typecheck && npm run lint && npm run test && npm run build`。检查长菜单下的入口、弹窗和键盘焦点。
- [x] 更新父仓 `docs/code-map/{server,admin,public,console}.md`，各仓执行 `git diff --check` 并核对提交范围。每次子仓本地提交后同步父仓指针，不推送。

## 验证记录

- 公开站类型检查、Lint、构建通过。管理端 170 个测试、工作台 237 个测试通过，两端类型检查、Lint、构建通过。
- 服务端格式、vet、四个相关包测试和 Lint 通过。全仓 Lint 在 `internal/officialcontent` 有 9 项既有问题。
- 独立 MySQL 8 和 Redis 7 上执行了官网设置集成测试，GFS 由 HTTP 测试服务模拟。现有集成测试的 ownershipRegistry 缺少 SyncAuthorizedProfile，密码更新仍传账号 ID。使用临时 Go overlay 适配这两处调用，未改动仓库中无关测试。
- 本地 Chrome 以测试数据验证了三个展示位置、弹窗键盘操作、长菜单滚动、配置为空、图片失效和 320 至 1280 像素的公开站布局。二维码为测试样图，未接入真实公众号和生产 GFS。
