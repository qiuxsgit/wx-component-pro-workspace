# Plan 2：S1 + S2（token 签发与存量接管）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让 Java 老服务能打开 `use-wx-component` 开关断奶——它调微信 API 所需的 `component_access_token` 与 `authorizer_access_token` 全部由本服务签发。

**Architecture:** 新增 `pkg/wxopen`（微信 HTTP 客户端，分裸 Client 与注入 TokenProvider 的 facade 两层，避免"签发 token 需要 token"的循环）与 `internal/token`（共享的令牌刷新状态机：提前刷新 + 单飞 + 不阻塞）。`component` 与 `authorizer` 两个域各自把自己的取号/存储接进同一台状态机，再由 `internal/innerapi` 暴露成两个 `/inner` 接口。存量授权方的 `refresh_token` 由 `cmd/admin-cli import-legacy` 从老库一次性导入。

**Tech Stack:** Go 1.25.7 · Gin · `database/sql` + go-sql-driver/mysql（纯 SQL，无 ORM）· MySQL 8.0 · Redis（go-redis/v9）· `log/slog`

**上游文档：** 设计见 `docs/superpowers/specs/2026-08-14-s0-s3-component-foundation-design.md`（§4.1 客户端分层、§5 token 机制、§9.3 authorizer_token、§10 /inner 契约、§11 存量导入）；能力基线见 `docs/capability-inventory.md`。Plan 1（S0）已完成，本计划在其之上。

## Global Constraints

- **代码位置**：全部在 `wx-component-pro-server` 子模块内（分支 `develop`）。下文路径均为该子模块内相对路径。
- **Go 版本**：`go.mod` 的 go 指令保持 `1.25.7`，不得出现 `toolchain`。模块路径 `gitee.com/qiuxsgit/wx-component-pro-server`。
- **质量门控**：每个 Task 提交前 `gofmt -l .`（无输出）、`go vet ./...`、`golangci-lint run` 三项零问题。
- **主键**：`BIGINT NOT NULL`（**有符号，禁止 UNSIGNED**，负数区间预留系统预置记录），禁 `AUTO_INCREMENT`，由 idgen 取号，Go 侧 `int64`。
- **数据库**：`ENGINE=InnoDB` · `utf8mb4` · `utf8mb4_unicode_ci` · **禁止外键** · 时间列 `DATETIME(6)` · DSN 带 `parseTime=true`。
- **[重要] 禁止 `INSERT ... ON DUPLICATE KEY UPDATE` 与 `REPLACE INTO`**：写入一律先查后写——存在则 UPDATE（不取号），不存在才取号 INSERT；并发撞唯一键时用 `database.IsDuplicateKey(err, "<索引名>")` 判定后回查转 UPDATE。
- **判重复键必须比对索引名**：MySQL 1062 不区分 PRIMARY 与业务唯一键。
- **DDL 落位**：新 DDL 追加到 `sqls/develop/develop.sql` 末尾，不新建文件、不改动已有内容。
- **分层**：service 层**不得 import** `net/http` 或 `github.com/gin-gonic/gin`。`pkg/` 不得 import 任何 `internal/` 包。
- **Context**：所有做 I/O 的函数第一参数为 `context.Context`。
- **错误**：`fmt.Errorf("pkg.Func: %w", err)` 包装；生产代码不得用 `_` 静默丢弃错误，除非同一行有 `//nolint:errcheck // <理由>` 注释（**此规则不约束 `_test.go`**）。
- **日志**：`log/slog`；**凭据只打前 4 位 + 长度**，不进错误信息。
- **[重要] `/inner` 信封是 `{code:0, msg, data}` 兼容契约，字段名与顺序不可改**；`code != 0` 即失败。错误码固定：1001 ticket 未就绪 / 1002 授权方不存在 / 1003 微信接口失败 / 1004 参数错误。**`/inner` 当前无鉴权**，靠网络隔离。
- **测试**：表驱动；fake/stub 实现接口，**不引入 mock 框架**。
- **[重要] 本轮不写集成测试**：开发机无 Redis/MySQL/微信凭据，不建 `//go:build integration` 文件，**不得引入 mock 框架绕开**。凡脱离真服务无法覆盖的代码，在对应任务里注明「未经执行进入仓库」。**纯逻辑必须单测覆盖到位**——本计划的核心状态机 `internal/token` 设计为可注入时钟，就是为了让它在无 Redis/MySQL 下也能被完整测试，不得借环境限制放松它的覆盖。
- **不推送**：只做本地提交，不执行 `git push`；父仓子模块指针由控制方同步。
- **提交署名**：commit message 末尾加 `Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>`。

---

### Task 1: wxopen 传输层与微信错误码

**Files:**
- Create: `pkg/wxopen/client.go`
- Create: `pkg/wxopen/errors.go`
- Test: `pkg/wxopen/client_test.go`

**Interfaces:**
- Consumes: 无（`pkg/` 独立库）
- Produces:
  - `wxopen.APIError{ErrCode int; ErrMsg string}`，实现 `error`
  - `wxopen.IsTokenInvalid(err error) bool` —— 命中 40001 / 42001 / 40014
  - `wxopen.NewClient(opts ...Option) *Client`；`wxopen.WithBaseURL(string) Option`、`wxopen.WithHTTPClient(*http.Client) Option`
  - `(*Client).PostJSON(ctx context.Context, path string, query url.Values, reqBody, out any) error`
  - `(*Client).GetJSON(ctx context.Context, path string, query url.Values, out any) error`

- [ ] **Step 1: 写失败的测试**

创建 `pkg/wxopen/client_test.go`：

```go
package wxopen_test

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

type tokenResp struct {
	AccessToken string `json:"component_access_token"`
	ExpiresIn   int    `json:"expires_in"`
}

func TestPostJSONDecodesSuccess(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			t.Errorf("method = %s, want POST", r.Method)
		}
		if got := r.URL.Path; got != "/cgi-bin/component/api_component_token" {
			t.Errorf("path = %s", got)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"component_access_token":"tok","expires_in":7200}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	var out tokenResp
	if err := c.PostJSON(context.Background(), "/cgi-bin/component/api_component_token", nil,
		map[string]string{"component_appid": "wx1"}, &out); err != nil {
		t.Fatalf("PostJSON() error = %v", err)
	}
	if out.AccessToken != "tok" || out.ExpiresIn != 7200 {
		t.Fatalf("out = %+v, want tok/7200", out)
	}
}

// 微信的错误响应是 HTTP 200 + JSON 里带 errcode，必须能识别成 APIError。
func TestPostJSONTurnsErrcodeIntoAPIError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"errcode":40001,"errmsg":"invalid credential"}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	var out tokenResp
	err := c.PostJSON(context.Background(), "/any", nil, nil, &out)
	if err == nil {
		t.Fatal("PostJSON() error = nil, want APIError")
	}

	var apiErr *wxopen.APIError
	if !errors.As(err, &apiErr) {
		t.Fatalf("error = %v, want *wxopen.APIError", err)
	}
	if apiErr.ErrCode != 40001 || apiErr.ErrMsg != "invalid credential" {
		t.Fatalf("APIError = %+v, want 40001/invalid credential", apiErr)
	}
	if !wxopen.IsTokenInvalid(err) {
		t.Fatal("IsTokenInvalid() = false, want true for 40001")
	}
}

func TestIsTokenInvalid(t *testing.T) {
	cases := []struct {
		name string
		err  error
		want bool
	}{
		{name: "40001 凭据无效", err: &wxopen.APIError{ErrCode: 40001}, want: true},
		{name: "42001 已过期", err: &wxopen.APIError{ErrCode: 42001}, want: true},
		{name: "40014 不合法", err: &wxopen.APIError{ErrCode: 40014}, want: true},
		{name: "其它微信错误", err: &wxopen.APIError{ErrCode: 40013}, want: false},
		{name: "非 APIError", err: errors.New("boom"), want: false},
		{name: "nil", err: nil, want: false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := wxopen.IsTokenInvalid(tc.err); got != tc.want {
				t.Fatalf("IsTokenInvalid() = %v, want %v", got, tc.want)
			}
		})
	}
}

// errcode:0 是微信的"成功"，不得当成错误。
func TestPostJSONTreatsErrcodeZeroAsSuccess(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"errcode":0,"errmsg":"ok","component_access_token":"tok","expires_in":7200}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	var out tokenResp
	if err := c.PostJSON(context.Background(), "/any", nil, nil, &out); err != nil {
		t.Fatalf("PostJSON() error = %v, want nil", err)
	}
	if out.AccessToken != "tok" {
		t.Fatalf("out.AccessToken = %q, want tok", out.AccessToken)
	}
}

func TestGetJSONPassesQuery(t *testing.T) {
	var gotQuery url.Values
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotQuery = r.URL.Query()
		_, _ = w.Write([]byte(`{"errcode":0}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	var out struct{}
	q := url.Values{"component_access_token": {"tok"}, "appid": {"wx1"}}
	if err := c.GetJSON(context.Background(), "/wxa/gettemplatelist", q, &out); err != nil {
		t.Fatalf("GetJSON() error = %v", err)
	}
	if gotQuery.Get("component_access_token") != "tok" || gotQuery.Get("appid") != "wx1" {
		t.Fatalf("query = %v", gotQuery)
	}
}

func TestPostJSONNon2xxIsError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusBadGateway)
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	var out tokenResp
	if err := c.PostJSON(context.Background(), "/any", nil, nil, &out); err == nil {
		t.Fatal("PostJSON() error = nil, want error for 502")
	}
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `go test ./pkg/wxopen/ -v`
Expected: FAIL —— `undefined: wxopen.NewClient`（包不存在）

- [ ] **Step 3: 实现错误类型**

创建 `pkg/wxopen/errors.go`：

```go
// Package wxopen 是微信开放平台（第三方平台）的 HTTP 客户端。
// 本包只懂微信协议，不含任何业务逻辑，也不 import 任何 internal 包。
package wxopen

import (
	"errors"
	"fmt"
)

// 微信表示"当前 access_token 不可用"的错误码。命中这些码时应作废本地缓存、
// 重新取号并重试一次；其它错误码原样冒泡。
const (
	ErrCodeInvalidCredential = 40001 // invalid credential
	ErrCodeTokenExpired      = 42001 // access_token expired
	ErrCodeInvalidToken      = 40014 // invalid access_token
)

// APIError 是微信返回的业务错误。
// 注意：微信的错误响应 HTTP 状态码通常仍是 200，错误信息在 JSON 体里。
type APIError struct {
	ErrCode int
	ErrMsg  string
}

func (e *APIError) Error() string {
	return fmt.Sprintf("wxopen: 微信接口返回 errcode=%d errmsg=%q", e.ErrCode, e.ErrMsg)
}

// IsTokenInvalid 判断错误是否表示 access_token 失效，用于触发一次自愈重试。
func IsTokenInvalid(err error) bool {
	var apiErr *APIError
	if !errors.As(err, &apiErr) {
		return false
	}
	switch apiErr.ErrCode {
	case ErrCodeInvalidCredential, ErrCodeTokenExpired, ErrCodeInvalidToken:
		return true
	default:
		return false
	}
}
```

- [ ] **Step 4: 实现传输层**

创建 `pkg/wxopen/client.go`：

```go
package wxopen

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"time"
)

// defaultBaseURL 是微信开放平台的接口根地址。测试通过 WithBaseURL 指向 httptest。
const defaultBaseURL = "https://api.weixin.qq.com"

// maxRespBytes 限制单次响应读取量，防止异常响应撑爆内存。
const maxRespBytes = 4 << 20

// Client 是微信接口的裸客户端：不持有任何 token，token 由调用方作为参数传入。
// 这样"签发 token"本身也能用它，避免 token 与客户端互相依赖。
type Client struct {
	baseURL string
	hc      *http.Client
}

// Option 配置 Client。
type Option func(*Client)

// WithBaseURL 覆盖接口根地址（测试用）。
func WithBaseURL(u string) Option {
	return func(c *Client) { c.baseURL = u }
}

// WithHTTPClient 覆盖底层 http.Client（超时、代理等）。
func WithHTTPClient(hc *http.Client) Option {
	return func(c *Client) { c.hc = hc }
}

// NewClient 构造客户端。默认 10 秒超时——微信接口偶发慢，但调用方（Java 侧）不缓存也不重试，
// 拖太久等同于故障，宁可快速失败。
func NewClient(opts ...Option) *Client {
	c := &Client{
		baseURL: defaultBaseURL,
		hc:      &http.Client{Timeout: 10 * time.Second},
	}
	for _, opt := range opts {
		opt(c)
	}
	return c
}

// PostJSON 以 JSON 体 POST，并把响应解进 out。
func (c *Client) PostJSON(ctx context.Context, path string, query url.Values, reqBody, out any) error {
	var body io.Reader
	if reqBody != nil {
		b, err := json.Marshal(reqBody)
		if err != nil {
			return fmt.Errorf("wxopen.PostJSON(%s) 编码请求体: %w", path, err)
		}
		body = bytes.NewReader(b)
	}
	return c.do(ctx, http.MethodPost, path, query, body, out)
}

// GetJSON 以 GET 请求并把响应解进 out。
func (c *Client) GetJSON(ctx context.Context, path string, query url.Values, out any) error {
	return c.do(ctx, http.MethodGet, path, query, nil, out)
}

func (c *Client) do(ctx context.Context, method, path string, query url.Values, body io.Reader, out any) error {
	u := c.baseURL + path
	if len(query) > 0 {
		u += "?" + query.Encode()
	}

	req, err := http.NewRequestWithContext(ctx, method, u, body)
	if err != nil {
		return fmt.Errorf("wxopen.do(%s %s) 构造请求: %w", method, path, err)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}

	resp, err := c.hc.Do(req)
	if err != nil {
		return fmt.Errorf("wxopen.do(%s %s): %w", method, path, err)
	}
	defer resp.Body.Close() //nolint:errcheck // 只读响应体，关闭失败无后续影响

	raw, err := io.ReadAll(io.LimitReader(resp.Body, maxRespBytes))
	if err != nil {
		return fmt.Errorf("wxopen.do(%s %s) 读取响应: %w", method, path, err)
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("wxopen.do(%s %s): HTTP %d", method, path, resp.StatusCode)
	}

	// 微信的错误响应 HTTP 状态仍是 200，错误码在 JSON 体里，必须先探一层。
	var probe struct {
		ErrCode int    `json:"errcode"`
		ErrMsg  string `json:"errmsg"`
	}
	if err := json.Unmarshal(raw, &probe); err == nil && probe.ErrCode != 0 {
		return &APIError{ErrCode: probe.ErrCode, ErrMsg: probe.ErrMsg}
	}

	if out != nil {
		if err := json.Unmarshal(raw, out); err != nil {
			return fmt.Errorf("wxopen.do(%s %s) 解析响应: %w", method, path, err)
		}
	}
	return nil
}
```

- [ ] **Step 5: 运行测试确认通过**

Run: `go test ./pkg/wxopen/ -v`
Expected: PASS（6 个用例，含 6 个子用例）

- [ ] **Step 6: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add pkg/wxopen/
git commit -m "feat(wxopen): 微信接口传输层与错误码识别

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: 共享令牌刷新状态机

**Files:**
- Create: `internal/token/refresher.go`
- Test: `internal/token/refresher_test.go`

**Interfaces:**
- Consumes: `cache.Cache`（Plan 1 Task 3/4）
- Produces:
  - `token.Fetcher func(ctx context.Context) (value string, expiresAt time.Time, err error)`
  - `token.Store` 接口：`Load(ctx) (value string, expiresAt time.Time, err error)`、`Save(ctx, value string, expiresAt time.Time) error`
  - `token.ErrNoStored` —— `Store.Load` 表示"尚无记录"的哨兵
  - `token.Config{CacheKey, LockKey string; Early time.Duration; LockTTL time.Duration}`
  - `token.New(mc cache.Cache, cfg Config, fetch Fetcher, store Store, logger *slog.Logger) *token.Refresher`
  - `(*Refresher).Value(ctx context.Context) (string, error)`
  - `(*Refresher).Invalidate(ctx context.Context) error`
  - `(*Refresher).SetClock(now func() time.Time)` —— 仅测试用，注入确定性时钟

**这是本计划最核心、最容易写错的一段逻辑，也是唯一能在无 Redis/MySQL 下完整单测的一段。测试必须扎实。**

- [ ] **Step 1: 写失败的测试**

创建 `internal/token/refresher_test.go`：

```go
package token_test

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/token"
)

func discardLogger() *slog.Logger {
	return slog.New(slog.NewTextHandler(io.Discard, nil))
}

// fakeStore 是内存版持久化兜底。
type fakeStore struct {
	mu        sync.Mutex
	value     string
	expiresAt time.Time
	has       bool
	saves     int
}

func (s *fakeStore) Load(context.Context) (string, time.Time, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.has {
		return "", time.Time{}, token.ErrNoStored
	}
	return s.value, s.expiresAt, nil
}

func (s *fakeStore) Save(_ context.Context, v string, exp time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.value, s.expiresAt, s.has = v, exp, true
	s.saves++
	return nil
}

func (s *fakeStore) saveCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.saves
}

func newRefresher(t *testing.T, fetch token.Fetcher, store token.Store, now func() time.Time) *token.Refresher {
	t.Helper()
	r := token.New(cache.NewLocal(), token.Config{
		CacheKey: "wxc:test:token",
		LockKey:  "wxc:test:lock",
		Early:    10 * time.Minute,
		LockTTL:  30 * time.Second,
	}, fetch, store, discardLogger())
	if now != nil {
		r.SetClock(now)
	}
	return r
}

// 缓存为空时必须去 fetch，并把结果写进缓存与持久化。
func TestValueFetchesWhenEmpty(t *testing.T) {
	base := time.Date(2026, 8, 15, 10, 0, 0, 0, time.UTC)
	var calls int32
	fetch := func(context.Context) (string, time.Time, error) {
		atomic.AddInt32(&calls, 1)
		return "tok-1", base.Add(2 * time.Hour), nil
	}
	store := &fakeStore{}
	r := newRefresher(t, fetch, store, func() time.Time { return base })

	got, err := r.Value(context.Background())
	if err != nil {
		t.Fatalf("Value() error = %v", err)
	}
	if got != "tok-1" {
		t.Fatalf("Value() = %q, want tok-1", got)
	}
	if n := atomic.LoadInt32(&calls); n != 1 {
		t.Fatalf("fetch 调用 %d 次, want 1", n)
	}
	if store.saveCount() != 1 {
		t.Fatalf("Save 调用 %d 次, want 1（须落持久化兜底）", store.saveCount())
	}

	// 第二次读：剩余有效期充足，必须直接命中缓存，不再 fetch。
	if _, err := r.Value(context.Background()); err != nil {
		t.Fatalf("第二次 Value() error = %v", err)
	}
	if n := atomic.LoadInt32(&calls); n != 1 {
		t.Fatalf("第二次读后 fetch 共 %d 次, want 仍为 1", n)
	}
}

// 剩余 <= Early 且未过期：必须立刻返回旧值（不阻塞），并在后台刷新。
func TestValueReturnsStaleAndRefreshesInBackground(t *testing.T) {
	base := time.Date(2026, 8, 15, 10, 0, 0, 0, time.UTC)
	now := base
	clock := func() time.Time { return now }

	var calls int32
	fetch := func(context.Context) (string, time.Time, error) {
		n := atomic.AddInt32(&calls, 1)
		if n == 1 {
			return "tok-1", now.Add(2 * time.Hour), nil
		}
		return "tok-2", now.Add(2 * time.Hour), nil
	}
	store := &fakeStore{}
	r := newRefresher(t, fetch, store, clock)

	if _, err := r.Value(context.Background()); err != nil {
		t.Fatalf("首次 Value() error = %v", err)
	}

	// 时钟推进到"距过期只剩 5 分钟"，落进提前刷新窗口。
	now = base.Add(2*time.Hour - 5*time.Minute)

	got, err := r.Value(context.Background())
	if err != nil {
		t.Fatalf("Value() error = %v", err)
	}
	// 关键：这一次必须拿到仍然有效的旧 token，而不是阻塞等待刷新。
	if got != "tok-1" {
		t.Fatalf("Value() = %q, want tok-1（提前刷新窗口内应返回旧值不阻塞）", got)
	}

	// 后台刷新最终会把新值写进缓存。
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if atomic.LoadInt32(&calls) >= 2 {
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	if n := atomic.LoadInt32(&calls); n < 2 {
		t.Fatalf("后台刷新未发生，fetch 共 %d 次", n)
	}
}

// 已过期：必须同步刷新并返回新值。
func TestValueRefreshesSynchronouslyWhenExpired(t *testing.T) {
	base := time.Date(2026, 8, 15, 10, 0, 0, 0, time.UTC)
	now := base
	clock := func() time.Time { return now }

	var calls int32
	fetch := func(context.Context) (string, time.Time, error) {
		n := atomic.AddInt32(&calls, 1)
		if n == 1 {
			return "tok-1", now.Add(time.Hour), nil
		}
		return "tok-2", now.Add(2 * time.Hour), nil
	}
	r := newRefresher(t, fetch, &fakeStore{}, clock)

	if _, err := r.Value(context.Background()); err != nil {
		t.Fatalf("首次 Value() error = %v", err)
	}

	now = base.Add(2 * time.Hour) // 已过期

	got, err := r.Value(context.Background())
	if err != nil {
		t.Fatalf("Value() error = %v", err)
	}
	if got != "tok-2" {
		t.Fatalf("Value() = %q, want tok-2（过期必须同步刷新）", got)
	}
}

// 并发过期读：只允许一个协程真去 fetch（单飞）。
func TestValueSingleFlightOnExpiry(t *testing.T) {
	base := time.Date(2026, 8, 15, 10, 0, 0, 0, time.UTC)
	now := base
	clock := func() time.Time { return now }

	var calls int32
	fetch := func(context.Context) (string, time.Time, error) {
		atomic.AddInt32(&calls, 1)
		time.Sleep(30 * time.Millisecond) // 放大竞争窗口
		return "tok-new", now.Add(2 * time.Hour), nil
	}
	r := newRefresher(t, fetch, &fakeStore{}, clock)

	const n = 20
	var wg sync.WaitGroup
	errs := make([]error, n)
	vals := make([]string, n)
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			vals[i], errs[i] = r.Value(context.Background())
		}(i)
	}
	wg.Wait()

	for i, err := range errs {
		if err != nil {
			t.Fatalf("第 %d 个协程 Value() error = %v", i, err)
		}
		if vals[i] != "tok-new" {
			t.Fatalf("第 %d 个协程拿到 %q, want tok-new", i, vals[i])
		}
	}
	if got := atomic.LoadInt32(&calls); got != 1 {
		t.Fatalf("fetch 调用 %d 次, want 1（单飞失效会把微信接口打爆）", got)
	}
}

// 缓存丢失但持久化里还有未过期的值：应从 Store 回源，不去 fetch。
func TestValueFallsBackToStore(t *testing.T) {
	base := time.Date(2026, 8, 15, 10, 0, 0, 0, time.UTC)
	var calls int32
	fetch := func(context.Context) (string, time.Time, error) {
		atomic.AddInt32(&calls, 1)
		return "fresh", base.Add(2 * time.Hour), nil
	}
	store := &fakeStore{value: "from-db", expiresAt: base.Add(time.Hour), has: true}

	r := newRefresher(t, fetch, store, func() time.Time { return base })

	got, err := r.Value(context.Background())
	if err != nil {
		t.Fatalf("Value() error = %v", err)
	}
	if got != "from-db" {
		t.Fatalf("Value() = %q, want from-db（Redis 丢了应从持久化回源）", got)
	}
	if n := atomic.LoadInt32(&calls); n != 0 {
		t.Fatalf("fetch 调用 %d 次, want 0", n)
	}
}

// fetch 失败必须把错误原样传出去，不能返回空值假装成功。
func TestValuePropagatesFetchError(t *testing.T) {
	wantErr := errors.New("ticket 尚未就绪")
	fetch := func(context.Context) (string, time.Time, error) {
		return "", time.Time{}, wantErr
	}
	r := newRefresher(t, fetch, &fakeStore{}, nil)

	got, err := r.Value(context.Background())
	if !errors.Is(err, wantErr) {
		t.Fatalf("Value() error = %v, want wrap %v", err, wantErr)
	}
	if got != "" {
		t.Fatalf("Value() = %q, want 空串（失败不得返回可用值）", got)
	}
}

// Invalidate 后下一次读必须重新 fetch（40001 自愈路径）。
func TestInvalidateForcesRefetch(t *testing.T) {
	base := time.Date(2026, 8, 15, 10, 0, 0, 0, time.UTC)
	var calls int32
	fetch := func(context.Context) (string, time.Time, error) {
		n := atomic.AddInt32(&calls, 1)
		if n == 1 {
			return "tok-1", base.Add(2 * time.Hour), nil
		}
		return "tok-2", base.Add(2 * time.Hour), nil
	}
	store := &fakeStore{}
	r := newRefresher(t, fetch, store, func() time.Time { return base })

	if _, err := r.Value(context.Background()); err != nil {
		t.Fatalf("首次 Value() error = %v", err)
	}
	if err := r.Invalidate(context.Background()); err != nil {
		t.Fatalf("Invalidate() error = %v", err)
	}

	got, err := r.Value(context.Background())
	if err != nil {
		t.Fatalf("Value() error = %v", err)
	}
	if got != "tok-2" {
		t.Fatalf("Value() = %q, want tok-2（Invalidate 后必须重取）", got)
	}
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `go test ./internal/token/ -v`
Expected: FAIL —— `undefined: token.New`

- [ ] **Step 3: 实现状态机**

创建 `internal/token/refresher.go`：

```go
// Package token 实现令牌的缓存与刷新状态机：提前刷新 + 单飞 + 不阻塞。
// component_access_token 与 authorizer_access_token 共用本实现，
// 各自只需提供"怎么去微信取"（Fetcher）与"怎么持久化兜底"（Store）。
package token

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"strconv"
	"strings"
	"sync"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
)

// ErrNoStored 表示持久化里尚无记录（例如服务刚上线）。
var ErrNoStored = errors.New("token: no stored value")

// Fetcher 去上游（微信）取一个新令牌及其过期时刻。
type Fetcher func(ctx context.Context) (value string, expiresAt time.Time, err error)

// Store 是持久化兜底：Redis 整体丢失时从这里回源。
type Store interface {
	Load(ctx context.Context) (value string, expiresAt time.Time, err error)
	Save(ctx context.Context, value string, expiresAt time.Time) error
}

// Config 是刷新器的参数。
type Config struct {
	CacheKey string        // 缓存键
	LockKey  string        // 刷新锁键
	Early    time.Duration // 提前刷新阈值：剩余有效期少于它就触发后台刷新
	LockTTL  time.Duration // 锁存活时间，需大于一次微信调用的最坏耗时
}

// Refresher 按「提前刷新 + 单飞 + 不阻塞」提供令牌。
//
// 读路径三种情形：
//   - 剩余 > Early           → 直接返回缓存值
//   - 0 < 剩余 <= Early      → 返回旧值（仍有效），同时异步抢锁刷新，不阻塞调用方
//   - 已过期 / 无缓存        → 抢锁同步刷新（拿到锁后双检）；没抢到锁的短暂退避后重读缓存
//
// 之所以不阻塞：调用方（Java 老服务）每次调微信前都实时来问且不缓存、不重试，
// 阻塞等同于把微信接口的延迟直接传导成业务故障。
type Refresher struct {
	mc     cache.Cache
	cfg    Config
	fetch  Fetcher
	store  Store
	logger *slog.Logger

	nowMu sync.RWMutex
	now   func() time.Time

	// refreshing 防止同一进程内重复起后台刷新协程；跨进程由 Redis 锁兜底。
	refreshing sync.Map
}

// New 构造刷新器。
func New(mc cache.Cache, cfg Config, fetch Fetcher, store Store, logger *slog.Logger) *Refresher {
	if cfg.Early <= 0 {
		cfg.Early = 10 * time.Minute
	}
	if cfg.LockTTL <= 0 {
		cfg.LockTTL = 30 * time.Second
	}
	return &Refresher{
		mc:     mc,
		cfg:    cfg,
		fetch:  fetch,
		store:  store,
		logger: logger,
		now:    time.Now,
	}
}

// SetClock 注入时钟，仅供测试使用，让过期逻辑可确定性验证。
func (r *Refresher) SetClock(now func() time.Time) {
	r.nowMu.Lock()
	defer r.nowMu.Unlock()
	r.now = now
}

func (r *Refresher) clock() time.Time {
	r.nowMu.RLock()
	defer r.nowMu.RUnlock()
	return r.now()
}

// Value 取当前可用令牌。
func (r *Refresher) Value(ctx context.Context) (string, error) {
	value, expiresAt, ok, err := r.readCache(ctx)
	if err != nil {
		return "", err
	}
	if !ok {
		// 缓存没有，回持久化兜底。
		value, expiresAt, err = r.readStore(ctx)
		if err != nil {
			return "", err
		}
		if value != "" {
			// 回填缓存，避免每次都打库。
			r.writeCache(ctx, value, expiresAt)
		}
	}

	now := r.clock()
	switch {
	case value != "" && expiresAt.Sub(now) > r.cfg.Early:
		return value, nil

	case value != "" && expiresAt.After(now):
		// 仍有效但进入提前刷新窗口：先把旧值给出去，后台去刷。
		r.refreshAsync(context.WithoutCancel(ctx))
		return value, nil

	default:
		// 已过期或从来没有：必须同步刷出来。
		return r.refreshSync(ctx)
	}
}

// Invalidate 作废缓存，强制下次重新取号。微信返回 40001/42001/40014 时调用。
func (r *Refresher) Invalidate(ctx context.Context) error {
	if err := r.mc.Del(ctx, r.cfg.CacheKey); err != nil {
		return fmt.Errorf("token.Invalidate(%s): %w", r.cfg.CacheKey, err)
	}
	return nil
}

func (r *Refresher) readCache(ctx context.Context) (string, time.Time, bool, error) {
	raw, ok, err := r.mc.Get(ctx, r.cfg.CacheKey)
	if err != nil {
		return "", time.Time{}, false, fmt.Errorf("token.readCache(%s): %w", r.cfg.CacheKey, err)
	}
	if !ok {
		return "", time.Time{}, false, nil
	}
	value, expiresAt, err := decode(raw)
	if err != nil {
		// 缓存内容损坏不应让整条链路失败：当作未命中，走重新取号。
		r.logger.Warn("token: 缓存内容无法解析，按未命中处理", "key", r.cfg.CacheKey, "err", err)
		return "", time.Time{}, false, nil
	}
	return value, expiresAt, true, nil
}

func (r *Refresher) readStore(ctx context.Context) (string, time.Time, error) {
	value, expiresAt, err := r.store.Load(ctx)
	if errors.Is(err, ErrNoStored) {
		return "", time.Time{}, nil
	}
	if err != nil {
		return "", time.Time{}, fmt.Errorf("token.readStore: %w", err)
	}
	return value, expiresAt, nil
}

func (r *Refresher) writeCache(ctx context.Context, value string, expiresAt time.Time) {
	ttl := expiresAt.Sub(r.clock())
	if ttl <= 0 {
		return
	}
	if err := r.mc.Set(ctx, r.cfg.CacheKey, encode(value, expiresAt), ttl); err != nil {
		// 缓存写失败不致命：持久化才是真相源，下次读会回源。
		r.logger.Warn("token: 写缓存失败", "key", r.cfg.CacheKey, "err", err)
	}
}

// refreshAsync 起一个后台刷新，调用方不等待。同一进程内同一时刻只起一个。
func (r *Refresher) refreshAsync(ctx context.Context) {
	if _, loaded := r.refreshing.LoadOrStore(r.cfg.CacheKey, struct{}{}); loaded {
		return
	}
	go func() {
		defer r.refreshing.Delete(r.cfg.CacheKey)
		if _, err := r.refreshSync(ctx); err != nil {
			r.logger.Error("token: 后台刷新失败", "key", r.cfg.CacheKey, "err", err)
		}
	}()
}

// refreshSync 抢锁刷新。抢到锁的双检后真去取号；没抢到的短暂退避再读缓存。
func (r *Refresher) refreshSync(ctx context.Context) (string, error) {
	lockToken, err := randomToken()
	if err != nil {
		return "", err
	}

	got, err := r.mc.SetNX(ctx, r.cfg.LockKey, lockToken, r.cfg.LockTTL)
	if err != nil {
		return "", fmt.Errorf("token.refreshSync 抢锁: %w", err)
	}
	if !got {
		return r.waitForOther(ctx)
	}
	defer func() {
		if err := r.mc.ReleaseLock(ctx, r.cfg.LockKey, lockToken); err != nil {
			r.logger.Warn("token: 释放刷新锁失败", "key", r.cfg.LockKey, "err", err)
		}
	}()

	// 双检：等锁期间别人可能已经刷好了。
	if value, expiresAt, ok, err := r.readCache(ctx); err == nil && ok &&
		value != "" && expiresAt.Sub(r.clock()) > r.cfg.Early {
		return value, nil
	}

	value, expiresAt, err := r.fetch(ctx)
	if err != nil {
		return "", fmt.Errorf("token.refreshSync 取号: %w", err)
	}
	if value == "" {
		return "", fmt.Errorf("token.refreshSync: 上游返回空令牌")
	}

	if err := r.store.Save(ctx, value, expiresAt); err != nil {
		// 持久化失败要报出去：它是 Redis 丢失后的唯一兜底。
		return "", fmt.Errorf("token.refreshSync 持久化: %w", err)
	}
	r.writeCache(ctx, value, expiresAt)
	return value, nil
}

// waitForOther 等别的实例刷完。有界退避，避免锁持有者卡死时无限等待。
func (r *Refresher) waitForOther(ctx context.Context) (string, error) {
	const (
		attempts = 20
		interval = 50 * time.Millisecond
	)
	for i := 0; i < attempts; i++ {
		select {
		case <-ctx.Done():
			return "", fmt.Errorf("token.waitForOther: %w", ctx.Err())
		case <-time.After(interval):
		}
		value, expiresAt, ok, err := r.readCache(ctx)
		if err == nil && ok && value != "" && expiresAt.After(r.clock()) {
			return value, nil
		}
	}
	return "", fmt.Errorf("token.waitForOther: 等待其它实例刷新超时（%s）", r.cfg.CacheKey)
}

// 缓存值编码为 "<unixMilli>|<value>"，避免为一个字段引入 JSON。
func encode(value string, expiresAt time.Time) string {
	return strconv.FormatInt(expiresAt.UnixMilli(), 10) + "|" + value
}

func decode(raw string) (string, time.Time, error) {
	i := strings.IndexByte(raw, '|')
	if i < 0 {
		return "", time.Time{}, fmt.Errorf("token.decode: 缺少分隔符")
	}
	ms, err := strconv.ParseInt(raw[:i], 10, 64)
	if err != nil {
		return "", time.Time{}, fmt.Errorf("token.decode: 过期时间非法: %w", err)
	}
	return raw[i+1:], time.UnixMilli(ms), nil
}

func randomToken() (string, error) {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "", fmt.Errorf("token.randomToken: %w", err)
	}
	return hex.EncodeToString(b[:]), nil
}
```

- [ ] **Step 4: 运行测试确认通过**

```bash
go test ./internal/token/ -v
go test -race ./internal/token/
```
Expected: 两条均 PASS（7 个用例）。**`-race` 必须干净**——本包有后台协程与并发读。

- [ ] **Step 5: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add internal/token/
git commit -m "feat(token): 共享令牌刷新状态机（提前刷新+单飞+不阻塞）

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: 服务商令牌签发

**Files:**
- Create: `pkg/wxopen/component.go`
- Create: `internal/component/tokenservice.go`
- Test: `pkg/wxopen/component_test.go`
- Test: `internal/component/tokenservice_test.go`

**Interfaces:**
- Consumes: `wxopen.Client`（Task 1）、`token.Refresher`（Task 2）、`component.Repository`（Plan 1 Task 11）
- Produces:
  - `(*wxopen.Client).ComponentAccessToken(ctx, appID, appSecret, verifyTicket string) (token string, expiresIn int, err error)`
  - `component.ErrTicketNotReady` —— ticket 尚未就绪的哨兵
  - `component.NewTokenService(repo *Repository, mc cache.Cache, wx *wxopen.Client, cfg config.ComponentConfig, logger *slog.Logger) *component.TokenService`
  - `(*TokenService).Token(ctx context.Context) (string, error)`
  - `(*TokenService).Invalidate(ctx context.Context) error`
  - 缓存键 `component.CacheKeyAccessToken = "wxc:comp:token"`、锁键 `"wxc:comp:token:lock"`

- [ ] **Step 1: 写 wxopen 侧的失败测试**

创建 `pkg/wxopen/component_test.go`：

```go
package wxopen_test

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

func TestComponentAccessToken(t *testing.T) {
	var gotBody map[string]string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/cgi-bin/component/api_component_token" {
			t.Errorf("path = %s", r.URL.Path)
		}
		raw, _ := io.ReadAll(r.Body)
		_ = json.Unmarshal(raw, &gotBody)
		_, _ = w.Write([]byte(`{"component_access_token":"ctok","expires_in":7200}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	tok, expiresIn, err := c.ComponentAccessToken(context.Background(), "wxappid", "secret", "ticket-abc")
	if err != nil {
		t.Fatalf("ComponentAccessToken() error = %v", err)
	}
	if tok != "ctok" || expiresIn != 7200 {
		t.Fatalf("= %q/%d, want ctok/7200", tok, expiresIn)
	}
	// 三个字段名是微信协议规定的，拼错就永远取不到 token。
	if gotBody["component_appid"] != "wxappid" ||
		gotBody["component_appsecret"] != "secret" ||
		gotBody["component_verify_ticket"] != "ticket-abc" {
		t.Fatalf("请求体 = %v", gotBody)
	}
}

func TestComponentAccessTokenPropagatesAPIError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"errcode":40125,"errmsg":"invalid appsecret"}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	if _, _, err := c.ComponentAccessToken(context.Background(), "a", "b", "c"); err == nil {
		t.Fatal("error = nil, want APIError")
	}
}
```

- [ ] **Step 2: 运行确认失败**

Run: `go test ./pkg/wxopen/ -run TestComponentAccessToken -v`
Expected: FAIL —— `c.ComponentAccessToken undefined`

- [ ] **Step 3: 实现 wxopen 侧**

创建 `pkg/wxopen/component.go`：

```go
package wxopen

import "context"

// 服务商级接口路径。
const pathComponentToken = "/cgi-bin/component/api_component_token"

type componentTokenReq struct {
	ComponentAppID        string `json:"component_appid"`
	ComponentAppSecret    string `json:"component_appsecret"`
	ComponentVerifyTicket string `json:"component_verify_ticket"`
}

type componentTokenResp struct {
	ComponentAccessToken string `json:"component_access_token"`
	ExpiresIn            int    `json:"expires_in"`
}

// ComponentAccessToken 用最新的 verify_ticket 换服务商令牌。
// 这是唯一不需要既有 token 就能调的接口——所以它用裸 Client。
func (c *Client) ComponentAccessToken(ctx context.Context, appID, appSecret, verifyTicket string) (string, int, error) {
	req := componentTokenReq{
		ComponentAppID:        appID,
		ComponentAppSecret:    appSecret,
		ComponentVerifyTicket: verifyTicket,
	}
	var resp componentTokenResp
	if err := c.PostJSON(ctx, pathComponentToken, nil, req, &resp); err != nil {
		return "", 0, err
	}
	return resp.ComponentAccessToken, resp.ExpiresIn, nil
}
```

- [ ] **Step 4: 写取号逻辑的失败测试**

`fetch` 闭包若写死在 `NewTokenService` 内部就无法单测。把它抽成具名函数配两个窄接口，
于是「ticket 缺失 → `ErrTicketNotReady`」这条**决定 `/inner` 能否返回 1001** 的逻辑可以在无 DB 无微信的情况下被完整验证。

创建 `internal/component/tokenservice_test.go`：

```go
package component

import (
	"context"
	"errors"
	"testing"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
)

// fakeTicketReader 替代真实仓储。
type fakeTicketReader struct {
	secret *Secret
	err    error
}

func (f *fakeTicketReader) Get(context.Context, string, string) (*Secret, error) {
	return f.secret, f.err
}

// fakeComponentTokenClient 替代真实微信客户端。
type fakeComponentTokenClient struct {
	token     string
	expiresIn int
	err       error
	gotTicket string
}

func (f *fakeComponentTokenClient) ComponentAccessToken(_ context.Context, _, _, verifyTicket string) (string, int, error) {
	f.gotTicket = verifyTicket
	return f.token, f.expiresIn, f.err
}

func testCfg() config.ComponentConfig {
	return config.ComponentConfig{AppID: "wxcomp", AppSecret: "secret"}
}

// ticket 尚未落库时必须报 ErrTicketNotReady，而不是拿空串去换 token。
// 这条决定了 /inner/component-access-token 能否返回 1001 而不是假装成功。
func TestFetcherReportsTicketNotReady(t *testing.T) {
	cases := []struct {
		name string
		repo *fakeTicketReader
	}{
		{name: "从未收到过 ticket", repo: &fakeTicketReader{err: ErrNotFound}},
		{name: "有记录但值为空", repo: &fakeTicketReader{secret: &Secret{Value: ""}}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			wx := &fakeComponentTokenClient{token: "should-not-be-used"}
			fetch := newComponentTokenFetcher(tc.repo, wx, testCfg())

			_, _, err := fetch(context.Background())
			if !errors.Is(err, ErrTicketNotReady) {
				t.Fatalf("error = %v, want ErrTicketNotReady", err)
			}
			if wx.gotTicket != "" {
				t.Fatal("ticket 缺失时不应调用微信接口")
			}
		})
	}
}

// 正常路径：把最新 ticket 交给微信换 token，并对过期时刻留出安全余量。
func TestFetcherUsesLatestTicketAndPadsExpiry(t *testing.T) {
	repo := &fakeTicketReader{secret: &Secret{Value: "ticket-abc"}}
	wx := &fakeComponentTokenClient{token: "ctok", expiresIn: 7200}
	fetch := newComponentTokenFetcher(repo, wx, testCfg())

	before := time.Now()
	got, expiresAt, err := fetch(context.Background())
	if err != nil {
		t.Fatalf("fetch() error = %v", err)
	}
	if got != "ctok" {
		t.Fatalf("token = %q, want ctok", got)
	}
	if wx.gotTicket != "ticket-abc" {
		t.Fatalf("送给微信的 ticket = %q, want ticket-abc", wx.gotTicket)
	}

	// 过期时刻应比微信给的 7200s 提前一个安全垫，避免时钟漂移导致用到已失效的 token。
	wantMax := before.Add(7200*time.Second - tokenExpirySafetyPad + time.Minute)
	wantMin := before.Add(7200*time.Second - tokenExpirySafetyPad - time.Minute)
	if expiresAt.After(wantMax) || expiresAt.Before(wantMin) {
		t.Fatalf("expiresAt = %v, want 约 %v（7200s 减去安全垫）", expiresAt, wantMin)
	}
}

// 微信接口失败必须原样冒泡，不能吞掉。
func TestFetcherPropagatesWechatError(t *testing.T) {
	wantErr := errors.New("wechat down")
	repo := &fakeTicketReader{secret: &Secret{Value: "ticket-abc"}}
	wx := &fakeComponentTokenClient{err: wantErr}
	fetch := newComponentTokenFetcher(repo, wx, testCfg())

	if _, _, err := fetch(context.Background()); !errors.Is(err, wantErr) {
		t.Fatalf("error = %v, want wrap %v", err, wantErr)
	}
}
```

> 注意本文件是**包内测试**（`package component`）：要测未导出的 `newComponentTokenFetcher`。
> 同目录混用 `package component` 与 `package component_test` 是 Go 允许的。

- [ ] **Step 5: 实现 TokenService**

创建 `internal/component/tokenservice.go`：

```go
package component

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/token"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

// 缓存与锁的键名。
const (
	CacheKeyAccessToken = "wxc:comp:token"
	lockKeyAccessToken  = "wxc:comp:token:lock"
	tokenEarlyRefresh   = 10 * time.Minute
	tokenLockTTL        = 30 * time.Second
	// tokenExpirySafetyPad 比微信给的 expires_in 提前作废，留出时钟漂移与网络往返的余量。
	tokenExpirySafetyPad = 5 * time.Minute
)

// ErrTicketNotReady 表示还没收到过 component_verify_ticket。
// 服务刚上线、或微信停推时会遇到——必须让调用方明确看到，而不是返回空 token
// 让故障静默扩散到所有微信调用上。
var ErrTicketNotReady = errors.New("component: component_verify_ticket 尚未就绪")

// ticketReader 是取号所需的最小仓储能力。定义窄接口是为了让取号逻辑可单测。
type ticketReader interface {
	Get(ctx context.Context, componentAppID, kind string) (*Secret, error)
}

// componentTokenClient 是取号所需的最小微信能力。
type componentTokenClient interface {
	ComponentAccessToken(ctx context.Context, appID, appSecret, verifyTicket string) (string, int, error)
}

// newComponentTokenFetcher 组装「用最新 ticket 换服务商令牌」的取号函数。
// 抽成具名函数而非内联闭包，是为了能在无 DB、无微信的情况下单测
// 「ticket 缺失 → ErrTicketNotReady」这条关键路径。
func newComponentTokenFetcher(repo ticketReader, wx componentTokenClient, cfg config.ComponentConfig) token.Fetcher {
	return func(ctx context.Context) (string, time.Time, error) {
		// 取号前必须先拿到最新 ticket——没有 ticket 就签不出 token。
		ticket, err := repo.Get(ctx, cfg.AppID, KindVerifyTicket)
		if errors.Is(err, ErrNotFound) {
			return "", time.Time{}, ErrTicketNotReady
		}
		if err != nil {
			return "", time.Time{}, fmt.Errorf("component 取号读 ticket: %w", err)
		}
		if ticket == nil || ticket.Value == "" {
			return "", time.Time{}, ErrTicketNotReady
		}

		value, expiresIn, err := wx.ComponentAccessToken(ctx, cfg.AppID, cfg.AppSecret, ticket.Value)
		if err != nil {
			return "", time.Time{}, err
		}

		expiresAt := time.Now().Add(time.Duration(expiresIn) * time.Second)
		if expiresIn > 0 && time.Duration(expiresIn)*time.Second > tokenExpirySafetyPad {
			expiresAt = expiresAt.Add(-tokenExpirySafetyPad)
		}
		return value, expiresAt, nil
	}
}

// TokenService 提供服务商级 access_token。
type TokenService struct {
	refresher *token.Refresher
}

// componentTokenStore 把 component_secret 表接成 token.Store（持久化兜底）。
type componentTokenStore struct {
	repo  *Repository
	appID string
}

func (s *componentTokenStore) Load(ctx context.Context) (string, time.Time, error) {
	sec, err := s.repo.Get(ctx, s.appID, KindAccessToken)
	if errors.Is(err, ErrNotFound) {
		return "", time.Time{}, token.ErrNoStored
	}
	if err != nil {
		return "", time.Time{}, err
	}
	if sec.ExpiresAt == nil {
		return "", time.Time{}, token.ErrNoStored
	}
	return sec.Value, *sec.ExpiresAt, nil
}

func (s *componentTokenStore) Save(ctx context.Context, value string, expiresAt time.Time) error {
	exp := expiresAt
	return s.repo.Upsert(ctx, &Secret{
		ComponentAppID: s.appID,
		Kind:           KindAccessToken,
		Value:          value,
		ExpiresAt:      &exp,
	})
}

// NewTokenService 装配服务商令牌服务。
func NewTokenService(repo *Repository, mc cache.Cache, wx *wxopen.Client, cfg config.ComponentConfig, logger *slog.Logger) *TokenService {
	return &TokenService{
		refresher: token.New(mc, token.Config{
			CacheKey: CacheKeyAccessToken,
			LockKey:  lockKeyAccessToken,
			Early:    tokenEarlyRefresh,
			LockTTL:  tokenLockTTL,
		}, newComponentTokenFetcher(repo, wx, cfg), &componentTokenStore{repo: repo, appID: cfg.AppID}, logger),
	}
}

// Token 返回当前可用的服务商令牌。
func (s *TokenService) Token(ctx context.Context) (string, error) {
	return s.refresher.Value(ctx)
}

// Invalidate 作废缓存令牌，用于微信返回 40001/42001/40014 后的自愈重试。
func (s *TokenService) Invalidate(ctx context.Context) error {
	return s.refresher.Invalidate(ctx)
}
```

- [ ] **Step 6: 运行测试与门控并提交**

```bash
go test ./... && go build ./...
gofmt -l . && go vet ./... && golangci-lint run
git add pkg/wxopen/ internal/component/
git commit -m "feat(component): 服务商令牌签发（接入共享刷新状态机）

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: /inner/component-access-token 接口

**Files:**
- Create: `internal/innerapi/handler.go`
- Modify: `internal/router/router.go`（注册 `/inner` 组）
- Modify: `cmd/server/main.go`（装配 wxopen client 与 TokenService）
- Test: `internal/innerapi/handler_test.go`

**Interfaces:**
- Consumes: `component.TokenService`（Task 3）、`httpx`（Plan 1 Task 6）
- Produces:
  - `innerapi.ComponentTokenProvider` 接口：`Token(ctx) (string, error)`
  - `innerapi.New(deps Deps) *innerapi.API`；`Deps{ComponentToken ComponentTokenProvider; Logger *slog.Logger}`
  - `(*API).Register(g *gin.RouterGroup)`
  - `router.Deps` 增加 `Inner *innerapi.API` 字段（为 nil 则不注册 `/inner`）

- [ ] **Step 1: 写失败的测试**

创建 `internal/innerapi/handler_test.go`：

```go
package innerapi_test

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/component"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/innerapi"
)

func TestMain(m *testing.M) {
	gin.SetMode(gin.TestMode)
	m.Run()
}

type fakeComponentToken struct {
	value string
	err   error
}

func (f *fakeComponentToken) Token(context.Context) (string, error) { return f.value, f.err }

func newAPI(p innerapi.ComponentTokenProvider) *gin.Engine {
	r := gin.New()
	api := innerapi.New(innerapi.Deps{
		ComponentToken: p,
		Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
	})
	api.Register(r.Group("/inner"))
	return r
}

// Java 侧 WxcUtils 解析的就是这个信封：code=0 取 data.token，code!=0 抛异常。
func TestComponentAccessTokenSuccess(t *testing.T) {
	r := newAPI(&fakeComponentToken{value: "ctok"})

	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/inner/component-access-token", nil))

	if w.Code != http.StatusOK {
		t.Fatalf("HTTP status = %d, want 200", w.Code)
	}
	want := `{"code":0,"msg":"","data":{"token":"ctok"}}`
	if got := w.Body.String(); got != want {
		t.Fatalf("body = %s, want %s", got, want)
	}
}

// ticket 未就绪必须返回 1001，而不是空 token 假装成功——
// 否则故障会静默扩散到所有微信调用上。
func TestComponentAccessTokenTicketNotReady(t *testing.T) {
	r := newAPI(&fakeComponentToken{err: component.ErrTicketNotReady})

	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/inner/component-access-token", nil))

	if w.Code != http.StatusOK {
		t.Fatalf("HTTP status = %d, want 200", w.Code)
	}
	body := w.Body.String()
	if !strings.Contains(body, `"code":1001`) {
		t.Fatalf("body = %s, want code 1001", body)
	}
	if !strings.Contains(body, `"data":null`) {
		t.Fatalf("body = %s, want data null", body)
	}
}

func TestComponentAccessTokenUpstreamFailure(t *testing.T) {
	r := newAPI(&fakeComponentToken{err: errors.New("wechat down")})

	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/inner/component-access-token", nil))

	if !strings.Contains(w.Body.String(), `"code":1003`) {
		t.Fatalf("body = %s, want code 1003", w.Body.String())
	}
}

// 凭据不得出现在返回给调用方的错误信息里。
func TestErrorMessageDoesNotLeakToken(t *testing.T) {
	r := newAPI(&fakeComponentToken{err: errors.New("failed with token=SUPERSECRETVALUE")})

	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/inner/component-access-token", nil))

	if strings.Contains(w.Body.String(), "SUPERSECRETVALUE") {
		t.Fatalf("响应体泄露了上游错误原文: %s", w.Body.String())
	}
}

```

> 上面测试里的 `contains(...)` 一律直接用 `strings.Contains(...)`，import 加 `"strings"`。
> 不要手写子串查找——标准库有。

- [ ] **Step 2: 运行确认失败**

Run: `go test ./internal/innerapi/ -v`
Expected: FAIL —— `undefined: innerapi.New`

- [ ] **Step 3: 实现 handler**

创建 `internal/innerapi/handler.go`：

```go
// Package innerapi 暴露 /inner 内网接口。
//
// [重要] 本组接口使用历史兼容信封 {code:0, msg, data}，与 /api 的标准信封（code:200）
// 刻意不同：Java 老服务 WxcUtils 已在解析它，code != 0 即抛异常。不要"顺手统一"。
// 本组当前无鉴权，靠网络隔离，不对公网暴露。
package innerapi

import (
	"context"
	"errors"
	"log/slog"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/component"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

// ComponentTokenProvider 提供服务商令牌。
type ComponentTokenProvider interface {
	Token(ctx context.Context) (string, error)
}

// Deps 是 innerapi 的依赖。
type Deps struct {
	ComponentToken ComponentTokenProvider
	Logger         *slog.Logger
}

// API 持有 /inner 组的处理器。
type API struct {
	deps Deps
}

// New 构造 API。
func New(d Deps) *API { return &API{deps: d} }

// Register 把路由挂到给定分组上。
func (a *API) Register(g *gin.RouterGroup) {
	g.GET("/component-access-token", a.componentAccessToken)
}

func (a *API) componentAccessToken(c *gin.Context) {
	tok, err := a.deps.ComponentToken.Token(c.Request.Context())
	if err != nil {
		// ticket 没到是运维可见的正常状态，与微信接口故障区分开，便于定位。
		if errors.Is(err, component.ErrTicketNotReady) {
			a.deps.Logger.Warn("inner: component token 请求时 ticket 尚未就绪")
			httpx.InnerFail(c, httpx.InnerCodeTicketNotReady, "component_verify_ticket 尚未就绪")
			return
		}
		// 上游错误原文可能含凭据，只记日志不回传。
		a.deps.Logger.Error("inner: 取 component token 失败", "err", err)
		httpx.InnerFail(c, httpx.InnerCodeWechatAPIFailed, "获取 component_access_token 失败")
		return
	}
	httpx.InnerOK(c, gin.H{"token": tok})
}
```

- [ ] **Step 4: 接线 router 与 main**

在 `internal/router/router.go` 的 `Deps` 中增加：

```go
	// Inner 为空时不注册 /inner 路由（便于单测只验其它路由）。
	Inner *innerapi.API
```

并在 `New` 中 `/health` 之后追加：

```go
	// 内网接口：历史兼容信封 {code:0,msg,data}，无鉴权，靠网络隔离。
	if d.Inner != nil {
		d.Inner.Register(r.Group("/inner"))
	}
```

在 `cmd/server/main.go` 的 `run()` 中，构造 `router.Deps` 之前追加：

```go
	wxClient := wxopen.NewClient()
	componentTokenSvc := component.NewTokenService(componentRepo, mc, wxClient, cfg.Component, logger)
	innerAPI := innerapi.New(innerapi.Deps{
		ComponentToken: componentTokenSvc,
		Logger:         logger,
	})
```

并把 `router.Deps` 补上 `Inner: innerAPI,`，import 补 `internal/innerapi` 与 `pkg/wxopen`。

- [ ] **Step 5: 运行测试与门控并提交**

```bash
go test ./... && go build ./...
gofmt -l . && go vet ./... && golangci-lint run
git add internal/innerapi/ internal/router/router.go cmd/server/main.go
git commit -m "feat(innerapi): /inner/component-access-token 接口

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 5: authorizer_token 表与仓储

**Files:**
- Modify: `sqls/develop/develop.sql`（追加建表）
- Create: `internal/authorizer/model.go`
- Create: `internal/authorizer/repository.go`

**Interfaces:**
- Consumes: `idgen.Generator`、`database.IsDuplicateKey`
- Produces:
  - `authorizer.Token{ID int64; AuthorizerAppID, AccessToken string; ExpiresAt *time.Time; RefreshToken string; RefreshTokenUpdatedAt *time.Time; CreatedAt, UpdatedAt time.Time}`
  - `authorizer.ErrNotFound`
  - `authorizer.NewRepository(db *sql.DB, ids *idgen.Generator) *authorizer.Repository`
  - `(*Repository).GetToken(ctx, appID string) (*Token, error)`
  - `(*Repository).UpsertToken(ctx, t *Token) error`
  - `(*Repository).SaveRefreshToken(ctx, appID, refreshToken string) error` —— 供存量导入与授权回调使用

> **[重要] 本任务无自动化测试**：纯 SQL，开发机无 MySQL，且禁止 mock 框架。
> 以下代码将**未经执行**进入仓库：建表语句、列顺序与 `Scan` 目标、`*time.Time` ↔ `DATETIME(6) NULL` 互转、
> 先查后写与并发撞键回退。**实现时逐字核对 SQL 与结构体字段的对应关系**——没有测试会兜底。
> 参照 Plan 1 Task 11 `internal/component/repository.go` 的同构实现（先查后写 + `IsDuplicateKey` 回退），保持一致。

- [ ] **Step 1: 追加 DDL**

在 `sqls/develop/develop.sql` 末尾追加：

```sql

-- 授权方令牌。与 authorizer 账号信息刻意分表：token 每 2 小时刷一次而账号信息几乎不变，
-- 合表会让高频 UPDATE 一直打在宽行上（行锁 + binlog 体积全为几十字节的 token 买单）。
-- refresh_token 为空或无此行 = 需重新授权。
CREATE TABLE authorizer_token (
  id                       BIGINT       NOT NULL,
  authorizer_appid         VARCHAR(32)  NOT NULL,
  access_token             VARCHAR(512) NOT NULL DEFAULT '',
  expires_at               DATETIME(6)  NULL,
  refresh_token            VARCHAR(512) NOT NULL DEFAULT '',
  refresh_token_updated_at DATETIME(6)  NULL,
  created_at               DATETIME(6)  NOT NULL,
  updated_at               DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_authorizer_token_appid (authorizer_appid)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='授权方令牌';
```

- [ ] **Step 2: 实现模型与仓储**

创建 `internal/authorizer/model.go`：

```go
// Package authorizer 承载授权方（被服务商代管的公众号/小程序）的域逻辑。
package authorizer

import (
	"errors"
	"time"
)

// ErrNotFound 表示该授权方尚无记录（未授权，或存量未导入）。
var ErrNotFound = errors.New("authorizer: not found")

// Token 是一个授权方的令牌记录。
// RefreshToken 为空表示需要重新授权——微信不提供查询 refresh_token 的接口，
// 只有授权推送与 api_query_auth 会下发。
type Token struct {
	ID                    int64
	AuthorizerAppID       string
	AccessToken           string
	ExpiresAt             *time.Time
	RefreshToken          string
	RefreshTokenUpdatedAt *time.Time
	CreatedAt             time.Time
	UpdatedAt             time.Time
}
```

创建 `internal/authorizer/repository.go`：

```go
package authorizer

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/database"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

const ukAuthorizerToken = "uk_authorizer_token_appid"

// Repository 只做 SQL，不含业务判断。
type Repository struct {
	db  *sql.DB
	ids *idgen.Generator
}

// NewRepository 构造仓储。
func NewRepository(db *sql.DB, ids *idgen.Generator) *Repository {
	return &Repository{db: db, ids: ids}
}

// GetToken 按授权方 appid 取令牌记录；不存在返回 ErrNotFound。
func (r *Repository) GetToken(ctx context.Context, appID string) (*Token, error) {
	const q = `SELECT id, authorizer_appid, access_token, expires_at,
		refresh_token, refresh_token_updated_at, created_at, updated_at
		FROM authorizer_token WHERE authorizer_appid = ?`

	var t Token
	err := r.db.QueryRowContext(ctx, q, appID).Scan(
		&t.ID, &t.AuthorizerAppID, &t.AccessToken, &t.ExpiresAt,
		&t.RefreshToken, &t.RefreshTokenUpdatedAt, &t.CreatedAt, &t.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("authorizer.Repository.GetToken(%s): %w", appID, err)
	}
	return &t, nil
}

// UpsertToken 写入令牌记录。先查后写（本项目禁止 ON DUPLICATE KEY UPDATE）：
// 存在则 UPDATE 不取号，不存在才取号 INSERT；并发撞唯一键则回查转 UPDATE。
func (r *Repository) UpsertToken(ctx context.Context, t *Token) error {
	now := time.Now()

	existing, err := r.GetToken(ctx, t.AuthorizerAppID)
	switch {
	case err == nil:
		return r.updateToken(ctx, existing, t, now)
	case !errors.Is(err, ErrNotFound):
		return fmt.Errorf("authorizer.Repository.UpsertToken 查重: %w", err)
	}

	const insertQ = `INSERT INTO authorizer_token
		(id, authorizer_appid, access_token, expires_at, refresh_token,
		 refresh_token_updated_at, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?)`

	insertErr := r.ids.Insert(ctx, "authorizer_token", func(id int64) error {
		if _, err := r.db.ExecContext(ctx, insertQ,
			id, t.AuthorizerAppID, t.AccessToken, t.ExpiresAt, t.RefreshToken,
			t.RefreshTokenUpdatedAt, now, now); err != nil {
			return err
		}
		t.ID = id
		t.CreatedAt = now
		t.UpdatedAt = now
		return nil
	})
	if insertErr == nil {
		return nil
	}

	if !database.IsDuplicateKey(insertErr, ukAuthorizerToken) {
		return fmt.Errorf("authorizer.Repository.UpsertToken(%s): %w", t.AuthorizerAppID, insertErr)
	}
	existing, err = r.GetToken(ctx, t.AuthorizerAppID)
	if err != nil {
		return fmt.Errorf("authorizer.Repository.UpsertToken 冲突后回查: %w", err)
	}
	return r.updateToken(ctx, existing, t, now)
}

func (r *Repository) updateToken(ctx context.Context, existing, t *Token, now time.Time) error {
	const q = `UPDATE authorizer_token
		SET access_token = ?, expires_at = ?, refresh_token = ?, refresh_token_updated_at = ?, updated_at = ?
		WHERE id = ?`

	if _, err := r.db.ExecContext(ctx, q,
		t.AccessToken, t.ExpiresAt, t.RefreshToken, t.RefreshTokenUpdatedAt, now, existing.ID); err != nil {
		return fmt.Errorf("authorizer.Repository.updateToken(%d): %w", existing.ID, err)
	}
	t.ID = existing.ID
	t.CreatedAt = existing.CreatedAt
	t.UpdatedAt = now
	return nil
}

// SaveRefreshToken 只更新 refresh_token，不动 access_token。
// 存量导入与授权回调都走这里——refresh_token 是长期凭据，误清就要商户重新授权。
func (r *Repository) SaveRefreshToken(ctx context.Context, appID, refreshToken string) error {
	now := time.Now()

	existing, err := r.GetToken(ctx, appID)
	switch {
	case err == nil:
		const q = `UPDATE authorizer_token
			SET refresh_token = ?, refresh_token_updated_at = ?, updated_at = ? WHERE id = ?`
		if _, err := r.db.ExecContext(ctx, q, refreshToken, now, now, existing.ID); err != nil {
			return fmt.Errorf("authorizer.Repository.SaveRefreshToken(%s): %w", appID, err)
		}
		return nil
	case !errors.Is(err, ErrNotFound):
		return fmt.Errorf("authorizer.Repository.SaveRefreshToken 查重: %w", err)
	}

	return r.UpsertToken(ctx, &Token{
		AuthorizerAppID:       appID,
		RefreshToken:          refreshToken,
		RefreshTokenUpdatedAt: &now,
	})
}
```

- [ ] **Step 3: 编译确认与质量门控并提交**

```bash
go build ./... && go test ./...
gofmt -l . && go vet ./... && golangci-lint run
git add sqls/develop/develop.sql internal/authorizer/
git commit -m "feat(authorizer): authorizer_token 表与令牌仓储

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 6: 授权方令牌刷新与 /inner/authorizer-access-token

**Files:**
- Create: `pkg/wxopen/authorizer.go`
- Create: `internal/authorizer/tokenservice.go`
- Modify: `internal/innerapi/handler.go`（加接口）
- Modify: `cmd/server/main.go`（装配）
- Test: `pkg/wxopen/authorizer_test.go`
- Test: `internal/innerapi/handler_test.go`（增补用例）

**Interfaces:**
- Consumes: `wxopen.Client`、`token.Refresher`、`authorizer.Repository`、`component.TokenService`
- Produces:
  - `(*wxopen.Client).AuthorizerAccessToken(ctx, componentAppID, componentToken, authorizerAppID, refreshToken string) (accessToken, newRefreshToken string, expiresIn int, err error)`
  - `authorizer.ErrNeedReauth` —— 无 refresh_token，需重新授权
  - `authorizer.NewTokenService(repo *Repository, mc cache.Cache, wx *wxopen.Client, comp ComponentTokenProvider, componentAppID string, logger *slog.Logger) *authorizer.TokenService`
  - `(*authorizer.TokenService).Token(ctx, appID string) (string, error)`
  - `authorizer.ComponentTokenProvider` 接口：`Token(ctx) (string, error)`
  - `innerapi.Deps` 增加 `AuthorizerToken AuthorizerTokenProvider`；`innerapi.AuthorizerTokenProvider` 接口：`Token(ctx, appID string) (string, error)`

- [ ] **Step 1: 写 wxopen 侧失败测试**

创建 `pkg/wxopen/authorizer_test.go`：

```go
package wxopen_test

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

func TestAuthorizerAccessToken(t *testing.T) {
	var gotBody map[string]string
	var gotQuery string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/cgi-bin/component/api_authorizer_token" {
			t.Errorf("path = %s", r.URL.Path)
		}
		gotQuery = r.URL.Query().Get("component_access_token")
		raw, _ := io.ReadAll(r.Body)
		_ = json.Unmarshal(raw, &gotBody)
		_, _ = w.Write([]byte(`{"authorizer_access_token":"atok","authorizer_refresh_token":"newrt","expires_in":7200}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	at, rt, expiresIn, err := c.AuthorizerAccessToken(context.Background(), "compid", "ctok", "authid", "oldrt")
	if err != nil {
		t.Fatalf("AuthorizerAccessToken() error = %v", err)
	}
	if at != "atok" || rt != "newrt" || expiresIn != 7200 {
		t.Fatalf("= %q/%q/%d", at, rt, expiresIn)
	}
	// component_access_token 走 query，三个业务字段走 body——微信协议如此。
	if gotQuery != "ctok" {
		t.Fatalf("query component_access_token = %q, want ctok", gotQuery)
	}
	if gotBody["component_appid"] != "compid" ||
		gotBody["authorizer_appid"] != "authid" ||
		gotBody["authorizer_refresh_token"] != "oldrt" {
		t.Fatalf("请求体 = %v", gotBody)
	}
}
```

- [ ] **Step 2: 运行确认失败 → 实现 wxopen 侧**

Run: `go test ./pkg/wxopen/ -run TestAuthorizerAccessToken -v` → FAIL

创建 `pkg/wxopen/authorizer.go`：

```go
package wxopen

import (
	"context"
	"net/url"
)

const pathAuthorizerToken = "/cgi-bin/component/api_authorizer_token"

type authorizerTokenReq struct {
	ComponentAppID         string `json:"component_appid"`
	AuthorizerAppID        string `json:"authorizer_appid"`
	AuthorizerRefreshToken string `json:"authorizer_refresh_token"`
}

type authorizerTokenResp struct {
	AuthorizerAccessToken  string `json:"authorizer_access_token"`
	AuthorizerRefreshToken string `json:"authorizer_refresh_token"`
	ExpiresIn              int    `json:"expires_in"`
}

// AuthorizerAccessToken 用 refresh_token 换授权方令牌。
//
// 注意微信会**下发新的 refresh_token**，必须落库覆盖旧值——
// 丢了它就只能让商户重新授权（微信不提供查询接口）。
func (c *Client) AuthorizerAccessToken(ctx context.Context, componentAppID, componentToken, authorizerAppID, refreshToken string) (string, string, int, error) {
	q := url.Values{"component_access_token": {componentToken}}
	req := authorizerTokenReq{
		ComponentAppID:         componentAppID,
		AuthorizerAppID:        authorizerAppID,
		AuthorizerRefreshToken: refreshToken,
	}
	var resp authorizerTokenResp
	if err := c.PostJSON(ctx, pathAuthorizerToken, q, req, &resp); err != nil {
		return "", "", 0, err
	}
	return resp.AuthorizerAccessToken, resp.AuthorizerRefreshToken, resp.ExpiresIn, nil
}
```

- [ ] **Step 3: 实现授权方令牌服务**

创建 `internal/authorizer/tokenservice.go`：

```go
package authorizer

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"sync"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/token"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

const (
	tokenEarlyRefresh    = 10 * time.Minute
	tokenLockTTL         = 30 * time.Second
	tokenExpirySafetyPad = 5 * time.Minute
)

// ErrNeedReauth 表示本地没有该授权方的 refresh_token，无法换取令牌，
// 只能让商户重新走一次授权。存量未导入时也会遇到。
var ErrNeedReauth = errors.New("authorizer: 缺少 refresh_token，需重新授权")

// ComponentTokenProvider 提供服务商令牌（换授权方令牌时要带上）。
type ComponentTokenProvider interface {
	Token(ctx context.Context) (string, error)
}

// TokenService 提供授权方级 access_token。每个授权方一台刷新状态机，按 appid 缓存复用。
type TokenService struct {
	repo           *Repository
	mc             cache.Cache
	wx             *wxopen.Client
	comp           ComponentTokenProvider
	componentAppID string
	logger         *slog.Logger

	mu         sync.Mutex
	refreshers map[string]*token.Refresher
}

// NewTokenService 构造服务。
func NewTokenService(repo *Repository, mc cache.Cache, wx *wxopen.Client, comp ComponentTokenProvider, componentAppID string, logger *slog.Logger) *TokenService {
	return &TokenService{
		repo:           repo,
		mc:             mc,
		wx:             wx,
		comp:           comp,
		componentAppID: componentAppID,
		logger:         logger,
		refreshers:     make(map[string]*token.Refresher),
	}
}

// Token 返回指定授权方当前可用的令牌。
func (s *TokenService) Token(ctx context.Context, appID string) (string, error) {
	if appID == "" {
		return "", fmt.Errorf("authorizer.TokenService.Token: appid 为空")
	}
	return s.refresherFor(appID).Value(ctx)
}

// Invalidate 作废某授权方的缓存令牌，用于 40001 自愈。
func (s *TokenService) Invalidate(ctx context.Context, appID string) error {
	return s.refresherFor(appID).Invalidate(ctx)
}

func (s *TokenService) refresherFor(appID string) *token.Refresher {
	s.mu.Lock()
	defer s.mu.Unlock()

	if r, ok := s.refreshers[appID]; ok {
		return r
	}

	store := &authorizerTokenStore{repo: s.repo, appID: appID}
	fetch := func(ctx context.Context) (string, time.Time, error) {
		rec, err := s.repo.GetToken(ctx, appID)
		if errors.Is(err, ErrNotFound) {
			return "", time.Time{}, ErrNeedReauth
		}
		if err != nil {
			return "", time.Time{}, fmt.Errorf("authorizer.TokenService 读 refresh_token: %w", err)
		}
		if rec.RefreshToken == "" {
			return "", time.Time{}, ErrNeedReauth
		}

		compToken, err := s.comp.Token(ctx)
		if err != nil {
			return "", time.Time{}, fmt.Errorf("authorizer.TokenService 取服务商令牌: %w", err)
		}

		at, newRT, expiresIn, err := s.wx.AuthorizerAccessToken(ctx, s.componentAppID, compToken, appID, rec.RefreshToken)
		if err != nil {
			return "", time.Time{}, err
		}

		// 微信会下发新的 refresh_token，必须覆盖落库——丢了只能让商户重新授权。
		if newRT != "" && newRT != rec.RefreshToken {
			if err := s.repo.SaveRefreshToken(ctx, appID, newRT); err != nil {
				return "", time.Time{}, fmt.Errorf("authorizer.TokenService 保存新 refresh_token: %w", err)
			}
		}

		expiresAt := time.Now().Add(time.Duration(expiresIn) * time.Second)
		if expiresIn > 0 && time.Duration(expiresIn)*time.Second > tokenExpirySafetyPad {
			expiresAt = expiresAt.Add(-tokenExpirySafetyPad)
		}
		return at, expiresAt, nil
	}

	r := token.New(s.mc, token.Config{
		CacheKey: "wxc:authz:token:" + appID,
		LockKey:  "wxc:authz:token:lock:" + appID,
		Early:    tokenEarlyRefresh,
		LockTTL:  tokenLockTTL,
	}, fetch, store, s.logger)

	s.refreshers[appID] = r
	return r
}

// authorizerTokenStore 把 authorizer_token 表接成 token.Store。
type authorizerTokenStore struct {
	repo  *Repository
	appID string
}

func (s *authorizerTokenStore) Load(ctx context.Context) (string, time.Time, error) {
	rec, err := s.repo.GetToken(ctx, s.appID)
	if errors.Is(err, ErrNotFound) {
		return "", time.Time{}, token.ErrNoStored
	}
	if err != nil {
		return "", time.Time{}, err
	}
	if rec.AccessToken == "" || rec.ExpiresAt == nil {
		return "", time.Time{}, token.ErrNoStored
	}
	return rec.AccessToken, *rec.ExpiresAt, nil
}

func (s *authorizerTokenStore) Save(ctx context.Context, value string, expiresAt time.Time) error {
	exp := expiresAt

	// 只更新 access_token 相关字段，绝不覆盖 refresh_token：
	// UpsertToken 会写全部字段，这里必须先读回现有 refresh_token 带上。
	existing, err := s.repo.GetToken(ctx, s.appID)
	if err != nil && !errors.Is(err, ErrNotFound) {
		return err
	}
	rec := &Token{
		AuthorizerAppID: s.appID,
		AccessToken:     value,
		ExpiresAt:       &exp,
	}
	if existing != nil {
		rec.RefreshToken = existing.RefreshToken
		rec.RefreshTokenUpdatedAt = existing.RefreshTokenUpdatedAt
	}
	return s.repo.UpsertToken(ctx, rec)
}
```

- [ ] **Step 4: 加 /inner/authorizer-access-token**

在 `internal/innerapi/handler.go` 增加：

```go
// AuthorizerTokenProvider 提供授权方令牌。
type AuthorizerTokenProvider interface {
	Token(ctx context.Context, appID string) (string, error)
}
```

`Deps` 增加 `AuthorizerToken AuthorizerTokenProvider`；`Register` 增加：

```go
	g.GET("/authorizer-access-token", a.authorizerAccessToken)
```

新增处理器：

```go
func (a *API) authorizerAccessToken(c *gin.Context) {
	appID := c.Query("appid")
	if appID == "" {
		httpx.InnerFail(c, httpx.InnerCodeBadRequest, "缺少 appid 参数")
		return
	}

	tok, err := a.deps.AuthorizerToken.Token(c.Request.Context(), appID)
	if err != nil {
		switch {
		case errors.Is(err, authorizer.ErrNeedReauth):
			a.deps.Logger.Warn("inner: 授权方缺少 refresh_token", "appid", appID)
			httpx.InnerFail(c, httpx.InnerCodeAuthorizerNotFound, "授权方不存在或需重新授权")
		case errors.Is(err, component.ErrTicketNotReady):
			httpx.InnerFail(c, httpx.InnerCodeTicketNotReady, "component_verify_ticket 尚未就绪")
		default:
			a.deps.Logger.Error("inner: 取 authorizer token 失败", "appid", appID, "err", err)
			httpx.InnerFail(c, httpx.InnerCodeWechatAPIFailed, "获取 authorizer_access_token 失败")
		}
		return
	}
	httpx.InnerOK(c, gin.H{"token": tok})
}
```

在 `internal/innerapi/handler_test.go` 增补三个用例：成功返回 `{"code":0,...,"data":{"token":"atok"}}`、
缺 appid 返回 1004、`ErrNeedReauth` 返回 1002。

- [ ] **Step 5: main 装配、测试、门控并提交**

在 `cmd/server/main.go` 追加：

```go
	authorizerRepo := authorizer.NewRepository(db, ids)
	authorizerTokenSvc := authorizer.NewTokenService(
		authorizerRepo, mc, wxClient, componentTokenSvc, cfg.Component.AppID, logger)
```

并把 `innerapi.Deps` 补上 `AuthorizerToken: authorizerTokenSvc,`。

```bash
go test ./... && go build ./...
gofmt -l . && go vet ./... && golangci-lint run
git add pkg/wxopen/ internal/authorizer/ internal/innerapi/ cmd/server/main.go
git commit -m "feat(authorizer): 授权方令牌刷新与 /inner/authorizer-access-token

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 7: admin-cli 与存量导入

**Files:**
- Create: `cmd/admin-cli/main.go`
- Create: `cmd/admin-cli/importlegacy.go`
- Test: `cmd/admin-cli/importlegacy_test.go`

**Interfaces:**
- Consumes: `config.Load`、`database.Open`、`cache.New`、`idgen.New`、`authorizer.Repository`
- Produces:
  - `admin-cli import-legacy --schema <老库schema名> [--dry-run]`
  - `legacyDSN(base config.DBConfig, schema string) string` —— 复用同一 host/port/user/password，只换库名（可单测）

> **[重要] 存量导入是 S2 的硬前置**：微信**不提供**查询 `refresh_token` 的接口
> （只有授权推送与 `api_query_auth` 会下发），`api_get_authorizer_list` 只返回 appid 列表。
> 不导入就意味着存量授权方全部要重新授权。**必须在 Java 侧打开 `use-wx-component` 之前跑完。**

> **[重要] 本任务的导入逻辑无自动化测试**（需要两个真实库）。可单测的只有 `legacyDSN` 的拼装。
> 导入 SQL 与字段映射将**未经执行**进入仓库，已登记。

- [ ] **Step 1: 写可测部分的失败测试**

创建 `cmd/admin-cli/importlegacy_test.go`：

```go
package main

import (
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
)

// 只传 schema 名，其余连接参数复用本服务的配置——用户明确要求的形态。
func TestLegacyDSNReusesCredentialsAndSwapsSchema(t *testing.T) {
	base := config.DBConfig{
		Host: "10.0.0.1", Port: 3307, User: "root", Password: "pw", Name: "wx_component_pro",
	}

	got := legacyDSN(base, "fast_wx_cms")
	want := "root:pw@tcp(10.0.0.1:3307)/fast_wx_cms?parseTime=true&charset=utf8mb4&loc=Local"
	if got != want {
		t.Fatalf("legacyDSN() = %q, want %q", got, want)
	}
	// 原配置不得被改动。
	if base.Name != "wx_component_pro" {
		t.Fatalf("base.Name 被修改为 %q", base.Name)
	}
}
```

- [ ] **Step 2: 运行确认失败**

Run: `go test ./cmd/admin-cli/ -v`
Expected: FAIL —— `undefined: legacyDSN`

- [ ] **Step 3: 实现 admin-cli 骨架**

创建 `cmd/admin-cli/main.go`：

```go
// Command admin-cli 是运维命令行工具。
//
// [重要] 所有一次性脚本、运维工具、数据回填命令统一作为本程序的子命令，
// 禁止新建独立 cmd/<name>/main.go 二进制——少一个部署产物，且共用 .env 与依赖装配。
package main

import (
	"context"
	"fmt"
	"log/slog"
	"os"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/database"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

func main() {
	if err := run(); err != nil {
		fmt.Fprintf(os.Stderr, "admin-cli: %v\n", err)
		os.Exit(1)
	}
}

func usage() string {
	return `usage: admin-cli <command> [flags]

commands:
  import-legacy --schema <老库schema> [--dry-run]
        从老服务（fast-wx-cms）库导入存量授权方的 refresh_token。
        连接参数复用本服务配置，只需指定 schema 名。
        [重要] 必须在 Java 侧打开 use-wx-component 之前跑完。
`
}

func run() error {
	if len(os.Args) < 2 {
		fmt.Print(usage())
		return fmt.Errorf("缺少子命令")
	}

	cfg, err := config.Load()
	if err != nil {
		return err
	}
	logger, err := config.NewLogger(cfg.Log)
	if err != nil {
		return err
	}
	slog.SetDefault(logger)

	ctx := context.Background()

	db, err := database.Open(ctx, cfg.DB)
	if err != nil {
		return err
	}
	defer func() { _ = db.Close() }() //nolint:errcheck // 进程退出时释放连接池，关闭错误无处可报

	mc, err := cache.New(cfg.Cache)
	if err != nil {
		return err
	}
	ids := idgen.New(mc, cfg.IDGen.Offset, cfg.IDGen.Step)

	switch os.Args[1] {
	case "import-legacy":
		return importLegacy(ctx, cfg, db, ids, logger, os.Args[2:])
	default:
		fmt.Print(usage())
		return fmt.Errorf("未知子命令 %q", os.Args[1])
	}
}
```

创建 `cmd/admin-cli/importlegacy.go`：

```go
package main

import (
	"context"
	"database/sql"
	"flag"
	"fmt"
	"log/slog"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authorizer"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

// legacyDSN 复用本服务的连接参数，只把库名换成老库 schema。
// 用户要求只传 schema：host/port/user/password 两边相同。
func legacyDSN(base config.DBConfig, schema string) string {
	base.Name = schema // 值拷贝，不影响调用方
	return base.DSN()
}

// importLegacy 从老库导入存量授权方的 refresh_token。
//
// 为什么必须导入：微信不提供查询 refresh_token 的接口，只有授权推送与 api_query_auth 会下发；
// api_get_authorizer_list 只返回 appid 列表。不导入就得让所有存量商户重新授权。
func importLegacy(ctx context.Context, cfg *config.Config, db *sql.DB, ids *idgen.Generator, logger *slog.Logger, args []string) error {
	fs := flag.NewFlagSet("import-legacy", flag.ContinueOnError)
	schema := fs.String("schema", "", "老服务库的 schema 名（连接参数复用本服务配置）")
	dryRun := fs.Bool("dry-run", false, "只统计不写入")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if *schema == "" {
		return fmt.Errorf("import-legacy: 必须指定 --schema")
	}

	legacy, err := sql.Open("mysql", legacyDSN(cfg.DB, *schema))
	if err != nil {
		return fmt.Errorf("import-legacy: 打开老库: %w", err)
	}
	defer func() { _ = legacy.Close() }() //nolint:errcheck // 只读连接，关闭错误无处可报

	if err := legacy.PingContext(ctx); err != nil {
		return fmt.Errorf("import-legacy: 连接老库 %s: %w", *schema, err)
	}

	// 老库表名来自 fast-wx-cms：wx_authorization_info 存授权 token。
	const q = `SELECT authorizer_appid, authorizer_refresh_token
		FROM wx_authorization_info
		WHERE authorizer_refresh_token IS NOT NULL AND authorizer_refresh_token <> ''`

	rows, err := legacy.QueryContext(ctx, q)
	if err != nil {
		return fmt.Errorf("import-legacy: 查询老库: %w", err)
	}
	defer rows.Close() //nolint:errcheck // 只读游标

	repo := authorizer.NewRepository(db, ids)

	var scanned, imported, skipped int
	for rows.Next() {
		var appID, refreshToken string
		if err := rows.Scan(&appID, &refreshToken); err != nil {
			return fmt.Errorf("import-legacy: 扫描行: %w", err)
		}
		scanned++

		if appID == "" || refreshToken == "" {
			skipped++
			continue
		}
		if *dryRun {
			imported++
			continue
		}
		if err := repo.SaveRefreshToken(ctx, appID, refreshToken); err != nil {
			return fmt.Errorf("import-legacy: 写入 %s: %w", appID, err)
		}
		imported++
	}
	if err := rows.Err(); err != nil {
		return fmt.Errorf("import-legacy: 遍历结果集: %w", err)
	}

	// 凭据本身绝不打日志，只报计数。
	logger.Info("import-legacy 完成",
		"schema", *schema, "dry_run", *dryRun,
		"scanned", scanned, "imported", imported, "skipped", skipped)
	fmt.Printf("扫描 %d 行，导入 %d 个授权方，跳过 %d 行（dry-run=%v）\n", scanned, imported, skipped, *dryRun)

	return nil
}
```

- [ ] **Step 4: 运行测试与门控并提交**

```bash
go test ./cmd/admin-cli/ -v
go test ./... && go build ./...
gofmt -l . && go vet ./... && golangci-lint run
git add cmd/admin-cli/
git commit -m "feat(admin-cli): 存量授权方 refresh_token 导入

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 8: 令牌失效自愈的 facade

**Files:**
- Create: `pkg/wxopen/api.go`
- Test: `pkg/wxopen/api_test.go`

**Interfaces:**
- Consumes: `wxopen.Client`
- Produces:
  - `wxopen.TokenProvider` 接口：`ComponentToken(ctx) (string, error)`、`InvalidateComponentToken(ctx) error`
  - `wxopen.NewComponentAPI(c *Client, tp TokenProvider) *ComponentAPI`
  - `(*ComponentAPI).PostWithToken(ctx, path string, reqBody, out any) error` —— 自动注入 token，遇 40001/42001/40014 作废后**重试一次**

- [ ] **Step 1: 写失败的测试**

创建 `pkg/wxopen/api_test.go`：

```go
package wxopen_test

import (
	"context"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

type fakeTokenProvider struct {
	tokens      []string
	idx         int32
	invalidated int32
}

func (f *fakeTokenProvider) ComponentToken(context.Context) (string, error) {
	i := atomic.LoadInt32(&f.idx)
	if int(i) >= len(f.tokens) {
		return f.tokens[len(f.tokens)-1], nil
	}
	return f.tokens[i], nil
}

func (f *fakeTokenProvider) InvalidateComponentToken(context.Context) error {
	atomic.AddInt32(&f.invalidated, 1)
	atomic.AddInt32(&f.idx, 1)
	return nil
}

// 40001 必须触发「作废缓存 → 重取 → 重试一次」，且只重试一次。
func TestPostWithTokenSelfHealsOnce(t *testing.T) {
	var calls int32
	var seenTokens []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		n := atomic.AddInt32(&calls, 1)
		seenTokens = append(seenTokens, r.URL.Query().Get("access_token"))
		if n == 1 {
			_, _ = w.Write([]byte(`{"errcode":40001,"errmsg":"invalid credential"}`))
			return
		}
		_, _ = w.Write([]byte(`{"errcode":0,"ok":true}`))
	}))
	defer srv.Close()

	tp := &fakeTokenProvider{tokens: []string{"stale", "fresh"}}
	api := wxopen.NewComponentAPI(wxopen.NewClient(wxopen.WithBaseURL(srv.URL)), tp)

	var out struct {
		OK bool `json:"ok"`
	}
	if err := api.PostWithToken(context.Background(), "/wxa/anything", nil, &out); err != nil {
		t.Fatalf("PostWithToken() error = %v", err)
	}
	if got := atomic.LoadInt32(&calls); got != 2 {
		t.Fatalf("上游被调用 %d 次, want 2（首次失败 + 重试一次）", got)
	}
	if got := atomic.LoadInt32(&tp.invalidated); got != 1 {
		t.Fatalf("Invalidate 调用 %d 次, want 1", got)
	}
	if len(seenTokens) != 2 || seenTokens[0] != "stale" || seenTokens[1] != "fresh" {
		t.Fatalf("送出的 token 序列 = %v, want [stale fresh]", seenTokens)
	}
}

// 持续 40001 不得无限重试——只重试一次就放弃。
func TestPostWithTokenRetriesOnlyOnce(t *testing.T) {
	var calls int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		atomic.AddInt32(&calls, 1)
		_, _ = w.Write([]byte(`{"errcode":40001,"errmsg":"invalid credential"}`))
	}))
	defer srv.Close()

	tp := &fakeTokenProvider{tokens: []string{"a", "b", "c"}}
	api := wxopen.NewComponentAPI(wxopen.NewClient(wxopen.WithBaseURL(srv.URL)), tp)

	var out struct{}
	if err := api.PostWithToken(context.Background(), "/wxa/anything", nil, &out); err == nil {
		t.Fatal("PostWithToken() error = nil, want 持续 40001 应最终失败")
	}
	if got := atomic.LoadInt32(&calls); got != 2 {
		t.Fatalf("上游被调用 %d 次, want 2（不得无限重试）", got)
	}
}

// 非 token 类错误不得触发自愈重试。
func TestPostWithTokenDoesNotRetryOtherErrors(t *testing.T) {
	var calls int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		atomic.AddInt32(&calls, 1)
		_, _ = w.Write([]byte(`{"errcode":40013,"errmsg":"invalid appid"}`))
	}))
	defer srv.Close()

	tp := &fakeTokenProvider{tokens: []string{"a"}}
	api := wxopen.NewComponentAPI(wxopen.NewClient(wxopen.WithBaseURL(srv.URL)), tp)

	var out struct{}
	if err := api.PostWithToken(context.Background(), "/x", nil, &out); err == nil {
		t.Fatal("error = nil, want 40013 冒泡")
	}
	if got := atomic.LoadInt32(&calls); got != 1 {
		t.Fatalf("上游被调用 %d 次, want 1（非 token 错误不得重试）", got)
	}
	if got := atomic.LoadInt32(&tp.invalidated); got != 0 {
		t.Fatalf("Invalidate 调用 %d 次, want 0", got)
	}
}
```

- [ ] **Step 2: 运行确认失败 → 实现 facade**

Run: `go test ./pkg/wxopen/ -run TestPostWithToken -v` → FAIL

创建 `pkg/wxopen/api.go`：

```go
package wxopen

import (
	"context"
	"net/url"
)

// TokenProvider 供 facade 取用与作废服务商令牌。
// 接口定义在消费方（本包），由 internal/component 实现——本包不 import internal。
type TokenProvider interface {
	ComponentToken(ctx context.Context) (string, error)
	InvalidateComponentToken(ctx context.Context) error
}

// ComponentAPI 是需要 component_access_token 的接口 facade：
// 自动注入 token，并在令牌失效时作废缓存、重取、**重试一次**。
type ComponentAPI struct {
	c  *Client
	tp TokenProvider
}

// NewComponentAPI 构造 facade。
func NewComponentAPI(c *Client, tp TokenProvider) *ComponentAPI {
	return &ComponentAPI{c: c, tp: tp}
}

// PostWithToken 带 token POST。只重试一次：微信的 token 类错误若持续出现，
// 无限重试只会把接口打爆并放大故障。
func (a *ComponentAPI) PostWithToken(ctx context.Context, path string, reqBody, out any) error {
	err := a.postOnce(ctx, path, reqBody, out)
	if err == nil || !IsTokenInvalid(err) {
		return err
	}
	if invErr := a.tp.InvalidateComponentToken(ctx); invErr != nil {
		return invErr
	}
	return a.postOnce(ctx, path, reqBody, out)
}

func (a *ComponentAPI) postOnce(ctx context.Context, path string, reqBody, out any) error {
	tok, err := a.tp.ComponentToken(ctx)
	if err != nil {
		return err
	}
	return a.c.PostJSON(ctx, path, url.Values{"access_token": {tok}}, reqBody, out)
}
```

- [ ] **Step 3: 让 component.TokenService 实现 TokenProvider**

在 `internal/component/tokenservice.go` 追加：

```go
// ComponentToken 实现 wxopen.TokenProvider。
func (s *TokenService) ComponentToken(ctx context.Context) (string, error) { return s.Token(ctx) }

// InvalidateComponentToken 实现 wxopen.TokenProvider。
func (s *TokenService) InvalidateComponentToken(ctx context.Context) error { return s.Invalidate(ctx) }
```

- [ ] **Step 4: 测试、门控并提交**

```bash
go test ./... && go build ./...
gofmt -l . && go vet ./... && golangci-lint run
git add pkg/wxopen/ internal/component/
git commit -m "feat(wxopen): 令牌失效自愈的 facade（作废+重取+重试一次）

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

## 完成标志

- `go test ./...` 全绿（含 `internal/token` 的 `-race`），三项质量门控零问题
- `go build ./...` 通过，`admin-cli` 与 `server` 两个二进制都能编译
- `/inner/component-access-token` 与 `/inner/authorizer-access-token` 按兼容契约返回

以下依赖真实环境，本轮无法在开发机验证：

- 真正从微信签出 token（需服务商凭据）
- 存量导入（需老库）
- 多实例下的分布式锁行为（需 Redis）

即能力清单的 **S1 + S2 完成标志：Java 侧可打开 `use-wx-component`，全部 token 走本服务** ——
代码层面完成，**真实链路验证与存量导入待环境就绪**。

## 上线顺序（务必按此执行）

1. 部署本服务，确认 `/wx/isv/callback.do` 能持续收到 ticket（Plan 1 的 S0 标志）
2. 跑 `admin-cli import-legacy --schema <老库> --dry-run` 核对数量，再去掉 `--dry-run` 正式导入
3. 验证 `/inner/component-access-token` 与 `/inner/authorizer-access-token` 返回 `code:0`
4. **最后**才在 Java 侧打开 `use-wx-component`

顺序颠倒（先开开关再导入）会让老授权方直接签不出 token。

## 下一份计划

Plan 3 覆盖 S3 + code2session：预授权码、授权页链接、`auth_code` 换授权信息、授权方账号信息与权限集落库、
`authorized`/`updateauthorized`/`unauthorized` 三个事件处理器、`api_get_authorizer_list` 对账、
`POST /inner/code2session`。完成标志：新授权只在本服务落库。
