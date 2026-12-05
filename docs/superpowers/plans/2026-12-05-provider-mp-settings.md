# 服务商小程序域名和隐私实施计划

> 使用 `superpowers:executing-plans` 在当前工作树逐项执行。行为以相邻的服务商小程序域名和隐私设计为准。

目标是在服务商管理端交付两个独立页签，并准确展示微信生效域名。架构沿用现有 Go 微信客户端、管理端 API、React Query 和 Radix Dialog。客户控制台继续使用现有账号详情路由。各仓在当前 `develop` 工作树修改。

## 1. 服务端微信接口和租户边界

- [x] 在 `pkg/wxopen/wxadev_test.go` 用 `serve` 捕获 `get_effective_domain` 请求。响应同时含 `third_domain.requestdomain` 和 `effective_domain.requestdomain`，断言只返回后者。另测 `{}` 与 `{"effective_domain":{}}` 区分。用官方 `privacy_desc: {privacy_desc_list: [...]}` 样例验证隐私类型回读。
- [x] 扩充 `internal/userapi/authorizers_test.go` 的路由检查，断言租户 `GET` 和 `POST` 的 `/domain`、`/privacy` 均未注册。修订 `internal/tenantperm/perm_test.go` 验证旧权限可被丢弃，未知权限仍被拒绝。
- [x] `pkg/wxopen/wxadev.go` 用 `Effective *Domains` 且 JSON 字段为 `effective_domain` 解码。`internal/mpdev/settings.go` 将缺失生效数据作为未知，保留配置查询。域名 `set` 前读取并保留 UDP/TCP 列表。`PrivacySetting` 解码 `privacy_desc.privacy_desc_list`，`internal/adminapi/mp.go` 对浏览器输出中文映射条目。隐私写入前读现有配置，将 SDK 声明原样带回。继续传 `privacy_ver=2`。保留现有管理端 API 路由和管理员操作日志名称。
- [x] 从 `internal/adminapi/tenant_authorizers.go` 删除租户四条设置路由，从 `internal/tenantperm/perm.go` 移除两项公开权限并沿用旧权限兼容模式。`internal/tenant/repository.go` 的 `RolePermissions` 已按当前清单过滤旧存量，`HasPermission` 通过当前清单判定是否有效后再执行现有查询。
- [x] `go test ./pkg/wxopen ./internal/mpdev ./internal/adminapi ./internal/userapi ./internal/tenantperm` 先见相关新断言失败再见通过。

## 2. 客户控制台撤出设置

- [x] 在 `src/pages/Accounts.test.tsx` 将旧域名和隐私地址的验收改为账号概览，并断言无设置读取和对应标签。
- [x] `src/pages/Accounts.tsx` 移除两个页签和分发分支，`src/pages/AccountTools.tsx` 缩窄到版本、审核、事件转发。`src/pages/MPSettings.tsx` 仅维护旧地址的回落规则，让旧链接展示账号概览。`src/pages/Team.tsx` 移除两项权限文案。清理仅由这两页消费的样式和导出前核对引用。
- [x] `npm run test -- src/pages/Accounts.test.tsx` 覆盖旧路由，执行工作台全部质量检查。

## 3. 管理端路由和两个编辑器

- [x] 在 `src/app/boot.test.tsx` 用现有 fetch stub 验证 `/accounts/wx-mini/domain` 只读取 `/domain`，`/privacy` 只读取 `/privacy`，以及旧 `/settings` 跳转。
- [x] 修改 `src/app/router.tsx`、`src/features/account/AccountLayout.tsx` 和 `AccountSettingsPage.tsx`，增加小程序独立页签和回落。每个入口只挂载对应编辑器。
- [x] `DomainEditor.tsx` 使用现有 `Card`、`Table`、`Dialog`。读取 `DomainSettings` 后按四类对比。编辑时在 modal 内容内初始化输入，从初值计算集合差异。采用现有 `useMPSetDomains` 以 `set` 提交完整四类，成功关闭、显示确认并回查。
- [x] `PrivacyEditor.tsx` 用现有 `useMPSetPrivacy`。沿用 owner 数据结构和 `null` 保留语义。编辑条目时以 `setting_list` 为草稿并补入 `privacy_list` 缺失的项。标准项按微信返回的描述选取，已保存或检测到且未知的标识继续保留，可添加自定义名称。检测项不可移除。验证空名称、空用途或重复类型，必要时显示字段错误。约 860px 的 modal 内按确认稿实现三列和窄窗换行。`src/lib/types.ts` 包含微信描述契约。
- [x] 验证域名和隐私写入载荷、失败保留草稿和焦点返回。在运行的管理端用模拟 API 检查 1440px 桌面与窄窗口，用惯常的 npm 命令跑全套质量门控。

## 4. 收尾验证

- [x] 同步 `docs/code-map/{admin,console,server}.md` 的路由、权限和数据契约。检查 `git diff --check`，保留其他工作区改动。
- [x] 服务端跑 `gofmt -l .`、`go vet ./...`、`golangci-lint run`、`go test ./...`。管理端和客户控制台跑 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。

## Claude 联合评审结论

评审要求保护 UDP/TCP 和 SDK 声明，并核对未知检测标识及自定义项的提交值，已写入设计与计划。管理端内部分开测试 `null` 与 `[]`，Go 切片已能区分二者，服务端在写微信前按 `null` 回填原条目。自定义项按官方接口提交 `privacy_key` 和 `privacy_text`，`privacy_label` 为回读值。发布时先更新客户控制台，再更新服务端，最后更新管理端。

## 验证结果

Go 格式、vet、lint 和单元测试通过。隔离 MySQL 通过并发替换权限和历史权限失效测试。管理端 129 个测试、客户控制台 26 个测试通过，两个前端的类型检查、lint 和构建通过。运行中的管理端已通过 Chrome 模拟 API 验证保存失败后保留域名草稿、域名清空、隐私保留与覆盖、未知检测键、自定义三列和窄窗操作。真实微信写入待测试小程序验收。

## 补充文件上传

- [x] 在 `pkg/wxopen/wxadev_test.go` 断言微信上传使用 multipart 字段 `file`、授权方令牌和 `ext_file_media_id` 响应。在 `internal/adminapi/mp_test.go` 核对管理员文件上传和非法文件的失败信封。
- [x] 在 `pkg/wxopen/client.go` 复用原有 HTTP 响应和错误处理，将请求 Content-Type 作为参数。在 `pkg/wxopen/wxadev.go` 接入 `/cgi-bin/component/uploadprivacyextfile`，经 `internal/mpdev/settings.go` 取授权小程序令牌。由 `internal/adminapi/mp.go` 注册管理端 `POST /authorizers/:appid/privacy/file`，校验非空 `.txt` 和 100 KB 上限。
- [x] 在管理端 `src/lib/api.ts` 复用同源上传与信封处理，`src/lib/queries.ts` 加上传 mutation。`src/features/account/PrivacyEditor.tsx` 以文件选择替代 ID 输入，保存时串联上传和现有保存请求，保留已上传 ID 供失败重试。用 `src/app/boot.test.tsx` 验证失败重试发送同一 ID。
- [x] 更新管理端和服务端代码地图与能力清单，验证 Go 与管理端质量门控及浏览器上传流程。

补充文件上传通过管理端 130 个测试及服务端质量检查。浏览器模拟验证了大小上限、点击保存时上传、保存失败后复用文件 ID，以及移除已有文件。
