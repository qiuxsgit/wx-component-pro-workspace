# 平台设置实施计划

> **For agentic workers:** Use `superpowers:executing-plans` or `superpowers:subagent-driven-development`. Follow the workspace branch rules.

**目标** 在管理端按项编辑系统配置，通过 GFS 上传平台图标，并让公开站和管理端读取当前品牌。

**架构** `system_config` 同时保留服务商初始化记录和独立 KV 行。官网设置持久化名称和 GFS 文件引用。管理端申请上传策略后直接向 GFS 上传，两个站点通过公开配置读取品牌。

**技术栈** Go、Gin、MySQL、React、TanStack Query、Astro。

**设计** [平台设置与系统 KV](../specs/2026-12-04-platform-settings-design.md)

## 全局约定

- 在当前 `develop` 分支和工作树执行。保留其他工作树改动。
- 默认租户额度 0 到 1000，短信日上限 0 到 1000000。GFS 文件 ID 按十进制字符串传输。
- 管理端主区左右各 16px，窄屏 12px。平台设置与客户管理同级。
- 两项 GFS 密钥加密落库，读取仅返回配置状态，更新审计只记录键。
- 本次增量发布 SQL 只写 DDL，运维通过 `admin-cli migrate-platform-settings` 手动迁移数据。

## 重点验证

- MySQL 手动迁移保留存量值 `0` 和迁移后编辑数据。覆盖事务失败、回滚回写、新装以及 KV 行与首次初始化共存。
- 编辑密钥备注时保留密钥。系统设置响应和公开接口均只输出各自可见字段。
- GFS 数字响应中的大整数 ID 不丢精度。官网图标仅允许发布本应用图标目录中的合规 PNG。
- 官网更新图标或工作台地址时保留另一个管理页面上刚修改的名称。上传异常保留已发布图标。
- 刷新后两端使用相同的自定义图标。公开站无自定义图标时使用内置开源图标，即使构建目录仍存在旧工作室图片。

## 1. 系统设置和迁移

**文件** `wx-component-pro-server/sqls/develop/develop.sql`、`cmd/admin-cli/{main,migrate_platform_settings}.go`、`internal/platformsetting/{repository,kv}.go`、`internal/adminapi/{system_settings,platform_tenants}.go`、`internal/userapi/{api,tenants}.go`、`internal/sms/service.go` 和服务装配。

- [x] 编写 MySQL 迁移回归测试。存量 `0` 迁移后仍为 `0`，新装为 `1` 和 `500`，重跑保留已编辑的值及备注。演练一次写入失败，确认整次迁移事务回滚。覆盖 `--rollback` 回写、`--from-legacy` 保留备注及初始化记录隔离。
- [x] 编写系统设置回归测试。提交单项时另一项与备注保留，未知键返回 404，密钥只用状态标识，修改密钥备注可留空，不返回密钥原值或密文且审计只记录配置键。
- [x] 记录红灯。追加独立 DDL 语句修改 `singleton` 可空，增加 `config_key` 唯一索引及相应配置字段，并给 `platform_setting` 增加 `public_site_icon_file_id VARCHAR(32) NOT NULL DEFAULT ''`。通过现有执行器验证重跑。本次增量的业务数据由下一步命令迁移。
- [x] 实现 `admin-cli migrate-platform-settings [--rollback | --from-legacy]`，与 `execute-sql` 一样只装配数据库。默认事务从旧额度行读取，并用预留负数 ID 插入缺失的预置键。`--rollback` 在事务里验证两项 KV 并回写旧列，`--from-legacy` 只用旧列刷新两个 KV 值。并用两个选项或缺少数据库基线时以非零状态退出。
- [x] 增加 `GET /platform/system-settings` 和 `PATCH /platform/system-settings/:key`。PATCH 接收 `value?` 和 `remark`。已有 `/platform/settings` 继续通过 KV 保持兼容。将消费端切换到各自所需额度键。
- [x] 运行平台设置、管理接口、初始化、租户和短信相关测试。

## 2. 直传 GFS 与品牌接口

**文件** `wx-component-pro-server/internal/gfs/client.go`、`internal/platformsetting/site.go`、`internal/adminapi/public_site.go`、`internal/router/router.go`。

- [x] 核对 GFS 源码中的有符号 64 位 ID、上传响应形态、签名协议、对象元信息、OSS 路径和 CORS 配置。
- [x] 编写 GFS 策略、签名地址、PNG 归属校验、更新后签发、签名不可用时保留工作台地址的测试，记录红灯。
- [x] 按参考仓库的签名协议实现 `UploadPolicy`、`ReadURL` 和文件归属及内容校验。每次签发使用 `Repository.GFSConfig` 的当前值，配置未齐时给上传入口明确提示。公开接口保留 `Cache-Control: no-store`，签名失败只将 `icon_url` 置为 `null`。
- [x] 签发入口为 `POST /platform/public-site/upload-token`。`GET/PUT /platform/public-site` 按请求字段更新，`icon_file_id: ""` 清空图标，缺省保留。官网与系统设置共用平台名称校验，去首尾空白后 60 字符以内，空值回退默认。公开配置只返回 `console_url`、`platform_name` 和 `icon_url`。保存新图标时附带上传凭证，过期返回 409。
- [x] 运行 GFS 与品牌相关测试，核对签名和公开响应。

## 3. 管理端和公开站

**文件** 管理端 `src/app/{AppShell,router}.tsx`、`src/features/platform/{SystemSettingsPage,PublicSitePage}.tsx`、`src/lib/{api,queries,types}.ts` 及 Nginx 配置。公开站 `src/layouts/BaseLayout.astro`、页头及各品牌展示组件、`public/favicon.svg`、`public/open-source-touch-icon.png`、`src/config/site-assets.json` 和 `scripts/build.mjs`。

- [x] 编写前端测试，先验证数字及字符串形式的大整数直传响应、无会话跨域请求、密钥备注编辑、额度摘要刷新。记录红灯。
- [x] 实现「平台设置」导航、列表和单项编辑。官网设置上传后关联 `fileId`，支持预览和恢复默认图标，GFS 未配置时显示原位提示。直传放在网络模块内，使用独立的 `credentials: 'omit'` 请求和保留数字原文的解析。
- [x] 管理端在根布局读取图标，更新侧栏和各页面 favicon。公开站复用同源设置请求，更新页头、标签、品牌文字和图标。为管理端加公开配置代理。
- [x] 公开站以仓库自带 `public/favicon.svg` 作为开源图标，纳入 `public/open-source-touch-icon.png` 作为触屏版本。移除工作室版品牌图片的引用、构建校验和复制。将旧图标放在测试构建输入，逐文件比对产物中两张默认图标与仓库文件，并核对首页和内页引用。
- [x] 运行管理端类型检查、lint、测试和构建，运行公开站类型检查、lint 和构建，核对刷新与回退行为。

## 4. 收尾

- [x] 更新三端代码地图、公开站的品牌素材文档和部署说明。写明新装与升级手动执行命令的顺序、滚动部署前用本版产物完成迁移、暂停旧设置写入、`--rollback` 回写、`--from-legacy` 再升级和只删除服务商初始化记录的恢复语句。
- [x] 运行 Go 全量测试、格式检查、vet、lint。通过真实 MySQL 迁移及回滚集成测试、上一版二进制连接已迁移库的设置读取与恢复测试。
- [ ] 在目标环境完成真实 GFS 浏览器直传和双端图标验收，覆盖 CORS、服务端到 GFS 的连通性、上传响应和限时读取。本地自动化使用模拟 GFS。
- [x] 核对三个子仓的差异和任务状态。实际交付后更新本地计划表。
