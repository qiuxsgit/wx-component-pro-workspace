# 微信工作台账号与安全实施计划

> 执行使用 `superpowers:subagent-driven-development` 或 `superpowers:executing-plans`。先联合评审，再进入实施。

**目标**　同一工作台内提供昵称、账号信息、改密和验证旧新手机号后的换号。

**架构**　基于既有工作台壳、Ant Design、Gin、短信验证码、Redis 会话和 `account` 表实现。账号全局设置沿用当前会话，换号原子更新手机号与会话版本，沿用原账号 ID。

**设计**　[微信工作台账号与安全](../specs/2026-12-04-account-security-design.md)。沿用 A 同页分组、居中 800px、危险色操作。

## 任务一　换号与登录边界

文件包括 `wx-component-pro-server/internal/userapi/{api,auth,phone,api_test}.go`、`internal/account/{model,repository,repository_integration_test}.go`、`internal/httpx/subcode.go` 和 `internal/oplog/model.go`。

- [x] 编写用例覆盖未认证、跨会话、新旧验证码错误、目标已占用、成功后旧会话无法认证、换号后使用原账号 ID 登录，以及并发提交的条件更新。先运行并观察失败。
- [x] 在账号认证组添加 `POST /auth/phone/sms-code`，接收 `{new_phone?,captcha_id,captcha_value}`。没有新号码时从会话取当前手机号，提供新号码时首先验证换号证明。所有发送经图形验证和既有额度、冷却和次数机制。旧号和新号验证码互不通用。
- [x] 添加 `POST /auth/phone/verify`，接收 `{code}`，旧号校验成功后在 Redis 写入五分钟换号证明。以会话 Cookie 哈希、账号 ID 和版本定位，随机状态隔离各次新号验证码。添加 `PUT /auth/phone` 接受 `{new_phone,code}`。两个换号场景与公开短信场景隔离，沿用 `sms.Service.Verify` 的原子消费和五次错码上限。同号在发码与提交时都拒绝，证明失效返回 `40009`。证明控制新号后才报告 `40916`，保留仍有效的旧号证明以便改填新号。
- [x] 使用 `account.Repository.UpdatePhone(ctx, current, newPhone)` 在同一 SQL 更新手机号与 `session_version`。条件核对活动状态、旧手机号及会话版本，并把唯一键冲突映射到手机号占用。成功后清 Cookie 并回收旧版本会话。`account` 已有版本列，`requireUser` 每次从数据库核对，版本更新使旧会话和证明立即失效。审计记录脱敏手机号。
- [x] 将登录和找回密码验证码绑定发码时的账号标识与会话版本。发码前后身份或版本发生变化时返回 `40002`。在无账号的短信登录路径，仅凭同一匿名场景验证码创建新账号，号码同时被其他流程绑定时要求重新验证。改密用同一条件更新保护密码和版本，并保留既有会话清理。保留 HTTP 路径、公开场景和既有响应格式。
- [x] 运行 `go test ./internal/userapi ./internal/sms ./internal/usersession ./internal/account` 和可用的数据库集成测试。

## 任务二　工作台入口与设置页

文件包括 `wx-component-pro-console/src/workspace.tsx`、`src/pages/{Auth,Profile,Profile.test}.tsx`、`src/styles.css` 及共用短信挑战组件。

- [x] 写工作台渲染用例覆盖同页分组、完整手机号与掩码、无密码状态和危险色操作。先运行并观察失败。
- [x] 将新「设置」子菜单及右上「账号与安全」统一导航到 `/tenants/:tid/settings/profile`，保留原工作空间设置，直达和刷新选中正确。登录页「忘记密码」保留 `/password`。
- [x] 把昵称操作移到居中的设置面板。通过 `PUT /auth/nickname` 保存和清除，同时更新当前会话的前端账号；原位显示结果。
- [x] 抽取现有图形挑战交互供登录和设置弹窗复用。改密复用 `/auth/sms-code` 的 `reset_password` 和 `/auth/password`，固定使用当前手机号，沿用 6–72 字节密码校验。换号在两个弹窗步骤中验证当前手机号和新手机号，失败时保留适用输入，验证过期时回到旧号步骤。改密和换号入口用描边危险色，最终确认用主危险色，成功进入登录并显示结果。
- [x] 运行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`。启动本地工作台，以模拟 API 验收导航、布局、昵称及安全弹窗的真实浏览器流程。

## 任务三　导航与交付校验

- [x] 更新 `docs/code-map/{console,server}.md`，核对页面、接口与业务码。检查 `git diff --check`，Go 格式、`go vet ./...`、`golangci-lint run` 和相关测试通过。
- [x] 对照确认稿检查当前工作台右侧居中、旧工作空间设置和找回密码入口、登录成功后会话及主要失败分支。

## 评审与执行记录

- Claude 联合评审后补全换号短信场景、原子消费、会话版本和接口子码。用户确认的菜单层级、完整手机号与掩码展示继续按设计执行。
- 直接执行后的独立复核发现了跨账号找回密码 Cookie、失败输入保留及并发短信登录子码的问题，已修复并补充回归验证。
- Go 全量测试、格式检查、`go vet` 与 `golangci-lint` 通过。MySQL 与 Redis 集成验证覆盖占用、并发换号、旧验证码和会话失效及工作空间关系保留。数据库结构沿用现有 schema。
- 前端类型、Lint、12 项测试和构建通过。以模拟 API 在浏览器核对 1120、1440、1920px 居中布局、两个入口、昵称、改密、换号重试和重新登录。本地短信由测试替身接收。
