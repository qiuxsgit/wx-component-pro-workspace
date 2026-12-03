# 多租户 P1：基础层 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为多租户打好服务端基础：错误信封统一带 `subCode`、全部新表与改列的 DDL、权限点清单、平台设置 / 账号 / 租户三个数据访问包。本计划不新增任何 HTTP 路由。

**Architecture:** 设计见 `docs/superpowers/specs/2026-12-03-multi-tenant-design.md`（下称「设计」）。`internal/httpx` 的 `ErrorL`/`Fail` 自动填通用子码，新增 `ErrorS` 写具体子码；`adminapi` 里已能区分原因的错误换成具体子码，`code` 与 `message` 不变。新包 `tenantperm`（纯逻辑）、`platformsetting`、`account`、`tenant`（纯 SQL 仓储）按现有 `adminuser` 的写法实现，集成测试走 `WXC_TEST_DSN`。

**Tech Stack:** Go 1.25.7 · Gin · `database/sql` + `go-sql-driver/mysql` · MySQL 8.0 · Redis idgen

## 计划系列

设计按依赖拆成五份计划，每份单独可测、可合入。本文是第一份。

| 计划 | 内容 | 依赖 |
|------|------|------|
| **P1 基础层（本文）** | 信封 `subCode`、DDL、`tenantperm`、`platformsetting`、`account`、`tenant` 仓储 | — |
| P2 账号登录 | 缓存接口补齐、`captcha`、`sms`、`usersession`、`/api/v1/auth/*`、创建与列出租户 | P1 |
| P3 租户接口 | `oplog`、`reg` 注册约束与判定链、成员 / 邀请 / 角色权限 / 分配接口、授权方级接口、越权矩阵 | P2 |
| P4 归属链路 | `auth-url` + state、认领与冲突判定、`authcode` 映射、`callback_event.tenant_id`、模板可见性 | P3 |
| P5 平台管理端 | 多平台账号、租户与账号管理、平台设置、归属迁移、模板可见性配置、代操作审计 | P4 |

## Global Constraints

- 所有路径相对 `wx-component-pro-server/`，Go module `gitee.com/qiuxsgit/wx-component-pro-server`。所有命令在该目录下执行。
- 质量门控：`gofmt -l .`（必须无输出）、`go vet ./...`、`golangci-lint run` 三项零问题才算任务完成。
- 主键 `BIGINT` 有符号，由 `idgen` 在 INSERT 前取号；DDL 禁 `AUTO_INCREMENT`、禁外键；时间列 `DATETIME(6)`；表 `ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`。
- 禁 `ON DUPLICATE KEY UPDATE` / `REPLACE INTO`；写入先查后写，撞唯一键时回查。判断撞的是哪个唯一键必须用 `database.IsDuplicateKey(err, "<索引名>")`。
- 时间顺序用 `created_at` 排序，禁 `ORDER BY id`。
- 错误响应恒带 `subCode`，`subCode / 100 == code`；子码常量只在 `internal/httpx/subcode.go` 定义，业务代码不写裸数字。
- 现有接口的 `code` 与 `message` 一律不变。
- service 层不 import `net/http` 或 gin；错误包装 `fmt.Errorf("<pkg>.<Type>.<Method>: %w", err)`。
- 测试用 fake，不引入 mock 框架；集成测试文件加 `//go:build integration`，跑法 `WXC_TEST_DSN='user:pass@tcp(127.0.0.1:3306)/wxcp_test?parseTime=true&charset=utf8mb4&loc=Local' go test -tags integration ./internal/<pkg>/`，目标库先执行 `sqls/full/v0.0.10.sql` 再执行 `sqls/develop/develop.sql`。**不要指向生产库**。
- **并行改动**：开工前 `git status`。截至写计划时工作树里有非本任务的改动（`.gitignore`、`internal/callback/repository.go`、`scripts/server.sh`、`.agents/`）。每次提交只 `git add` 本任务列出的文件，不碰这些文件。
- 提交信息结尾加 `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`。只提交，不推送。

## File Structure

| 文件 | 职责 |
|------|------|
| `internal/httpx/envelope.go`（改） | 错误信封加 `subCode`；`ErrorL`/`Fail` 自动填通用码；新增 `ErrorS` |
| `internal/httpx/subcode.go`（新） | 全部具体子码常量，唯一定义处 |
| `internal/httpx/subcode_test.go`（新） | 子码自洽性：位数、前缀、唯一 |
| `internal/adminapi/{tokens,mp,api,auth,platform}.go`、`internal/adminsession/middleware.go`（改） | 已能区分原因的错误换成具体子码 |
| `internal/adminapi/subcode_test.go`（新） | 现有接口的子码断言 |
| `sqls/develop/develop.sql`（改） | 新表、改列、平台设置预置行 |
| `internal/testdb/testdb.go`（新） | 集成测试共用的连库、取号、清理助手 |
| `internal/tenantperm/perm.go`（新） | 角色、权限点清单、授予上限、默认值、校验 |
| `internal/platformsetting/{model,repository}.go`（新） | 平台设置单行表 |
| `internal/account/{model,repository}.go`（新） | 租户侧全局账号 |
| `internal/tenant/{model,repository}.go`（新） | 租户、成员、角色权限的数据访问；建租户的事务 |

---

### Task 1: httpx 错误信封带 subCode

**Files:**
- Modify: `internal/httpx/envelope.go`
- Create: `internal/httpx/subcode.go`
- Create: `internal/httpx/subcode_test.go`
- Modify: `internal/httpx/envelope_test.go`

**Interfaces:**
- Produces:
  - `func ErrorS(c *gin.Context, subCode int, message string)`：`code = subCode / 100`。
  - `ErrorL(c, code, message)`、`Fail(c, code, message, err)` 签名不变，`subCode = code * 100`。
  - 子码常量（`int`）：`SubCaptchaInvalid`=40001、`SubSMSCodeInvalid`=40002、`SubAuthStateInvalid`=40003、`SubPermissionNotGrantable`=40004、`SubWechatAPIError`=40005、`SubNotMiniProgram`=40006、`SubNotLoggedIn`=40101、`SubBadCredentials`=40102、`SubForbidden`=40301、`SubTenantDisabled`=40302、`SubAccountDisabled`=40303、`SubNotInitialized`=40304、`SubNotFound`=40401、`SubTenantQuotaExceeded`=40901、`SubTenantHasAuthorizers`=40902、`SubOwnerCannotLeave`=40903、`SubInvitationClosed`=40904、`SubAlreadyMember`=40905、`SubInvitationPending`=40906、`SubAuthorizerOwnedByOther`=40907、`SubCannotDisableAdminUser`=40908、`SubTicketNotReady`=40909、`SubNeedReauth`=40910、`SubNoTrialVersion`=40911、`SubAuditInProgress`=40912、`SubNoAuditing`=40913、`SubNoApprovedVersion`=40914、`SubReplayUnavailable`=40915、`SubTooManyRequests`=42901、`SubSMSTooFrequent`=42902、`SubSMSDailyQuotaExhausted`=42903、`SubPasswordLocked`=42904。

- [ ] **Step 1: 改 envelope_test.go 的期望并补两条用例**

把 `TestStandardEnvelopeAlwaysHTTP200` 里 `ErrorL` 那条的 `wantBody` 改成带 `subCode`，并在 `cases` 里 `ErrorL` 之后追加 `ErrorS` 与 `Fail` 两条：

```go
		{
			name:     "ErrorL",
			handler:  func(c *gin.Context) { httpx.ErrorL(c, http.StatusBadRequest, "参数错误") },
			wantBody: `{"code":400,"subCode":40000,"message":"参数错误","requestId":""}`,
		},
		{
			name:     "ErrorS",
			handler:  func(c *gin.Context) { httpx.ErrorS(c, httpx.SubTenantDisabled, "租户已停用") },
			wantBody: `{"code":403,"subCode":40302,"message":"租户已停用","requestId":""}`,
		},
		{
			name: "Fail",
			handler: func(c *gin.Context) {
				httpx.Fail(c, http.StatusInternalServerError, "操作失败", errors.New("连不上库"))
			},
			wantBody: `{"code":500,"subCode":50000,"message":"操作失败","requestId":""}`,
		},
```

在文件 import 里加 `"errors"`。

- [ ] **Step 2: 写子码自洽性测试 `internal/httpx/subcode_test.go`**

```go
package httpx

import "testing"

// 子码的三条不变量：5 位、前三位是本项目用到的 HTTP 语义码、互不重复。
// 新增子码时把它加进 allSubCodes，这条测试就会替你检查。
func TestSubCodesAreConsistent(t *testing.T) {
	allowed := map[int]bool{400: true, 401: true, 403: true, 404: true, 409: true, 429: true}
	seen := map[int]bool{}
	for _, sc := range allSubCodes {
		if sc < 10000 || sc > 99999 {
			t.Errorf("subCode %d 不是 5 位", sc)
		}
		if !allowed[sc/100] {
			t.Errorf("subCode %d 的前三位 %d 不是允许的 code", sc, sc/100)
		}
		if sc%100 == 0 {
			t.Errorf("subCode %d 以 00 结尾，那是 ErrorL 自动填的通用码，不能当具体码", sc)
		}
		if seen[sc] {
			t.Errorf("subCode %d 重复", sc)
		}
		seen[sc] = true
	}
}
```

- [ ] **Step 3: 跑测试确认失败**

Run: `go test ./internal/httpx/`
Expected: 编译失败，`undefined: httpx.ErrorS`、`undefined: allSubCodes`。

- [ ] **Step 4: 写 `internal/httpx/subcode.go`**

```go
package httpx

// 具体子码。subCode 是 5 位：前三位等于信封 code，后两位是序号。
//
// 后两位为 00 的通用码（40000、40100、50000……）不在这里定义：ErrorL 与 Fail
// 按 code*100 自动填。这里只放「同一个 code 下需要区分的具体原因」，
// 并且是全仓唯一定义处 —— 两个包各自起一个 40907 的事不能发生。
// 设计见 docs/superpowers/specs/2026-12-03-multi-tenant-design.md §3。
const (
	SubCaptchaInvalid         = 40001 // 图形验证码错误或已过期
	SubSMSCodeInvalid         = 40002 // 短信验证码错误或已过期
	SubAuthStateInvalid       = 40003 // 授权链接已失效（state 无效、过期或不属于本租户）
	SubPermissionNotGrantable = 40004 // 权限点超出该角色的授予上限
	SubWechatAPIError         = 40005 // 微信接口返回错误，message 带 errcode 与 errmsg
	SubNotMiniProgram         = 40006 // 该授权方不是小程序

	SubNotLoggedIn    = 40101 // 未登录或会话已过期
	SubBadCredentials = 40102 // 用户名、手机号或密码错误

	SubForbidden       = 40301 // 没有权限
	SubTenantDisabled  = 40302 // 租户已停用
	SubAccountDisabled = 40303 // 账号已停用
	SubNotInitialized  = 40304 // 系统尚未初始化

	SubNotFound = 40401 // 资源不存在（含其他租户的资源，刻意不区分）

	SubTenantQuotaExceeded    = 40901 // 已达到可创建租户数上限
	SubTenantHasAuthorizers   = 40902 // 租户名下仍有授权方，不能注销
	SubOwnerCannotLeave       = 40903 // owner 不能退出租户
	SubInvitationClosed       = 40904 // 邀请已过期或已处理
	SubAlreadyMember          = 40905 // 该手机号已是本租户成员
	SubInvitationPending      = 40906 // 该手机号已有待处理的邀请
	SubAuthorizerOwnedByOther = 40907 // 授权方已被其他租户管理
	SubCannotDisableAdminUser = 40908 // 不能停用自己或最后一个可用的平台账号
	SubTicketNotReady         = 40909 // 尚未收到 component_verify_ticket
	SubNeedReauth             = 40910 // 本地缺少 refresh_token，需商户重新授权
	SubNoTrialVersion         = 40911 // 没有可提审的体验版
	SubAuditInProgress        = 40912 // 已有进行中的审核
	SubNoAuditing             = 40913 // 当前没有进行中的审核
	SubNoApprovedVersion      = 40914 // 没有审核通过待发布的版本
	SubReplayUnavailable      = 40915 // 该流水无法重放

	SubTooManyRequests        = 42901 // 请求过于频繁
	SubSMSTooFrequent         = 42902 // 短信发送过于频繁
	SubSMSDailyQuotaExhausted = 42903 // 今日短信额度已用完
	SubPasswordLocked         = 42904 // 密码错误次数过多，已锁定
)

// allSubCodes 供 subcode_test.go 校验自洽性。新增常量必须同时加到这里。
var allSubCodes = []int{
	SubCaptchaInvalid, SubSMSCodeInvalid, SubAuthStateInvalid, SubPermissionNotGrantable,
	SubWechatAPIError, SubNotMiniProgram,
	SubNotLoggedIn, SubBadCredentials,
	SubForbidden, SubTenantDisabled, SubAccountDisabled, SubNotInitialized,
	SubNotFound,
	SubTenantQuotaExceeded, SubTenantHasAuthorizers, SubOwnerCannotLeave, SubInvitationClosed,
	SubAlreadyMember, SubInvitationPending, SubAuthorizerOwnedByOther, SubCannotDisableAdminUser,
	SubTicketNotReady, SubNeedReauth, SubNoTrialVersion, SubAuditInProgress, SubNoAuditing,
	SubNoApprovedVersion, SubReplayUnavailable,
	SubTooManyRequests, SubSMSTooFrequent, SubSMSDailyQuotaExhausted, SubPasswordLocked,
}
```

- [ ] **Step 5: 改 `internal/httpx/envelope.go`**

`errorEnvelope` 加字段（不加 `omitempty`，错误响应里恒有）：

```go
type errorEnvelope struct {
	Code      int    `json:"code"`
	SubCode   int    `json:"subCode"`
	Message   string `json:"message"`
	RequestID string `json:"requestId"`
}
```

把 `ErrorL` 和 `Fail` 整体替换为下面三个函数加一个私有助手：

```go
// ErrorL 写客户端错误（400/401/404/429）。HTTP 状态仍为 200。
// subCode 自动填 code*100（通用码）；需要具体原因时改用 ErrorS。
func ErrorL(c *gin.Context, code int, message string) {
	writeError(c, code, code*100, message)
}

// ErrorS 写带具体子码的错误。code 由 subCode/100 推出，调用方只传一个数，
// 写不出前后不一致的一对。子码常量见 subcode.go。
func ErrorS(c *gin.Context, subCode int, message string) {
	writeError(c, subCode/100, subCode, message)
}

// Fail 写服务端意外失败（500）。必须传入真实 err —— 由本函数记录
// 含 request_id 的 slog.Error 后再写信封。禁止对 500 直接用 ErrorL 而丢掉 err。
func Fail(c *gin.Context, code int, message string, err error) {
	slog.Error("request failed",
		"request_id", RequestID(c),
		"path", c.Request.URL.Path,
		"code", code,
		"err", err,
	)
	writeError(c, code, code*100, message)
}

func writeError(c *gin.Context, code, subCode int, message string) {
	c.JSON(http.StatusOK, errorEnvelope{
		Code:      code,
		SubCode:   subCode,
		Message:   message,
		RequestID: RequestID(c),
	})
}
```

- [ ] **Step 6: 跑测试确认通过**

Run: `go test ./internal/httpx/ ./internal/adminapi/ ./internal/opsapi/ ./internal/middleware/`
Expected: PASS。`adminapi` 等包的测试只解 `code`/`message`，多一个字段不影响。

- [ ] **Step 7: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add internal/httpx/envelope.go internal/httpx/subcode.go internal/httpx/subcode_test.go internal/httpx/envelope_test.go
git commit -m "feat(httpx): 错误信封统一带 subCode

ErrorL/Fail 自动填 code*100 的通用码，新增 ErrorS 写具体子码，
子码常量集中在 subcode.go。现有接口的 code 与 message 不变。

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 2: 现有管理端错误换成具体子码

**Files:**
- Modify: `internal/adminapi/tokens.go`（`tokenFailStatus`、`tokenFail`、`recordForceRefresh`）
- Modify: `internal/adminapi/mp.go`（`mpFail`）
- Modify: `internal/adminapi/api.go`（`requireInitialized`）
- Modify: `internal/adminapi/auth.go`（登录）
- Modify: `internal/adminapi/platform.go`（重放）
- Modify: `internal/adminsession/middleware.go`（`Require`）
- Modify: `internal/adminapi/setup_test.go`（`envelope` 结构体加字段）
- Create: `internal/adminapi/subcode_test.go`

**Interfaces:**
- Consumes: Task 1 的 `httpx.ErrorS` 与子码常量。
- Produces: `tokenFailStatus(err error) (subCode int, reason string)`（原来返回 HTTP 码）。`code` 与 `message` 对外不变，令牌审计的 `result_code` 仍记 HTTP 码（`subCode / 100`）。

- [ ] **Step 1: `setup_test.go` 的 `envelope` 加 `SubCode`**

```go
type envelope struct {
	Code    int             `json:"code"`
	SubCode int             `json:"subCode"`
	Data    json.RawMessage `json:"data"`
	Message string          `json:"message"`
}
```

- [ ] **Step 2: 写 `internal/adminapi/subcode_test.go`**

```go
package adminapi_test

import (
	"fmt"
	"net/http"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authorizer"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/component"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/mpdev"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

// 现有接口换成具体子码后，code 必须与原来一致（subCode/100），这里一并断言。
func assertSub(t *testing.T, e envelope, want int) {
	t.Helper()
	if e.SubCode != want {
		t.Fatalf("subCode = %d, want %d（code = %d, message = %s）", e.SubCode, want, e.Code, e.Message)
	}
	if e.Code != want/100 {
		t.Fatalf("code = %d, want %d", e.Code, want/100)
	}
}

func TestAdminSubCodes(t *testing.T) {
	mpPath := func(p string) string { return "/api/admin/v1/authorizers/" + mpAppID + p }

	t.Run("未登录 40101", func(t *testing.T) {
		r := newTestRouter(t, testEnv{initialized: true})
		assertSub(t, decode(t, doAnon(r, http.MethodGet, "/api/admin/v1/auth/me", "")), httpx.SubNotLoggedIn)
	})
	t.Run("密码错误 40102", func(t *testing.T) {
		r := newTestRouter(t, testEnv{initialized: true, adminUser: "admin", adminPasswrd: "correct-horse-battery"})
		e := decode(t, do(r, http.MethodPost, "/api/admin/v1/auth/login",
			`{"username":"admin","password":"wrong-horse-battery"}`))
		assertSub(t, e, httpx.SubBadCredentials)
	})
	t.Run("登录限频 42901", func(t *testing.T) {
		r := newTestRouter(t, testEnv{initialized: true, adminUser: "admin", adminPasswrd: "correct-horse-battery"})
		body := `{"username":"admin","password":"wrong-horse-battery"}`
		for i := 0; i < 10; i++ {
			doWithIP(r, http.MethodPost, "/api/admin/v1/auth/login", body, "203.0.113.30")
		}
		e := decode(t, doWithIP(r, http.MethodPost, "/api/admin/v1/auth/login", body, "203.0.113.30"))
		assertSub(t, e, httpx.SubTooManyRequests)
	})
	t.Run("缺参数仍是通用码 40000", func(t *testing.T) {
		r := newTestRouter(t, testEnv{initialized: true})
		assertSub(t, decode(t, do(r, http.MethodPost, "/api/admin/v1/auth/login", `{}`)), 40000)
	})
	t.Run("未初始化 40304", func(t *testing.T) {
		r := newTestRouter(t, testEnv{initialized: false, loggedIn: true})
		assertSub(t, decode(t, doAuthed(r, http.MethodGet, "/api/admin/v1/authorizers", "")), httpx.SubNotInitialized)
	})
	t.Run("不是小程序 40006", func(t *testing.T) {
		r := mpRouterWith(t, &fakeMPDev{commitErr: mpdev.ErrNotMiniProgram})
		e := decode(t, doAuthed(r, http.MethodPost, mpPath("/commit"), `{"template_id":"7","user_version":"1.0"}`))
		assertSub(t, e, httpx.SubNotMiniProgram)
	})
	t.Run("微信拒绝 40005", func(t *testing.T) {
		r := mpRouterWith(t, &fakeMPDev{auditErr: &wxopen.APIError{ErrCode: 85085, ErrMsg: "audit limit reached"}})
		assertSub(t, decode(t, doAuthed(r, http.MethodPost, mpPath("/audit"), `{}`)), httpx.SubWechatAPIError)
	})

	mpConflicts := []struct {
		name   string
		fake   *fakeMPDev
		method string
		path   string
		body   string
		want   int
	}{
		{"没有体验版", &fakeMPDev{auditErr: mpdev.ErrNoTrialVersion}, http.MethodPost, "/audit", `{}`, httpx.SubNoTrialVersion},
		{"审核进行中", &fakeMPDev{auditErr: mpdev.ErrAuditInProgress}, http.MethodPost, "/audit", `{}`, httpx.SubAuditInProgress},
		{"没有审核可撤回", &fakeMPDev{withdrawErr: mpdev.ErrNoAuditing}, http.MethodDelete, "/audit", "", httpx.SubNoAuditing},
		{"没有待发布版本", &fakeMPDev{releaseErr: mpdev.ErrNoApprovedVersion}, http.MethodPost, "/release", `{}`, httpx.SubNoApprovedVersion},
	}
	for _, tc := range mpConflicts {
		t.Run(tc.name, func(t *testing.T) {
			r := mpRouterWith(t, tc.fake)
			assertSub(t, decode(t, doAuthed(r, tc.method, mpPath(tc.path), tc.body)), tc.want)
		})
	}

	tokenCases := []struct {
		name string
		path string
		err  error
		want int
	}{
		{"ticket 未就绪", componentTokenRefreshPath, fmt.Errorf("包一层: %w", component.ErrTicketNotReady), httpx.SubTicketNotReady},
		{"需重新授权", authorizerTokenRefreshPath, fmt.Errorf("包一层: %w", authorizer.ErrNeedReauth), httpx.SubNeedReauth},
		{"微信拒绝", componentTokenRefreshPath, &wxopen.APIError{ErrCode: 40125, ErrMsg: "invalid appsecret"}, httpx.SubWechatAPIError},
	}
	for _, tc := range tokenCases {
		t.Run(tc.name, func(t *testing.T) {
			r := newTestRouter(t, testEnv{initialized: true, loggedIn: true, tokens: &fakeTokens{err: tc.err}})
			assertSub(t, decode(t, doAuthed(r, http.MethodPost, tc.path, "")), tc.want)
		})
	}

	t.Run("流水无密文 40915", func(t *testing.T) {
		r := newTestRouter(t, testEnv{initialized: true, loggedIn: true,
			callbackEvents: []*callback.Event{{ID: 4101, InfoType: "component_verify_ticket"}}})
		e := decode(t, doAuthed(r, http.MethodPost, "/api/admin/v1/platform/callback-events/4101/replay", ""))
		assertSub(t, e, httpx.SubReplayUnavailable)
	})
	t.Run("流水不存在仍是通用码 40400", func(t *testing.T) {
		r := newTestRouter(t, testEnv{initialized: true, loggedIn: true})
		e := decode(t, doAuthed(r, http.MethodPost, "/api/admin/v1/platform/callback-events/999/replay", ""))
		assertSub(t, e, 40400)
	})
}
```

- [ ] **Step 3: 跑测试确认失败**

Run: `go test ./internal/adminapi/ -run TestAdminSubCodes`
Expected: FAIL。除 `40000`、`40400` 两条外，其余子用例报 `subCode = 40x00, want 40xxx`。

- [ ] **Step 4: 改 `tokens.go`**

`tokenFailStatus` 改为返回子码；`tokenFail` 与 `recordForceRefresh` 跟着改。函数上方的注释只改第一句，把「(HTTP 状态码, 人可读原因)」改为「(子码, 人可读原因)。HTTP 语义码是 subCode/100。」，后面「这条路径的错误信息比别处更要紧……」与「[重要] 抽成独立函数……」两段原样保留。在函数上方新增常量 `subInternal`：

```go
// subInternal 是 500 的通用子码，tokenFailStatus 用它表示「真实故障，走 httpx.Fail」。
const subInternal = http.StatusInternalServerError * 100

func tokenFailStatus(err error) (int, string) {
	var apiErr *wxopen.APIError
	switch {
	case errors.Is(err, component.ErrTicketNotReady):
		return httpx.SubTicketNotReady,
			"尚未收到 component_verify_ticket，签不出服务商令牌；微信每 10 分钟推送一次，请稍后重试"
	case errors.Is(err, authorizer.ErrNeedReauth):
		return httpx.SubNeedReauth,
			"本地缺少该授权方的 refresh_token，无法取号，需商户重新授权"
	case errors.Is(err, bootstrap.ErrNotInitialized):
		return httpx.SubNotInitialized, "系统尚未初始化，请先完成初始化"
	case errors.As(err, &apiErr):
		// 微信明确回答了，只是答案是否定的。把 errcode 带出去 ——
		// 没有它，"刷新失败"四个字在微信侧几十种拒绝理由面前毫无用处。
		return httpx.SubWechatAPIError,
			"微信接口返回错误：" + strconv.Itoa(apiErr.ErrCode) + " " + apiErr.ErrMsg
	default:
		return subInternal, ""
	}
}

// tokenFail 把作废重取路径上的错误写成响应。形状对齐 mp.go 的 mpFail。
func (a *API) tokenFail(c *gin.Context, msg string, err error) {
	sub, reason := tokenFailStatus(err)
	if sub == subInternal {
		// 500 必须带上真实 err 交给 httpx.Fail 记 Error 日志（含 request_id）。
		httpx.Fail(c, http.StatusInternalServerError, msg, err)
		return
	}
	httpx.ErrorS(c, sub, reason)
}
```

`recordForceRefresh` 里 `if err != nil {` 块的前两行改为（审计表的 `result_code` 列约定记 HTTP 码，保持不变）：

```go
		sub, reason := tokenFailStatus(err)
		rec.ResultCode = sub / 100
```

- [ ] **Step 5: 改 `mp.go` 的 `mpFail`**

`switch` 里各分支的 `httpx.ErrorL(c, http.StatusXxx, ...)` 换成 `httpx.ErrorS`，文案不变：

```go
	case errors.Is(err, mpdev.ErrNotMiniProgram):
		// 公众号访问小程序端点：400 而不是静默返回空（设计 §10）。
		httpx.ErrorS(c, httpx.SubNotMiniProgram, "该授权方不是小程序，没有代小程序开发能力")
	case errors.Is(err, mpdev.ErrNoTrialVersion):
		httpx.ErrorS(c, httpx.SubNoTrialVersion, "尚未上传过代码，没有可提审的体验版")
	case errors.Is(err, mpdev.ErrAuditInProgress):
		httpx.ErrorS(c, httpx.SubAuditInProgress, "已有进行中的审核，请先等待结果或撤回")
	case errors.Is(err, mpdev.ErrNoAuditing):
		httpx.ErrorS(c, httpx.SubNoAuditing, "当前没有进行中的审核")
	case errors.Is(err, mpdev.ErrNoApprovedVersion):
		httpx.ErrorS(c, httpx.SubNoApprovedVersion, "没有审核通过待发布的版本")
	case errors.Is(err, bootstrap.ErrNotInitialized):
		httpx.ErrorS(c, httpx.SubNotInitialized, "系统尚未初始化，请先完成初始化")
	case errors.As(err, &apiErr):
		httpx.ErrorS(c, httpx.SubWechatAPIError,
			"微信接口返回错误："+strconv.Itoa(apiErr.ErrCode)+" "+apiErr.ErrMsg)
```

`APIError` 分支原有的两行注释（「微信明确回答了……」）保留在 `httpx.ErrorS` 上方。`default` 分支不动。如果 `mp.go` 里 `net/http` 因此只剩 `default` 分支在用，仍然保留 import。

- [ ] **Step 6: 改 `api.go`、`auth.go`、`platform.go`、`adminsession/middleware.go`**

`api.go` 的 `requireInitialized`：

```go
		case errors.Is(err, bootstrap.ErrNotInitialized):
			httpx.ErrorS(c, httpx.SubNotInitialized, "系统尚未初始化，请先完成初始化")
```

`auth.go` 登录：限频那行改为 `httpx.ErrorS(c, httpx.SubTooManyRequests, "尝试过于频繁，请稍后再试")`；两处 `httpx.ErrorL(c, http.StatusUnauthorized, badCredentialsMsg)` 改为 `httpx.ErrorS(c, httpx.SubBadCredentials, badCredentialsMsg)`。「缺少用户名或密码」的 400 不动。

`platform.go` 重放：三处 `httpx.ErrorL(c, http.StatusConflict, ...)`（未保存密文、系统尚未初始化无法重放、重放失败）都改为 `httpx.ErrorS(c, httpx.SubReplayUnavailable, ...)`，文案不变。

`adminsession/middleware.go` 的 `Require`：两处 `httpx.ErrorL(c, http.StatusUnauthorized, ...)` 改为 `httpx.ErrorS(c, httpx.SubNotLoggedIn, ...)`，文案不变；删掉不再使用的 `"net/http"` import。

- [ ] **Step 7: 跑测试确认通过**

Run: `go test ./internal/adminapi/ ./internal/adminsession/ ./internal/opsapi/`
Expected: PASS，包括 `TestAdminSubCodes` 与原有的 `TestTokenRefreshErrorMapping`、`TestMPBusinessConflictsMapTo409`、`TestLoginFailRateLimit` 等（它们只断言 `code`，`code` 没变）。

- [ ] **Step 8: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add internal/adminapi/tokens.go internal/adminapi/mp.go internal/adminapi/api.go \
  internal/adminapi/auth.go internal/adminapi/platform.go internal/adminsession/middleware.go \
  internal/adminapi/setup_test.go internal/adminapi/subcode_test.go
git commit -m "feat(adminapi): 已能区分原因的错误换成具体子码

会话门、登录、就绪门、代小程序冲突、令牌刷新、重放等错误带上具体 subCode，
code 与 message 不变；令牌审计 result_code 仍记 HTTP 码。

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 3: DDL 与集成测试助手

**Files:**
- Modify: `sqls/develop/develop.sql`（文件末尾追加）
- Create: `internal/testdb/testdb.go`
- Create: `internal/testdb/schema_integration_test.go`

**Interfaces:**
- Produces:
  - 表：`account`、`tenant`、`tenant_member`、`tenant_role_permission`、`member_authorizer`、`tenant_invitation`、`template_visibility`、`template_tenant`、`platform_setting`（预置行 `id = -1`）、`operation_log`。
  - 列：`authorizer.tenant_id`、`authorizer.tenant_bound_at`、`callback_event.tenant_id`、`admin_user.status`。
  - `func testdb.Open(t testing.TB) *sql.DB`：读 `WXC_TEST_DSN`，未设置时 `t.Skip`。
  - `func testdb.IDGen(t testing.TB, db *sql.DB, tables ...string) *idgen.Generator`：起点高于这些表现有的最大 id。
  - `func testdb.Exec(t testing.TB, db *sql.DB, query string, args ...any)`：执行清理语句，失败即 `t.Fatalf`。

- [ ] **Step 1: 写 schema 集成测试 `internal/testdb/schema_integration_test.go`**

```go
//go:build integration

package testdb_test

import (
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/testdb"
)

// 守住 develop.sql 的多租户部分确实执行过：后面各包的集成测试都假定这些表和列存在。
func TestMultiTenantSchemaPresent(t *testing.T) {
	db := testdb.Open(t)

	tables := []string{
		"account", "tenant", "tenant_member", "tenant_role_permission", "member_authorizer",
		"tenant_invitation", "template_visibility", "template_tenant", "platform_setting", "operation_log",
	}
	for _, tb := range tables {
		var n int
		if err := db.QueryRow(`SELECT COUNT(*) FROM information_schema.tables
			WHERE table_schema = DATABASE() AND table_name = ?`, tb).Scan(&n); err != nil {
			t.Fatalf("查表 %s 失败: %v", tb, err)
		}
		if n != 1 {
			t.Errorf("缺表 %s", tb)
		}
	}

	columns := [][2]string{
		{"authorizer", "tenant_id"}, {"authorizer", "tenant_bound_at"},
		{"callback_event", "tenant_id"}, {"admin_user", "status"},
	}
	for _, col := range columns {
		var n int
		if err := db.QueryRow(`SELECT COUNT(*) FROM information_schema.columns
			WHERE table_schema = DATABASE() AND table_name = ? AND column_name = ?`, col[0], col[1]).Scan(&n); err != nil {
			t.Fatalf("查列 %s.%s 失败: %v", col[0], col[1], err)
		}
		if n != 1 {
			t.Errorf("缺列 %s.%s", col[0], col[1])
		}
	}

	var quota, smsLimit int
	if err := db.QueryRow(`SELECT tenant_quota_default, sms_daily_limit FROM platform_setting WHERE id = -1`).
		Scan(&quota, &smsLimit); err != nil {
		t.Fatalf("platform_setting 预置行缺失: %v", err)
	}
}
```

- [ ] **Step 2: 写 `internal/testdb/testdb.go`**

```go
// Package testdb 给集成测试提供连库、取号与清理助手。只应被 _test.go 引用。
//
// 跑法：WXC_TEST_DSN='user:pass@tcp(127.0.0.1:3306)/wxcp_test?parseTime=true&charset=utf8mb4&loc=Local'
// go test -tags integration ./internal/<pkg>/。目标库要先执行 sqls/full 与 sqls/develop。**不要指向生产库**。
package testdb

import (
	"context"
	"database/sql"
	"os"
	"testing"

	_ "github.com/go-sql-driver/mysql" // 注册 mysql 驱动

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

// DSNEnv 是集成测试读取的 DSN 环境变量名，与既有 dispatch / callback 集成测试一致。
const DSNEnv = "WXC_TEST_DSN"

// Open 连测试库；未设置 DSNEnv 时跳过当前测试。
func Open(t testing.TB) *sql.DB {
	t.Helper()
	dsn := os.Getenv(DSNEnv)
	if dsn == "" {
		t.Skipf("未设置 %s，跳过集成测试", DSNEnv)
	}
	db, err := sql.Open("mysql", dsn)
	if err != nil {
		t.Fatalf("sql.Open() error = %v", err)
	}
	if err := db.PingContext(context.Background()); err != nil {
		t.Fatalf("连不上测试库: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })
	return db
}

// IDGen 返回一个本地计数的取号器，起点是 tables 里最大 id + 1。
// 本地计数器每次从头数，不抬起点就会撞上一轮测试留下的主键。
//
// tables 只能是测试代码里的表名常量：表名不能参数化，这里是字符串拼接。
func IDGen(t testing.TB, db *sql.DB, tables ...string) *idgen.Generator {
	t.Helper()
	var maxID int64
	for _, tb := range tables {
		var m int64
		if err := db.QueryRow(`SELECT COALESCE(MAX(id), 0) FROM ` + tb).Scan(&m); err != nil {
			t.Fatalf("读 %s 的 MAX(id) 失败: %v", tb, err)
		}
		if m > maxID {
			maxID = m
		}
	}
	return idgen.New(cache.NewLocal(), maxID+1, 1)
}

// Exec 执行一条清理或造数语句，失败即 Fatal。
func Exec(t testing.TB, db *sql.DB, query string, args ...any) {
	t.Helper()
	if _, err := db.Exec(query, args...); err != nil {
		t.Fatalf("执行 %q 失败: %v", query, err)
	}
}
```

- [ ] **Step 3: 跑集成测试确认失败**

Run: `WXC_TEST_DSN='...' go test -tags integration ./internal/testdb/`
Expected: FAIL，报「缺表 account」等（develop.sql 还没改）。没有测试库时这一步会 SKIP，此时直接做 Step 4，并在 Step 5 用能连上的库验证。

- [ ] **Step 4: 在 `sqls/develop/develop.sql` 末尾追加 DDL（第一部分：账号与租户）**

```sql

-- ============================================================================
-- 多租户核心模型。设计：docs/superpowers/specs/2026-12-03-multi-tenant-design.md §1
-- ============================================================================

-- 租户侧全局账号。与平台侧 admin_user 是两套身份，互不复用。
-- 一个账号可以属于多个租户，角色记在 tenant_member 上，不在这里。
CREATE TABLE account (
  id            BIGINT       NOT NULL,
  phone         VARCHAR(20)  NOT NULL COMMENT '中国大陆 11 位手机号，原样存',
  password_hash VARCHAR(128) NOT NULL DEFAULT '' COMMENT 'bcrypt cost 12；空串 = 没设过密码',
  tenant_quota  INT          NULL COMMENT '可自助创建的租户数；NULL = 用 platform_setting 全局值',
  status        TINYINT      NOT NULL DEFAULT 1 COMMENT '1 正常 / 0 停用',
  last_login_at DATETIME(6)  NULL,
  last_login_ip VARCHAR(64)  NOT NULL DEFAULT '',
  created_at    DATETIME(6)  NOT NULL,
  updated_at    DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_account_phone (phone)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='租户侧全局账号';

-- owner_account_id 是「唯一 owner」的依据，与 tenant_member 里 role=1 的那一行在同一事务里维护。
CREATE TABLE tenant (
  id                 BIGINT      NOT NULL,
  name               VARCHAR(64) NOT NULL,
  owner_account_id   BIGINT      NOT NULL,
  creator_account_id BIGINT      NULL COMMENT 'NULL = 平台代建，不占任何人的创建额度',
  status             TINYINT     NOT NULL DEFAULT 1 COMMENT '1 正常 / 0 停用 / 2 已注销',
  created_at         DATETIME(6) NOT NULL,
  updated_at         DATETIME(6) NOT NULL,
  PRIMARY KEY (id),
  KEY idx_tenant_owner (owner_account_id),
  KEY idx_tenant_creator (creator_account_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='租户';

CREATE TABLE tenant_member (
  id         BIGINT      NOT NULL,
  tenant_id  BIGINT      NOT NULL,
  account_id BIGINT      NOT NULL,
  role       TINYINT     NOT NULL COMMENT '1 owner / 2 admin / 3 user',
  created_at DATETIME(6) NOT NULL,
  updated_at DATETIME(6) NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_tenant_member (tenant_id, account_id),
  KEY idx_tenant_member_account (account_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='租户成员';

-- 一行一个权限，行存在即拥有。owner 拥有全部权限，不落行。
-- 建租户时按代码里的默认值写入；代码默认值以后变了，不会悄悄改掉已有租户。
CREATE TABLE tenant_role_permission (
  id             BIGINT      NOT NULL,
  tenant_id      BIGINT      NOT NULL,
  role           TINYINT     NOT NULL COMMENT '2 admin / 3 user',
  permission_key VARCHAR(64) NOT NULL,
  created_at     DATETIME(6) NOT NULL,
  updated_at     DATETIME(6) NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_tenant_role_permission (tenant_id, role, permission_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='租户角色权限';

-- 只对 user 角色生效：owner 与 admin 看本租户全部授权方。
CREATE TABLE member_authorizer (
  id               BIGINT      NOT NULL,
  tenant_id        BIGINT      NOT NULL,
  account_id       BIGINT      NOT NULL,
  authorizer_appid VARCHAR(32) NOT NULL,
  created_at       DATETIME(6) NOT NULL,
  updated_at       DATETIME(6) NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_member_authorizer (tenant_id, account_id, authorizer_appid),
  KEY idx_member_authorizer_appid (authorizer_appid)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='成员可见的授权方';

-- 过期在读取时按 expires_at 判断，不跑定时任务。
CREATE TABLE tenant_invitation (
  id                 BIGINT      NOT NULL,
  tenant_id          BIGINT      NOT NULL,
  phone              VARCHAR(20) NOT NULL,
  role               TINYINT     NOT NULL COMMENT '2 admin / 3 user',
  inviter_account_id BIGINT      NOT NULL,
  status             TINYINT     NOT NULL DEFAULT 0 COMMENT '0 待处理 / 1 已接受 / 2 已拒绝 / 3 已撤回',
  expires_at         DATETIME(6) NOT NULL,
  created_at         DATETIME(6) NOT NULL,
  updated_at         DATETIME(6) NOT NULL,
  PRIMARY KEY (id),
  KEY idx_tenant_invitation_phone (phone, status),
  KEY idx_tenant_invitation_tenant (tenant_id, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='租户成员邀请';
```

- [ ] **Step 5: 继续追加 DDL（第二部分：模板、平台设置、审计、改列）**

```sql

-- 模板列表来自微信接口，本地只记可见性。没有记录的模板按「专用、未分配」处理：
-- 微信侧新出现的模板不会因为忘了设置而被所有租户看到。
CREATE TABLE template_visibility (
  id          BIGINT      NOT NULL,
  template_id BIGINT      NOT NULL COMMENT '微信代码模板 ID',
  visibility  TINYINT     NOT NULL COMMENT '1 通用 / 2 专用',
  created_at  DATETIME(6) NOT NULL,
  updated_at  DATETIME(6) NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_template_visibility (template_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='代码模板可见性';

CREATE TABLE template_tenant (
  id          BIGINT      NOT NULL,
  template_id BIGINT      NOT NULL,
  tenant_id   BIGINT      NOT NULL,
  created_at  DATETIME(6) NOT NULL,
  updated_at  DATETIME(6) NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_template_tenant (template_id, tenant_id),
  KEY idx_template_tenant_tenant (tenant_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='专用模板分配';

-- 单行表，预置行 id = -1（负数区间留给系统预置记录）。
-- 与 system_config 分开：那张表存服务商凭据，只允许插入。
CREATE TABLE platform_setting (
  id                   BIGINT      NOT NULL,
  tenant_quota_default INT         NOT NULL DEFAULT 1 COMMENT '每个账号默认可自助创建的租户数；0 = 只能平台代建',
  sms_daily_limit      INT         NOT NULL DEFAULT 500 COMMENT '全平台每日短信条数上限，兜底短信费',
  created_at           DATETIME(6) NOT NULL,
  updated_at           DATETIME(6) NOT NULL,
  PRIMARY KEY (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='平台设置';

INSERT INTO platform_setting (id, tenant_quota_default, sms_daily_limit, created_at, updated_at)
VALUES (-1, 1, 500, NOW(6), NOW(6));

-- 写操作审计，append-only，只有 created_at。
-- actor_name 在写入时快照，之后账号改名或停用不影响历史记录。
CREATE TABLE operation_log (
  id               BIGINT      NOT NULL,
  actor_type       TINYINT     NOT NULL COMMENT '1 平台账号 / 2 租户成员',
  actor_id         BIGINT      NOT NULL,
  actor_name       VARCHAR(64) NOT NULL DEFAULT '' COMMENT '平台用户名，或脱敏手机号 138****0000',
  tenant_id        BIGINT      NULL COMMENT '操作发生时所属租户；平台级操作为 NULL',
  authorizer_appid VARCHAR(32) NOT NULL DEFAULT '',
  action           VARCHAR(64) NOT NULL COMMENT '权限点 key 或固定操作 key',
  detail           JSON        NULL COMMENT 'handler 主动填写的摘要，绝不含密钥、密码、验证码',
  result           TINYINT     NOT NULL COMMENT '1 成功 / 0 失败',
  error_code       INT         NOT NULL DEFAULT 0 COMMENT '失败时为响应的 subCode',
  request_id       VARCHAR(64) NOT NULL DEFAULT '',
  ip               VARCHAR(45) NOT NULL DEFAULT '',
  created_at       DATETIME(6) NOT NULL,
  PRIMARY KEY (id),
  KEY idx_operation_log_tenant (tenant_id, created_at),
  KEY idx_operation_log_actor (actor_type, actor_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='写操作审计';

-- 授权方归属。tenant_bound_at 与 unauthorized_at 比较，判断归属是否已失效（设计 §5.2）。
ALTER TABLE authorizer
  ADD COLUMN tenant_id       BIGINT      NULL COMMENT '所属租户；NULL = 未归属' AFTER appid,
  ADD COLUMN tenant_bound_at DATETIME(6) NULL COMMENT '最近一次建立归属的时刻' AFTER tenant_id,
  ADD KEY idx_authorizer_tenant (tenant_id);

-- 写流水那一刻的归属租户；服务商全局事件恒为 NULL。租户查流水按这一列过滤，
-- 授权方迁走后，新租户看不到旧租户那段时间的明文。
ALTER TABLE callback_event
  ADD COLUMN tenant_id BIGINT NULL COMMENT '写入时授权方的归属租户' AFTER authorizer_appid,
  ADD KEY idx_callback_tenant_received (tenant_id, received_at);

ALTER TABLE admin_user
  ADD COLUMN status TINYINT NOT NULL DEFAULT 1 COMMENT '1 正常 / 0 停用' AFTER password_hash;
```

- [ ] **Step 6: 在测试库执行并跑集成测试**

```bash
mysql -h127.0.0.1 -uroot -p wxcp_test < sqls/develop/develop.sql
WXC_TEST_DSN='...' go test -tags integration ./internal/testdb/ ./internal/callback/ ./internal/dispatch/
```

Expected: PASS。`callback`、`dispatch` 的既有集成测试仍通过，说明加列没有破坏现有 INSERT。测试库若已执行过旧版 develop.sql，只执行本次追加的部分。

- [ ] **Step 7: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add sqls/develop/develop.sql internal/testdb/testdb.go internal/testdb/schema_integration_test.go
git commit -m "feat(sql): 多租户核心模型 DDL 与集成测试助手

新增账号、租户、成员、角色权限、成员授权方、邀请、模板可见性、模板分配、
平台设置、操作审计十张表；authorizer / callback_event / admin_user 加列。

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 4: 权限点清单 `tenantperm`

**Files:**
- Create: `internal/tenantperm/perm.go`
- Create: `internal/tenantperm/perm_test.go`

**Interfaces:**
- Produces:
  - `type Role int8`，常量 `RoleOwner=1`、`RoleAdmin=2`、`RoleUser=3`；方法 `String() string`、`Valid() bool`、`Configurable() bool`；`func ParseRole(s string) (Role, bool)`（认 `owner`/`admin`/`user`）。
  - `type Key string`，15 个常量：`TenantUpdate`、`MemberManage`、`MemberAssign`、`AuthorizerAuthorize`、`AuthorizerUnbind`、`OplogView`、`MPCodeCommit`、`MPAudit`、`MPRelease`、`MPDomain`、`MPPrivacy`、`DispatchManage`、`CallbackView`、`CallbackReplay`、`TokenRefresh`。
  - `type Permission struct { Key Key; Name string; Ceiling Role; DefaultAdmin, DefaultUser bool }`。
  - `func Catalog() []Permission`（清单副本，按固定顺序）、`func Lookup(k Key) (Permission, bool)`、`func Grantable(k Key, r Role) bool`、`func Defaults(r Role) []Key`、`func Normalize(r Role, keys []Key) ([]Key, error)`。
  - 哨兵：`ErrRoleNotConfigurable`、`ErrUnknownKey`、`ErrNotGrantable`。

- [ ] **Step 1: 写测试 `internal/tenantperm/perm_test.go`**

```go
package tenantperm_test

import (
	"errors"
	"reflect"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/tenantperm"
)

func TestCatalogInvariants(t *testing.T) {
	seen := map[tenantperm.Key]bool{}
	for _, p := range tenantperm.Catalog() {
		if seen[p.Key] {
			t.Errorf("权限点 %s 重复", p.Key)
		}
		seen[p.Key] = true
		if p.Name == "" {
			t.Errorf("权限点 %s 缺名称", p.Key)
		}
		if p.Ceiling != tenantperm.RoleAdmin && p.Ceiling != tenantperm.RoleUser {
			t.Errorf("权限点 %s 的授予上限 %v 只能是 admin 或 user", p.Key, p.Ceiling)
		}
		// 默认值不能越过上限：否则建租户写入的默认权限本身就是非法配置。
		if p.DefaultUser && p.Ceiling != tenantperm.RoleUser {
			t.Errorf("权限点 %s 默认给 user，但上限是 %v", p.Key, p.Ceiling)
		}
	}
	if len(seen) != 15 {
		t.Errorf("清单有 %d 项，设计 §2.3 定的是 15 项", len(seen))
	}
}

func TestGrantable(t *testing.T) {
	cases := []struct {
		key  tenantperm.Key
		role tenantperm.Role
		want bool
	}{
		{tenantperm.MemberManage, tenantperm.RoleAdmin, true},
		{tenantperm.MemberManage, tenantperm.RoleUser, false}, // user 不能拿到管人的权限
		{tenantperm.MemberAssign, tenantperm.RoleUser, false},
		{tenantperm.AuthorizerAuthorize, tenantperm.RoleUser, false},
		{tenantperm.MPRelease, tenantperm.RoleUser, true},
		{tenantperm.CallbackView, tenantperm.RoleUser, true},
		{tenantperm.MPRelease, tenantperm.RoleOwner, false}, // owner 不走配置
		{tenantperm.Key("no.such"), tenantperm.RoleAdmin, false},
	}
	for _, tc := range cases {
		if got := tenantperm.Grantable(tc.key, tc.role); got != tc.want {
			t.Errorf("Grantable(%s, %v) = %v, want %v", tc.key, tc.role, got, tc.want)
		}
	}
}

func TestDefaults(t *testing.T) {
	if got := tenantperm.Defaults(tenantperm.RoleAdmin); len(got) != 15 {
		t.Errorf("admin 默认 %d 项，want 15", len(got))
	}
	want := []tenantperm.Key{tenantperm.MPCodeCommit, tenantperm.MPAudit}
	if got := tenantperm.Defaults(tenantperm.RoleUser); !reflect.DeepEqual(got, want) {
		t.Errorf("user 默认 = %v, want %v", got, want)
	}
	if got := tenantperm.Defaults(tenantperm.RoleOwner); got != nil {
		t.Errorf("owner 默认 = %v, want nil（owner 不落行）", got)
	}
}

func TestNormalize(t *testing.T) {
	got, err := tenantperm.Normalize(tenantperm.RoleUser,
		[]tenantperm.Key{tenantperm.MPRelease, tenantperm.MPCodeCommit, tenantperm.MPRelease})
	if err != nil {
		t.Fatalf("Normalize() error = %v", err)
	}
	// 去重，并按清单顺序排列（mp.code.commit 在 mp.release 之前）。
	want := []tenantperm.Key{tenantperm.MPCodeCommit, tenantperm.MPRelease}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("Normalize() = %v, want %v", got, want)
	}

	if got, err := tenantperm.Normalize(tenantperm.RoleAdmin, nil); err != nil || len(got) != 0 {
		t.Errorf("空清单 = %v, %v；want 空且无错（表示收回全部可配置权限）", got, err)
	}

	errCases := []struct {
		name string
		role tenantperm.Role
		keys []tenantperm.Key
		want error
	}{
		{"owner 不可配置", tenantperm.RoleOwner, nil, tenantperm.ErrRoleNotConfigurable},
		{"未知 key", tenantperm.RoleAdmin, []tenantperm.Key{"no.such"}, tenantperm.ErrUnknownKey},
		{"超出上限", tenantperm.RoleUser, []tenantperm.Key{tenantperm.MPAudit, tenantperm.MemberManage}, tenantperm.ErrNotGrantable},
	}
	for _, tc := range errCases {
		if _, err := tenantperm.Normalize(tc.role, tc.keys); !errors.Is(err, tc.want) {
			t.Errorf("%s: err = %v, want %v", tc.name, err, tc.want)
		}
	}
}

func TestParseRole(t *testing.T) {
	for s, want := range map[string]tenantperm.Role{
		"owner": tenantperm.RoleOwner, "admin": tenantperm.RoleAdmin, "user": tenantperm.RoleUser,
	} {
		if got, ok := tenantperm.ParseRole(s); !ok || got != want || got.String() != s {
			t.Errorf("ParseRole(%q) = %v, %v", s, got, ok)
		}
	}
	if _, ok := tenantperm.ParseRole("Admin"); ok {
		t.Error("ParseRole 只认小写")
	}
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `go test ./internal/tenantperm/`
Expected: 编译失败，包不存在。

- [ ] **Step 3: 写 `internal/tenantperm/perm.go`（第一部分：角色与 key）**

```go
// Package tenantperm 定义租户内的角色、权限点清单与授予上限。纯逻辑，不碰库。
//
// 清单写死在代码里。新增权限点 = 在 catalog 里加一项，并在发版附带的 SQL 里
// 决定存量租户要不要获得它 —— 存量租户的权限是建租户时复制下来的，
// 改这里的默认值不会影响它们。设计见 docs/superpowers/specs/2026-12-03-multi-tenant-design.md §2。
package tenantperm

import (
	"errors"
	"fmt"
)

// Role 是成员在某个租户里的角色。数值与 tenant_member.role 列一致。
type Role int8

// 角色常量。数值越小权限越大：授予上限的比较依赖这个顺序。
const (
	RoleOwner Role = 1
	RoleAdmin Role = 2
	RoleUser  Role = 3
)

func (r Role) String() string {
	switch r {
	case RoleOwner:
		return "owner"
	case RoleAdmin:
		return "admin"
	case RoleUser:
		return "user"
	default:
		return fmt.Sprintf("Role(%d)", int8(r))
	}
}

// Valid 报告 r 是否是三种角色之一。
func (r Role) Valid() bool { return r == RoleOwner || r == RoleAdmin || r == RoleUser }

// Configurable 报告该角色的权限是否走 tenant_role_permission 配置。owner 恒拥有全部权限。
func (r Role) Configurable() bool { return r == RoleAdmin || r == RoleUser }

// ParseRole 解析接口里的角色字符串，只认小写。
func ParseRole(s string) (Role, bool) {
	switch s {
	case "owner":
		return RoleOwner, true
	case "admin":
		return RoleAdmin, true
	case "user":
		return RoleUser, true
	default:
		return 0, false
	}
}

// Key 是权限点编码，落库在 tenant_role_permission.permission_key。
type Key string

// 可配置的权限点。owner 专属操作（转让、注销、改权限、管 admin、改角色）不在此列。
const (
	TenantUpdate        Key = "tenant.update"
	MemberManage        Key = "member.manage"
	MemberAssign        Key = "member.assign"
	AuthorizerAuthorize Key = "authorizer.authorize"
	AuthorizerUnbind    Key = "authorizer.unbind"
	OplogView           Key = "oplog.view"
	MPCodeCommit        Key = "mp.code.commit"
	MPAudit             Key = "mp.audit"
	MPRelease           Key = "mp.release"
	MPDomain            Key = "mp.domain"
	MPPrivacy           Key = "mp.privacy"
	DispatchManage      Key = "dispatch.manage"
	CallbackView        Key = "callback.view"
	CallbackReplay      Key = "callback.replay"
	TokenRefresh        Key = "token.refresh"
)

// 哨兵错误。Normalize 返回的错误用 %w 包装它们，并带上出问题的 key。
var (
	ErrRoleNotConfigurable = errors.New("tenantperm: 只有 admin 与 user 的权限可以配置")
	ErrUnknownKey          = errors.New("tenantperm: 未知的权限点")
	ErrNotGrantable        = errors.New("tenantperm: 权限点超出该角色的授予上限")
)
```

- [ ] **Step 4: 继续写 `perm.go`（第二部分：清单与函数）**

```go
// Permission 是清单里的一项。
type Permission struct {
	Key  Key
	Name string
	// Ceiling 是最多能授予到哪个角色：RoleAdmin = 只能给 admin；RoleUser = admin、user 都能给。
	Ceiling      Role
	DefaultAdmin bool
	DefaultUser  bool
}

// catalog 的顺序就是接口返回与落库的顺序。上限为 admin 的都与「管人、管归属」有关，
// user 永远拿不到，所以 user 没有办法给自己提权。
var catalog = []Permission{
	{TenantUpdate, "修改租户资料", RoleAdmin, true, false},
	{MemberManage, "邀请或移除 user、撤回邀请", RoleAdmin, true, false},
	{MemberAssign, "给 user 分配授权方", RoleAdmin, true, false},
	{AuthorizerAuthorize, "发起授权新账号", RoleAdmin, true, false},
	{AuthorizerUnbind, "解除授权方的归属", RoleAdmin, true, false},
	{OplogView, "查看本租户的操作日志", RoleAdmin, true, false},
	{MPCodeCommit, "选模板提交代码", RoleUser, true, true},
	{MPAudit, "提审、撤回审核、与微信校准", RoleUser, true, true},
	{MPRelease, "发布、回退线上版本", RoleUser, true, false},
	{MPDomain, "修改服务器域名", RoleUser, true, false},
	{MPPrivacy, "修改隐私设置", RoleUser, true, false},
	{DispatchManage, "事件下推的地址、开关、签名密钥", RoleUser, true, false},
	{CallbackView, "查看回调流水（含明文）", RoleUser, true, false},
	{CallbackReplay, "回放回调", RoleUser, true, false},
	{TokenRefresh, "手动刷新授权方令牌", RoleUser, true, false},
}

var byKey = func() map[Key]int {
	m := make(map[Key]int, len(catalog))
	for i, p := range catalog {
		m[p.Key] = i
	}
	return m
}()

// Catalog 返回清单副本，调用方改了也不影响这里。
func Catalog() []Permission {
	out := make([]Permission, len(catalog))
	copy(out, catalog)
	return out
}

// Lookup 按 key 取清单项。
func Lookup(k Key) (Permission, bool) {
	i, ok := byKey[k]
	if !ok {
		return Permission{}, false
	}
	return catalog[i], true
}

// Grantable 报告权限点 k 能否配置给角色 r。owner 不走配置，恒为 false。
func Grantable(k Key, r Role) bool {
	p, ok := Lookup(k)
	return ok && r.Configurable() && r <= p.Ceiling
}

// Defaults 返回建租户时写给角色 r 的默认权限，按清单顺序。owner 返回 nil。
func Defaults(r Role) []Key {
	if !r.Configurable() {
		return nil
	}
	var out []Key
	for _, p := range catalog {
		if (r == RoleAdmin && p.DefaultAdmin) || (r == RoleUser && p.DefaultUser) {
			out = append(out, p.Key)
		}
	}
	return out
}

// Normalize 校验一组要配置给角色 r 的权限点：去重、按清单顺序排列。
// 任何一项未知或超出上限都返回错误，调用方据此整组拒绝，不做部分保存。
// 空输入合法，表示收回该角色全部可配置权限。
func Normalize(r Role, keys []Key) ([]Key, error) {
	if !r.Configurable() {
		return nil, fmt.Errorf("%w: %s", ErrRoleNotConfigurable, r)
	}
	want := make(map[Key]bool, len(keys))
	for _, k := range keys {
		if _, ok := byKey[k]; !ok {
			return nil, fmt.Errorf("%w: %s", ErrUnknownKey, k)
		}
		if !Grantable(k, r) {
			return nil, fmt.Errorf("%w: %s 不能授予 %s", ErrNotGrantable, k, r)
		}
		want[k] = true
	}
	out := make([]Key, 0, len(want))
	for _, p := range catalog {
		if want[p.Key] {
			out = append(out, p.Key)
		}
	}
	return out, nil
}
```

- [ ] **Step 5: 跑测试确认通过**

Run: `go test ./internal/tenantperm/`
Expected: PASS

- [ ] **Step 6: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add internal/tenantperm/perm.go internal/tenantperm/perm_test.go
git commit -m "feat(tenantperm): 租户角色与权限点清单

15 个可配置权限点，带授予上限与 admin/user 默认值；Normalize 整组校验，
超出上限或未知 key 一律拒绝。

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 5: 平台设置 `platformsetting`

**Files:**
- Create: `internal/platformsetting/model.go`
- Create: `internal/platformsetting/repository.go`
- Create: `internal/platformsetting/model_test.go`
- Create: `internal/platformsetting/repository_integration_test.go`

**Interfaces:**
- Consumes: Task 3 的 `platform_setting` 表与预置行、`testdb`。
- Produces:
  - `type Settings struct { TenantQuotaDefault int; SMSDailyLimit int; UpdatedAt time.Time }`，`func (s Settings) Validate() error`。
  - 常量 `MaxTenantQuota = 1000`、`MaxSMSDailyLimit = 1000000`；哨兵 `ErrMissingRow`、`ErrInvalid`。
  - `func NewRepository(db *sql.DB) *Repository`；`Get(ctx) (*Settings, error)`；`Update(ctx, s Settings) error`（先 `Validate`）。

- [ ] **Step 1: 写单测 `internal/platformsetting/model_test.go`**

```go
package platformsetting_test

import (
	"errors"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/platformsetting"
)

func TestSettingsValidate(t *testing.T) {
	cases := []struct {
		name string
		s    platformsetting.Settings
		ok   bool
	}{
		{"默认值", platformsetting.Settings{TenantQuotaDefault: 1, SMSDailyLimit: 500}, true},
		{"额度 0 = 只能平台代建", platformsetting.Settings{TenantQuotaDefault: 0, SMSDailyLimit: 500}, true},
		{"短信 0 = 停发", platformsetting.Settings{TenantQuotaDefault: 1, SMSDailyLimit: 0}, true},
		{"上界", platformsetting.Settings{TenantQuotaDefault: platformsetting.MaxTenantQuota, SMSDailyLimit: platformsetting.MaxSMSDailyLimit}, true},
		{"额度负数", platformsetting.Settings{TenantQuotaDefault: -1, SMSDailyLimit: 500}, false},
		{"额度超上界", platformsetting.Settings{TenantQuotaDefault: platformsetting.MaxTenantQuota + 1, SMSDailyLimit: 500}, false},
		{"短信负数", platformsetting.Settings{TenantQuotaDefault: 1, SMSDailyLimit: -1}, false},
		{"短信超上界", platformsetting.Settings{TenantQuotaDefault: 1, SMSDailyLimit: platformsetting.MaxSMSDailyLimit + 1}, false},
	}
	for _, tc := range cases {
		err := tc.s.Validate()
		if tc.ok && err != nil {
			t.Errorf("%s: Validate() = %v, want nil", tc.name, err)
		}
		if !tc.ok && !errors.Is(err, platformsetting.ErrInvalid) {
			t.Errorf("%s: Validate() = %v, want ErrInvalid", tc.name, err)
		}
	}
}
```

- [ ] **Step 2: 写集成测试 `internal/platformsetting/repository_integration_test.go`**

```go
//go:build integration

package platformsetting_test

import (
	"context"
	"errors"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/platformsetting"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/testdb"
)

func TestRepositoryGetUpdate(t *testing.T) {
	db := testdb.Open(t)
	repo := platformsetting.NewRepository(db)
	ctx := context.Background()

	orig, err := repo.Get(ctx)
	if err != nil {
		t.Fatalf("Get() error = %v", err)
	}
	t.Cleanup(func() { _ = repo.Update(context.Background(), *orig) })

	if err := repo.Update(ctx, platformsetting.Settings{TenantQuotaDefault: 3, SMSDailyLimit: 42}); err != nil {
		t.Fatalf("Update() error = %v", err)
	}
	got, err := repo.Get(ctx)
	if err != nil {
		t.Fatalf("Get() error = %v", err)
	}
	if got.TenantQuotaDefault != 3 || got.SMSDailyLimit != 42 {
		t.Errorf("Get() = %+v, want 3 / 42", got)
	}

	// 非法值在落库前就被挡下，库里不变。
	if err := repo.Update(ctx, platformsetting.Settings{TenantQuotaDefault: -1, SMSDailyLimit: 42}); !errors.Is(err, platformsetting.ErrInvalid) {
		t.Fatalf("Update(非法) err = %v, want ErrInvalid", err)
	}
	if got, _ := repo.Get(ctx); got.TenantQuotaDefault != 3 {
		t.Errorf("非法 Update 后额度 = %d, want 仍为 3", got.TenantQuotaDefault)
	}
}
```

- [ ] **Step 3: 跑测试确认失败**

Run: `go test ./internal/platformsetting/`
Expected: 编译失败，包不存在。

- [ ] **Step 4: 写 `internal/platformsetting/model.go`**

```go
// Package platformsetting 管理平台运营方可调的全局设置。单行表，预置行 id = -1。
package platformsetting

import (
	"errors"
	"fmt"
	"time"
)

// singletonID 是预置行的主键。负数区间留给系统预置记录，idgen 不会发出它。
const singletonID int64 = -1

// 取值上界。上界只防手滑（多打几个 0），不是业务策略。
const (
	MaxTenantQuota   = 1000
	MaxSMSDailyLimit = 1000000
)

var (
	// ErrMissingRow 表示预置行不在：develop.sql 没执行完整。不回退默认值 ——
	// 静默用默认值会让「平台改了设置却不生效」变成查不动的问题。
	ErrMissingRow = errors.New("platformsetting: 缺少预置行 id=-1，先执行 sqls/develop/develop.sql")
	ErrInvalid    = errors.New("platformsetting: 取值越界")
)

// Settings 是平台设置。
type Settings struct {
	// TenantQuotaDefault 是每个账号默认可自助创建的租户数；0 表示只能由平台代建。
	TenantQuotaDefault int
	// SMSDailyLimit 是全平台每日短信条数上限；0 表示停发。
	SMSDailyLimit int
	UpdatedAt     time.Time
}

// Validate 校验取值范围。
func (s Settings) Validate() error {
	if s.TenantQuotaDefault < 0 || s.TenantQuotaDefault > MaxTenantQuota {
		return fmt.Errorf("%w: tenant_quota_default 须在 0..%d", ErrInvalid, MaxTenantQuota)
	}
	if s.SMSDailyLimit < 0 || s.SMSDailyLimit > MaxSMSDailyLimit {
		return fmt.Errorf("%w: sms_daily_limit 须在 0..%d", ErrInvalid, MaxSMSDailyLimit)
	}
	return nil
}
```

- [ ] **Step 5: 写 `internal/platformsetting/repository.go`**

```go
package platformsetting

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"
)

// Repository 只做 SQL。
type Repository struct {
	db *sql.DB
}

// NewRepository 构造仓储。单行表不取号，不需要 idgen。
func NewRepository(db *sql.DB) *Repository {
	return &Repository{db: db}
}

// Get 读预置行；不在返回 ErrMissingRow。
func (r *Repository) Get(ctx context.Context) (*Settings, error) {
	const q = `SELECT tenant_quota_default, sms_daily_limit, updated_at FROM platform_setting WHERE id = ?`

	var s Settings
	err := r.db.QueryRowContext(ctx, q, singletonID).Scan(&s.TenantQuotaDefault, &s.SMSDailyLimit, &s.UpdatedAt)
	switch {
	case errors.Is(err, sql.ErrNoRows):
		return nil, ErrMissingRow
	case err != nil:
		return nil, fmt.Errorf("platformsetting.Repository.Get: %w", err)
	}
	return &s, nil
}

// Update 校验后覆盖预置行。
//
// 先 Get 确认行在，再 UPDATE：本项目禁止用 RowsAffected 判断「不存在」
// （值没变时 MySQL 报 0 行变更）。
func (r *Repository) Update(ctx context.Context, s Settings) error {
	if err := s.Validate(); err != nil {
		return err
	}
	if _, err := r.Get(ctx); err != nil {
		return err
	}
	const q = `UPDATE platform_setting SET tenant_quota_default = ?, sms_daily_limit = ?, updated_at = ? WHERE id = ?`
	if _, err := r.db.ExecContext(ctx, q, s.TenantQuotaDefault, s.SMSDailyLimit, time.Now(), singletonID); err != nil {
		return fmt.Errorf("platformsetting.Repository.Update: %w", err)
	}
	return nil
}
```

- [ ] **Step 6: 跑测试确认通过**

```bash
go test ./internal/platformsetting/
WXC_TEST_DSN='...' go test -tags integration ./internal/platformsetting/
```

Expected: 两条都 PASS（没有测试库时第二条 SKIP）。

- [ ] **Step 7: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add internal/platformsetting/
git commit -m "feat(platformsetting): 平台设置单行表仓储

租户创建额度默认值与全平台每日短信上限，带取值范围校验。

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 6: 租户侧账号 `account`

**Files:**
- Create: `internal/account/model.go`
- Create: `internal/account/repository.go`
- Create: `internal/account/model_test.go`
- Create: `internal/account/repository_integration_test.go`

**Interfaces:**
- Consumes: Task 3 的 `account` 表、`testdb`。仓储只存哈希，不做哈希；P2 的登录 service 复用 `adminuser.HashPassword` / `adminuser.VerifyPassword`，不另写一套 bcrypt 规则。
- Produces:
  - `type Status int8`，`StatusDisabled=0`、`StatusActive=1`。
  - `type Account struct { ID int64; Phone, PasswordHash string; TenantQuota *int; Status Status; LastLoginAt *time.Time; LastLoginIP string; CreatedAt, UpdatedAt time.Time }`，`func (a *Account) HasPassword() bool`。
  - `func ValidPhone(s string) bool`；`func MaskPhone(s string) string`（`13800000000` → `138****0000`）。
  - 哨兵 `ErrNotFound`、`ErrPhoneExists`。
  - `func NewRepository(db *sql.DB, ids *idgen.Generator) *Repository`，方法：`Create(ctx, phone, passwordHash string) (*Account, error)`、`GetByID(ctx, id int64) (*Account, error)`、`GetByPhone(ctx, phone string) (*Account, error)`、`GetOrCreateByPhone(ctx, phone string) (*Account, bool, error)`（bool = 本次新建）、`UpdatePassword(ctx, id int64, hash string) error`、`SetStatus(ctx, id int64, s Status) error`、`SetTenantQuota(ctx, id int64, quota *int) error`、`TouchLogin(ctx, id int64, ip string) error`、`List(ctx, f ListFilter) ([]*Account, int, error)`；`type ListFilter struct { PhonePrefix string; Limit, Offset int }`。

- [ ] **Step 1: 写单测 `internal/account/model_test.go`**

```go
package account_test

import (
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/account"
)

func TestValidPhone(t *testing.T) {
	for phone, want := range map[string]bool{
		"13800000000":    true,
		"19912345678":    true,
		"12800000000":    false, // 第二位只能 3-9
		"1380000000":     false, // 10 位
		"138000000000":   false, // 12 位
		"+8613800000000": false, // 不接受国家码，入库前不做格式变换
		"1380000000a":    false,
		"":               false,
	} {
		if got := account.ValidPhone(phone); got != want {
			t.Errorf("ValidPhone(%q) = %v, want %v", phone, got, want)
		}
	}
}

func TestMaskPhone(t *testing.T) {
	if got := account.MaskPhone("13812345678"); got != "138****5678" {
		t.Errorf("MaskPhone() = %q", got)
	}
	// 不合法的输入不做假设，整串打码，绝不原样返回。
	if got := account.MaskPhone("abc"); got != "****" {
		t.Errorf("MaskPhone(非法) = %q, want ****", got)
	}
}

func TestHasPassword(t *testing.T) {
	if (&account.Account{}).HasPassword() {
		t.Error("空 hash 应视为没设过密码")
	}
	if !(&account.Account{PasswordHash: "$2a$12$x"}).HasPassword() {
		t.Error("非空 hash 应视为设过密码")
	}
}
```

- [ ] **Step 2: 写 `internal/account/model.go`**

```go
// Package account 管理租户侧的全局账号（手机号身份）。
//
// 与平台侧 adminuser 是两套身份：这里的账号可以属于多个租户，
// 角色记在 tenant_member 上，账号本身没有角色。
package account

import (
	"errors"
	"regexp"
	"time"
)

// Status 是账号状态。停用后所有租户里都登录不了。
type Status int8

const (
	StatusDisabled Status = 0
	StatusActive   Status = 1
)

var (
	ErrNotFound    = errors.New("account: 账号不存在")
	ErrPhoneExists = errors.New("account: 手机号已注册")
)

// Account 是一个租户侧账号。PasswordHash 只出现在本包与库里，绝不进响应体。
type Account struct {
	ID           int64
	Phone        string
	PasswordHash string
	// TenantQuota 为 nil 时用 platform_setting 的全局值。
	TenantQuota *int
	Status      Status
	LastLoginAt *time.Time
	LastLoginIP string
	CreatedAt   time.Time
	UpdatedAt   time.Time
}

// HasPassword 报告账号是否设过密码。没设过的账号只能用短信验证码登录。
func (a *Account) HasPassword() bool { return a.PasswordHash != "" }

var phonePattern = regexp.MustCompile(`^1[3-9]\d{9}$`)

// ValidPhone 只接受中国大陆 11 位手机号。入库前不做任何格式变换。
func ValidPhone(s string) bool { return phonePattern.MatchString(s) }

// MaskPhone 把手机号打码成 138****0000，供审计快照与日志使用。
// 不合法的输入整串打码，绝不原样返回。
func MaskPhone(s string) string {
	if !ValidPhone(s) {
		return "****"
	}
	return s[:3] + "****" + s[7:]
}
```

- [ ] **Step 3: 跑单测确认通过**

Run: `go test ./internal/account/`
Expected: PASS

- [ ] **Step 4: 写集成测试 `internal/account/repository_integration_test.go`**

```go
//go:build integration

package account_test

import (
	"context"
	"errors"
	"sync"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/account"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/testdb"
)

// 测试数据统一用 1990000 开头的手机号，清理按这个前缀删。
const phonePrefix = "1990000"

func newRepo(t *testing.T) *account.Repository {
	t.Helper()
	db := testdb.Open(t)
	clean := func() { testdb.Exec(t, db, `DELETE FROM account WHERE phone LIKE ?`, phonePrefix+"%") }
	clean()
	t.Cleanup(clean)
	return account.NewRepository(db, testdb.IDGen(t, db, "account"))
}

func TestCreateAndGet(t *testing.T) {
	repo := newRepo(t)
	ctx := context.Background()

	a, err := repo.Create(ctx, phonePrefix+"0001", "")
	if err != nil {
		t.Fatalf("Create() error = %v", err)
	}
	if a.ID == 0 || a.Status != account.StatusActive || a.HasPassword() {
		t.Fatalf("Create() = %+v", a)
	}
	if _, err := repo.Create(ctx, phonePrefix+"0001", ""); !errors.Is(err, account.ErrPhoneExists) {
		t.Fatalf("重复 Create err = %v, want ErrPhoneExists", err)
	}

	byPhone, err := repo.GetByPhone(ctx, phonePrefix+"0001")
	if err != nil || byPhone.ID != a.ID {
		t.Fatalf("GetByPhone() = %+v, %v", byPhone, err)
	}
	if _, err := repo.GetByID(ctx, -999); !errors.Is(err, account.ErrNotFound) {
		t.Fatalf("GetByID(不存在) err = %v, want ErrNotFound", err)
	}
}

func TestGetOrCreateByPhoneConcurrent(t *testing.T) {
	repo := newRepo(t)
	ctx := context.Background()
	phone := phonePrefix + "0002"

	// 两个并发的首次登录：一个新建，另一个撞唯一键后回查，拿到同一个账号。
	var wg sync.WaitGroup
	ids := make([]int64, 2)
	created := make([]bool, 2)
	errs := make([]error, 2)
	for i := range 2 {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			a, c, err := repo.GetOrCreateByPhone(ctx, phone)
			errs[i], created[i] = err, c
			if a != nil {
				ids[i] = a.ID
			}
		}(i)
	}
	wg.Wait()
	for i, err := range errs {
		if err != nil {
			t.Fatalf("第 %d 个 GetOrCreateByPhone() error = %v", i, err)
		}
	}
	if ids[0] != ids[1] {
		t.Fatalf("两次拿到的账号不同：%d vs %d", ids[0], ids[1])
	}
	if created[0] == created[1] {
		t.Fatalf("created = %v，应恰好一个为 true", created)
	}
}

func TestUpdates(t *testing.T) {
	repo := newRepo(t)
	ctx := context.Background()
	a, err := repo.Create(ctx, phonePrefix+"0003", "")
	if err != nil {
		t.Fatalf("Create() error = %v", err)
	}

	quota := 5
	if err := repo.UpdatePassword(ctx, a.ID, "$2a$12$hash"); err != nil {
		t.Fatal(err)
	}
	if err := repo.SetStatus(ctx, a.ID, account.StatusDisabled); err != nil {
		t.Fatal(err)
	}
	if err := repo.SetTenantQuota(ctx, a.ID, &quota); err != nil {
		t.Fatal(err)
	}
	if err := repo.TouchLogin(ctx, a.ID, "203.0.113.1"); err != nil {
		t.Fatal(err)
	}

	got, err := repo.GetByID(ctx, a.ID)
	if err != nil {
		t.Fatal(err)
	}
	if !got.HasPassword() || got.Status != account.StatusDisabled || got.TenantQuota == nil ||
		*got.TenantQuota != 5 || got.LastLoginIP != "203.0.113.1" || got.LastLoginAt == nil {
		t.Fatalf("更新后 = %+v", got)
	}

	// 额度置回 nil：回到全局值。
	if err := repo.SetTenantQuota(ctx, a.ID, nil); err != nil {
		t.Fatal(err)
	}
	if got, _ := repo.GetByID(ctx, a.ID); got.TenantQuota != nil {
		t.Fatalf("TenantQuota = %v, want nil", *got.TenantQuota)
	}
}

func TestList(t *testing.T) {
	repo := newRepo(t)
	ctx := context.Background()
	for _, suffix := range []string{"0011", "0012", "0013"} {
		if _, err := repo.Create(ctx, phonePrefix+suffix, ""); err != nil {
			t.Fatal(err)
		}
	}

	list, total, err := repo.List(ctx, account.ListFilter{PhonePrefix: phonePrefix + "001", Limit: 2})
	if err != nil {
		t.Fatalf("List() error = %v", err)
	}
	if total != 3 || len(list) != 2 {
		t.Fatalf("List() total = %d, len = %d, want 3 / 2", total, len(list))
	}
	// 新建的排前面。
	if list[0].Phone != phonePrefix+"0013" {
		t.Errorf("list[0] = %s, want 最新建的 %s", list[0].Phone, phonePrefix+"0013")
	}
}
```

- [ ] **Step 5: 跑集成测试确认失败**

Run: `WXC_TEST_DSN='...' go test -tags integration ./internal/account/`
Expected: 编译失败，`undefined: account.NewRepository`。

- [ ] **Step 6: 写 `internal/account/repository.go`（第一部分：读与建）**

```go
package account

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/database"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

// Repository 只做 SQL，不含业务判断。
type Repository struct {
	db  *sql.DB
	ids *idgen.Generator
}

// NewRepository 构造仓储。idgen 由上层共享注入。
func NewRepository(db *sql.DB, ids *idgen.Generator) *Repository {
	return &Repository{db: db, ids: ids}
}

const accountColumns = `id, phone, password_hash, tenant_quota, status, last_login_at, last_login_ip, created_at, updated_at`

type rowScanner interface{ Scan(dest ...any) error }

func scanAccount(row rowScanner) (*Account, error) {
	var a Account
	var quota sql.NullInt64
	err := row.Scan(&a.ID, &a.Phone, &a.PasswordHash, &quota, &a.Status,
		&a.LastLoginAt, &a.LastLoginIP, &a.CreatedAt, &a.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	if quota.Valid {
		q := int(quota.Int64)
		a.TenantQuota = &q
	}
	return &a, nil
}

func (r *Repository) getOne(ctx context.Context, op, where string, arg any) (*Account, error) {
	q := `SELECT ` + accountColumns + ` FROM account WHERE ` + where
	a, err := scanAccount(r.db.QueryRowContext(ctx, q, arg))
	if err != nil && !errors.Is(err, ErrNotFound) {
		return nil, fmt.Errorf("account.Repository.%s: %w", op, err)
	}
	return a, err
}

// GetByID 取账号；不存在返回 ErrNotFound。
func (r *Repository) GetByID(ctx context.Context, id int64) (*Account, error) {
	return r.getOne(ctx, "GetByID", `id = ?`, id)
}

// GetByPhone 按手机号取账号；不存在返回 ErrNotFound。
func (r *Repository) GetByPhone(ctx context.Context, phone string) (*Account, error) {
	return r.getOne(ctx, "GetByPhone", `phone = ?`, phone)
}

// Create 插入账号。passwordHash 为空串表示没设密码。手机号已注册返回 ErrPhoneExists。
func (r *Repository) Create(ctx context.Context, phone, passwordHash string) (*Account, error) {
	const q = `INSERT INTO account
		(id, phone, password_hash, tenant_quota, status, last_login_ip, created_at, updated_at)
		VALUES (?, ?, ?, NULL, ?, '', ?, ?)`

	now := time.Now()
	a := &Account{Phone: phone, PasswordHash: passwordHash, Status: StatusActive, CreatedAt: now, UpdatedAt: now}
	err := r.ids.Insert(ctx, "account", func(id int64) error {
		if _, err := r.db.ExecContext(ctx, q, id, phone, passwordHash, StatusActive, now, now); err != nil {
			return err
		}
		a.ID = id
		return nil
	})
	switch {
	case err == nil:
		return a, nil
	case database.IsDuplicateKey(err, "uk_account_phone"):
		return nil, ErrPhoneExists
	default:
		return nil, fmt.Errorf("account.Repository.Create: %w", err)
	}
}

// GetOrCreateByPhone 给验证码登录与平台代建用：有就取，没有就建一个没有密码的账号。
// 并发下两边都判定「不存在」时，后到者撞 uk_account_phone，回查拿到先到者建的那个。
// 第二个返回值表示本次是否新建。
func (r *Repository) GetOrCreateByPhone(ctx context.Context, phone string) (*Account, bool, error) {
	a, err := r.GetByPhone(ctx, phone)
	switch {
	case err == nil:
		return a, false, nil
	case !errors.Is(err, ErrNotFound):
		return nil, false, err
	}
	a, err = r.Create(ctx, phone, "")
	switch {
	case err == nil:
		return a, true, nil
	case errors.Is(err, ErrPhoneExists):
		a, err = r.GetByPhone(ctx, phone)
		if err != nil {
			return nil, false, fmt.Errorf("account.Repository.GetOrCreateByPhone 撞键回查: %w", err)
		}
		return a, false, nil
	default:
		return nil, false, err
	}
}
```

- [ ] **Step 7: 继续写 `repository.go`（第二部分：更新与列表）**

```go
// 下面几个按 id 的 UPDATE 都不判断「行是否存在」：调用方总是先取到账号再改，
// 且本项目禁止用 RowsAffected 判断不存在（值没变时 MySQL 报 0 行变更）。

// UpdatePassword 改写密码哈希。
func (r *Repository) UpdatePassword(ctx context.Context, id int64, passwordHash string) error {
	return r.exec(ctx, "UpdatePassword",
		`UPDATE account SET password_hash = ?, updated_at = ? WHERE id = ?`, passwordHash, time.Now(), id)
}

// SetStatus 停用或恢复账号。销毁会话由调用方负责。
func (r *Repository) SetStatus(ctx context.Context, id int64, s Status) error {
	return r.exec(ctx, "SetStatus",
		`UPDATE account SET status = ?, updated_at = ? WHERE id = ?`, s, time.Now(), id)
}

// SetTenantQuota 设置该账号单独的创建额度；nil 表示回到全局值。
func (r *Repository) SetTenantQuota(ctx context.Context, id int64, quota *int) error {
	var v any // nil → SQL NULL
	if quota != nil {
		v = *quota
	}
	return r.exec(ctx, "SetTenantQuota",
		`UPDATE account SET tenant_quota = ?, updated_at = ? WHERE id = ?`, v, time.Now(), id)
}

// TouchLogin 记录本次登录时刻与来源 IP。失败不应阻断登录，由调用方决定是否忽略。
func (r *Repository) TouchLogin(ctx context.Context, id int64, ip string) error {
	now := time.Now()
	return r.exec(ctx, "TouchLogin",
		`UPDATE account SET last_login_at = ?, last_login_ip = ?, updated_at = ? WHERE id = ?`, now, ip, now, id)
}

func (r *Repository) exec(ctx context.Context, op, q string, args ...any) error {
	if _, err := r.db.ExecContext(ctx, q, args...); err != nil {
		return fmt.Errorf("account.Repository.%s: %w", op, err)
	}
	return nil
}

// ListFilter 是平台端账号列表的筛选条件。
type ListFilter struct {
	// PhonePrefix 非空时按手机号前缀匹配（走 uk_account_phone 索引）。
	PhonePrefix string
	Limit       int
	Offset      int
}

// List 分页列出账号，新建的在前。返回本页与总数。Limit 越界由调用方先校验。
func (r *Repository) List(ctx context.Context, f ListFilter) ([]*Account, int, error) {
	where, args := `1 = 1`, []any{}
	if f.PhonePrefix != "" {
		where += ` AND phone LIKE ?`
		args = append(args, f.PhonePrefix+"%")
	}

	var total int
	if err := r.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM account WHERE `+where, args...).Scan(&total); err != nil {
		return nil, 0, fmt.Errorf("account.Repository.List count: %w", err)
	}

	q := `SELECT ` + accountColumns + ` FROM account WHERE ` + where + ` ORDER BY created_at DESC LIMIT ? OFFSET ?`
	rows, err := r.db.QueryContext(ctx, q, append(args, f.Limit, f.Offset)...)
	if err != nil {
		return nil, 0, fmt.Errorf("account.Repository.List: %w", err)
	}
	defer rows.Close() //nolint:errcheck // read-only cursor

	var out []*Account
	for rows.Next() {
		a, err := scanAccount(rows)
		if err != nil {
			return nil, 0, fmt.Errorf("account.Repository.List scan: %w", err)
		}
		out = append(out, a)
	}
	if err := rows.Err(); err != nil {
		return nil, 0, fmt.Errorf("account.Repository.List rows: %w", err)
	}
	return out, total, nil
}
```

`PhonePrefix` 由调用方保证只含数字（P5 的接口层用 `^\d{1,11}$` 校验），这里不转义 `%` 与 `_`。

- [ ] **Step 8: 跑测试确认通过**

```bash
go test ./internal/account/
WXC_TEST_DSN='...' go test -tags integration ./internal/account/
```

Expected: PASS（没有测试库时集成测试 SKIP）。

- [ ] **Step 9: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add internal/account/
git commit -m "feat(account): 租户侧全局账号仓储

手机号唯一；GetOrCreateByPhone 处理并发首次登录撞键回查；
支持停用、单独额度、密码与登录记录。

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 7: 租户、成员与角色权限仓储 `tenant`

**Files:**
- Create: `internal/tenant/model.go`
- Create: `internal/tenant/repository.go`
- Create: `internal/tenant/model_test.go`
- Create: `internal/tenant/repository_integration_test.go`

**Interfaces:**
- Consumes: Task 3 的表、`testdb`；Task 4 的 `tenantperm.Role`、`tenantperm.Key`、`tenantperm.Defaults`；Task 6 的 `account.NewRepository`（仅集成测试造账号）。
- Produces:
  - `type Status int8`：`StatusDisabled=0`、`StatusActive=1`、`StatusDeleted=2`。`const MaxNameLen = 64`；`func NormalizeName(s string) (string, error)`。
  - `type Tenant struct { ID int64; Name string; OwnerAccountID int64; CreatorAccountID *int64; Status Status; CreatedAt, UpdatedAt time.Time }`
  - `type Member struct { TenantID, AccountID int64; Phone string; Role tenantperm.Role; CreatedAt time.Time }`
  - `type Membership struct { Tenant Tenant; Role tenantperm.Role }`
  - `type CreateParams struct { Name string; OwnerAccountID int64; SelfServiceQuota *int }`
  - 哨兵：`ErrNotFound`、`ErrNotMember`、`ErrQuotaExceeded`、`ErrInvalidName`。
  - `func NewRepository(db *sql.DB, ids *idgen.Generator) *Repository`，方法：`Create(ctx, p CreateParams) (*Tenant, error)`、`Get(ctx, id int64) (*Tenant, error)`、`UpdateName(ctx, id int64, name string) error`、`SetStatus(ctx, id int64, s Status) error`、`GetMember(ctx, tenantID, accountID int64) (*Member, error)`、`ListMembers(ctx, tenantID int64) ([]Member, error)`、`ListMemberships(ctx, accountID int64) ([]Membership, error)`、`RolePermissions(ctx, tenantID int64, role tenantperm.Role) ([]tenantperm.Key, error)`、`HasPermission(ctx, tenantID int64, role tenantperm.Role, key tenantperm.Key) (bool, error)`、`ReplaceRolePermissions(ctx, tenantID int64, role tenantperm.Role, keys []tenantperm.Key) error`。
- 不在本任务：转让、改角色、移除、退出、注销、邀请、成员授权方分配。它们和各自的 service 一起放在 P3。

- [ ] **Step 1: 写单测 `internal/tenant/model_test.go`**

```go
package tenant_test

import (
	"errors"
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/tenant"
)

func TestNormalizeName(t *testing.T) {
	if got, err := tenant.NormalizeName("  华翠科技  "); err != nil || got != "华翠科技" {
		t.Errorf("NormalizeName() = %q, %v", got, err)
	}
	// 按字符数算：64 个汉字合法（VARCHAR(64) 按字符计），65 个不合法。
	if _, err := tenant.NormalizeName(strings.Repeat("翠", 64)); err != nil {
		t.Errorf("64 个汉字 err = %v, want nil", err)
	}
	for _, bad := range []string{"", "   ", strings.Repeat("翠", 65)} {
		if _, err := tenant.NormalizeName(bad); !errors.Is(err, tenant.ErrInvalidName) {
			t.Errorf("NormalizeName(%q) err = %v, want ErrInvalidName", bad, err)
		}
	}
}
```

- [ ] **Step 2: 写 `internal/tenant/model.go`**

```go
// Package tenant 是租户、成员与角色权限的数据访问。
//
// 权限判定（谁能做什么）不在这里：判定规则在 tenantperm，判定链在 P3 的 API 层。
// 这里只保证落库的事实互相一致 —— 例如建租户时 tenant、owner 成员行、
// 两个角色的默认权限在同一个事务里写入。
package tenant

import (
	"errors"
	"strings"
	"time"
	"unicode/utf8"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/tenantperm"
)

// Status 是租户状态。
type Status int8

const (
	StatusDisabled Status = 0
	StatusActive   Status = 1
	// StatusDeleted 是注销。注销的租户对一切读取都等同于不存在，只保留行供审计关联。
	StatusDeleted Status = 2
)

// MaxNameLen 是租户名的字符数上限，与 tenant.name VARCHAR(64) 对齐（MySQL 按字符计）。
const MaxNameLen = 64

var (
	ErrNotFound      = errors.New("tenant: 租户不存在")
	ErrNotMember     = errors.New("tenant: 不是该租户成员")
	ErrQuotaExceeded = errors.New("tenant: 已达到可创建租户数上限")
	ErrInvalidName   = errors.New("tenant: 租户名须为 1..64 个字符")
)

// NormalizeName 去掉首尾空白并校验长度。
func NormalizeName(s string) (string, error) {
	s = strings.TrimSpace(s)
	if n := utf8.RuneCountInString(s); n == 0 || n > MaxNameLen {
		return "", ErrInvalidName
	}
	return s, nil
}

// Tenant 是一个租户。
type Tenant struct {
	ID             int64
	Name           string
	OwnerAccountID int64
	// CreatorAccountID 为 nil 表示平台代建，不占任何人的创建额度。
	CreatorAccountID *int64
	Status           Status
	CreatedAt        time.Time
	UpdatedAt        time.Time
}

// Member 是租户成员，Phone 取自 account 表。
type Member struct {
	TenantID  int64
	AccountID int64
	Phone     string
	Role      tenantperm.Role
	CreatedAt time.Time
}

// Membership 是「我加入的某个租户，以及我在里面的角色」。
type Membership struct {
	Tenant Tenant
	Role   tenantperm.Role
}

// CreateParams 是建租户的参数。
type CreateParams struct {
	Name           string
	OwnerAccountID int64
	// SelfServiceQuota 非 nil 表示用户自助创建：creator_account_id = OwnerAccountID，
	// 并要求该账号已创建且未注销的租户数小于此值。
	// nil 表示平台代建：creator_account_id 为 NULL，不校验额度。
	SelfServiceQuota *int
}
```

- [ ] **Step 3: 跑单测确认通过**

Run: `go test ./internal/tenant/`
Expected: PASS

- [ ] **Step 4: 写集成测试 `internal/tenant/repository_integration_test.go`（第一部分：环境与建租户）**

```go
//go:build integration

package tenant_test

import (
	"context"
	"database/sql"
	"errors"
	"reflect"
	"sync"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/account"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/tenant"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/tenantperm"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/testdb"
)

// 测试租户名统一以 itest- 开头，测试账号用 1990001 开头的手机号，清理按这两个前缀删。
const (
	namePrefix  = "itest-"
	phonePrefix = "1990001"
)

type env struct {
	db       *sql.DB
	tenants  *tenant.Repository
	accounts *account.Repository
}

func newEnv(t *testing.T) env {
	t.Helper()
	db := testdb.Open(t)
	clean := func() {
		const sub = `(SELECT id FROM tenant WHERE name LIKE 'itest-%')`
		testdb.Exec(t, db, `DELETE FROM tenant_role_permission WHERE tenant_id IN `+sub)
		testdb.Exec(t, db, `DELETE FROM tenant_member WHERE tenant_id IN `+sub)
		testdb.Exec(t, db, `DELETE FROM tenant WHERE name LIKE 'itest-%'`)
		testdb.Exec(t, db, `DELETE FROM account WHERE phone LIKE ?`, phonePrefix+"%")
	}
	clean()
	t.Cleanup(clean)
	ids := testdb.IDGen(t, db, "tenant", "tenant_member", "tenant_role_permission", "account")
	return env{db: db, tenants: tenant.NewRepository(db, ids), accounts: account.NewRepository(db, ids)}
}

func (e env) newAccount(t *testing.T, suffix string) *account.Account {
	t.Helper()
	a, err := e.accounts.Create(context.Background(), phonePrefix+suffix, "")
	if err != nil {
		t.Fatalf("造账号失败: %v", err)
	}
	return a
}

func intPtr(n int) *int { return &n }

func TestCreateSelfServiceWritesOwnerAndDefaults(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	owner := e.newAccount(t, "0001")

	tn, err := e.tenants.Create(ctx, tenant.CreateParams{
		Name: namePrefix + "a", OwnerAccountID: owner.ID, SelfServiceQuota: intPtr(1),
	})
	if err != nil {
		t.Fatalf("Create() error = %v", err)
	}
	if tn.Status != tenant.StatusActive || tn.CreatorAccountID == nil || *tn.CreatorAccountID != owner.ID {
		t.Fatalf("Create() = %+v", tn)
	}

	m, err := e.tenants.GetMember(ctx, tn.ID, owner.ID)
	if err != nil || m.Role != tenantperm.RoleOwner || m.Phone != owner.Phone {
		t.Fatalf("owner 成员行 = %+v, %v", m, err)
	}

	for _, role := range []tenantperm.Role{tenantperm.RoleAdmin, tenantperm.RoleUser} {
		got, err := e.tenants.RolePermissions(ctx, tn.ID, role)
		if err != nil {
			t.Fatal(err)
		}
		if want := tenantperm.Defaults(role); !reflect.DeepEqual(got, want) {
			t.Errorf("%s 权限 = %v, want 默认值 %v", role, got, want)
		}
	}
}

func TestCreateQuota(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	owner := e.newAccount(t, "0002")
	self := func(name string, quota int) error {
		_, err := e.tenants.Create(ctx, tenant.CreateParams{
			Name: namePrefix + name, OwnerAccountID: owner.ID, SelfServiceQuota: intPtr(quota),
		})
		return err
	}

	if err := self("q1", 1); err != nil {
		t.Fatalf("第一个 err = %v", err)
	}
	if err := self("q2", 1); !errors.Is(err, tenant.ErrQuotaExceeded) {
		t.Fatalf("超额 err = %v, want ErrQuotaExceeded", err)
	}
	if err := self("q0", 0); !errors.Is(err, tenant.ErrQuotaExceeded) {
		t.Fatalf("额度 0 err = %v, want ErrQuotaExceeded", err)
	}

	// 平台代建不校验也不占额度。
	byPlatform, err := e.tenants.Create(ctx, tenant.CreateParams{Name: namePrefix + "p", OwnerAccountID: owner.ID})
	if err != nil || byPlatform.CreatorAccountID != nil {
		t.Fatalf("平台代建 = %+v, %v", byPlatform, err)
	}
	if err := self("q3", 2); err != nil {
		t.Fatalf("额度 2 时第二个 err = %v（平台代建的不该占额度）", err)
	}
}

// 并发自助创建：account 行上的 FOR UPDATE 把「数一数 + 插入」串行化，额度 1 只能成功一个。
func TestCreateQuotaConcurrent(t *testing.T) {
	e := newEnv(t)
	owner := e.newAccount(t, "0003")

	var wg sync.WaitGroup
	results := make([]error, 5)
	for i := range results {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			_, results[i] = e.tenants.Create(context.Background(), tenant.CreateParams{
				Name: namePrefix + "c", OwnerAccountID: owner.ID, SelfServiceQuota: intPtr(1),
			})
		}(i)
	}
	wg.Wait()

	ok := 0
	for _, err := range results {
		switch {
		case err == nil:
			ok++
		case !errors.Is(err, tenant.ErrQuotaExceeded):
			t.Fatalf("非预期错误: %v", err)
		}
	}
	if ok != 1 {
		t.Fatalf("成功 %d 个, want 1", ok)
	}
}
```

- [ ] **Step 5: 继续写集成测试（第二部分：成员、权限、注销）**

追加到同一文件：

```go
func TestMembersAndMemberships(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	alice := e.newAccount(t, "0011")
	bob := e.newAccount(t, "0012")

	t1, err := e.tenants.Create(ctx, tenant.CreateParams{Name: namePrefix + "m1", OwnerAccountID: alice.ID})
	if err != nil {
		t.Fatal(err)
	}
	t2, err := e.tenants.Create(ctx, tenant.CreateParams{Name: namePrefix + "m2", OwnerAccountID: bob.ID})
	if err != nil {
		t.Fatal(err)
	}
	// P3 才有加成员的仓储方法，这里直接写一行：alice 是 t2 的 user。
	testdb.Exec(t, e.db, `INSERT INTO tenant_member (id, tenant_id, account_id, role, created_at, updated_at)
		VALUES (?, ?, ?, 3, NOW(6), NOW(6))`, -t2.ID, t2.ID, alice.ID)

	ms, err := e.tenants.ListMemberships(ctx, alice.ID)
	if err != nil {
		t.Fatal(err)
	}
	if len(ms) != 2 || ms[0].Tenant.ID != t1.ID || ms[0].Role != tenantperm.RoleOwner ||
		ms[1].Tenant.ID != t2.ID || ms[1].Role != tenantperm.RoleUser {
		t.Fatalf("ListMemberships() = %+v", ms)
	}

	members, err := e.tenants.ListMembers(ctx, t2.ID)
	if err != nil {
		t.Fatal(err)
	}
	// owner 排第一，其余按加入时间。
	if len(members) != 2 || members[0].AccountID != bob.ID || members[1].AccountID != alice.ID {
		t.Fatalf("ListMembers() = %+v", members)
	}

	if _, err := e.tenants.GetMember(ctx, t1.ID, bob.ID); !errors.Is(err, tenant.ErrNotMember) {
		t.Fatalf("GetMember(非成员) err = %v, want ErrNotMember", err)
	}
}

func TestReplaceRolePermissions(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	owner := e.newAccount(t, "0021")
	tn, err := e.tenants.Create(ctx, tenant.CreateParams{Name: namePrefix + "r", OwnerAccountID: owner.ID})
	if err != nil {
		t.Fatal(err)
	}

	want := []tenantperm.Key{tenantperm.MPCodeCommit, tenantperm.MPRelease, tenantperm.CallbackView}
	if err := e.tenants.ReplaceRolePermissions(ctx, tn.ID, tenantperm.RoleUser, want); err != nil {
		t.Fatalf("ReplaceRolePermissions() error = %v", err)
	}
	got, err := e.tenants.RolePermissions(ctx, tn.ID, tenantperm.RoleUser)
	if err != nil || !reflect.DeepEqual(got, want) {
		t.Fatalf("RolePermissions() = %v, %v, want %v", got, err, want)
	}
	// 只动 user，admin 保持默认。
	if adm, _ := e.tenants.RolePermissions(ctx, tn.ID, tenantperm.RoleAdmin); len(adm) != 15 {
		t.Errorf("admin 权限被波及：%v", adm)
	}

	if ok, err := e.tenants.HasPermission(ctx, tn.ID, tenantperm.RoleUser, tenantperm.MPRelease); err != nil || !ok {
		t.Errorf("HasPermission(mp.release) = %v, %v, want true", ok, err)
	}
	if ok, _ := e.tenants.HasPermission(ctx, tn.ID, tenantperm.RoleUser, tenantperm.MPAudit); ok {
		t.Error("HasPermission(mp.audit) = true，已被收回")
	}

	// 空清单 = 收回全部。
	if err := e.tenants.ReplaceRolePermissions(ctx, tn.ID, tenantperm.RoleUser, nil); err != nil {
		t.Fatal(err)
	}
	if got, _ := e.tenants.RolePermissions(ctx, tn.ID, tenantperm.RoleUser); len(got) != 0 {
		t.Errorf("收回后 = %v, want 空", got)
	}

	// owner 不落行，拒绝写。
	if err := e.tenants.ReplaceRolePermissions(ctx, tn.ID, tenantperm.RoleOwner, nil); !errors.Is(err, tenantperm.ErrRoleNotConfigurable) {
		t.Errorf("owner err = %v, want ErrRoleNotConfigurable", err)
	}
}

func TestDeletedTenantIsInvisible(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	owner := e.newAccount(t, "0031")
	tn, err := e.tenants.Create(ctx, tenant.CreateParams{Name: namePrefix + "d", OwnerAccountID: owner.ID})
	if err != nil {
		t.Fatal(err)
	}

	if err := e.tenants.UpdateName(ctx, tn.ID, "  "+namePrefix+"d2 "); err != nil {
		t.Fatal(err)
	}
	if got, _ := e.tenants.Get(ctx, tn.ID); got.Name != namePrefix+"d2" {
		t.Errorf("改名后 = %q", got.Name)
	}
	if err := e.tenants.UpdateName(ctx, tn.ID, ""); !errors.Is(err, tenant.ErrInvalidName) {
		t.Errorf("空名 err = %v, want ErrInvalidName", err)
	}

	if err := e.tenants.SetStatus(ctx, tn.ID, tenant.StatusDeleted); err != nil {
		t.Fatal(err)
	}
	if _, err := e.tenants.Get(ctx, tn.ID); !errors.Is(err, tenant.ErrNotFound) {
		t.Errorf("注销后 Get err = %v, want ErrNotFound", err)
	}
	if ms, _ := e.tenants.ListMemberships(ctx, owner.ID); len(ms) != 0 {
		t.Errorf("注销后仍出现在 ListMemberships：%+v", ms)
	}
	// 注销的不占额度。
	if _, err := e.tenants.Create(ctx, tenant.CreateParams{
		Name: namePrefix + "d3", OwnerAccountID: owner.ID, SelfServiceQuota: intPtr(1),
	}); err != nil {
		t.Errorf("注销后再建 err = %v", err)
	}
}
```

上面 `TestMembersAndMemberships` 里用 `-t2.ID` 当手写行的主键：负数区间 idgen 不会发，不会和取号器撞。

- [ ] **Step 6: 跑集成测试确认失败**

Run: `WXC_TEST_DSN='...' go test -tags integration ./internal/tenant/`
Expected: 编译失败，`undefined: tenant.NewRepository`。

- [ ] **Step 7: 写 `internal/tenant/repository.go`（第一部分：建租户）**

```go
package tenant

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/tenantperm"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

// Repository 只做 SQL。
type Repository struct {
	db  *sql.DB
	ids *idgen.Generator
}

// NewRepository 构造仓储。idgen 由上层共享注入。
func NewRepository(db *sql.DB, ids *idgen.Generator) *Repository {
	return &Repository{db: db, ids: ids}
}

// Create 建租户：tenant 行、owner 成员行、admin 与 user 的默认权限在同一事务里写入。
//
// 自助创建（SelfServiceQuota 非 nil）时，先对创建者的 account 行加 FOR UPDATE，
// 把「数一数已建几个 + 插入新的」串行化，并发请求不会一起越过额度。
// 计数也用锁定读：它读最新提交的版本，不受事务快照影响。
func (r *Repository) Create(ctx context.Context, p CreateParams) (*Tenant, error) {
	name, err := NormalizeName(p.Name)
	if err != nil {
		return nil, err
	}

	adminKeys := tenantperm.Defaults(tenantperm.RoleAdmin)
	userKeys := tenantperm.Defaults(tenantperm.RoleUser)

	// 先取号再开事务：取号要走 Redis，不该占着数据库事务等网络。
	// 事务失败时这些号作废，主键本来就不要求连续。
	tenantID, err := r.ids.Next(ctx, "tenant")
	if err != nil {
		return nil, fmt.Errorf("tenant.Repository.Create 取号: %w", err)
	}
	memberID, err := r.ids.Next(ctx, "tenant_member")
	if err != nil {
		return nil, fmt.Errorf("tenant.Repository.Create 取号: %w", err)
	}
	permIDs, err := r.nextIDs(ctx, "tenant_role_permission", len(adminKeys)+len(userKeys))
	if err != nil {
		return nil, err
	}

	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, fmt.Errorf("tenant.Repository.Create 开事务: %w", err)
	}
	defer tx.Rollback() //nolint:errcheck // Commit 之后再 Rollback 只返回 ErrTxDone，无害

	var creator *int64
	if p.SelfServiceQuota != nil {
		creator = &p.OwnerAccountID
		if err := checkQuota(ctx, tx, p.OwnerAccountID, *p.SelfServiceQuota); err != nil {
			return nil, err
		}
	}

	now := time.Now()
	if _, err := tx.ExecContext(ctx, `INSERT INTO tenant
		(id, name, owner_account_id, creator_account_id, status, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?)`,
		tenantID, name, p.OwnerAccountID, creator, StatusActive, now, now); err != nil {
		return nil, fmt.Errorf("tenant.Repository.Create 写 tenant: %w", err)
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO tenant_member
		(id, tenant_id, account_id, role, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)`,
		memberID, tenantID, p.OwnerAccountID, tenantperm.RoleOwner, now, now); err != nil {
		return nil, fmt.Errorf("tenant.Repository.Create 写 owner: %w", err)
	}
	if err := insertPermissions(ctx, tx, tenantID, tenantperm.RoleAdmin, adminKeys, permIDs[:len(adminKeys)], now); err != nil {
		return nil, err
	}
	if err := insertPermissions(ctx, tx, tenantID, tenantperm.RoleUser, userKeys, permIDs[len(adminKeys):], now); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, fmt.Errorf("tenant.Repository.Create 提交: %w", err)
	}

	return &Tenant{
		ID: tenantID, Name: name, OwnerAccountID: p.OwnerAccountID, CreatorAccountID: creator,
		Status: StatusActive, CreatedAt: now, UpdatedAt: now,
	}, nil
}

func checkQuota(ctx context.Context, tx *sql.Tx, accountID int64, quota int) error {
	var locked int64
	err := tx.QueryRowContext(ctx, `SELECT id FROM account WHERE id = ? FOR UPDATE`, accountID).Scan(&locked)
	if errors.Is(err, sql.ErrNoRows) {
		return fmt.Errorf("tenant.Repository.Create: 创建者账号 %d 不存在", accountID)
	}
	if err != nil {
		return fmt.Errorf("tenant.Repository.Create 锁账号: %w", err)
	}

	var n int
	if err := tx.QueryRowContext(ctx,
		`SELECT COUNT(*) FROM tenant WHERE creator_account_id = ? AND status <> ? FOR UPDATE`,
		accountID, StatusDeleted).Scan(&n); err != nil {
		return fmt.Errorf("tenant.Repository.Create 计数: %w", err)
	}
	if n >= quota {
		return ErrQuotaExceeded
	}
	return nil
}

func insertPermissions(ctx context.Context, tx *sql.Tx, tenantID int64, role tenantperm.Role,
	keys []tenantperm.Key, ids []int64, now time.Time) error {
	const q = `INSERT INTO tenant_role_permission
		(id, tenant_id, role, permission_key, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)`
	for i, k := range keys {
		if _, err := tx.ExecContext(ctx, q, ids[i], tenantID, role, string(k), now, now); err != nil {
			return fmt.Errorf("tenant.Repository 写权限 %s/%s: %w", role, k, err)
		}
	}
	return nil
}

func (r *Repository) nextIDs(ctx context.Context, table string, n int) ([]int64, error) {
	out := make([]int64, n)
	for i := range out {
		id, err := r.ids.Next(ctx, table)
		if err != nil {
			return nil, fmt.Errorf("tenant.Repository 取号 %s: %w", table, err)
		}
		out[i] = id
	}
	return out, nil
}
```

- [ ] **Step 8: 继续写 `repository.go`（第二部分：租户与成员读写）**

```go
const tenantColumns = `t.id, t.name, t.owner_account_id, t.creator_account_id, t.status, t.created_at, t.updated_at`

type rowScanner interface{ Scan(dest ...any) error }

func scanTenant(row rowScanner, extra ...any) (*Tenant, error) {
	var tn Tenant
	var creator sql.NullInt64
	dest := append([]any{&tn.ID, &tn.Name, &tn.OwnerAccountID, &creator, &tn.Status, &tn.CreatedAt, &tn.UpdatedAt}, extra...)
	if err := row.Scan(dest...); err != nil {
		return nil, err
	}
	if creator.Valid {
		tn.CreatorAccountID = &creator.Int64
	}
	return &tn, nil
}

// Get 取租户。已注销的租户返回 ErrNotFound —— 注销后对一切读取都等同于不存在。
func (r *Repository) Get(ctx context.Context, id int64) (*Tenant, error) {
	q := `SELECT ` + tenantColumns + ` FROM tenant t WHERE t.id = ? AND t.status <> ?`
	tn, err := scanTenant(r.db.QueryRowContext(ctx, q, id, StatusDeleted))
	switch {
	case errors.Is(err, sql.ErrNoRows):
		return nil, ErrNotFound
	case err != nil:
		return nil, fmt.Errorf("tenant.Repository.Get: %w", err)
	}
	return tn, nil
}

// UpdateName 改租户名。调用方先 Get 确认租户存在（禁用 RowsAffected 判断不存在）。
func (r *Repository) UpdateName(ctx context.Context, id int64, name string) error {
	name, err := NormalizeName(name)
	if err != nil {
		return err
	}
	if _, err := r.db.ExecContext(ctx, `UPDATE tenant SET name = ?, updated_at = ? WHERE id = ?`,
		name, time.Now(), id); err != nil {
		return fmt.Errorf("tenant.Repository.UpdateName: %w", err)
	}
	return nil
}

// SetStatus 改租户状态。注销时清理成员等数据由 P3 的注销流程负责，这里只改状态。
func (r *Repository) SetStatus(ctx context.Context, id int64, s Status) error {
	if _, err := r.db.ExecContext(ctx, `UPDATE tenant SET status = ?, updated_at = ? WHERE id = ?`,
		s, time.Now(), id); err != nil {
		return fmt.Errorf("tenant.Repository.SetStatus: %w", err)
	}
	return nil
}

// GetMember 取成员；不是成员返回 ErrNotMember。不检查租户状态，那是判定链的事。
func (r *Repository) GetMember(ctx context.Context, tenantID, accountID int64) (*Member, error) {
	const q = `SELECT m.tenant_id, m.account_id, a.phone, m.role, m.created_at
		FROM tenant_member m JOIN account a ON a.id = m.account_id
		WHERE m.tenant_id = ? AND m.account_id = ?`
	var m Member
	err := r.db.QueryRowContext(ctx, q, tenantID, accountID).
		Scan(&m.TenantID, &m.AccountID, &m.Phone, &m.Role, &m.CreatedAt)
	switch {
	case errors.Is(err, sql.ErrNoRows):
		return nil, ErrNotMember
	case err != nil:
		return nil, fmt.Errorf("tenant.Repository.GetMember: %w", err)
	}
	return &m, nil
}

// ListMembers 列出租户成员：owner 在前，其余按角色、加入时间排列。
func (r *Repository) ListMembers(ctx context.Context, tenantID int64) ([]Member, error) {
	const q = `SELECT m.tenant_id, m.account_id, a.phone, m.role, m.created_at
		FROM tenant_member m JOIN account a ON a.id = m.account_id
		WHERE m.tenant_id = ? ORDER BY m.role, m.created_at`
	rows, err := r.db.QueryContext(ctx, q, tenantID)
	if err != nil {
		return nil, fmt.Errorf("tenant.Repository.ListMembers: %w", err)
	}
	defer rows.Close() //nolint:errcheck // read-only cursor

	var out []Member
	for rows.Next() {
		var m Member
		if err := rows.Scan(&m.TenantID, &m.AccountID, &m.Phone, &m.Role, &m.CreatedAt); err != nil {
			return nil, fmt.Errorf("tenant.Repository.ListMembers scan: %w", err)
		}
		out = append(out, m)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("tenant.Repository.ListMembers rows: %w", err)
	}
	return out, nil
}

// ListMemberships 列出账号加入的未注销租户，按加入时间排列。停用的租户也列出，由前端显示状态。
func (r *Repository) ListMemberships(ctx context.Context, accountID int64) ([]Membership, error) {
	q := `SELECT ` + tenantColumns + `, m.role
		FROM tenant_member m JOIN tenant t ON t.id = m.tenant_id
		WHERE m.account_id = ? AND t.status <> ? ORDER BY m.created_at`
	rows, err := r.db.QueryContext(ctx, q, accountID, StatusDeleted)
	if err != nil {
		return nil, fmt.Errorf("tenant.Repository.ListMemberships: %w", err)
	}
	defer rows.Close() //nolint:errcheck // read-only cursor

	var out []Membership
	for rows.Next() {
		var role tenantperm.Role
		tn, err := scanTenant(rows, &role)
		if err != nil {
			return nil, fmt.Errorf("tenant.Repository.ListMemberships scan: %w", err)
		}
		out = append(out, Membership{Tenant: *tn, Role: role})
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("tenant.Repository.ListMemberships rows: %w", err)
	}
	return out, nil
}
```

- [ ] **Step 9: 继续写 `repository.go`（第三部分：角色权限）**

```go
// RolePermissions 返回角色当前拥有的权限点，按 tenantperm 清单顺序。
//
// 库里有、代码清单里已经没有的 key 会被跳过：权限点从代码里删掉，
// 就不再授予任何东西，残留行不该再冒出来。
func (r *Repository) RolePermissions(ctx context.Context, tenantID int64, role tenantperm.Role) ([]tenantperm.Key, error) {
	rows, err := r.db.QueryContext(ctx,
		`SELECT permission_key FROM tenant_role_permission WHERE tenant_id = ? AND role = ?`, tenantID, role)
	if err != nil {
		return nil, fmt.Errorf("tenant.Repository.RolePermissions: %w", err)
	}
	defer rows.Close() //nolint:errcheck // read-only cursor

	have := map[tenantperm.Key]bool{}
	for rows.Next() {
		var k string
		if err := rows.Scan(&k); err != nil {
			return nil, fmt.Errorf("tenant.Repository.RolePermissions scan: %w", err)
		}
		have[tenantperm.Key(k)] = true
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("tenant.Repository.RolePermissions rows: %w", err)
	}

	var out []tenantperm.Key
	for _, p := range tenantperm.Catalog() {
		if have[p.Key] {
			out = append(out, p.Key)
		}
	}
	return out, nil
}

// HasPermission 报告角色是否拥有某个权限点。owner 恒拥有全部，不查库。
func (r *Repository) HasPermission(ctx context.Context, tenantID int64, role tenantperm.Role, key tenantperm.Key) (bool, error) {
	if role == tenantperm.RoleOwner {
		return true, nil
	}
	var one int
	err := r.db.QueryRowContext(ctx, `SELECT 1 FROM tenant_role_permission
		WHERE tenant_id = ? AND role = ? AND permission_key = ?`, tenantID, role, string(key)).Scan(&one)
	switch {
	case errors.Is(err, sql.ErrNoRows):
		return false, nil
	case err != nil:
		return false, fmt.Errorf("tenant.Repository.HasPermission: %w", err)
	}
	return true, nil
}

// ReplaceRolePermissions 在一个事务里把角色的权限整组换成 keys。
//
// keys 必须是调用方用 tenantperm.Normalize 校验过的结果：授予上限的校验在那里，
// 这里只防 owner 被误写（owner 不落行）。
func (r *Repository) ReplaceRolePermissions(ctx context.Context, tenantID int64, role tenantperm.Role, keys []tenantperm.Key) error {
	if !role.Configurable() {
		return fmt.Errorf("%w: %s", tenantperm.ErrRoleNotConfigurable, role)
	}
	ids, err := r.nextIDs(ctx, "tenant_role_permission", len(keys))
	if err != nil {
		return err
	}

	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("tenant.Repository.ReplaceRolePermissions 开事务: %w", err)
	}
	defer tx.Rollback() //nolint:errcheck // Commit 之后再 Rollback 只返回 ErrTxDone，无害

	if _, err := tx.ExecContext(ctx,
		`DELETE FROM tenant_role_permission WHERE tenant_id = ? AND role = ?`, tenantID, role); err != nil {
		return fmt.Errorf("tenant.Repository.ReplaceRolePermissions 删旧: %w", err)
	}
	if err := insertPermissions(ctx, tx, tenantID, role, keys, ids, time.Now()); err != nil {
		return err
	}
	if err := tx.Commit(); err != nil {
		return fmt.Errorf("tenant.Repository.ReplaceRolePermissions 提交: %w", err)
	}
	return nil
}
```

- [ ] **Step 10: 跑测试确认通过**

```bash
go test ./internal/tenant/
WXC_TEST_DSN='...' go test -tags integration ./internal/tenant/ ./internal/account/ ./internal/platformsetting/ ./internal/testdb/
```

Expected: 全部 PASS（没有测试库时集成测试 SKIP）。`TestCreateQuotaConcurrent` 失败通常说明计数没用锁定读，或锁账号行的语句漏了 `FOR UPDATE`。

- [ ] **Step 11: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add internal/tenant/
git commit -m "feat(tenant): 租户、成员与角色权限仓储

建租户在一个事务里写 tenant、owner 成员与两个角色的默认权限；
自助创建锁账号行校验额度，平台代建不占额度；注销的租户对读取不可见。

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

## 完成后

- 父仓同步子模块指针：`git -C .. add wx-component-pro-server && git -C .. commit -m "chore: bump wx-component-pro-server 指针至多租户 P1 基础层"`（结尾加 Co-Authored-By 行）。子模块只本地提交时，父仓指针也只提交不推送。
- 本计划新增了 `tenantperm`、`platformsetting`、`account`、`tenant`、`testdb` 五个包与十张表，属于结构性改动，提示用户运行 `/code-map-update`。
- 下一份是 P2（账号登录），在本计划合入后再写。

