# Plan 3：S3 + code2session（授权链路）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让新授权只在本服务落库——商户扫码授权后，授权方账号信息、权限集与两种令牌全部由本服务接管，不再依赖 Java 老服务。

**Architecture:** 新增 `authorizer` 账号表（与已有的 `authorizer_token` 分表）与 `internal/authflow` 授权链路域。
`pkg/wxopen` 补四个接口（预授权码、`api_query_auth`、`api_get_authorizer_info`、`code2session`）。
三个授权事件处理器注册进 S0 建好的回调管线。对账命令进 `admin-cli`。

**Tech Stack:** Go 1.25.7 · Gin · `database/sql`（纯 SQL，无 ORM）· MySQL 8.0 · Redis · `log/slog`

**上游文档：** 设计见 `docs/superpowers/specs/2026-08-14-s0-s3-component-foundation-design.md` §8（授权链路）、§9.2（`authorizer` 表）、§10（`/inner` 契约）。
能力基线见 `docs/capability-inventory.md` §1.2。S0、S1、S2 已完成。

## Global Constraints

- **代码位置**：全部在 `wx-component-pro-server` 子模块内（分支 `develop`）。路径均为该子模块内相对路径。
- **Go 版本** `1.25.7`；模块路径 `gitee.com/qiuxsgit/wx-component-pro-server`。
- **质量门控**：每个 Task 提交前 `gofmt -l .`（无输出）、`go vet ./...`、`golangci-lint run` 三项零问题。
- **主键**：`BIGINT NOT NULL`（**有符号，禁 UNSIGNED**），禁 `AUTO_INCREMENT`，idgen 取号，Go 侧 `int64`。
- **数据库**：`InnoDB` · `utf8mb4` · `utf8mb4_unicode_ci` · **禁外键** · 时间列 `DATETIME(6)` · DSN 带 `parseTime=true`。
- **[重要] 禁止 `INSERT ... ON DUPLICATE KEY UPDATE` 与 `REPLACE INTO`**：先查后写，并发撞唯一键用
  `database.IsDuplicateKey(err, "<索引名>")` 判定后回查转 UPDATE。
- **[重要，Plan 2 的血的教训] 仓储写入一律用窄方法，禁止全覆盖的 `Upsert`**：
  Plan 2 里 `authorizer_token` 的全覆盖 `UpsertToken` 两次发作（漏带字段静默清空、读回—写回 lost update），
  最终被删除改成两个窄方法。**本计划的 `authorizer` 表从第一天就只提供窄方法**：
  一个方法只 SET 它职责范围内的列，"漏带字段"在 SQL 层面就不可能清空别的列。
- **分层**：service 层不得 import `net/http` 或 gin；`pkg/` 不得 import 任何 `internal/` 包。
- **Context**：所有做 I/O 的函数第一参数为 `context.Context`。
- **错误**：`fmt.Errorf("pkg.Func: %w", err)` 包装；生产代码不得用 `_` 静默丢弃错误，
  除非同一行有 `//nolint:errcheck // <理由>` 注释（**不约束 `_test.go`**）。
- **[重要] 凭据安全**：`auth_code`、`pre_auth_code`、`session_key`、`refresh_token`、`access_token`
  **一律不进日志**（必须打时只留长度）、不进错误信息、不进 HTTP 响应（除非是该接口的正当返回值）。
  **注意 `pkg/wxopen` 的传输层已剥离 `*url.Error` 的完整 URL**（Plan 2 的 C1），不要绕开它自己拼错误。
- **[重要] `/inner` 信封是 `{code:0,msg,data}` 兼容契约**，字段名与顺序不可改；`code != 0` 即失败。
  错误码固定：1001 ticket 未就绪 / 1002 授权方不存在或需重新授权 / 1003 微信接口失败（`msg` 带 errcode+errmsg）/ 1004 参数错误。
- **测试**：表驱动；fake/stub 实现接口，**不引入 mock 框架**。
- **[重要] 本轮不写集成测试**：开发机无 Redis/MySQL/微信凭据，不建 `//go:build integration` 文件，
  **不得引入 mock 框架绕开**。凡脱离真服务无法覆盖的代码，在对应任务里注明「未经执行进入仓库」。
  **纯逻辑必须单测覆盖到位**——URL 构建、事件路由、字段映射都属纯逻辑，不得借环境限制放松。
- **[重要] 测试要断言"怎么做到的"，不只断言结果**：Plan 1/2 有四次教训是测试全绿却守不住性质
  （断言了返回值却没断言产生方式）。凡是"不阻塞""只调一次""不碰某列"这类性质，
  测试必须能在实现被改坏时失败——写完请自问一次「把实现改成错的，这个测试会红吗」。
- **不推送**：只做本地提交；父仓子模块指针由控制方同步。
- **提交署名**：commit message 末尾加 `Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>`。

---

### Task 1: authorizer 账号表与窄方法仓储

**Files:**
- Modify: `sqls/develop/develop.sql`（追加建表）
- Create: `internal/authorizer/profile.go`（账号结构体）
- Modify: `internal/authorizer/repository.go`（追加账号相关方法）

**Interfaces:**
- Consumes: `idgen.Generator`、`database.IsDuplicateKey`
- Produces:
  - `authorizer.Profile{ID int64; AppID string; AccountType, ServiceType, VerifyType int8; NickName, HeadImg, UserName, Alias, PrincipalName string; FuncIDs []int; RawInfo []byte; AuthStatus int8; AuthorizedAt, UnauthorizedAt *time.Time; CreatedAt, UpdatedAt time.Time}`
  - 常量 `AuthStatusAuthorized int8 = 1`、`AuthStatusUnauthorized int8 = 0`
  - `(*Repository).GetProfile(ctx, appID string) (*Profile, error)` —— 不存在返 `ErrNotFound`
  - `(*Repository).SaveProfile(ctx, p *Profile) error` —— **只写账号信息列**（不碰 auth_status / 时间戳列）
  - `(*Repository).SetAuthStatus(ctx, appID string, status int8, at time.Time) error` —— **只写状态与对应时间列**
  - `(*Repository).ListAppIDs(ctx) ([]string, error)` —— 对账用

> **[重要] 本任务无自动化测试**（无 MySQL，禁 mock 框架）。DDL 与 SQL 逐字核对是唯一保障。
> 参照 `internal/component/repository.go` 与本包已有的 `SaveRefreshToken`/`SaveAccessToken` 保持同构。

- [ ] **Step 1: 追加 DDL**

在 `sqls/develop/develop.sql` 末尾追加：

```sql

-- 授权方账号信息。与 authorizer_token 分表：账号信息几乎不变，token 每 2 小时刷一次，
-- 合表会让高频 UPDATE 一直打在宽行上。
-- func_ids 与 raw_info 用 JSON：权限集的查询模式只有「按 appid 取全部」，
-- 从没有「按 func_id 反查授权方」；微信的 authorizer_info 字段多且会加，
-- 快照 + 提取高频列比宽表抗改动。
CREATE TABLE authorizer (
  id               BIGINT       NOT NULL,
  appid            VARCHAR(32)  NOT NULL,
  account_type     TINYINT      NOT NULL DEFAULT 0 COMMENT '1 公众号 / 2 小程序',
  nick_name        VARCHAR(128) NOT NULL DEFAULT '',
  head_img         VARCHAR(512) NOT NULL DEFAULT '',
  user_name        VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '授权方原始 ID',
  alias            VARCHAR(64)  NOT NULL DEFAULT '',
  principal_name   VARCHAR(128) NOT NULL DEFAULT '' COMMENT '主体名称',
  service_type     TINYINT      NOT NULL DEFAULT 0,
  verify_type      TINYINT      NOT NULL DEFAULT 0,
  func_ids         JSON         NULL COMMENT '权限集，如 [1,2,4,15]',
  raw_info         JSON         NULL COMMENT 'api_get_authorizer_info 原文快照',
  auth_status      TINYINT      NOT NULL DEFAULT 1 COMMENT '1 已授权 / 0 已取消',
  authorized_at    DATETIME(6)  NULL,
  unauthorized_at  DATETIME(6)  NULL,
  created_at       DATETIME(6)  NOT NULL,
  updated_at       DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_authorizer_appid (appid),
  KEY idx_authorizer_status (auth_status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='授权方账号信息';
```

- [ ] **Step 2: 实现 Profile 与三个窄方法**

创建 `internal/authorizer/profile.go`：

```go
package authorizer

import "time"

// 授权状态。
const (
	AuthStatusUnauthorized int8 = 0
	AuthStatusAuthorized   int8 = 1
)

// Profile 是授权方的账号信息。
//
// FuncIDs 与 RawInfo 落 JSON 列：权限集只按 appid 整取，从没有按 func_id 反查的需求；
// RawInfo 存微信返回的原文快照，微信加字段时无需改 DDL。
type Profile struct {
	ID              int64
	AppID           string
	AccountType     int8
	NickName        string
	HeadImg         string
	UserName        string
	Alias           string
	PrincipalName   string
	ServiceType     int8
	VerifyType      int8
	FuncIDs         []int
	RawInfo         []byte
	AuthStatus      int8
	AuthorizedAt    *time.Time
	UnauthorizedAt  *time.Time
	CreatedAt       time.Time
	UpdatedAt       time.Time
}
```

在 `internal/authorizer/repository.go` 追加（**注意本包的写入约定**）：

```go
const ukAuthorizerProfile = "uk_authorizer_appid"

// [重要] 本包的写入一律用窄方法，每个方法只 SET 它职责范围内的列。
//
// 不提供"传一个结构体进来我全写"的全覆盖方法：Go 的值类型分不清「调用方故意要清空该字段」
// 与「调用方忘了读回该字段」，两种意图糊在同一条 UPDATE 里，漏带字段就静默清空且无报错。
// authorizer_token 曾用过那种形态并两次发作，最终被删除——这里从第一天就不给它机会。

// GetProfile 按 appid 取账号信息；不存在返回 ErrNotFound。
func (r *Repository) GetProfile(ctx context.Context, appID string) (*Profile, error) {
	const q = `SELECT id, appid, account_type, nick_name, head_img, user_name, alias,
		principal_name, service_type, verify_type, func_ids, raw_info,
		auth_status, authorized_at, unauthorized_at, created_at, updated_at
		FROM authorizer WHERE appid = ?`

	var p Profile
	var funcIDs, rawInfo []byte
	err := r.db.QueryRowContext(ctx, q, appID).Scan(
		&p.ID, &p.AppID, &p.AccountType, &p.NickName, &p.HeadImg, &p.UserName, &p.Alias,
		&p.PrincipalName, &p.ServiceType, &p.VerifyType, &funcIDs, &rawInfo,
		&p.AuthStatus, &p.AuthorizedAt, &p.UnauthorizedAt, &p.CreatedAt, &p.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("authorizer.Repository.GetProfile(%s): %w", appID, err)
	}
	if len(funcIDs) > 0 {
		if err := json.Unmarshal(funcIDs, &p.FuncIDs); err != nil {
			return nil, fmt.Errorf("authorizer.Repository.GetProfile(%s) 解析 func_ids: %w", appID, err)
		}
	}
	p.RawInfo = rawInfo
	return &p, nil
}

// SaveProfile 只写账号信息列（含 func_ids / raw_info），**不碰 auth_status 与两个状态时间列**。
// 授权状态的变更走 SetAuthStatus——两者职责分开，避免一次拉取账号信息就把状态覆盖掉。
func (r *Repository) SaveProfile(ctx context.Context, p *Profile) error {
	now := time.Now()

	funcIDs, err := json.Marshal(p.FuncIDs)
	if err != nil {
		return fmt.Errorf("authorizer.Repository.SaveProfile 序列化 func_ids: %w", err)
	}
	var rawInfo any
	if len(p.RawInfo) > 0 {
		rawInfo = string(p.RawInfo)
	}

	existing, err := r.GetProfile(ctx, p.AppID)
	switch {
	case err == nil:
		return r.updateProfile(ctx, existing.ID, p, string(funcIDs), rawInfo, now)
	case !errors.Is(err, ErrNotFound):
		return fmt.Errorf("authorizer.Repository.SaveProfile 查重: %w", err)
	}

	const insertQ = `INSERT INTO authorizer
		(id, appid, account_type, nick_name, head_img, user_name, alias, principal_name,
		 service_type, verify_type, func_ids, raw_info, auth_status, authorized_at,
		 unauthorized_at, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`

	insertErr := r.ids.Insert(ctx, "authorizer", func(id int64) error {
		// 新建行时状态取"已授权"：只有走到这里才说明刚拿到授权信息。
		if _, err := r.db.ExecContext(ctx, insertQ,
			id, p.AppID, p.AccountType, p.NickName, p.HeadImg, p.UserName, p.Alias, p.PrincipalName,
			p.ServiceType, p.VerifyType, string(funcIDs), rawInfo, AuthStatusAuthorized, &now,
			nil, now, now); err != nil {
			return err
		}
		p.ID = id
		p.CreatedAt = now
		p.UpdatedAt = now
		return nil
	})
	if insertErr == nil {
		return nil
	}

	if !database.IsDuplicateKey(insertErr, ukAuthorizerProfile) {
		return fmt.Errorf("authorizer.Repository.SaveProfile(%s): %w", p.AppID, insertErr)
	}
	existing, err = r.GetProfile(ctx, p.AppID)
	if err != nil {
		return fmt.Errorf("authorizer.Repository.SaveProfile 冲突后回查: %w", err)
	}
	return r.updateProfile(ctx, existing.ID, p, string(funcIDs), rawInfo, now)
}

func (r *Repository) updateProfile(ctx context.Context, id int64, p *Profile, funcIDs string, rawInfo any, now time.Time) error {
	const q = `UPDATE authorizer SET account_type = ?, nick_name = ?, head_img = ?, user_name = ?,
		alias = ?, principal_name = ?, service_type = ?, verify_type = ?, func_ids = ?,
		raw_info = ?, updated_at = ? WHERE id = ?`

	if _, err := r.db.ExecContext(ctx, q,
		p.AccountType, p.NickName, p.HeadImg, p.UserName, p.Alias, p.PrincipalName,
		p.ServiceType, p.VerifyType, funcIDs, rawInfo, now, id); err != nil {
		return fmt.Errorf("authorizer.Repository.updateProfile(%d): %w", id, err)
	}
	p.ID = id
	p.UpdatedAt = now
	return nil
}

// SetAuthStatus 只写授权状态与对应的时间列，不碰任何账号信息列。
// 取消授权时写 unauthorized_at，重新授权时写 authorized_at——两个时间各自独立，互不清空。
func (r *Repository) SetAuthStatus(ctx context.Context, appID string, status int8, at time.Time) error {
	existing, err := r.GetProfile(ctx, appID)
	if err != nil {
		return fmt.Errorf("authorizer.Repository.SetAuthStatus(%s): %w", appID, err)
	}

	var q string
	if status == AuthStatusAuthorized {
		q = `UPDATE authorizer SET auth_status = ?, authorized_at = ?, updated_at = ? WHERE id = ?`
	} else {
		q = `UPDATE authorizer SET auth_status = ?, unauthorized_at = ?, updated_at = ? WHERE id = ?`
	}

	now := time.Now()
	if _, err := r.db.ExecContext(ctx, q, status, at, now, existing.ID); err != nil {
		return fmt.Errorf("authorizer.Repository.SetAuthStatus(%s): %w", appID, err)
	}
	return nil
}

// ListAppIDs 列出全部已落库的授权方 appid，供对账使用。
func (r *Repository) ListAppIDs(ctx context.Context) ([]string, error) {
	const q = `SELECT appid FROM authorizer ORDER BY id`

	rows, err := r.db.QueryContext(ctx, q)
	if err != nil {
		return nil, fmt.Errorf("authorizer.Repository.ListAppIDs: %w", err)
	}
	defer rows.Close() //nolint:errcheck // 只读游标

	var out []string
	for rows.Next() {
		var appID string
		if err := rows.Scan(&appID); err != nil {
			return nil, fmt.Errorf("authorizer.Repository.ListAppIDs 扫描: %w", err)
		}
		out = append(out, appID)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("authorizer.Repository.ListAppIDs 遍历: %w", err)
	}
	return out, nil
}
```

import 需补 `encoding/json`。

- [ ] **Step 3: 编译确认与质量门控并提交**

```bash
go build ./... && go test ./...
gofmt -l . && go vet ./... && golangci-lint run
git add sqls/develop/develop.sql internal/authorizer/
git commit -m "feat(authorizer): authorizer 账号表与窄方法仓储

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: wxopen 授权链路四个接口

**Files:**
- Create: `pkg/wxopen/auth.go`
- Test: `pkg/wxopen/auth_test.go`

**Interfaces:**
- Consumes: `wxopen.Client`
- Produces（全部走裸 `Client`，`component_access_token` 由调用方作为参数传入）：
  - `(*Client).CreatePreAuthCode(ctx, componentToken, componentAppID string) (preAuthCode string, expiresIn int, err error)`
  - `(*Client).QueryAuth(ctx, componentToken, componentAppID, authCode string) (*AuthResult, error)`
  - `(*Client).GetAuthorizerInfo(ctx, componentToken, componentAppID, authorizerAppID string) (*AuthorizerInfo, error)`
  - `(*Client).GetAuthorizerList(ctx, componentToken, componentAppID string, offset, count int) (appIDs []string, total int, err error)`
  - `wxopen.AuthResult{AuthorizerAppID, AccessToken, RefreshToken string; ExpiresIn int; FuncIDs []int}`
  - `wxopen.AuthorizerInfo{NickName, HeadImg, UserName, Alias, PrincipalName string; ServiceType, VerifyType, AccountType int8; Raw []byte}`

- [ ] **Step 1: 写失败的测试**

创建 `pkg/wxopen/auth_test.go`（要点：**字段名与嵌套结构拼错不会有编译错误，httptest 自发自收也测不出来**，
所以每个接口都要断言请求体的实际字段名与响应解析结果）：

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

func TestCreatePreAuthCode(t *testing.T) {
	var gotBody map[string]string
	var gotToken string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/cgi-bin/component/api_create_preauthcode" {
			t.Errorf("path = %s", r.URL.Path)
		}
		gotToken = r.URL.Query().Get("component_access_token")
		raw, _ := io.ReadAll(r.Body)
		_ = json.Unmarshal(raw, &gotBody)
		_, _ = w.Write([]byte(`{"pre_auth_code":"pac123","expires_in":600}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	code, expiresIn, err := c.CreatePreAuthCode(context.Background(), "ctok", "wxcomp")
	if err != nil {
		t.Fatalf("CreatePreAuthCode() error = %v", err)
	}
	if code != "pac123" || expiresIn != 600 {
		t.Fatalf("= %q/%d, want pac123/600", code, expiresIn)
	}
	if gotToken != "ctok" {
		t.Fatalf("component_access_token 应在 query, got %q", gotToken)
	}
	if gotBody["component_appid"] != "wxcomp" {
		t.Fatalf("请求体 = %v, want component_appid=wxcomp", gotBody)
	}
}

func TestQueryAuthParsesNestedShape(t *testing.T) {
	// 微信这个响应是**嵌套**的：authorization_info 里才是真正的字段。
	// 解析层级写错会得到全零值而不报错——所以必须断言解析结果。
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/cgi-bin/component/api_query_auth" {
			t.Errorf("path = %s", r.URL.Path)
		}
		_, _ = w.Write([]byte(`{"authorization_info":{
			"authorizer_appid":"wxauth",
			"authorizer_access_token":"atok",
			"authorizer_refresh_token":"rtok",
			"expires_in":7200,
			"func_info":[{"funcscope_category":{"id":1}},{"funcscope_category":{"id":15}}]
		}}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	got, err := c.QueryAuth(context.Background(), "ctok", "wxcomp", "authcode")
	if err != nil {
		t.Fatalf("QueryAuth() error = %v", err)
	}
	if got.AuthorizerAppID != "wxauth" || got.AccessToken != "atok" || got.RefreshToken != "rtok" {
		t.Fatalf("AuthResult = %+v", got)
	}
	if got.ExpiresIn != 7200 {
		t.Fatalf("ExpiresIn = %d, want 7200", got.ExpiresIn)
	}
	// func_info 是 [{funcscope_category:{id:N}}] 这种三层嵌套，最容易解错。
	if len(got.FuncIDs) != 2 || got.FuncIDs[0] != 1 || got.FuncIDs[1] != 15 {
		t.Fatalf("FuncIDs = %v, want [1 15]", got.FuncIDs)
	}
}

func TestGetAuthorizerInfoKeepsRawSnapshot(t *testing.T) {
	const body = `{"authorizer_info":{
		"nick_name":"测试号","head_img":"http://img","user_name":"gh_abc","alias":"myalias",
		"service_type_info":{"id":2},"verify_type_info":{"id":0},
		"principal_name":"某公司","MiniProgramInfo":{"network":{}}
	},"authorization_info":{"authorizer_appid":"wxauth"}}`
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(body))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	got, err := c.GetAuthorizerInfo(context.Background(), "ctok", "wxcomp", "wxauth")
	if err != nil {
		t.Fatalf("GetAuthorizerInfo() error = %v", err)
	}
	if got.NickName != "测试号" || got.UserName != "gh_abc" || got.PrincipalName != "某公司" {
		t.Fatalf("AuthorizerInfo = %+v", got)
	}
	// service_type / verify_type 是 {id:N} 的嵌套形态。
	if got.ServiceType != 2 || got.VerifyType != 0 {
		t.Fatalf("ServiceType/VerifyType = %d/%d, want 2/0", got.ServiceType, got.VerifyType)
	}
	// Raw 必须是完整快照——微信加字段时靠它兜住，不能只存解析过的部分。
	if len(got.Raw) == 0 {
		t.Fatal("Raw 为空，快照丢失")
	}
	var probe map[string]any
	if err := json.Unmarshal(got.Raw, &probe); err != nil {
		t.Fatalf("Raw 不是合法 JSON: %v", err)
	}
	if _, ok := probe["MiniProgramInfo"]; !ok {
		t.Fatal("Raw 快照丢了 MiniProgramInfo——未解析的字段也必须保留")
	}
}

func TestGetAuthorizerList(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"total_count":2,"list":[
			{"authorizer_appid":"wx1","refresh_token":"r1","auth_time":1},
			{"authorizer_appid":"wx2","refresh_token":"r2","auth_time":2}]}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	appIDs, total, err := c.GetAuthorizerList(context.Background(), "ctok", "wxcomp", 0, 100)
	if err != nil {
		t.Fatalf("GetAuthorizerList() error = %v", err)
	}
	if total != 2 || len(appIDs) != 2 || appIDs[0] != "wx1" || appIDs[1] != "wx2" {
		t.Fatalf("= %v/%d", appIDs, total)
	}
}
```

- [ ] **Step 2: 运行确认失败**

Run: `go test ./pkg/wxopen/ -run "TestCreatePreAuthCode|TestQueryAuth|TestGetAuthorizer" -v`
Expected: FAIL —— `c.CreatePreAuthCode undefined`

- [ ] **Step 3: 实现**

创建 `pkg/wxopen/auth.go`：

```go
package wxopen

import (
	"context"
	"encoding/json"
	"fmt"
	"net/url"
)

// 授权链路的接口路径。
const (
	pathCreatePreAuthCode  = "/cgi-bin/component/api_create_preauthcode"
	pathQueryAuth          = "/cgi-bin/component/api_query_auth"
	pathGetAuthorizerInfo  = "/cgi-bin/component/api_get_authorizer_info"
	pathGetAuthorizerList  = "/cgi-bin/component/api_get_authorizer_list"
)

// AuthResult 是 api_query_auth 的解析结果。
type AuthResult struct {
	AuthorizerAppID string
	AccessToken     string
	RefreshToken    string
	ExpiresIn       int
	FuncIDs         []int
}

// AuthorizerInfo 是 api_get_authorizer_info 的解析结果。
// Raw 保留完整原文快照：微信这个响应字段多且会加，快照让我们无需改 DDL 就能保住新字段。
type AuthorizerInfo struct {
	NickName      string
	HeadImg       string
	UserName      string
	Alias         string
	PrincipalName string
	ServiceType   int8
	VerifyType    int8
	AccountType   int8
	Raw           []byte
}

// idWrapper 对应微信大量使用的 {"id": N} 嵌套形态。
type idWrapper struct {
	ID int `json:"id"`
}

// funcInfoItem 对应 func_info 的三层嵌套 [{"funcscope_category":{"id":N}}]。
type funcInfoItem struct {
	FuncscopeCategory idWrapper `json:"funcscope_category"`
}

type authorizationInfo struct {
	AuthorizerAppID string         `json:"authorizer_appid"`
	AccessToken     string         `json:"authorizer_access_token"`
	RefreshToken    string         `json:"authorizer_refresh_token"`
	ExpiresIn       int            `json:"expires_in"`
	FuncInfo        []funcInfoItem `json:"func_info"`
}

// CreatePreAuthCode 取预授权码，用于拼授权页链接。预授权码有效期约 10 分钟。
func (c *Client) CreatePreAuthCode(ctx context.Context, componentToken, componentAppID string) (string, int, error) {
	q := url.Values{"component_access_token": {componentToken}}
	req := map[string]string{"component_appid": componentAppID}

	var resp struct {
		PreAuthCode string `json:"pre_auth_code"`
		ExpiresIn   int    `json:"expires_in"`
	}
	if err := c.PostJSON(ctx, pathCreatePreAuthCode, q, req, &resp); err != nil {
		return "", 0, err
	}
	return resp.PreAuthCode, resp.ExpiresIn, nil
}

// QueryAuth 用授权码换授权信息。**这是唯一能拿到 refresh_token 的入口之一**
// （另一个是授权推送事件），微信不提供查询接口——拿到必须落库。
func (c *Client) QueryAuth(ctx context.Context, componentToken, componentAppID, authCode string) (*AuthResult, error) {
	q := url.Values{"component_access_token": {componentToken}}
	req := map[string]string{
		"component_appid":    componentAppID,
		"authorization_code": authCode,
	}

	var resp struct {
		AuthorizationInfo authorizationInfo `json:"authorization_info"`
	}
	if err := c.PostJSON(ctx, pathQueryAuth, q, req, &resp); err != nil {
		return nil, err
	}

	info := resp.AuthorizationInfo
	out := &AuthResult{
		AuthorizerAppID: info.AuthorizerAppID,
		AccessToken:     info.AccessToken,
		RefreshToken:    info.RefreshToken,
		ExpiresIn:       info.ExpiresIn,
	}
	for _, f := range info.FuncInfo {
		out.FuncIDs = append(out.FuncIDs, f.FuncscopeCategory.ID)
	}
	return out, nil
}

// GetAuthorizerInfo 拉授权方账号详情，并保留完整原文快照。
func (c *Client) GetAuthorizerInfo(ctx context.Context, componentToken, componentAppID, authorizerAppID string) (*AuthorizerInfo, error) {
	q := url.Values{"component_access_token": {componentToken}}
	req := map[string]string{
		"component_appid":  componentAppID,
		"authorizer_appid": authorizerAppID,
	}

	// 先收原始 JSON 再解析：Raw 快照要的是微信发来的全部内容，
	// 只存解析过的字段等于把「微信将来加的字段」提前丢掉。
	var rawResp json.RawMessage
	if err := c.PostJSON(ctx, pathGetAuthorizerInfo, q, req, &rawResp); err != nil {
		return nil, err
	}

	var resp struct {
		AuthorizerInfo struct {
			NickName        string    `json:"nick_name"`
			HeadImg         string    `json:"head_img"`
			UserName        string    `json:"user_name"`
			Alias           string    `json:"alias"`
			PrincipalName   string    `json:"principal_name"`
			ServiceTypeInfo idWrapper `json:"service_type_info"`
			VerifyTypeInfo  idWrapper `json:"verify_type_info"`
			MiniProgramInfo any       `json:"MiniProgramInfo"`
		} `json:"authorizer_info"`
	}
	if err := json.Unmarshal(rawResp, &resp); err != nil {
		return nil, fmt.Errorf("wxopen.GetAuthorizerInfo 解析: %w", err)
	}

	ai := resp.AuthorizerInfo
	out := &AuthorizerInfo{
		NickName:      ai.NickName,
		HeadImg:       ai.HeadImg,
		UserName:      ai.UserName,
		Alias:         ai.Alias,
		PrincipalName: ai.PrincipalName,
		ServiceType:   int8(ai.ServiceTypeInfo.ID),
		VerifyType:    int8(ai.VerifyTypeInfo.ID),
		Raw:           rawResp,
	}
	// 有 MiniProgramInfo 即小程序，否则按公众号。
	if ai.MiniProgramInfo != nil {
		out.AccountType = 2
	} else {
		out.AccountType = 1
	}
	return out, nil
}

// GetAuthorizerList 拉已授权账号列表，用于对账。
//
// [重要] 这个接口**只返回 appid 列表，不返回 refresh_token**——
// 所以它能发现「本地缺了哪个授权方」，但补不回凭据，缺的只能让商户重新授权。
func (c *Client) GetAuthorizerList(ctx context.Context, componentToken, componentAppID string, offset, count int) ([]string, int, error) {
	q := url.Values{"component_access_token": {componentToken}}
	req := map[string]any{
		"component_appid": componentAppID,
		"offset":          offset,
		"count":           count,
	}

	var resp struct {
		TotalCount int `json:"total_count"`
		List       []struct {
			AuthorizerAppID string `json:"authorizer_appid"`
		} `json:"list"`
	}
	if err := c.PostJSON(ctx, pathGetAuthorizerList, q, req, &resp); err != nil {
		return nil, 0, err
	}

	appIDs := make([]string, 0, len(resp.List))
	for _, it := range resp.List {
		appIDs = append(appIDs, it.AuthorizerAppID)
	}
	return appIDs, resp.TotalCount, nil
}
```

- [ ] **Step 4: 运行测试并提交**

```bash
go test ./pkg/wxopen/ -v
gofmt -l . && go vet ./... && golangci-lint run
git add pkg/wxopen/
git commit -m "feat(wxopen): 授权链路四个接口（预授权码/换授权/账号详情/列表）

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: 授权页链接构建

**Files:**
- Create: `internal/authflow/authurl.go`
- Test: `internal/authflow/authurl_test.go`

**Interfaces:**
- Produces:
  - `authflow.AuthURLKind` 常量：`KindPC`（扫码页）、`KindMobile`（移动端）
  - `authflow.BuildAuthURL(kind AuthURLKind, componentAppID, preAuthCode, redirectURI string, authType int) (string, error)`

> 这是纯字符串构建，**完全可单测**——不得因"没有微信环境"而放松覆盖。
> `redirect_uri` 必须 URL 编码；`auth_type` 只接受 1（公众号）/2（小程序）/3（全部）。

- [ ] **Step 1: 写失败的测试**

创建 `internal/authflow/authurl_test.go`：

```go
package authflow_test

import (
	"net/url"
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authflow"
)

func TestBuildAuthURLPC(t *testing.T) {
	got, err := authflow.BuildAuthURL(authflow.KindPC, "wxcomp", "pac123",
		"https://example.com/cb?a=1&b=2", 3)
	if err != nil {
		t.Fatalf("BuildAuthURL() error = %v", err)
	}

	u, err := url.Parse(got)
	if err != nil {
		t.Fatalf("产生的不是合法 URL: %v", err)
	}
	if u.Host != "mp.weixin.qq.com" || u.Path != "/cgi-bin/componentloginpage" {
		t.Fatalf("host/path = %s%s", u.Host, u.Path)
	}
	q := u.Query()
	if q.Get("component_appid") != "wxcomp" || q.Get("pre_auth_code") != "pac123" {
		t.Fatalf("query = %v", q)
	}
	if q.Get("auth_type") != "3" {
		t.Fatalf("auth_type = %q, want 3", q.Get("auth_type"))
	}
	// redirect_uri 必须被正确编码——它自己带 query 参数，不编码会把 & 后面的部分
	// 变成授权页自己的参数，回调时丢参数。
	if q.Get("redirect_uri") != "https://example.com/cb?a=1&b=2" {
		t.Fatalf("redirect_uri 解码后 = %q，编码有误", q.Get("redirect_uri"))
	}
}

func TestBuildAuthURLMobile(t *testing.T) {
	got, err := authflow.BuildAuthURL(authflow.KindMobile, "wxcomp", "pac123", "https://e.com/cb", 2)
	if err != nil {
		t.Fatalf("BuildAuthURL() error = %v", err)
	}
	if !strings.Contains(got, "/safe/bindcomponent") {
		t.Fatalf("移动端应走 bindcomponent, got %s", got)
	}
	if !strings.Contains(got, "action=bindcomponent") || !strings.Contains(got, "no_scan=1") {
		t.Fatalf("移动端缺少必需参数: %s", got)
	}
	// 微信要求移动端链接以 #wechat_redirect 结尾，缺了会打不开。
	if !strings.HasSuffix(got, "#wechat_redirect") {
		t.Fatalf("移动端链接必须以 #wechat_redirect 结尾, got %s", got)
	}
}

func TestBuildAuthURLRejectsBadInput(t *testing.T) {
	cases := []struct {
		name        string
		kind        authflow.AuthURLKind
		componentID string
		preAuthCode string
		redirectURI string
		authType    int
	}{
		{name: "auth_type 非法", kind: authflow.KindPC, componentID: "c", preAuthCode: "p", redirectURI: "https://e.com", authType: 4},
		{name: "auth_type 为 0", kind: authflow.KindPC, componentID: "c", preAuthCode: "p", redirectURI: "https://e.com", authType: 0},
		{name: "缺 componentAppID", kind: authflow.KindPC, componentID: "", preAuthCode: "p", redirectURI: "https://e.com", authType: 1},
		{name: "缺 preAuthCode", kind: authflow.KindPC, componentID: "c", preAuthCode: "", redirectURI: "https://e.com", authType: 1},
		{name: "缺 redirectURI", kind: authflow.KindPC, componentID: "c", preAuthCode: "p", redirectURI: "", authType: 1},
		{name: "未知 kind", kind: authflow.AuthURLKind("bogus"), componentID: "c", preAuthCode: "p", redirectURI: "https://e.com", authType: 1},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if _, err := authflow.BuildAuthURL(tc.kind, tc.componentID, tc.preAuthCode, tc.redirectURI, tc.authType); err == nil {
				t.Fatal("error = nil, want error")
			}
		})
	}
}
```

- [ ] **Step 2: 运行确认失败 → 实现**

创建 `internal/authflow/authurl.go`：

```go
// Package authflow 承载微信第三方平台的授权链路：预授权码、授权页链接、
// 授权码换授权信息、授权事件处理。
package authflow

import (
	"fmt"
	"net/url"
)

// AuthURLKind 区分授权页的两种形态。
type AuthURLKind string

const (
	// KindPC 是 PC 端扫码授权页。
	KindPC AuthURLKind = "pc"
	// KindMobile 是移动端授权页。
	KindMobile AuthURLKind = "mobile"
)

const (
	authHost       = "https://mp.weixin.qq.com"
	pathLoginPage  = "/cgi-bin/componentloginpage"
	pathBindMobile = "/safe/bindcomponent"
)

// BuildAuthURL 拼授权页链接。
//
// authType：1 公众号 / 2 小程序 / 3 全部。
// redirect_uri 会被 URL 编码——它自身常带 query 参数，不编码会让 & 之后的部分
// 被授权页当成自己的参数，回调时参数丢失。
func BuildAuthURL(kind AuthURLKind, componentAppID, preAuthCode, redirectURI string, authType int) (string, error) {
	switch {
	case componentAppID == "":
		return "", fmt.Errorf("authflow.BuildAuthURL: componentAppID 为空")
	case preAuthCode == "":
		return "", fmt.Errorf("authflow.BuildAuthURL: preAuthCode 为空")
	case redirectURI == "":
		return "", fmt.Errorf("authflow.BuildAuthURL: redirectURI 为空")
	case authType < 1 || authType > 3:
		return "", fmt.Errorf("authflow.BuildAuthURL: auth_type 须为 1/2/3, got %d", authType)
	}

	q := url.Values{
		"component_appid": {componentAppID},
		"pre_auth_code":   {preAuthCode},
		"redirect_uri":    {redirectURI},
		"auth_type":       {fmt.Sprintf("%d", authType)},
	}

	switch kind {
	case KindPC:
		return authHost + pathLoginPage + "?" + q.Encode(), nil
	case KindMobile:
		q.Set("action", "bindcomponent")
		q.Set("no_scan", "1")
		// 微信要求移动端链接以 #wechat_redirect 结尾，缺了在微信内打不开。
		return authHost + pathBindMobile + "?" + q.Encode() + "#wechat_redirect", nil
	default:
		return "", fmt.Errorf("authflow.BuildAuthURL: 未知 kind %q", kind)
	}
}
```

- [ ] **Step 3: 测试、门控并提交**

```bash
go test ./internal/authflow/ -v
gofmt -l . && go vet ./... && golangci-lint run
git add internal/authflow/
git commit -m "feat(authflow): 授权页链接构建（PC 扫码 / 移动端）

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: 授权链路 service（换授权信息并落库）

**Files:**
- Create: `internal/authflow/service.go`
- Test: `internal/authflow/service_test.go`

**Interfaces:**
- Consumes: `wxopen.Client`、`component.TokenService`（取 component token）、`authorizer.Repository`
- Produces:
  - `authflow.ComponentTokenProvider` 接口：`Token(ctx) (string, error)`
  - `authflow.AuthorizerStore` 接口：`SaveProfile(ctx, *authorizer.Profile) error`、
    `SaveRefreshToken(ctx, appID, refreshToken string) error`、
    `SaveAccessToken(ctx, appID, accessToken string, expiresAt time.Time) error`、
    `SetAuthStatus(ctx, appID string, status int8, at time.Time) error`
  - `authflow.WxClient` 接口：`CreatePreAuthCode`、`QueryAuth`、`GetAuthorizerInfo`（窄接口便于测试）
  - `authflow.NewService(wx WxClient, comp ComponentTokenProvider, store AuthorizerStore, componentAppID string, logger *slog.Logger) *Service`
  - `(*Service).PreAuthCode(ctx) (string, error)`
  - `(*Service).CompleteAuthorization(ctx, authCode string) (appID string, err error)` —— 换授权信息 + 落库全套

> **落库顺序有讲究**（写进注释）：先落 `refresh_token`（不可再生），再落账号信息与 access_token。
> 中途失败时宁可账号信息缺失（下次拉取可补），也不能丢 refresh_token。

- [ ] **Step 1: 写失败的测试**

创建 `internal/authflow/service_test.go`（用 fake 实现三个窄接口，**断言落库顺序与内容**）：

```go
package authflow_test

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"testing"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authflow"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authorizer"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

type fakeWx struct {
	preAuthCode string
	authResult  *wxopen.AuthResult
	info        *wxopen.AuthorizerInfo
	err         error
	gotAuthCode string
}

func (f *fakeWx) CreatePreAuthCode(context.Context, string, string) (string, int, error) {
	return f.preAuthCode, 600, f.err
}

func (f *fakeWx) QueryAuth(_ context.Context, _, _, authCode string) (*wxopen.AuthResult, error) {
	f.gotAuthCode = authCode
	if f.err != nil {
		return nil, f.err
	}
	return f.authResult, nil
}

func (f *fakeWx) GetAuthorizerInfo(context.Context, string, string, string) (*wxopen.AuthorizerInfo, error) {
	if f.err != nil {
		return nil, f.err
	}
	return f.info, nil
}

type fakeCompToken struct{ tok string; err error }

func (f *fakeCompToken) Token(context.Context) (string, error) { return f.tok, f.err }

// recordingStore 记录写入顺序——落库顺序是本任务的硬要求。
type recordingStore struct {
	order        []string
	refreshToken string
	accessToken  string
	profile      *authorizer.Profile
	saveRTErr    error
}

func (s *recordingStore) SaveProfile(_ context.Context, p *authorizer.Profile) error {
	s.order = append(s.order, "profile")
	s.profile = p
	return nil
}

func (s *recordingStore) SaveRefreshToken(_ context.Context, _, rt string) error {
	s.order = append(s.order, "refresh")
	s.refreshToken = rt
	return s.saveRTErr
}

func (s *recordingStore) SaveAccessToken(_ context.Context, _, at string, _ time.Time) error {
	s.order = append(s.order, "access")
	s.accessToken = at
	return nil
}

func (s *recordingStore) SetAuthStatus(context.Context, string, int8, time.Time) error {
	s.order = append(s.order, "status")
	return nil
}

func newService(wx authflow.WxClient, store authflow.AuthorizerStore) *authflow.Service {
	return authflow.NewService(wx, &fakeCompToken{tok: "ctok"}, store, "wxcomp",
		slog.New(slog.NewTextHandler(io.Discard, nil)))
}

// refresh_token 不可再生，必须最先落库：中途失败时宁可账号信息缺失（下次可补），
// 也不能丢它。这个断言就是守这条顺序的。
func TestCompleteAuthorizationPersistsRefreshTokenFirst(t *testing.T) {
	wx := &fakeWx{
		authResult: &wxopen.AuthResult{
			AuthorizerAppID: "wxauth", AccessToken: "atok", RefreshToken: "rtok",
			ExpiresIn: 7200, FuncIDs: []int{1, 15},
		},
		info: &wxopen.AuthorizerInfo{NickName: "测试号", AccountType: 2, Raw: []byte(`{"a":1}`)},
	}
	store := &recordingStore{}
	svc := newService(wx, store)

	appID, err := svc.CompleteAuthorization(context.Background(), "authcode")
	if err != nil {
		t.Fatalf("CompleteAuthorization() error = %v", err)
	}
	if appID != "wxauth" {
		t.Fatalf("appID = %q, want wxauth", appID)
	}
	if len(store.order) == 0 || store.order[0] != "refresh" {
		t.Fatalf("落库顺序 = %v, want refresh 在最前", store.order)
	}
	if store.refreshToken != "rtok" {
		t.Fatalf("refreshToken = %q", store.refreshToken)
	}
	if store.profile == nil || store.profile.NickName != "测试号" {
		t.Fatalf("profile = %+v", store.profile)
	}
	if len(store.profile.FuncIDs) != 2 {
		t.Fatalf("FuncIDs = %v, want 2 项", store.profile.FuncIDs)
	}
	if wx.gotAuthCode != "authcode" {
		t.Fatalf("送给微信的 auth_code = %q", wx.gotAuthCode)
	}
}

// refresh_token 落库失败必须整体失败——不能继续写账号信息制造"有账号无凭据"的半残记录。
func TestCompleteAuthorizationAbortsWhenRefreshTokenSaveFails(t *testing.T) {
	wantErr := errors.New("db down")
	wx := &fakeWx{
		authResult: &wxopen.AuthResult{AuthorizerAppID: "wxauth", RefreshToken: "rtok"},
		info:       &wxopen.AuthorizerInfo{},
	}
	store := &recordingStore{saveRTErr: wantErr}
	svc := newService(wx, store)

	if _, err := svc.CompleteAuthorization(context.Background(), "authcode"); !errors.Is(err, wantErr) {
		t.Fatalf("error = %v, want wrap %v", err, wantErr)
	}
	for _, op := range store.order {
		if op == "profile" || op == "access" {
			t.Fatalf("refresh 落库失败后不应继续写入, order = %v", store.order)
		}
	}
}

// 微信没返回 refresh_token 时必须报错——这是本流程的全部意义所在。
func TestCompleteAuthorizationRequiresRefreshToken(t *testing.T) {
	wx := &fakeWx{
		authResult: &wxopen.AuthResult{AuthorizerAppID: "wxauth", RefreshToken: ""},
		info:       &wxopen.AuthorizerInfo{},
	}
	store := &recordingStore{}
	svc := newService(wx, store)

	if _, err := svc.CompleteAuthorization(context.Background(), "authcode"); err == nil {
		t.Fatal("error = nil，微信未返回 refresh_token 时必须报错")
	}
	if len(store.order) != 0 {
		t.Fatalf("不应有任何写入, order = %v", store.order)
	}
}
```

- [ ] **Step 2: 运行确认失败 → 实现**

创建 `internal/authflow/service.go`：

```go
package authflow

import (
	"context"
	"fmt"
	"log/slog"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authorizer"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/token"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

// tokenExpirySafetyPad 与令牌链路保持一致：比微信给的 expires_in 提前作废。
const tokenExpirySafetyPad = 5 * time.Minute

// ComponentTokenProvider 提供服务商令牌。
type ComponentTokenProvider interface {
	Token(ctx context.Context) (string, error)
}

// WxClient 是本域需要的最小微信能力，窄接口便于测试替换。
type WxClient interface {
	CreatePreAuthCode(ctx context.Context, componentToken, componentAppID string) (string, int, error)
	QueryAuth(ctx context.Context, componentToken, componentAppID, authCode string) (*wxopen.AuthResult, error)
	GetAuthorizerInfo(ctx context.Context, componentToken, componentAppID, authorizerAppID string) (*wxopen.AuthorizerInfo, error)
}

// AuthorizerStore 是本域需要的最小仓储能力。
// 全部是窄方法——本项目禁止全覆盖写入，理由见 internal/authorizer/repository.go 的说明。
type AuthorizerStore interface {
	SaveProfile(ctx context.Context, p *authorizer.Profile) error
	SaveRefreshToken(ctx context.Context, appID, refreshToken string) error
	SaveAccessToken(ctx context.Context, appID, accessToken string, expiresAt time.Time) error
	SetAuthStatus(ctx context.Context, appID string, status int8, at time.Time) error
}

// Service 承载授权链路。
type Service struct {
	wx             WxClient
	comp           ComponentTokenProvider
	store          AuthorizerStore
	componentAppID string
	logger         *slog.Logger
}

// NewService 构造授权链路服务。
func NewService(wx WxClient, comp ComponentTokenProvider, store AuthorizerStore, componentAppID string, logger *slog.Logger) *Service {
	return &Service{wx: wx, comp: comp, store: store, componentAppID: componentAppID, logger: logger}
}

// PreAuthCode 取预授权码。
func (s *Service) PreAuthCode(ctx context.Context) (string, error) {
	compToken, err := s.comp.Token(ctx)
	if err != nil {
		return "", fmt.Errorf("authflow.PreAuthCode 取服务商令牌: %w", err)
	}
	code, _, err := s.wx.CreatePreAuthCode(ctx, compToken, s.componentAppID)
	if err != nil {
		return "", err
	}
	if code == "" {
		return "", fmt.Errorf("authflow.PreAuthCode: 微信返回空预授权码")
	}
	return code, nil
}

// CompleteAuthorization 用授权码换授权信息并落库，返回授权方 appid。
//
// [重要] 落库顺序：**refresh_token 必须最先落**。它不可再生——微信只在
// api_query_auth 与授权推送事件里下发，不提供查询接口。中途失败时宁可账号信息缺失
// （下次拉取可补），也不能丢它。因此 refresh_token 落库失败即整体失败，
// 不继续写入制造「有账号无凭据」的半残记录。
func (s *Service) CompleteAuthorization(ctx context.Context, authCode string) (string, error) {
	if authCode == "" {
		return "", fmt.Errorf("authflow.CompleteAuthorization: authCode 为空")
	}

	compToken, err := s.comp.Token(ctx)
	if err != nil {
		return "", fmt.Errorf("authflow.CompleteAuthorization 取服务商令牌: %w", err)
	}

	auth, err := s.wx.QueryAuth(ctx, compToken, s.componentAppID, authCode)
	if err != nil {
		return "", err
	}
	if auth.AuthorizerAppID == "" {
		return "", fmt.Errorf("authflow.CompleteAuthorization: 微信未返回 authorizer_appid")
	}
	if auth.RefreshToken == "" {
		// 没有 refresh_token 这次授权就等于白做——必须报错让调用方看见。
		return "", fmt.Errorf("authflow.CompleteAuthorization(%s): 微信未返回 refresh_token", auth.AuthorizerAppID)
	}

	// 第一优先级：落不可再生的凭据。
	if err := s.store.SaveRefreshToken(ctx, auth.AuthorizerAppID, auth.RefreshToken); err != nil {
		return "", fmt.Errorf("authflow.CompleteAuthorization 落 refresh_token: %w", err)
	}

	// 之后的失败都只记日志不中断：凭据已经安全落地，账号信息与 access_token 下次都能补。
	if auth.AccessToken != "" && auth.ExpiresIn > 0 {
		expiresAt, err := token.ExpiresAtFrom(auth.ExpiresIn, tokenExpirySafetyPad)
		if err != nil {
			s.logger.Warn("authflow: access_token 过期时间异常，跳过落库", "appid", auth.AuthorizerAppID, "err", err)
		} else if err := s.store.SaveAccessToken(ctx, auth.AuthorizerAppID, auth.AccessToken, expiresAt); err != nil {
			s.logger.Warn("authflow: 落 access_token 失败，下次刷新会补", "appid", auth.AuthorizerAppID, "err", err)
		}
	}

	info, err := s.wx.GetAuthorizerInfo(ctx, compToken, s.componentAppID, auth.AuthorizerAppID)
	if err != nil {
		s.logger.Warn("authflow: 拉授权方账号信息失败，凭据已落库，可后续补齐",
			"appid", auth.AuthorizerAppID, "err", err)
		return auth.AuthorizerAppID, nil
	}

	profile := &authorizer.Profile{
		AppID:         auth.AuthorizerAppID,
		AccountType:   info.AccountType,
		NickName:      info.NickName,
		HeadImg:       info.HeadImg,
		UserName:      info.UserName,
		Alias:         info.Alias,
		PrincipalName: info.PrincipalName,
		ServiceType:   info.ServiceType,
		VerifyType:    info.VerifyType,
		FuncIDs:       auth.FuncIDs,
		RawInfo:       info.Raw,
	}
	if err := s.store.SaveProfile(ctx, profile); err != nil {
		s.logger.Warn("authflow: 落授权方账号信息失败，凭据已落库", "appid", auth.AuthorizerAppID, "err", err)
	}

	// 凭据已落库不打值，只记 appid 与权限集数量。
	s.logger.Info("authflow: 授权完成", "appid", auth.AuthorizerAppID, "func_count", len(auth.FuncIDs))
	return auth.AuthorizerAppID, nil
}
```

- [ ] **Step 3: 测试、门控并提交**

```bash
go test ./internal/authflow/ -v
go test ./... && go build ./...
gofmt -l . && go vet ./... && golangci-lint run
git add internal/authflow/
git commit -m "feat(authflow): 授权码换授权信息并落库（refresh_token 优先）

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 5: 三个授权事件处理器

**Files:**
- Create: `internal/authflow/handlers.go`
- Test: `internal/authflow/handlers_test.go`
- Modify: `cmd/server/main.go`（注册进管线）

**Interfaces:**
- Consumes: `callback.Handler` 接口、`authflow.Service`、`authorizer.Repository`
- Produces:
  - `authflow.NewAuthorizedHandler(svc *Service, logger *slog.Logger) callback.Handler`
  - `authflow.NewUpdateAuthorizedHandler(svc *Service, logger *slog.Logger) callback.Handler`
  - `authflow.NewUnauthorizedHandler(store AuthorizerStore, logger *slog.Logger) callback.Handler`

> **老服务把 `authorized` 与 `updateauthorized` 丢进了 else 分支只打一行日志就丢弃**
> （见能力清单 §1.3），导致授权方在微信侧变更权限集时老服务完全感知不到。本任务补上这两个。

- [ ] **Step 1: 写失败的测试**

创建 `internal/authflow/handlers_test.go`：

```go
package authflow_test

import (
	"context"
	"io"
	"log/slog"
	"testing"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authflow"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authorizer"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

func discard() *slog.Logger { return slog.New(slog.NewTextHandler(io.Discard, nil)) }

// authorized 事件带的 AuthorizationCode 就是 auth_code，处理方式与 /inner/auth-callback 一致。
func TestAuthorizedHandlerCompletesAuthorization(t *testing.T) {
	wx := &fakeWx{
		authResult: &wxopen.AuthResult{AuthorizerAppID: "wxauth", RefreshToken: "rtok", FuncIDs: []int{1}},
		info:       &wxopen.AuthorizerInfo{NickName: "n"},
	}
	store := &recordingStore{}
	h := authflow.NewAuthorizedHandler(newService(wx, store), discard())

	err := h.Handle(context.Background(), &callback.Message{
		InfoType:          callback.InfoTypeAuthorized,
		AuthorizerAppid:   "wxauth",
		AuthorizationCode: "authcode",
	})
	if err != nil {
		t.Fatalf("Handle() error = %v", err)
	}
	if wx.gotAuthCode != "authcode" {
		t.Fatalf("未把事件里的 AuthorizationCode 送去换授权, got %q", wx.gotAuthCode)
	}
	if len(store.order) == 0 || store.order[0] != "refresh" {
		t.Fatalf("落库顺序 = %v, want refresh 在最前", store.order)
	}
}

// 缺 AuthorizationCode 必须报错——没有它就换不到 refresh_token，静默跳过等于丢授权。
func TestAuthorizedHandlerRejectsMissingCode(t *testing.T) {
	store := &recordingStore{}
	h := authflow.NewAuthorizedHandler(newService(&fakeWx{}, store), discard())

	err := h.Handle(context.Background(), &callback.Message{
		InfoType:        callback.InfoTypeAuthorized,
		AuthorizerAppid: "wxauth",
	})
	if err == nil {
		t.Fatal("error = nil，缺 AuthorizationCode 必须报错")
	}
	if len(store.order) != 0 {
		t.Fatalf("不应有写入, order = %v", store.order)
	}
}

type statusStore struct {
	recordingStore
	gotAppID  string
	gotStatus int8
	gotAt     time.Time
}

func (s *statusStore) SetAuthStatus(_ context.Context, appID string, status int8, at time.Time) error {
	s.order = append(s.order, "status")
	s.gotAppID, s.gotStatus, s.gotAt = appID, status, at
	return nil
}

// unauthorized 事件要置状态失效并记录取消时间，时间取事件的 CreateTime 而非本地当前时间。
func TestUnauthorizedHandlerSetsStatusWithEventTime(t *testing.T) {
	store := &statusStore{}
	h := authflow.NewUnauthorizedHandler(store, discard())

	const createTime = int64(1700000000)
	err := h.Handle(context.Background(), &callback.Message{
		InfoType:        callback.InfoTypeUnauthorized,
		AuthorizerAppid: "wxauth",
		CreateTime:      createTime,
	})
	if err != nil {
		t.Fatalf("Handle() error = %v", err)
	}
	if store.gotAppID != "wxauth" {
		t.Fatalf("appID = %q", store.gotAppID)
	}
	if store.gotStatus != authorizer.AuthStatusUnauthorized {
		t.Fatalf("status = %d, want %d", store.gotStatus, authorizer.AuthStatusUnauthorized)
	}
	// 用事件时间而非本地时间：重放历史事件时时间才是对的。
	if store.gotAt.Unix() != createTime {
		t.Fatalf("取消时间 = %v, want 事件的 CreateTime %d", store.gotAt, createTime)
	}
}

func TestUnauthorizedHandlerRejectsMissingAppID(t *testing.T) {
	store := &statusStore{}
	h := authflow.NewUnauthorizedHandler(store, discard())

	if err := h.Handle(context.Background(), &callback.Message{
		InfoType: callback.InfoTypeUnauthorized,
	}); err == nil {
		t.Fatal("error = nil，缺 AuthorizerAppid 必须报错")
	}
}
```

- [ ] **Step 2: 运行确认失败 → 实现**

创建 `internal/authflow/handlers.go`：

```go
package authflow

import (
	"context"
	"fmt"
	"log/slog"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authorizer"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"
)

// authorizedHandler 处理 authorized 与 updateauthorized——两者的报文都带 AuthorizationCode，
// 处理方式完全一致：拿它去换授权信息并落库。
//
// [注] 老服务把这两个事件丢进 else 分支只打一行日志就丢弃，导致授权方在微信侧
// 变更权限集时完全感知不到。本处理器补上这个缺口。
type authorizedHandler struct {
	svc    *Service
	logger *slog.Logger
	kind   string
}

// NewAuthorizedHandler 处理新增授权事件。
func NewAuthorizedHandler(svc *Service, logger *slog.Logger) callback.Handler {
	return &authorizedHandler{svc: svc, logger: logger, kind: "authorized"}
}

// NewUpdateAuthorizedHandler 处理更新授权事件（权限集变更）。
func NewUpdateAuthorizedHandler(svc *Service, logger *slog.Logger) callback.Handler {
	return &authorizedHandler{svc: svc, logger: logger, kind: "updateauthorized"}
}

func (h *authorizedHandler) Handle(ctx context.Context, m *callback.Message) error {
	if m.AuthorizationCode == "" {
		// 没有授权码就换不到 refresh_token，静默跳过等于丢掉这次授权。
		return fmt.Errorf("authflow.%s: 事件缺少 AuthorizationCode (appid=%s)", h.kind, m.AuthorizerAppid)
	}

	appID, err := h.svc.CompleteAuthorization(ctx, m.AuthorizationCode)
	if err != nil {
		return fmt.Errorf("authflow.%s: %w", h.kind, err)
	}
	h.logger.Info("authflow: 授权事件已处理", "kind", h.kind, "appid", appID)
	return nil
}

// unauthorizedHandler 处理取消授权：置状态失效并记录取消时间。
// 刻意**不删除** refresh_token —— 商户可能重新授权，且流水本身有审计价值。
type unauthorizedHandler struct {
	store  AuthorizerStore
	logger *slog.Logger
}

// NewUnauthorizedHandler 处理取消授权事件。
func NewUnauthorizedHandler(store AuthorizerStore, logger *slog.Logger) callback.Handler {
	return &unauthorizedHandler{store: store, logger: logger}
}

func (h *unauthorizedHandler) Handle(ctx context.Context, m *callback.Message) error {
	if m.AuthorizerAppid == "" {
		return fmt.Errorf("authflow.unauthorized: 事件缺少 AuthorizerAppid")
	}

	// 用事件自带的 CreateTime 而非本地当前时间：重放历史事件时时间才是对的。
	at := time.Unix(m.CreateTime, 0)
	if m.CreateTime <= 0 {
		at = time.Now()
	}

	if err := h.store.SetAuthStatus(ctx, m.AuthorizerAppid, authorizer.AuthStatusUnauthorized, at); err != nil {
		return fmt.Errorf("authflow.unauthorized(%s): %w", m.AuthorizerAppid, err)
	}
	h.logger.Info("authflow: 授权已取消", "appid", m.AuthorizerAppid, "at", at)
	return nil
}
```

- [ ] **Step 3: 注册进管线**

在 `cmd/server/main.go` 里，`pipeline.Register(callback.InfoTypeComponentVerifyTicket, ...)` 之后追加：

```go
	authflowSvc := authflow.NewService(wxClient, componentTokenSvc, authorizerRepo, cfg.Component.AppID, logger)
	pipeline.Register(callback.InfoTypeAuthorized, authflow.NewAuthorizedHandler(authflowSvc, logger))
	pipeline.Register(callback.InfoTypeUpdateAuthorized, authflow.NewUpdateAuthorizedHandler(authflowSvc, logger))
	pipeline.Register(callback.InfoTypeUnauthorized, authflow.NewUnauthorizedHandler(authorizerRepo, logger))
```

> `authorizer.Repository` 需同时满足 `authflow.AuthorizerStore`——Task 1 的四个窄方法正好齐了。

- [ ] **Step 4: 全量测试、门控并提交**

```bash
go test ./... && go build ./...
gofmt -l . && go vet ./... && golangci-lint run
git add internal/authflow/ cmd/server/main.go
git commit -m "feat(authflow): 三个授权事件处理器并注册进回调管线

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 6: code2session

**Files:**
- Create: `pkg/wxopen/jscode2session.go`
- Test: `pkg/wxopen/jscode2session_test.go`

**Interfaces:**
- Produces:
  - `(*Client).JsCode2Session(ctx, componentToken, componentAppID, authorizerAppID, jsCode string) (*SessionResult, error)`
  - `wxopen.SessionResult{OpenID, UnionID, SessionKey string}`

> **微信这个接口的特殊之处**（能力清单 §1.5 的踩坑记录）：走 **GET**，
> 且需要额外带 `component_appid` 查询参数。路径是 `/sns/component/jscode2session`。

- [ ] **Step 1: 写失败的测试**

创建 `pkg/wxopen/jscode2session_test.go`：

```go
package wxopen_test

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

func TestJsCode2Session(t *testing.T) {
	var gotQuery url.Values
	var gotMethod string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotMethod = r.Method
		gotQuery = r.URL.Query()
		if r.URL.Path != "/sns/component/jscode2session" {
			t.Errorf("path = %s", r.URL.Path)
		}
		_, _ = w.Write([]byte(`{"openid":"o1","unionid":"u1","session_key":"sk1"}`))
	}))
	defer srv.Close()

	c := wxopen.NewClient(wxopen.WithBaseURL(srv.URL))

	got, err := c.JsCode2Session(context.Background(), "ctok", "wxcomp", "wxauth", "jscode")
	if err != nil {
		t.Fatalf("JsCode2Session() error = %v", err)
	}
	if got.OpenID != "o1" || got.UnionID != "u1" || got.SessionKey != "sk1" {
		t.Fatalf("SessionResult = %+v", got)
	}
	// 这个接口走 GET，与本包其它接口不同。
	if gotMethod != http.MethodGet {
		t.Fatalf("method = %s, want GET", gotMethod)
	}
	// 五个 query 参数缺一不可，尤其 component_appid 是第三方平台模式特有的。
	for _, k := range []string{"appid", "js_code", "grant_type", "component_appid", "component_access_token"} {
		if gotQuery.Get(k) == "" {
			t.Fatalf("query 缺少 %s: %v", k, gotQuery)
		}
	}
	if gotQuery.Get("appid") != "wxauth" {
		t.Fatalf("appid = %q, want 授权方 appid", gotQuery.Get("appid"))
	}
	if gotQuery.Get("grant_type") != "authorization_code" {
		t.Fatalf("grant_type = %q", gotQuery.Get("grant_type"))
	}
}
```

- [ ] **Step 2: 实现**

创建 `pkg/wxopen/jscode2session.go`：

```go
package wxopen

import (
	"context"
	"net/url"
)

const pathJsCode2Session = "/sns/component/jscode2session"

// SessionResult 是小程序登录换取的会话信息。
//
// [边界] 本服务只返回这三个值，**不建用户、不发会话、不碰邀请关系**——
// 用户体系归下游业务服务。
type SessionResult struct {
	OpenID     string `json:"openid"`
	UnionID    string `json:"unionid"`
	SessionKey string `json:"session_key"`
}

// JsCode2Session 用小程序登录 code 换 openid/unionid/session_key。
//
// [注] 这个接口与本包其它接口不同：走 **GET**，且第三方平台模式下需要额外带
// component_appid 查询参数（能力清单 §1.5 记录的踩坑点）。
func (c *Client) JsCode2Session(ctx context.Context, componentToken, componentAppID, authorizerAppID, jsCode string) (*SessionResult, error) {
	q := url.Values{
		"appid":                 {authorizerAppID},
		"js_code":               {jsCode},
		"grant_type":            {"authorization_code"},
		"component_appid":       {componentAppID},
		"component_access_token": {componentToken},
	}

	var resp SessionResult
	if err := c.GetJSON(ctx, pathJsCode2Session, q, &resp); err != nil {
		return nil, err
	}
	return &resp, nil
}
```

- [ ] **Step 3: 测试、门控并提交**

```bash
go test ./pkg/wxopen/ -v
gofmt -l . && go vet ./... && golangci-lint run
git add pkg/wxopen/
git commit -m "feat(wxopen): code2session（GET + component_appid）

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 7: 四个 /inner 接口

**Files:**
- Modify: `internal/innerapi/handler.go`
- Modify: `internal/innerapi/handler_test.go`
- Modify: `cmd/server/main.go`

**Interfaces:**
- Produces（`innerapi.Deps` 增加两个窄接口字段）：
  - `innerapi.AuthFlowProvider`：`PreAuthCode(ctx) (string, error)`、`CompleteAuthorization(ctx, authCode string) (string, error)`
  - `innerapi.AuthorizerProfileProvider`：`GetProfile(ctx, appID string) (*authorizer.Profile, error)`
  - `innerapi.SessionProvider`：`Code2Session(ctx, authorizerAppID, jsCode string) (*wxopen.SessionResult, error)`
  - 新路由：`GET /inner/auth-url`、`POST /inner/auth-callback`、`GET /inner/authorizer`、`POST /inner/code2session`

> **契约**（设计 §10）：
> - `GET /inner/auth-url?redirect_uri=&auth_type=&kind=` → `data.url`
> - `POST /inner/auth-callback` body `{auth_code}` → `data.appid`
> - `GET /inner/authorizer?appid=` → `data` 为账号信息（**不含任何 token**）
> - `POST /inner/code2session` body `{appid, js_code}` → `data` 为 `{openid, unionid, session_key}`
>
> **`GET /inner/authorizer` 绝不能返回 token**——它是账号信息接口，
> 返回 token 等于给了一条绕过令牌管理的旁路。

- [ ] **Step 1: 写失败的测试**（重点断言）

在 `internal/innerapi/handler_test.go` 追加用例，至少覆盖：

1. `auth-url` 成功返回 `{"code":0,...,"data":{"url":"https://mp.weixin.qq.com/..."}}`；
   缺 `redirect_uri` 返 1004；`auth_type` 非法返 1004
2. `auth-callback` 成功返回 `data.appid`；缺 `auth_code` 返 1004；service 报错返 1003
3. `authorizer` 成功返回账号信息；**响应体里不含 `token`/`refresh_token`/`access_token` 任何字样**（这条必须断言）；
   不存在返 1002
4. `code2session` 成功返回三个字段；缺参返 1004
5. 所有失败分支**不回传上游错误原文**（沿用已有 `TestErrorMessageDoesNotLeakToken` 的写法）

- [ ] **Step 2: 实现四个 handler 并注册**

按已有 `componentAccessToken`/`authorizerAccessToken` 的形态实现，注意：

- `auth-url` 需要先取预授权码再拼 URL，两步任一失败都返 1003（预授权码依赖 component token，
  故 `ErrTicketNotReady` 仍要映射成 1001）
- `authorizer` 的响应体只放账号信息字段，**逐字段显式构造**，不要直接把 `*authorizer.Profile` 丢进 JSON
  （将来给它加 token 字段就会意外泄露）
- `code2session` 的 `session_key` 是敏感值，**可以返回给调用方**（这是该接口的正当返回值），
  但**绝不能进日志**

- [ ] **Step 3: main 装配、全量测试、门控并提交**

---

### Task 8: admin-cli 对账命令

**Files:**
- Create: `cmd/admin-cli/syncauthorizers.go`
- Modify: `cmd/admin-cli/main.go`（注册子命令）

**Interfaces:**
- Produces：`admin-cli sync-authorizers [--dry-run]`

> **这个命令能发现什么、不能发现什么，必须写进 usage 与注释**：
> `api_get_authorizer_list` **只返回 appid 列表，不返回 refresh_token**。
> 所以它能告诉你「微信侧有而本地没有」的授权方，但**补不回凭据**——
> 缺的只能让商户重新授权。老服务只在授权回调那一刻记录授权方，回调丢了就永久缺一条且无从发现，
> 这个命令就是为了补上这个观测缺口。

- [ ] **Step 1: 实现**

分页拉取微信侧全量 appid（每页 500），与 `authorizer.Repository.ListAppIDs` 比对，报告三类：
- 微信有、本地无 → **需要商户重新授权**（列出 appid）
- 本地有、微信无 → 可能已取消授权但事件丢失（建议核实）
- 两侧都有 → 正常

`--dry-run` 只报告不写库（当前实现本就只读，但保留该标志以便将来加自动补齐）。

- [ ] **Step 2: 测试、门控并提交**

---

## 完成标志

- `go test ./...` 全绿，三项质量门控零问题，两个二进制可构建
- 新增 `authorizer` 表；`internal/authflow` 域；四个 `/inner` 接口；三个授权事件处理器；对账命令

以下依赖真实环境，本轮无法验证：真实授权链路走通、微信报文的字段与嵌套结构、存量对账。

即能力清单的 **S3 完成标志：新授权只在本服务落库**——代码层面完成，真实链路验证待环境就绪。

## 下一步

S4（授权方消息通道转发下游）与 S5（代小程序开发全流程）——见 `docs/capability-inventory.md` §1.3、§1.4。
