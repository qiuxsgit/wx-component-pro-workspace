# 多租户 P2：账号登录 Implementation Plan

> **For agentic workers:** Use superpowers:subagent-driven-development or superpowers:executing-plans. Verify each task before integrating it.

**Goal:** 按[多租户设计 §4.1、§6](../specs/2026-12-03-multi-tenant-design.md)实现图形验证码、短信与密码登录、用户会话以及自助建租户和租户列表。

**Architecture:** `userapi` 装配账号、平台设置和租户仓储，以及验证码、短信、会话服务。跨实例需要原子完成的状态变更由 `cache` 保证，Local 与 Redis 提供相同语义。

**Tech Stack:** Go 1.25.7、Gin、MySQL 8.0、Redis、base64Captcha、阿里云短信 Go SDK。

## 实施校验

- 用 MySQL 8.0 和 Redis 跑真实仓储、验证码、假短信发送器、会话与路由所在的注册和自助建租户流程。
- 额外在 Redis 6.2 验证缓存原子操作。测试覆盖短信结果不确定时的额度处理、重置短信统一受理、会话索引清理失败时旧会话仍失效，以及密码校验的并发限制。

## 全局约束

- 保留服务端既有接口与管理端会话语义。邀请、租户内角色判定和归属链路由后续阶段接入。
- 外部短信发送通过 `sms.Sender` 注入，自动化测试用假发送器或本地 HTTP 测试服务。各环境分别提供短信签名与模板配置。
- 现有分支和工作树。仅暂存本任务文件，父仓同步服务端指针与代码地图，Git 策略沿用本地提交。
- 服务端门控为 `gofmt -l .`、`go vet ./...`、`golangci-lint run`。集成测试连接独立 MySQL 与 Redis。

### Task 1: 缓存原子操作

**Files:** `internal/cache/cache.go`、`internal/cache/auth_local.go`、`internal/cache/auth_redis.go`、`internal/cache/auth_test.go`。

- [x] 用同一组断言验证 Local 与 Redis 的一次性读取、保留 TTL 的条件更新、滑动计数、批量预留额度和退款、索引会话全量吊销。
- [x] 补齐 `Cache` 的接口 `GetDel`、`CompareAndSwap`、`IncrWithTTL`、`TakeQuota`/`ReturnQuota`、`SetIndexed`/`GetIndexed`/`DelIndexed`/`DelIndex`。Redis 复用单指令或使用 Lua；Local 在同一锁内执行。
- [x] 运行 `go test -race ./internal/cache`，接入本地 Redis 后复跑同一组断言。

### Task 2: 图形验证码和会话

**Files:** `internal/captcha/`、`internal/usersession/`。

- [x] 先写测试验证图形验证码 PNG、错误答案也消耗、大小写兼容、会话吊销及 Cookie 属性。
- [x] 实现 `captcha.Verifier`、`captcha.NewImage(mc)`、`usersession.NewStore(mc)`。会话存 7 天，读时续期，支持按 ID 和按账号销毁。Cookie 用 `wxcp_user_session`。
- [x] 运行 `go test -race ./internal/captcha ./internal/usersession`。

### Task 3: 短信验证码

**Files:** `internal/sms/`。

- [x] 先写测试验证手机号冷却、手机号每日/IP 每小时/全局每日上限、供应商失败释放预留、五次输错作废、场景隔离和并发校验只能成功一次。
- [x] 实现 `sms.NewService(mc, sender, settings, logger)` 与 `Send(ctx, phone, scene, ip)`、`Verify(ctx, phone, scene, code)`。成功发送后验证码可用，上游失败退回预留。自然日与整点以中国标准时间分隔。
- [x] 实现 `sms.NewAliyun(accessKeyID, accessKeySecret, signName, templateCode)`，调用 SDK 的 `SendSms`，请求参数使用模板变量 `code`，外部响应错误只暴露稳定的故障信息。验证 `go test -race ./internal/sms`。

### Task 4: 账号与租户 API、注册和配置

**Files:** `internal/userapi/`、`internal/router/router.go`、`cmd/server/main.go`、`internal/config/tenant_auth.go`、`.env.example` 和配置规范。

- [x] 写 HTTP 测试覆盖验证码限流、发送和登录两种场景、密码错误锁定与重置、会话认证、租户额度及列表、子码，校验用户标识按字符串返回。
- [x] 将账号和租户路由接入 `/api/v1`。SMS 自动注册，密码校验复用 `adminuser`，设置或重置密码后销毁该账号全部会话。配置加载 `CAPTCHA_PROVIDER=image` 及文档定义的四个 `ALIYUN_SMS_*` 环境变量。无短信凭据时保留站点启动，短信发送报告服务未配置。
- [x] 跑全量测试、真实 MySQL 和 Redis 集成测试及质量门控；收尾自动更新代码地图。
