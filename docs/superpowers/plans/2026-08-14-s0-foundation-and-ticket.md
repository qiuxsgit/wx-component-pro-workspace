# Plan 1：骨架 + S0（回调接收与 ticket 落库）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让 `wx-component-pro-server` 能启动、能接收微信服务商回调、验签解密后把 `component_verify_ticket` 幂等落库，达成能力清单的 S0 完成标志「本服务能持续收到 ticket」。

**Architecture:** Gin HTTP 服务，分层 handler → service → repository。回调走统一管线：验签 → AES 解密 → AppId 校验 → 幂等 → 落库 → 按 InfoType 路由。主键由 Redis idgen 在 INSERT 前取号。缓存抽象成 `cache.Cache` 接口，local/redis 两实现，锁语义收在接口内。

**Tech Stack:** Go 1.25.7 · Gin · `database/sql` + go-sql-driver/mysql（纯 SQL，无 ORM）· MySQL 8.0 · Redis（go-redis/v9）· `log/slog` + lumberjack

**上游文档：** 设计见 `docs/superpowers/specs/2026-08-14-s0-s3-component-foundation-design.md`；能力基线见 `docs/capability-inventory.md`。

## Global Constraints

- **代码位置**：全部在 `wx-component-pro-server` 子模块内（跟踪分支 `develop`）。下文所有路径均为该子模块内相对路径。
- **Go 版本**：`go.mod` 声明 `go 1.25.7`。模块路径 `gitee.com/qiuxsgit/wx-component-pro-server`。
- **质量门控**：每个 Task 的提交前必须 `gofmt -l .`（无输出）、`go vet ./...`、`golangci-lint run` 三项零问题。
- **主键**：`BIGINT NOT NULL`，**有符号，禁止 UNSIGNED**（负数区间预留系统预置/特殊值），DDL 禁 `AUTO_INCREMENT`，由 idgen 取号，Go 侧一律 `int64`。
- **数据库**：`ENGINE=InnoDB` · `CHARSET=utf8mb4` · `COLLATE=utf8mb4_unicode_ci` · **禁止外键** · 时间列 `DATETIME(6)` · DSN 带 `parseTime=true`。
- **[重要] 禁止 `INSERT ... ON DUPLICATE KEY UPDATE` 与 `REPLACE INTO`**：写入一律先查后写——存在则 UPDATE（不取号），不存在才取号 INSERT；并发撞唯一键时回查转 UPDATE。
- **判重复键必须比对索引名**：MySQL 1062 不区分是 PRIMARY 还是业务唯一键，只看错误码会把主键冲突误判成业务键冲突。统一用 `database.IsDuplicateKey(err, "<索引名>")`。
- **DDL 落位**：所有新 DDL 追加到 `sqls/develop/develop.sql`，不新建文件。
- **分层**：service 层**不得 import** `net/http` 或 `github.com/gin-gonic/gin`。
- **Context**：所有做 I/O 的函数第一参数为 `context.Context`。
- **错误**：用 `fmt.Errorf("pkg.Func: %w", err)` 包装；不得用 `_` 静默丢弃错误。
- **日志**：`log/slog`，生产路径禁 `fmt.Println`。**凭据只打前 4 位 + 长度**。
- **测试**：表驱动；fake/stub 实现接口，**不引入 mock 框架**。
- **[重要] 本轮不写集成测试**：开发机当前无 Redis / MySQL，已决定**不写需要真服务的测试代码**
  （`//go:build integration` 文件一个都不建）。凡是脱离真库无法覆盖的代码，在对应任务里已注明
  「未经执行进入仓库」，等有可用数据库时统一补验。**不得为绕开此限制引入 mock 框架。**
  纯逻辑（工厂选择、错误码判定、加解密、管线路由）必须用单测覆盖到位，不能借此放松。
- **回调响应**：`/wx/...` 无论处理成败一律返回明文 `success`（微信否则重推）。
- **提交**：每个 Task 结束提交一次；子模块提交后按 `/commit-code` 步骤七同步父仓指针。

---

### Task 1: 项目骨架与 /health 探活

**Files:**
- Create: `go.mod`
- Create: `cmd/server/main.go`
- Create: `internal/router/router.go`
- Test: `internal/router/router_test.go`

**Interfaces:**
- Consumes: 无（首个任务）
- Produces: `router.New() *gin.Engine` —— **注意 Task 7 会把签名改为 `router.New(d Deps) *gin.Engine`**，届时本任务的测试同步更新。

- [ ] **Step 1: 初始化模块并拉依赖**

```bash
cd wx-component-pro-server
go mod init gitee.com/qiuxsgit/wx-component-pro-server
go mod edit -go=1.25.7
go get github.com/gin-gonic/gin@latest
```

- [ ] **Step 2: 写失败的测试**

创建 `internal/router/router_test.go`：

```go
package router_test

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/router"
)

func TestMain(m *testing.M) {
	gin.SetMode(gin.TestMode)
	m.Run()
}

func TestHealthReturnsRealStatusCode(t *testing.T) {
	r := router.New()

	req := httptest.NewRequest(http.MethodGet, "/health", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	if w.Code != http.StatusOK {
		t.Fatalf("status = %d, want %d", w.Code, http.StatusOK)
	}
	if got := w.Body.String(); got != `{"status":"ok"}` {
		t.Fatalf("body = %q, want %q", got, `{"status":"ok"}`)
	}
}
```

- [ ] **Step 3: 运行测试确认失败**

Run: `go test ./internal/router/ -run TestHealthReturnsRealStatusCode -v`
Expected: FAIL —— `undefined: router.New`（包不存在，编译错误）

- [ ] **Step 4: 写最小实现**

创建 `internal/router/router.go`：

```go
// Package router 负责把依赖装配成 HTTP 路由表。
package router

import (
	"net/http"

	"github.com/gin-gonic/gin"
)

// New 构造 HTTP 路由。
func New() *gin.Engine {
	r := gin.New()

	// 探活豁免「恒 200」约定，返回真实 HTTP 状态码供探针判活。
	r.GET("/health", func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{"status": "ok"})
	})

	return r
}
```

- [ ] **Step 5: 运行测试确认通过**

Run: `go test ./internal/router/ -v`
Expected: PASS

- [ ] **Step 6: 写入口 main.go**

创建 `cmd/server/main.go`：

```go
// Command server 是 wx-component-pro 服务商服务的 HTTP 入口。
package main

import (
	"log/slog"
	"net/http"
	"os"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/router"
)

func main() {
	if err := run(); err != nil {
		slog.Error("server exited", "err", err)
		os.Exit(1)
	}
}

func run() error {
	r := router.New()

	srv := &http.Server{Addr: ":8080", Handler: r}
	slog.Info("server starting", "addr", srv.Addr)
	if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		return err
	}
	return nil
}
```

- [ ] **Step 7: 质量门控**

```bash
gofmt -l .
go vet ./...
golangci-lint run
```
Expected: `gofmt -l .` 无任何输出；后两条无 issue。

- [ ] **Step 8: 提交**

```bash
git add go.mod go.sum cmd/server/main.go internal/router/
git commit -m "feat(router): 项目骨架与 /health 探活

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: 配置装载与日志初始化

**Files:**
- Create: `internal/config/config.go`
- Create: `internal/config/logger.go`
- Test: `internal/config/config_test.go`

**Interfaces:**
- Consumes: 无
- Produces:
  - `config.Load() (*config.Config, error)`
  - `config.Config` 字段：`Port string`、`DB DBConfig`、`Log LogConfig`、`Cache CacheConfig`、`IDGen IDGenConfig`、`Component ComponentConfig`、`AdminToken string`
  - `(DBConfig).DSN() string`
  - `config.NewLogger(LogConfig) (*slog.Logger, error)`

- [ ] **Step 1: 写失败的测试**

创建 `internal/config/config_test.go`：

```go
package config_test

import (
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
)

// setComponentEnv 设置四件套必填项，让用例只关注自己要断言的部分。
func setComponentEnv(t *testing.T) {
	t.Helper()
	t.Setenv("COMPONENT_APPID", "wx1234567890")
	t.Setenv("COMPONENT_APP_SECRET", "secret")
	t.Setenv("COMPONENT_TOKEN", "token")
	t.Setenv("COMPONENT_ENCODING_AES_KEY", strings.Repeat("a", 43))
}

func TestLoadAppliesDefaults(t *testing.T) {
	setComponentEnv(t)

	cfg, err := config.Load()
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}

	if cfg.Port != "8080" {
		t.Errorf("Port = %q, want %q", cfg.Port, "8080")
	}
	if cfg.DB.Name != "wx_component_pro" {
		t.Errorf("DB.Name = %q, want %q", cfg.DB.Name, "wx_component_pro")
	}
	if cfg.Cache.Type != "local" {
		t.Errorf("Cache.Type = %q, want %q", cfg.Cache.Type, "local")
	}
	if cfg.IDGen.Offset != 1 || cfg.IDGen.Step != 1 {
		t.Errorf("IDGen = %+v, want offset=1 step=1", cfg.IDGen)
	}
}

func TestLoadRequiresComponentCredentials(t *testing.T) {
	cases := []string{
		"COMPONENT_APPID",
		"COMPONENT_APP_SECRET",
		"COMPONENT_TOKEN",
		"COMPONENT_ENCODING_AES_KEY",
	}
	for _, missing := range cases {
		t.Run(missing, func(t *testing.T) {
			setComponentEnv(t)
			t.Setenv(missing, "")

			_, err := config.Load()
			if err == nil {
				t.Fatalf("Load() error = nil, want error mentioning %s", missing)
			}
			if !strings.Contains(err.Error(), missing) {
				t.Fatalf("error = %v, want it to mention %s", err, missing)
			}
		})
	}
}

func TestDSNCarriesParseTime(t *testing.T) {
	setComponentEnv(t)
	t.Setenv("DB_USER", "root")
	t.Setenv("DB_PASSWORD", "pw")
	t.Setenv("DB_HOST", "10.0.0.1")
	t.Setenv("DB_PORT", "3307")
	t.Setenv("DB_NAME", "wxc")

	cfg, err := config.Load()
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}

	want := "root:pw@tcp(10.0.0.1:3307)/wxc?parseTime=true&charset=utf8mb4&loc=Local"
	if got := cfg.DB.DSN(); got != want {
		t.Fatalf("DSN() = %q, want %q", got, want)
	}
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `go test ./internal/config/ -v`
Expected: FAIL —— `undefined: config.Load`

- [ ] **Step 3: 实现配置装载**

创建 `internal/config/config.go`：

```go
// Package config 一次性读取全部环境变量，返回不可变的 Config。
// 禁止在其它包里散落 os.Getenv。
package config

import (
	"fmt"
	"os"
	"strconv"
)

// Config 是进程的全部配置，构造期读一次，之后只读。
type Config struct {
	Port       string
	DB         DBConfig
	Log        LogConfig
	Cache      CacheConfig
	IDGen      IDGenConfig
	Component  ComponentConfig
	AdminToken string
}

// DBConfig 是 MySQL 连接参数。
type DBConfig struct {
	Host     string
	Port     int
	User     string
	Password string
	Name     string
}

// DSN 组装 go-sql-driver/mysql 的连接串。parseTime 必须为 true，
// 否则 DATETIME 无法扫进 time.Time。
func (c DBConfig) DSN() string {
	return fmt.Sprintf("%s:%s@tcp(%s:%d)/%s?parseTime=true&charset=utf8mb4&loc=Local",
		c.User, c.Password, c.Host, c.Port, c.Name)
}

// LogConfig 控制 slog 输出目的地与轮转策略。
type LogConfig struct {
	Level      string
	File       string
	MaxSizeMB  int
	MaxBackups int
	MaxAgeDays int
	Compress   bool
}

// CacheConfig 选择缓存后端。多实例部署必须为 redis。
type CacheConfig struct {
	Type          string
	RedisAddr     string
	RedisPassword string
	RedisDB       int
}

// IDGenConfig 是主键取号参数，id = Offset + (raw-1)*Step。
type IDGenConfig struct {
	Offset int64
	Step   int64
	Heal   bool
}

// ComponentConfig 是第三方平台自身的身份凭据，四项皆必填。
type ComponentConfig struct {
	AppID          string
	AppSecret      string
	Token          string
	EncodingAESKey string
}

// Load 读取环境变量并校验必填项。
func Load() (*Config, error) {
	dbPort, err := envInt("DB_PORT", 3306)
	if err != nil {
		return nil, err
	}
	redisDB, err := envInt("REDIS_DB", 0)
	if err != nil {
		return nil, err
	}
	logMaxSize, err := envInt("LOG_MAX_SIZE_MB", 100)
	if err != nil {
		return nil, err
	}
	logMaxBackups, err := envInt("LOG_MAX_BACKUPS", 14)
	if err != nil {
		return nil, err
	}
	logMaxAge, err := envInt("LOG_MAX_AGE_DAYS", 30)
	if err != nil {
		return nil, err
	}
	logCompress, err := envBool("LOG_COMPRESS", true)
	if err != nil {
		return nil, err
	}
	idgenOffset, err := envInt("IDGEN_OFFSET", 1)
	if err != nil {
		return nil, err
	}
	idgenStep, err := envInt("IDGEN_STEP", 1)
	if err != nil {
		return nil, err
	}
	idgenHeal, err := envBool("IDGEN_HEAL", false)
	if err != nil {
		return nil, err
	}

	cfg := &Config{
		Port: env("PORT", "8080"),
		DB: DBConfig{
			Host:     env("DB_HOST", "127.0.0.1"),
			Port:     dbPort,
			User:     env("DB_USER", "root"),
			Password: env("DB_PASSWORD", ""),
			Name:     env("DB_NAME", "wx_component_pro"),
		},
		Log: LogConfig{
			Level:      env("LOG_LEVEL", "info"),
			File:       env("LOG_FILE", ""),
			MaxSizeMB:  logMaxSize,
			MaxBackups: logMaxBackups,
			MaxAgeDays: logMaxAge,
			Compress:   logCompress,
		},
		Cache: CacheConfig{
			Type:          env("MC_TYPE", "local"),
			RedisAddr:     env("REDIS_ADDR", "127.0.0.1:6379"),
			RedisPassword: env("REDIS_PASSWORD", ""),
			RedisDB:       redisDB,
		},
		IDGen: IDGenConfig{
			Offset: int64(idgenOffset),
			Step:   int64(idgenStep),
			Heal:   idgenHeal,
		},
		Component: ComponentConfig{
			AppID:          env("COMPONENT_APPID", ""),
			AppSecret:      env("COMPONENT_APP_SECRET", ""),
			Token:          env("COMPONENT_TOKEN", ""),
			EncodingAESKey: env("COMPONENT_ENCODING_AES_KEY", ""),
		},
		AdminToken: env("ADMIN_TOKEN", ""),
	}

	if err := cfg.validate(); err != nil {
		return nil, err
	}
	return cfg, nil
}

// validate 只校验「缺了就跑不起来」的项，可选项交给使用方判断。
func (c *Config) validate() error {
	required := []struct {
		name  string
		value string
	}{
		{"COMPONENT_APPID", c.Component.AppID},
		{"COMPONENT_APP_SECRET", c.Component.AppSecret},
		{"COMPONENT_TOKEN", c.Component.Token},
		{"COMPONENT_ENCODING_AES_KEY", c.Component.EncodingAESKey},
	}
	for _, r := range required {
		if r.value == "" {
			return fmt.Errorf("config.Load: 环境变量 %s 必填但为空", r.name)
		}
	}
	if c.DB.Name == "" {
		return fmt.Errorf("config.Load: 环境变量 DB_NAME 必填但为空")
	}
	return nil
}

func env(key, def string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return def
}

func envInt(key string, def int) (int, error) {
	v := os.Getenv(key)
	if v == "" {
		return def, nil
	}
	n, err := strconv.Atoi(v)
	if err != nil {
		return 0, fmt.Errorf("config.Load: 环境变量 %s 需为整数, got %q: %w", key, v, err)
	}
	return n, nil
}

func envBool(key string, def bool) (bool, error) {
	v := os.Getenv(key)
	if v == "" {
		return def, nil
	}
	b, err := strconv.ParseBool(v)
	if err != nil {
		return false, fmt.Errorf("config.Load: 环境变量 %s 需为布尔值, got %q: %w", key, v, err)
	}
	return b, nil
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `go test ./internal/config/ -v`
Expected: PASS（3 个用例，含 4 个子用例）

- [ ] **Step 5: 实现日志初始化**

```bash
go get gopkg.in/natefinch/lumberjack.v2@v2.2.1
```

创建 `internal/config/logger.go`：

```go
package config

import (
	"fmt"
	"io"
	"log/slog"
	"os"
	"strings"

	lumberjack "gopkg.in/natefinch/lumberjack.v2"
)

// NewLogger 按配置构造 slog.Logger。
// LOG_FILE 为空写 stdout；非空写该文件并启用应用内轮转。
// 文件不可写时向 stderr 打醒目告警并回退 stdout，绝不静默无日志。
func NewLogger(c LogConfig) (*slog.Logger, error) {
	var level slog.Level
	switch strings.ToLower(c.Level) {
	case "debug":
		level = slog.LevelDebug
	case "info", "":
		level = slog.LevelInfo
	case "warn":
		level = slog.LevelWarn
	case "error":
		level = slog.LevelError
	default:
		return nil, fmt.Errorf("config.NewLogger: 未知 LOG_LEVEL %q", c.Level)
	}

	var w io.Writer = os.Stdout
	if c.File != "" {
		if f, err := os.OpenFile(c.File, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644); err != nil {
			fmt.Fprintf(os.Stderr, "!!! LOG_FILE %q 不可写(%v)，已回退 stdout\n", c.File, err)
		} else {
			_ = f.Close()
			w = &lumberjack.Logger{
				Filename:   c.File,
				MaxSize:    c.MaxSizeMB,
				MaxBackups: c.MaxBackups,
				MaxAge:     c.MaxAgeDays,
				Compress:   c.Compress,
			}
		}
	}

	return slog.New(slog.NewJSONHandler(w, &slog.HandlerOptions{Level: level})), nil
}
```

- [ ] **Step 6: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add go.mod go.sum internal/config/
git commit -m "feat(config): 环境变量装载与 slog 初始化

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Cache 接口与进程内实现

**Files:**
- Create: `internal/cache/cache.go`
- Create: `internal/cache/local.go`
- Test: `internal/cache/local_test.go`

**Interfaces:**
- Consumes: 无
- Produces: `cache.Cache` 接口，方法集：
  - `Get(ctx, key) (string, bool, error)`
  - `Set(ctx, key, value string, ttl time.Duration) error`
  - `Del(ctx, key string) error`
  - `SetNX(ctx, key, value string, ttl time.Duration) (bool, error)`
  - `ReleaseLock(ctx, key, token string) error`
  - `Incr(ctx, key string) (int64, error)`
  - `cache.NewLocal() *cache.Local`

- [ ] **Step 1: 写失败的测试**

创建 `internal/cache/local_test.go`：

```go
package cache_test

import (
	"context"
	"testing"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
)

func TestLocalSetGetDel(t *testing.T) {
	ctx := context.Background()
	c := cache.NewLocal()

	if _, ok, err := c.Get(ctx, "missing"); err != nil || ok {
		t.Fatalf("Get(missing) = ok %v err %v, want ok=false err=nil", ok, err)
	}
	if err := c.Set(ctx, "k", "v", time.Minute); err != nil {
		t.Fatalf("Set() error = %v", err)
	}
	got, ok, err := c.Get(ctx, "k")
	if err != nil || !ok || got != "v" {
		t.Fatalf("Get(k) = %q ok %v err %v, want \"v\" true nil", got, ok, err)
	}
	if err := c.Del(ctx, "k"); err != nil {
		t.Fatalf("Del() error = %v", err)
	}
	if _, ok, _ := c.Get(ctx, "k"); ok {
		t.Fatal("Get(k) after Del: ok = true, want false")
	}
}

func TestLocalGetExpired(t *testing.T) {
	ctx := context.Background()
	c := cache.NewLocal()

	if err := c.Set(ctx, "k", "v", time.Nanosecond); err != nil {
		t.Fatalf("Set() error = %v", err)
	}
	time.Sleep(time.Millisecond)

	if _, ok, _ := c.Get(ctx, "k"); ok {
		t.Fatal("过期后 Get ok = true, want false")
	}
}

func TestLocalSetNXAndReleaseLock(t *testing.T) {
	ctx := context.Background()
	c := cache.NewLocal()

	ok, err := c.SetNX(ctx, "lock", "tokenA", time.Minute)
	if err != nil || !ok {
		t.Fatalf("首次 SetNX = %v err %v, want true nil", ok, err)
	}
	ok, err = c.SetNX(ctx, "lock", "tokenB", time.Minute)
	if err != nil || ok {
		t.Fatalf("重复 SetNX = %v err %v, want false nil", ok, err)
	}

	// 持有者不匹配时不得释放，否则会误删别人的锁。
	if err := c.ReleaseLock(ctx, "lock", "tokenB"); err != nil {
		t.Fatalf("ReleaseLock(错误 token) error = %v, want nil", err)
	}
	if _, ok, _ := c.Get(ctx, "lock"); !ok {
		t.Fatal("错误 token 竟然释放了锁")
	}

	if err := c.ReleaseLock(ctx, "lock", "tokenA"); err != nil {
		t.Fatalf("ReleaseLock(正确 token) error = %v", err)
	}
	if _, ok, _ := c.Get(ctx, "lock"); ok {
		t.Fatal("正确 token 未能释放锁")
	}
}

func TestLocalIncr(t *testing.T) {
	ctx := context.Background()
	c := cache.NewLocal()

	for want := int64(1); want <= 3; want++ {
		got, err := c.Incr(ctx, "seq")
		if err != nil {
			t.Fatalf("Incr() error = %v", err)
		}
		if got != want {
			t.Fatalf("Incr() = %d, want %d", got, want)
		}
	}
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `go test ./internal/cache/ -v`
Expected: FAIL —— `undefined: cache.NewLocal`

- [ ] **Step 3: 定义接口**

创建 `internal/cache/cache.go`：

```go
// Package cache 抽象缓存后端（进程内 / Redis），并把分布式锁语义收在接口内，
// 使业务层不感知 Redis 的 Lua 细节。
package cache

import (
	"context"
	"time"
)

// Cache 是缓存后端的统一接口。
type Cache interface {
	// Get 返回值与是否命中；未命中不算错误。
	Get(ctx context.Context, key string) (string, bool, error)
	// Set 写入并设置存活时间；ttl <= 0 表示不过期。
	Set(ctx context.Context, key, value string, ttl time.Duration) error
	// Del 删除键；键不存在不算错误。
	Del(ctx context.Context, key string) error
	// SetNX 仅在键不存在时写入，返回是否写成功。用于抢锁。
	SetNX(ctx context.Context, key, value string, ttl time.Duration) (bool, error)
	// ReleaseLock 仅当键的当前值等于 token 时才删除，避免误删他人持有的锁。
	// 键不存在或持有者不匹配都不算错误。
	ReleaseLock(ctx context.Context, key, token string) error
	// Incr 原子自增并返回新值，键不存在时从 0 开始。
	Incr(ctx context.Context, key string) (int64, error)
}
```

- [ ] **Step 4: 实现进程内缓存**

创建 `internal/cache/local.go`：

```go
package cache

import (
	"context"
	"strconv"
	"sync"
	"time"
)

type localEntry struct {
	value    string
	expireAt time.Time // 零值表示永不过期
}

func (e localEntry) expired(now time.Time) bool {
	return !e.expireAt.IsZero() && now.After(e.expireAt)
}

// Local 是进程内缓存，仅供单实例开发/测试使用。
// 多实例部署必须用 Redis：本实现的锁与自增不跨进程。
type Local struct {
	mu   sync.Mutex
	data map[string]localEntry
}

// NewLocal 构造进程内缓存。
func NewLocal() *Local {
	return &Local{data: make(map[string]localEntry)}
}

var _ Cache = (*Local)(nil)

func (l *Local) Get(_ context.Context, key string) (string, bool, error) {
	l.mu.Lock()
	defer l.mu.Unlock()

	e, ok := l.data[key]
	if !ok {
		return "", false, nil
	}
	if e.expired(time.Now()) {
		delete(l.data, key)
		return "", false, nil
	}
	return e.value, true, nil
}

func (l *Local) Set(_ context.Context, key, value string, ttl time.Duration) error {
	l.mu.Lock()
	defer l.mu.Unlock()

	l.data[key] = newEntry(value, ttl)
	return nil
}

func (l *Local) Del(_ context.Context, key string) error {
	l.mu.Lock()
	defer l.mu.Unlock()

	delete(l.data, key)
	return nil
}

func (l *Local) SetNX(_ context.Context, key, value string, ttl time.Duration) (bool, error) {
	l.mu.Lock()
	defer l.mu.Unlock()

	if e, ok := l.data[key]; ok && !e.expired(time.Now()) {
		return false, nil
	}
	l.data[key] = newEntry(value, ttl)
	return true, nil
}

func (l *Local) ReleaseLock(_ context.Context, key, token string) error {
	l.mu.Lock()
	defer l.mu.Unlock()

	if e, ok := l.data[key]; ok && e.value == token {
		delete(l.data, key)
	}
	return nil
}

func (l *Local) Incr(_ context.Context, key string) (int64, error) {
	l.mu.Lock()
	defer l.mu.Unlock()

	var cur int64
	if e, ok := l.data[key]; ok && !e.expired(time.Now()) {
		// 非数值内容视为从 0 重新计数，与 Redis 的报错行为不同，
		// 但 local 仅用于开发，简化处理。
		cur, _ = strconv.ParseInt(e.value, 10, 64)
	}
	cur++
	l.data[key] = localEntry{value: strconv.FormatInt(cur, 10)}
	return cur, nil
}

func newEntry(value string, ttl time.Duration) localEntry {
	e := localEntry{value: value}
	if ttl > 0 {
		e.expireAt = time.Now().Add(ttl)
	}
	return e
}
```

- [ ] **Step 5: 运行测试确认通过**

Run: `go test ./internal/cache/ -v`
Expected: PASS（4 个用例）

- [ ] **Step 6: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add internal/cache/
git commit -m "feat(cache): Cache 接口与进程内实现

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: Redis 缓存实现与工厂

**Files:**
- Create: `internal/cache/redis.go`
- Create: `internal/cache/factory.go`
- Test: `internal/cache/factory_test.go`

**Interfaces:**
- Consumes: `cache.Cache`（Task 3）、`config.CacheConfig`（Task 2）
- Produces: `cache.New(cfg config.CacheConfig) (cache.Cache, error)`、`cache.NewRedis(...) *cache.Redis`

- [ ] **Step 1: 拉依赖并写工厂的失败测试**

```bash
go get github.com/redis/go-redis/v9@latest
```

> **[重要] 本任务不写集成测试**：本机无 Redis，且项目已决定不写需要真服务的测试代码。
> 因此 `Redis` 后端的六个方法**没有自动化覆盖**——这是已知并记录在案的缺口，不要试图用
> mock 框架补（项目规则禁止引入 mock 框架）。
> 但**工厂的选择逻辑不需要真连接**（`redis.NewClient` 只构造客户端、不建立连接），
> 必须单测覆盖。

创建 `internal/cache/factory_test.go`：

```go
package cache_test

import (
	fmt "fmt"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
)

func TestNewSelectsBackendByType(t *testing.T) {
	cases := []struct {
		name    string
		cfgType string
		want    string // 期望构造出的具体类型
		wantErr bool
	}{
		{name: "空串按默认走 local", cfgType: "", want: "*cache.Local"},
		{name: "显式 local", cfgType: "local", want: "*cache.Local"},
		{name: "redis", cfgType: "redis", want: "*cache.Redis"},
		{name: "未知类型必须报错", cfgType: "memcached", wantErr: true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := cache.New(config.CacheConfig{
				Type:      tc.cfgType,
				RedisAddr: "127.0.0.1:6379",
			})
			if tc.wantErr {
				if err == nil {
					t.Fatalf("New(%q) error = nil, want error", tc.cfgType)
				}
				return
			}
			if err != nil {
				t.Fatalf("New(%q) error = %v", tc.cfgType, err)
			}
			if name := fmt.Sprintf("%T", got); name != tc.want {
				t.Fatalf("New(%q) 构造出 %s, want %s", tc.cfgType, name, tc.want)
			}
		})
	}
}
```

- [ ] **Step 2: 运行确认失败**

Run: `go test ./internal/cache/ -run TestNewSelectsBackendByType -v`
Expected: FAIL —— `undefined: cache.New`


- [ ] **Step 3: 实现 Redis 后端**

创建 `internal/cache/redis.go`：

```go
package cache

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/redis/go-redis/v9"
)

// releaseLockScript 保证「比对持有者」与「删除」是原子的：
// 分两步做会在过期边界误删他人刚抢到的锁。
var releaseLockScript = redis.NewScript(`
if redis.call("GET", KEYS[1]) == ARGV[1] then
	return redis.call("DEL", KEYS[1])
end
return 0
`)

// Redis 是基于 go-redis 的缓存后端，支持多实例共享。
type Redis struct {
	c *redis.Client
}

// NewRedis 构造 Redis 后端。
func NewRedis(addr, password string, db int) *Redis {
	return &Redis{c: redis.NewClient(&redis.Options{
		Addr:     addr,
		Password: password,
		DB:       db,
	})}
}

var _ Cache = (*Redis)(nil)

func (r *Redis) Get(ctx context.Context, key string) (string, bool, error) {
	v, err := r.c.Get(ctx, key).Result()
	if errors.Is(err, redis.Nil) {
		return "", false, nil
	}
	if err != nil {
		return "", false, fmt.Errorf("cache.Redis.Get(%s): %w", key, err)
	}
	return v, true, nil
}

func (r *Redis) Set(ctx context.Context, key, value string, ttl time.Duration) error {
	if err := r.c.Set(ctx, key, value, ttl).Err(); err != nil {
		return fmt.Errorf("cache.Redis.Set(%s): %w", key, err)
	}
	return nil
}

func (r *Redis) Del(ctx context.Context, key string) error {
	if err := r.c.Del(ctx, key).Err(); err != nil {
		return fmt.Errorf("cache.Redis.Del(%s): %w", key, err)
	}
	return nil
}

func (r *Redis) SetNX(ctx context.Context, key, value string, ttl time.Duration) (bool, error) {
	ok, err := r.c.SetNX(ctx, key, value, ttl).Result()
	if err != nil {
		return false, fmt.Errorf("cache.Redis.SetNX(%s): %w", key, err)
	}
	return ok, nil
}

func (r *Redis) ReleaseLock(ctx context.Context, key, token string) error {
	if err := releaseLockScript.Run(ctx, r.c, []string{key}, token).Err(); err != nil && !errors.Is(err, redis.Nil) {
		return fmt.Errorf("cache.Redis.ReleaseLock(%s): %w", key, err)
	}
	return nil
}

func (r *Redis) Incr(ctx context.Context, key string) (int64, error) {
	n, err := r.c.Incr(ctx, key).Result()
	if err != nil {
		return 0, fmt.Errorf("cache.Redis.Incr(%s): %w", key, err)
	}
	return n, nil
}
```

创建 `internal/cache/factory.go`：

```go
package cache

import (
	"fmt"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
)

// New 按配置选择缓存后端。多实例部署必须选 redis：
// local 后端的锁与取号不跨进程，会导致重复取号与并发刷新。
func New(c config.CacheConfig) (Cache, error) {
	switch c.Type {
	case "local", "":
		return NewLocal(), nil
	case "redis":
		return NewRedis(c.RedisAddr, c.RedisPassword, c.RedisDB), nil
	default:
		return nil, fmt.Errorf("cache.New: 未知 MC_TYPE %q（可选 local / redis）", c.Type)
	}
}
```

- [ ] **Step 4: 运行测试确认通过**

```bash
go test ./internal/cache/ -v
```
Expected: PASS，含工厂的 4 个子用例。（Redis 后端方法本身无覆盖，原因见 Step 1。）

- [ ] **Step 5: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add go.mod go.sum internal/cache/
git commit -m "feat(cache): Redis 后端与工厂，锁释放用 Lua 保证原子

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 5: 主键取号 idgen

**Files:**
- Create: `pkg/idgen/idgen.go`
- Test: `pkg/idgen/idgen_test.go`

**Interfaces:**
- Consumes: 无（自定义 `idgen.Counter` 接口，`cache.Cache` 天然满足）
- Produces:
  - `idgen.Counter` 接口：`Incr(ctx, key string) (int64, error)`
  - `idgen.New(c Counter, offset, step int64) *idgen.Generator`
  - `(*Generator).Next(ctx, table string) (int64, error)`
  - `(*Generator).Insert(ctx, table string, fn func(id int64) error) error`

- [ ] **Step 1: 写失败的测试**

创建 `pkg/idgen/idgen_test.go`：

```go
package idgen_test

import (
	"context"
	"errors"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

// fakeCounter 是内存版计数器，记录被自增的 key 以便断言命名。
type fakeCounter struct {
	values map[string]int64
	err    error
}

func newFakeCounter() *fakeCounter {
	return &fakeCounter{values: make(map[string]int64)}
}

func (f *fakeCounter) Incr(_ context.Context, key string) (int64, error) {
	if f.err != nil {
		return 0, f.err
	}
	f.values[key]++
	return f.values[key], nil
}

func TestNextAppliesOffsetAndStep(t *testing.T) {
	cases := []struct {
		name   string
		offset int64
		step   int64
		want   []int64
	}{
		{name: "默认车道", offset: 1, step: 1, want: []int64{1, 2, 3}},
		{name: "偏移车道", offset: 2, step: 10, want: []int64{2, 12, 22}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			g := idgen.New(newFakeCounter(), tc.offset, tc.step)
			for i, want := range tc.want {
				got, err := g.Next(context.Background(), "authorizer")
				if err != nil {
					t.Fatalf("第 %d 次 Next() error = %v", i+1, err)
				}
				if got != want {
					t.Fatalf("第 %d 次 Next() = %d, want %d", i+1, got, want)
				}
			}
		})
	}
}

func TestNextUsesIdseqKeyNaming(t *testing.T) {
	fc := newFakeCounter()
	g := idgen.New(fc, 1, 1)

	if _, err := g.Next(context.Background(), "callback_event"); err != nil {
		t.Fatalf("Next() error = %v", err)
	}
	if _, ok := fc.values["idseq:callback_event"]; !ok {
		t.Fatalf("计数器 key = %v, want 含 idseq:callback_event", fc.values)
	}
}

func TestInsertPassesIDAndPropagatesError(t *testing.T) {
	g := idgen.New(newFakeCounter(), 1, 1)

	var got int64
	if err := g.Insert(context.Background(), "authorizer", func(id int64) error {
		got = id
		return nil
	}); err != nil {
		t.Fatalf("Insert() error = %v", err)
	}
	if got != 1 {
		t.Fatalf("闭包收到 id = %d, want 1", got)
	}

	wantErr := errors.New("insert failed")
	err := g.Insert(context.Background(), "authorizer", func(int64) error { return wantErr })
	if !errors.Is(err, wantErr) {
		t.Fatalf("Insert() error = %v, want wrap %v", err, wantErr)
	}
}

func TestNextWrapsCounterError(t *testing.T) {
	wantErr := errors.New("redis down")
	fc := newFakeCounter()
	fc.err = wantErr

	g := idgen.New(fc, 1, 1)
	_, err := g.Next(context.Background(), "authorizer")
	if !errors.Is(err, wantErr) {
		t.Fatalf("Next() error = %v, want wrap %v", err, wantErr)
	}
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `go test ./pkg/idgen/ -v`
Expected: FAIL —— `undefined: idgen.New`

- [ ] **Step 3: 实现取号器**

创建 `pkg/idgen/idgen.go`：

```go
// Package idgen 在 INSERT 前生成主键。
// 所有表主键统一走这里：BIGINT 有符号，负数区间预留给系统预置记录，
// 本包只发正数；DDL 不使用 AUTO_INCREMENT。
package idgen

import (
	"context"
	"fmt"
)

// Counter 是原子自增计数器，由缓存层实现。
type Counter interface {
	Incr(ctx context.Context, key string) (int64, error)
}

// Generator 按 id = offset + (raw-1)*step 发号。
// offset/step 为未来多 Redis 分段取号打底，默认 1/1 即 1,2,3…
type Generator struct {
	counter Counter
	offset  int64
	step    int64
}

// New 构造取号器。offset/step 小于 1 时按 1 处理。
func New(c Counter, offset, step int64) *Generator {
	if offset < 1 {
		offset = 1
	}
	if step < 1 {
		step = 1
	}
	return &Generator{counter: c, offset: offset, step: step}
}

// Next 为指定表取下一个主键。key 命名 idseq:<真实表名>。
func (g *Generator) Next(ctx context.Context, table string) (int64, error) {
	raw, err := g.counter.Incr(ctx, "idseq:"+table)
	if err != nil {
		return 0, fmt.Errorf("idgen.Next(%s): %w", table, err)
	}
	return g.offset + (raw-1)*g.step, nil
}

// Insert 先取号再执行插入闭包，闭包内负责把 id 写进实体并执行 INSERT。
func (g *Generator) Insert(ctx context.Context, table string, fn func(id int64) error) error {
	id, err := g.Next(ctx, table)
	if err != nil {
		return err
	}
	if err := fn(id); err != nil {
		return fmt.Errorf("idgen.Insert(%s): %w", table, err)
	}
	return nil
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `go test ./pkg/idgen/ -v`
Expected: PASS（4 个用例，含 2 个子用例）

- [ ] **Step 5: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add pkg/idgen/
git commit -m "feat(idgen): Redis 取号器，id = offset + (raw-1)*step

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 6: httpx 双信封

**Files:**
- Create: `internal/httpx/envelope.go`
- Create: `internal/httpx/inner.go`
- Test: `internal/httpx/envelope_test.go`
- Test: `internal/httpx/inner_test.go`

**Interfaces:**
- Consumes: 无
- Produces:
  - 标准信封：`httpx.OK(c, data any)`、`httpx.Created(c, data any)`、`httpx.NoData(c)`、`httpx.ErrorL(c *gin.Context, code int, message string)`、`httpx.Fail(c *gin.Context, code int, message string, err error)`
  - inner 信封：`httpx.InnerOK(c *gin.Context, data any)`、`httpx.InnerFail(c *gin.Context, code int, msg string)`
  - inner 错误码常量：`httpx.InnerCodeOK=0`、`InnerCodeTicketNotReady=1001`、`InnerCodeAuthorizerNotFound=1002`、`InnerCodeWechatAPIFailed=1003`、`InnerCodeBadRequest=1004`

- [ ] **Step 1: 写失败的测试**

创建 `internal/httpx/envelope_test.go`：

```go
package httpx_test

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

func TestMain(m *testing.M) {
	gin.SetMode(gin.TestMode)
	m.Run()
}

// runHandler 在隔离的 gin 上下文里跑一个 handler，返回响应记录器。
func runHandler(h gin.HandlerFunc) *httptest.ResponseRecorder {
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.Request = httptest.NewRequest(http.MethodGet, "/", nil)
	h(c)
	return w
}

func TestStandardEnvelopeAlwaysHTTP200(t *testing.T) {
	cases := []struct {
		name     string
		handler  gin.HandlerFunc
		wantBody string
	}{
		{
			name:     "OK",
			handler:  func(c *gin.Context) { httpx.OK(c, gin.H{"n": 1}) },
			wantBody: `{"code":200,"data":{"n":1}}`,
		},
		{
			name:     "Created",
			handler:  func(c *gin.Context) { httpx.Created(c, gin.H{"n": 1}) },
			wantBody: `{"code":201,"data":{"n":1}}`,
		},
		{
			name:     "NoData",
			handler:  func(c *gin.Context) { httpx.NoData(c) },
			wantBody: `{"code":200,"data":null}`,
		},
		{
			name:     "ErrorL",
			handler:  func(c *gin.Context) { httpx.ErrorL(c, http.StatusBadRequest, "参数错误") },
			wantBody: `{"code":400,"message":"参数错误","requestId":""}`,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			w := runHandler(tc.handler)

			// 业务接口 HTTP 状态恒 200，真实语义码在信封里。
			if w.Code != http.StatusOK {
				t.Fatalf("HTTP status = %d, want 200", w.Code)
			}
			if got := w.Body.String(); got != tc.wantBody {
				t.Fatalf("body = %s, want %s", got, tc.wantBody)
			}
		})
	}
}
```

创建 `internal/httpx/inner_test.go`：

```go
package httpx_test

import (
	"net/http"
	"testing"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

// /inner 是 Java 侧已在调用的历史契约：成功 code=0，失败 code!=0 且 msg 进异常信息。
// 与标准信封的 code:200 刻意不同，不要统一。
func TestInnerEnvelope(t *testing.T) {
	cases := []struct {
		name     string
		handler  gin.HandlerFunc
		wantBody string
	}{
		{
			name:     "成功",
			handler:  func(c *gin.Context) { httpx.InnerOK(c, gin.H{"token": "abc"}) },
			wantBody: `{"code":0,"msg":"","data":{"token":"abc"}}`,
		},
		{
			name: "ticket 未就绪",
			handler: func(c *gin.Context) {
				httpx.InnerFail(c, httpx.InnerCodeTicketNotReady, "component_verify_ticket 尚未就绪")
			},
			wantBody: `{"code":1001,"msg":"component_verify_ticket 尚未就绪","data":null}`,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			w := runHandler(tc.handler)

			if w.Code != http.StatusOK {
				t.Fatalf("HTTP status = %d, want 200", w.Code)
			}
			if got := w.Body.String(); got != tc.wantBody {
				t.Fatalf("body = %s, want %s", got, tc.wantBody)
			}
		})
	}
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `go test ./internal/httpx/ -v`
Expected: FAIL —— `undefined: httpx.OK`

- [ ] **Step 3: 实现标准信封**

创建 `internal/httpx/envelope.go`：

```go
// Package httpx 收口 HTTP 响应写法。业务代码禁止手写响应信封。
package httpx

import (
	"log/slog"
	"net/http"

	"github.com/gin-gonic/gin"
)

// RequestIDKey 是 RequestID 中间件写进 gin.Context 的键名。
const RequestIDKey = "request_id"

type successEnvelope struct {
	Code int `json:"code"`
	Data any `json:"data"`
}

type errorEnvelope struct {
	Code      int    `json:"code"`
	Message   string `json:"message"`
	RequestID string `json:"requestId"`
}

// OK 写成功响应：{"code":200,"data":...}
func OK(c *gin.Context, data any) {
	c.JSON(http.StatusOK, successEnvelope{Code: http.StatusOK, Data: data})
}

// Created 写创建成功响应：{"code":201,"data":...}
func Created(c *gin.Context, data any) {
	c.JSON(http.StatusOK, successEnvelope{Code: http.StatusCreated, Data: data})
}

// NoData 写无内容响应（原 204 语义）：{"code":200,"data":null}
func NoData(c *gin.Context) {
	c.JSON(http.StatusOK, successEnvelope{Code: http.StatusOK, Data: nil})
}

// ErrorL 写客户端错误（400/401/404/429）。HTTP 状态仍为 200。
func ErrorL(c *gin.Context, code int, message string) {
	c.JSON(http.StatusOK, errorEnvelope{
		Code:      code,
		Message:   message,
		RequestID: RequestID(c),
	})
}

// Fail 写服务端意外失败（500）。必须传入真实 err —— 由本函数记录
// 含 request_id 的 slog.Error 后再写信封。禁止对 500 直接用 ErrorL 而丢掉 err。
func Fail(c *gin.Context, code int, message string, err error) {
	rid := RequestID(c)
	slog.Error("request failed",
		"request_id", rid,
		"path", c.Request.URL.Path,
		"code", code,
		"err", err,
	)
	c.JSON(http.StatusOK, errorEnvelope{Code: code, Message: message, RequestID: rid})
}

// RequestID 取出本次请求的追踪 ID，未注入时返回空串。
func RequestID(c *gin.Context) string {
	if v, ok := c.Get(RequestIDKey); ok {
		if s, ok := v.(string); ok {
			return s
		}
	}
	return ""
}
```

- [ ] **Step 4: 实现 inner 信封**

创建 `internal/httpx/inner.go`：

```go
package httpx

import (
	"net/http"

	"github.com/gin-gonic/gin"
)

// /inner 的错误码：固定小集合，不复用 HTTP 状态码，避免与 code:0 语义混淆。
const (
	InnerCodeOK                 = 0
	InnerCodeTicketNotReady     = 1001
	InnerCodeAuthorizerNotFound = 1002
	InnerCodeWechatAPIFailed    = 1003
	InnerCodeBadRequest         = 1004
)

// innerEnvelope 是 Java 侧 WxcUtils 已在解析的历史契约，字段名与顺序不可改。
type innerEnvelope struct {
	Code int    `json:"code"`
	Msg  string `json:"msg"`
	Data any    `json:"data"`
}

// InnerOK 写 /inner 成功响应：{"code":0,"msg":"","data":...}
func InnerOK(c *gin.Context, data any) {
	c.JSON(http.StatusOK, innerEnvelope{Code: InnerCodeOK, Msg: "", Data: data})
}

// InnerFail 写 /inner 失败响应。调用方（Java）见 code != 0 即抛异常，msg 进错误信息。
func InnerFail(c *gin.Context, code int, msg string) {
	c.JSON(http.StatusOK, innerEnvelope{Code: code, Msg: msg, Data: nil})
}
```

- [ ] **Step 5: 运行测试确认通过**

Run: `go test ./internal/httpx/ -v`
Expected: PASS（2 个用例，共 6 个子用例）

- [ ] **Step 6: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add internal/httpx/
git commit -m "feat(httpx): 标准信封与 /inner 兼容信封

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 7: 中间件与路由装配

**Files:**
- Create: `internal/middleware/requestid.go`
- Create: `internal/middleware/recovery.go`
- Create: `internal/middleware/accesslog.go`
- Modify: `internal/router/router.go`（`New()` → `New(d Deps)`）
- Modify: `internal/router/router_test.go`（同步新签名）
- Modify: `cmd/server/main.go`（装配依赖 + 优雅关闭）
- Test: `internal/middleware/middleware_test.go`

**Interfaces:**
- Consumes: `httpx.RequestIDKey`（Task 6）、`config.Config`（Task 2）、`cache.Cache`（Task 3/4）、`idgen.Generator`（Task 5）
- Produces:
  - `middleware.RequestID() gin.HandlerFunc`、`middleware.Recovery(*slog.Logger) gin.HandlerFunc`、`middleware.AccessLog(*slog.Logger) gin.HandlerFunc`
  - `router.Deps{Cfg *config.Config; DB *sql.DB; MC cache.Cache; IDs *idgen.Generator; Logger *slog.Logger}`
  - `router.New(d Deps) *gin.Engine`
  - HTTP 头常量 `middleware.HeaderRequestID = "X-Request-ID"`

- [ ] **Step 1: 写失败的测试**

创建 `internal/middleware/middleware_test.go`：

```go
package middleware_test

import (
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/middleware"
)

func TestMain(m *testing.M) {
	gin.SetMode(gin.TestMode)
	m.Run()
}

func discardLogger() *slog.Logger {
	return slog.New(slog.NewTextHandler(io.Discard, nil))
}

func TestRequestIDPassesThroughIncomingHeader(t *testing.T) {
	r := gin.New()
	r.Use(middleware.RequestID())

	var seen string
	r.GET("/", func(c *gin.Context) {
		seen = httpx.RequestID(c)
		c.Status(http.StatusOK)
	})

	req := httptest.NewRequest(http.MethodGet, "/", nil)
	req.Header.Set(middleware.HeaderRequestID, "rid-from-caller")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	if seen != "rid-from-caller" {
		t.Fatalf("context request id = %q, want %q", seen, "rid-from-caller")
	}
	if got := w.Header().Get(middleware.HeaderRequestID); got != "rid-from-caller" {
		t.Fatalf("response header = %q, want %q", got, "rid-from-caller")
	}
}

func TestRequestIDGeneratesWhenAbsent(t *testing.T) {
	r := gin.New()
	r.Use(middleware.RequestID())
	r.GET("/", func(c *gin.Context) { c.Status(http.StatusOK) })

	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/", nil))

	if got := w.Header().Get(middleware.HeaderRequestID); got == "" {
		t.Fatal("未注入 request id")
	}
}

func TestRecoveryTurnsPanicIntoEnvelope(t *testing.T) {
	r := gin.New()
	r.Use(middleware.RequestID(), middleware.Recovery(discardLogger()))
	r.GET("/boom", func(*gin.Context) { panic("boom") })

	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/boom", nil))

	// panic 也要落成标准信封，HTTP 状态仍为 200。
	if w.Code != http.StatusOK {
		t.Fatalf("HTTP status = %d, want 200", w.Code)
	}
	if body := w.Body.String(); body == "" || body[:12] != `{"code":500,` {
		t.Fatalf("body = %s, want 500 信封", body)
	}
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `go test ./internal/middleware/ -v`
Expected: FAIL —— `undefined: middleware.RequestID`

- [ ] **Step 3: 实现三个中间件**

创建 `internal/middleware/requestid.go`：

```go
// Package middleware 提供全局 HTTP 中间件。
// 注册顺序固定为 RequestID → Recovery → AccessLog。
package middleware

import (
	"crypto/rand"
	"encoding/hex"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

// HeaderRequestID 是链路追踪头，存在则透传，不存在则生成。
const HeaderRequestID = "X-Request-ID"

// RequestID 注入/透传请求 ID，写进 gin.Context 与响应头。
func RequestID() gin.HandlerFunc {
	return func(c *gin.Context) {
		rid := c.GetHeader(HeaderRequestID)
		if rid == "" {
			rid = newRequestID()
		}
		c.Set(httpx.RequestIDKey, rid)
		c.Header(HeaderRequestID, rid)
		c.Next()
	}
}

func newRequestID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		// crypto/rand 失败属于不可恢复的环境问题，但请求 ID 只用于排障，
		// 退化成空串比让请求失败更合适。
		return ""
	}
	return hex.EncodeToString(b[:])
}
```

创建 `internal/middleware/recovery.go`：

```go
package middleware

import (
	"fmt"
	"log/slog"
	"net/http"
	"runtime/debug"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

// Recovery 捕获 panic，落成 500 信封并记录堆栈。
func Recovery(logger *slog.Logger) gin.HandlerFunc {
	return func(c *gin.Context) {
		defer func() {
			if rec := recover(); rec != nil {
				logger.Error("panic recovered",
					"request_id", httpx.RequestID(c),
					"path", c.Request.URL.Path,
					"panic", fmt.Sprint(rec),
					"stack", string(debug.Stack()),
				)
				c.Abort()
				// 此处用 ErrorL 而非 Fail 是刻意的：Fail 的价值在于「记录真实 err」，
				// 而上一行已经把 panic 值与完整堆栈记进日志了，再调 Fail 只会重复记一遍。
				// CLAUDE.md「500 必须用 Fail」针对的是 handler 里拿到 error 的场景。
				httpx.ErrorL(c, http.StatusInternalServerError, "服务器内部错误")
			}
		}()
		c.Next()
	}
}
```

创建 `internal/middleware/accesslog.go`：

```go
package middleware

import (
	"log/slog"
	"time"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

// AccessLog 每请求记录一条访问日志。
// 不记录请求体：回调体含凭据，且大体积会拖慢日志写入。
func AccessLog(logger *slog.Logger) gin.HandlerFunc {
	return func(c *gin.Context) {
		start := time.Now()
		c.Next()

		logger.Info("access",
			"request_id", httpx.RequestID(c),
			"method", c.Request.Method,
			"path", c.Request.URL.Path,
			"status", c.Writer.Status(),
			"latency_ms", time.Since(start).Milliseconds(),
			"client_ip", c.ClientIP(),
		)
	}
}
```

- [ ] **Step 4: 运行中间件测试确认通过**

Run: `go test ./internal/middleware/ -v`
Expected: PASS（3 个用例）

- [ ] **Step 5: 改造 router 接受依赖**

替换 `internal/router/router.go` 全文：

```go
// Package router 负责把依赖装配成 HTTP 路由表。
package router

import (
	"database/sql"
	"log/slog"
	"net/http"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/middleware"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

// Deps 是路由装配所需的全部依赖，由 main 构造后注入。
// 禁止在包级持有这些对象。
type Deps struct {
	Cfg    *config.Config
	DB     *sql.DB
	MC     cache.Cache
	IDs    *idgen.Generator
	Logger *slog.Logger
}

// New 构造 HTTP 路由。中间件顺序固定：RequestID → Recovery → AccessLog。
func New(d Deps) *gin.Engine {
	r := gin.New()
	r.Use(
		middleware.RequestID(),
		middleware.Recovery(d.Logger),
		middleware.AccessLog(d.Logger),
	)

	// 探活豁免「恒 200」约定，返回真实 HTTP 状态码供探针判活。
	r.GET("/health", func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{"status": "ok"})
	})

	return r
}
```

替换 `internal/router/router_test.go` 全文：

```go
package router_test

import (
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/router"
)

func TestMain(m *testing.M) {
	gin.SetMode(gin.TestMode)
	m.Run()
}

func testDeps() router.Deps {
	return router.Deps{Logger: slog.New(slog.NewTextHandler(io.Discard, nil))}
}

func TestHealthReturnsRealStatusCode(t *testing.T) {
	r := router.New(testDeps())

	req := httptest.NewRequest(http.MethodGet, "/health", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	if w.Code != http.StatusOK {
		t.Fatalf("status = %d, want %d", w.Code, http.StatusOK)
	}
	if got := w.Body.String(); got != `{"status":"ok"}` {
		t.Fatalf("body = %q, want %q", got, `{"status":"ok"}`)
	}
}
```

- [ ] **Step 6: 改造 main 装配依赖与优雅关闭**

替换 `cmd/server/main.go` 全文：

```go
// Command server 是 wx-component-pro 服务商服务的 HTTP 入口。
package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/router"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

func main() {
	if err := run(); err != nil {
		slog.Error("server exited with error", "err", err)
		os.Exit(1)
	}
}

func run() error {
	cfg, err := config.Load()
	if err != nil {
		return err
	}

	logger, err := config.NewLogger(cfg.Log)
	if err != nil {
		return err
	}
	slog.SetDefault(logger)

	mc, err := cache.New(cfg.Cache)
	if err != nil {
		return err
	}

	ids := idgen.New(mc, cfg.IDGen.Offset, cfg.IDGen.Step)

	r := router.New(router.Deps{
		Cfg:    cfg,
		MC:     mc,
		IDs:    ids,
		Logger: logger,
	})

	srv := &http.Server{
		Addr:              ":" + cfg.Port,
		Handler:           r,
		ReadHeaderTimeout: 10 * time.Second,
	}

	errCh := make(chan error, 1)
	go func() {
		logger.Info("server starting", "addr", srv.Addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGINT, syscall.SIGTERM)

	select {
	case err := <-errCh:
		return err
	case sig := <-stop:
		logger.Info("shutting down", "signal", sig.String())
	}

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return srv.Shutdown(ctx)
}
```

- [ ] **Step 7: 全量测试与质量门控**

```bash
go test ./...
gofmt -l . && go vet ./... && golangci-lint run
```
Expected: 全部 PASS，门控三项无输出/无 issue。

- [ ] **Step 8: 提交**

```bash
git add internal/middleware/ internal/router/ cmd/server/main.go
git commit -m "feat(middleware): RequestID/Recovery/AccessLog 与依赖装配

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 8: MySQL 连接池

**Files:**
- Create: `internal/database/mysql.go`
- Create: `internal/database/mysqlerr.go`
- Modify: `cmd/server/main.go`（装配 DB 并注入 Deps）
- Test: `internal/database/mysqlerr_test.go`

**Interfaces:**
- Consumes: `config.DBConfig`（Task 2）
- Produces:
  - `database.Open(ctx context.Context, c config.DBConfig) (*sql.DB, error)`
  - `database.IsDuplicateKey(err error, indexName string) bool` —— Task 11、12 都要用，收在这里避免各包各抄一份

- [ ] **Step 1: 拉驱动**

```bash
go get github.com/go-sql-driver/mysql@latest
```

> **[重要] 本任务不写集成测试**：本机无 MySQL，且项目已决定不写需要真服务的测试代码。
> 因此 `database.Open` **没有自动化覆盖**（它的行为就是建连接池并 ping，脱离真库无从验证）——
> 这是已知并记录在案的缺口，不要用 mock 框架补（项目规则禁止）。
> 但本任务的另一半 `IsDuplicateKey` 是**纯函数**，必须严格单测（见 Step 4/5）。


- [ ] **Step 2: 实现连接池**

创建 `internal/database/mysql.go`：

```go
// Package database 负责 MySQL 连接池的建立。
// 查询一律写在各域 repository 的纯 SQL 里，本包不含任何业务查询。
package database

import (
	"context"
	"database/sql"
	"fmt"
	"time"

	_ "github.com/go-sql-driver/mysql" // 注册 mysql 驱动

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
)

// Open 建立连接池并做一次连通性探测。
func Open(ctx context.Context, c config.DBConfig) (*sql.DB, error) {
	db, err := sql.Open("mysql", c.DSN())
	if err != nil {
		return nil, fmt.Errorf("database.Open: %w", err)
	}

	db.SetMaxOpenConns(50)
	db.SetMaxIdleConns(10)
	db.SetConnMaxLifetime(time.Hour)

	pingCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	if err := db.PingContext(pingCtx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("database.Open ping: %w", err)
	}
	return db, nil
}
```

- [ ] **Step 3: 在 main 里装配 DB**

在 `cmd/server/main.go` 的 `run()` 中，`mc, err := cache.New(...)` 之前插入：

```go
	db, err := database.Open(context.Background(), cfg.DB)
	if err != nil {
		return err
	}
	defer func() { _ = db.Close() }()
```

并把 `router.Deps{...}` 改为包含 DB：

```go
	r := router.New(router.Deps{
		Cfg:    cfg,
		DB:     db,
		MC:     mc,
		IDs:    ids,
		Logger: logger,
	})
```

同时在 import 块加入 `"gitee.com/qiuxsgit/wx-component-pro-server/internal/database"`。

- [ ] **Step 4: 写重复键判定的失败测试**

创建 `internal/database/mysqlerr_test.go`：

```go
package database_test

import (
	"errors"
	"fmt"
	"testing"

	"github.com/go-sql-driver/mysql"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/database"
)

func TestIsDuplicateKeyMatchesIndexName(t *testing.T) {
	dupPrimary := &mysql.MySQLError{
		Number:  1062,
		Message: "Duplicate entry '42' for key 'component_secret.PRIMARY'",
	}
	dupBusiness := &mysql.MySQLError{
		Number:  1062,
		Message: "Duplicate entry 'wxapp-verify_ticket' for key 'component_secret.uk_component_secret'",
	}

	cases := []struct {
		name  string
		err   error
		index string
		want  bool
	}{
		{name: "业务唯一键命中", err: dupBusiness, index: "uk_component_secret", want: true},
		{name: "主键冲突不得误判成业务键", err: dupPrimary, index: "uk_component_secret", want: false},
		{name: "主键命中", err: dupPrimary, index: "PRIMARY", want: true},
		{name: "被包装后仍可识别", err: fmt.Errorf("repo.Insert: %w", dupBusiness), index: "uk_component_secret", want: true},
		{name: "非重复键错误", err: &mysql.MySQLError{Number: 1146, Message: "Table doesn't exist"}, index: "uk_component_secret", want: false},
		{name: "普通错误", err: errors.New("boom"), index: "uk_component_secret", want: false},
		{name: "nil", err: nil, index: "uk_component_secret", want: false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := database.IsDuplicateKey(tc.err, tc.index); got != tc.want {
				t.Fatalf("IsDuplicateKey() = %v, want %v", got, tc.want)
			}
		})
	}
}
```

Run: `go test ./internal/database/ -v`
Expected: FAIL —— `undefined: database.IsDuplicateKey`

- [ ] **Step 5: 实现重复键判定**

创建 `internal/database/mysqlerr.go`：

```go
package database

import (
	"errors"
	"strings"

	"github.com/go-sql-driver/mysql"
)

// duplicateEntryCode 是 MySQL 的重复键错误码。
const duplicateEntryCode = 1062

// IsDuplicateKey 判断 err 是否为指定唯一键的重复冲突。
//
// 必须比对索引名：1062 本身**不区分**是 PRIMARY 还是业务唯一键。
// 只看错误码就把任意 1062 当成某个业务键冲突，会把真实的主键冲突吞掉，
// 变成难查的“数据莫名不存在”。
func IsDuplicateKey(err error, indexName string) bool {
	var myErr *mysql.MySQLError
	if !errors.As(err, &myErr) || myErr.Number != duplicateEntryCode {
		return false
	}
	return indexName != "" && strings.Contains(myErr.Message, indexName)
}
```

- [ ] **Step 6: 运行测试确认通过**

```bash
go test ./internal/database/ -v
go build ./...
```
Expected: `IsDuplicateKey` 的 7 个子用例全 PASS，`go build` 无错。

- [ ] **Step 7: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add go.mod go.sum internal/database/ cmd/server/main.go
git commit -m "feat(database): MySQL 连接池与重复键判定

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 9: 回调签名校验

**Files:**
- Create: `pkg/wxcrypto/signature.go`
- Test: `pkg/wxcrypto/signature_test.go`

**Interfaces:**
- Consumes: 无
- Produces: `wxcrypto.Sign(token, timestamp, nonce, encrypt string) string`、`wxcrypto.VerifySignature(token, timestamp, nonce, encrypt, want string) bool`

- [ ] **Step 1: 写失败的测试**

创建 `pkg/wxcrypto/signature_test.go`：

```go
package wxcrypto_test

import (
	"crypto/sha1"
	"encoding/hex"
	"sort"
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxcrypto"
)

// referenceSign 是微信文档描述的算法，用来交叉验证实现，避免两边同错。
func referenceSign(items ...string) string {
	sort.Strings(items)
	sum := sha1.Sum([]byte(strings.Join(items, "")))
	return hex.EncodeToString(sum[:])
}

func TestSignMatchesReferenceRegardlessOfArgOrder(t *testing.T) {
	const (
		token     = "mytoken"
		timestamp = "1409304348"
		nonce     = "xxxxxx"
		encrypt   = "abcdefg"
	)

	want := referenceSign(token, timestamp, nonce, encrypt)
	if got := wxcrypto.Sign(token, timestamp, nonce, encrypt); got != want {
		t.Fatalf("Sign() = %q, want %q", got, want)
	}
}

func TestVerifySignature(t *testing.T) {
	const (
		token     = "mytoken"
		timestamp = "1409304348"
		nonce     = "xxxxxx"
		encrypt   = "abcdefg"
	)
	good := wxcrypto.Sign(token, timestamp, nonce, encrypt)

	cases := []struct {
		name string
		sig  string
		want bool
	}{
		{name: "正确签名", sig: good, want: true},
		{name: "错误签名", sig: "deadbeef", want: false},
		{name: "空签名", sig: "", want: false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := wxcrypto.VerifySignature(token, timestamp, nonce, encrypt, tc.sig); got != tc.want {
				t.Fatalf("VerifySignature() = %v, want %v", got, tc.want)
			}
		})
	}
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `go test ./pkg/wxcrypto/ -v`
Expected: FAIL —— `undefined: wxcrypto.Sign`

- [ ] **Step 3: 实现签名**

创建 `pkg/wxcrypto/signature.go`：

```go
// Package wxcrypto 实现微信开放平台回调报文的签名校验与 AES 加解密。
// 本包不依赖任何 internal 包，可独立测试。
package wxcrypto

import (
	"crypto/sha1"
	"crypto/subtle"
	"encoding/hex"
	"sort"
	"strings"
)

// Sign 按微信规则计算 msg_signature：
// 把 token / timestamp / nonce / encrypt 四项字典序排序后拼接，取 SHA1 十六进制。
func Sign(token, timestamp, nonce, encrypt string) string {
	items := []string{token, timestamp, nonce, encrypt}
	sort.Strings(items)
	sum := sha1.Sum([]byte(strings.Join(items, "")))
	return hex.EncodeToString(sum[:])
}

// VerifySignature 校验签名，用常数时间比较避免时序侧信道。
func VerifySignature(token, timestamp, nonce, encrypt, want string) bool {
	got := Sign(token, timestamp, nonce, encrypt)
	return subtle.ConstantTimeCompare([]byte(got), []byte(want)) == 1
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `go test ./pkg/wxcrypto/ -v`
Expected: PASS（2 个用例，含 3 个子用例）

- [ ] **Step 5: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add pkg/wxcrypto/
git commit -m "feat(wxcrypto): 回调签名计算与常数时间校验

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 10: 回调报文 AES 解密

**Files:**
- Create: `pkg/wxcrypto/crypto.go`
- Test: `pkg/wxcrypto/crypto_test.go`

**Interfaces:**
- Consumes: 无
- Produces:
  - `wxcrypto.New(token, encodingAESKey, appID string) (*wxcrypto.Crypto, error)`
  - `(*Crypto).Decrypt(encrypted string) (plaintext []byte, appID string, err error)`
  - `(*Crypto).Encrypt(plaintext []byte, appID string) (string, error)` —— 微信协议的加密侧，本轮唯一调用方是测试（回调一律返明文 `success`），S4 做授权方被动回复时用于加密回包

- [ ] **Step 1: 写失败的测试**

创建 `pkg/wxcrypto/crypto_test.go`：

```go
package wxcrypto_test

import (
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxcrypto"
)

const (
	testToken  = "mytoken"
	testAESKey = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ" // 43 位
	testAppID  = "wx1234567890abcdef"
)

func newCrypto(t *testing.T) *wxcrypto.Crypto {
	t.Helper()
	c, err := wxcrypto.New(testToken, testAESKey, testAppID)
	if err != nil {
		t.Fatalf("wxcrypto.New() error = %v", err)
	}
	return c
}

func TestNewRejectsBadAESKey(t *testing.T) {
	cases := []struct {
		name string
		key  string
	}{
		{name: "太短", key: "abc"},
		{name: "空", key: ""},
		{name: "44位", key: strings.Repeat("a", 44)},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if _, err := wxcrypto.New(testToken, tc.key, testAppID); err == nil {
				t.Fatal("New() error = nil, want error")
			}
		})
	}
}

func TestEncryptDecryptRoundTrip(t *testing.T) {
	c := newCrypto(t)
	want := []byte(`<xml><InfoType><![CDATA[component_verify_ticket]]></InfoType></xml>`)

	encrypted, err := c.Encrypt(want, testAppID)
	if err != nil {
		t.Fatalf("Encrypt() error = %v", err)
	}

	got, appID, err := c.Decrypt(encrypted)
	if err != nil {
		t.Fatalf("Decrypt() error = %v", err)
	}
	if string(got) != string(want) {
		t.Fatalf("Decrypt() = %q, want %q", got, want)
	}
	if appID != testAppID {
		t.Fatalf("Decrypt() appID = %q, want %q", appID, testAppID)
	}
}

func TestDecryptRejectsGarbage(t *testing.T) {
	c := newCrypto(t)

	cases := []struct {
		name string
		in   string
	}{
		{name: "非 base64", in: "!!!not-base64!!!"},
		{name: "长度非块整数倍", in: "YWJj"},
		{name: "空", in: ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if _, _, err := c.Decrypt(tc.in); err == nil {
				t.Fatal("Decrypt() error = nil, want error")
			}
		})
	}
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `go test ./pkg/wxcrypto/ -run TestEncryptDecryptRoundTrip -v`
Expected: FAIL —— `undefined: wxcrypto.New`

- [ ] **Step 3: 实现加解密**

创建 `pkg/wxcrypto/crypto.go`：

```go
package wxcrypto

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"fmt"
)

// encodingAESKeyLen 是微信 EncodingAESKey 的固定长度（base64 去掉末尾 '=' 后）。
const encodingAESKeyLen = 43

// Crypto 持有解密所需的密钥与身份信息，启动时构造一次、常驻复用。
type Crypto struct {
	token  string
	aesKey []byte // 32 字节
	appID  string
}

// New 构造解密器。EncodingAESKey 必须为 43 位，补 '=' 后 base64 解出 32 字节密钥。
func New(token, encodingAESKey, appID string) (*Crypto, error) {
	if len(encodingAESKey) != encodingAESKeyLen {
		return nil, fmt.Errorf("wxcrypto.New: EncodingAESKey 长度应为 %d, got %d", encodingAESKeyLen, len(encodingAESKey))
	}
	key, err := base64.StdEncoding.DecodeString(encodingAESKey + "=")
	if err != nil {
		return nil, fmt.Errorf("wxcrypto.New: 解码 EncodingAESKey: %w", err)
	}
	if len(key) != 32 {
		return nil, fmt.Errorf("wxcrypto.New: AES 密钥应为 32 字节, got %d", len(key))
	}
	return &Crypto{token: token, aesKey: key, appID: appID}, nil
}

// Token 返回校验签名用的 token。
func (c *Crypto) Token() string { return c.token }

// AppID 返回本服务商自身的 appid，用于校验解出的报文归属。
func (c *Crypto) AppID() string { return c.appID }

// Decrypt 解出明文报文与报文声明的 appid。
// 明文结构：random(16) + msgLen(4, 大端) + msg + appid
func (c *Crypto) Decrypt(encrypted string) ([]byte, string, error) {
	cipherData, err := base64.StdEncoding.DecodeString(encrypted)
	if err != nil {
		return nil, "", fmt.Errorf("wxcrypto.Decrypt: base64 解码: %w", err)
	}
	if len(cipherData) == 0 || len(cipherData)%aes.BlockSize != 0 {
		return nil, "", fmt.Errorf("wxcrypto.Decrypt: 密文长度 %d 非块大小整数倍", len(cipherData))
	}

	block, err := aes.NewCipher(c.aesKey)
	if err != nil {
		return nil, "", fmt.Errorf("wxcrypto.Decrypt: 构造 cipher: %w", err)
	}
	plain := make([]byte, len(cipherData))
	cipher.NewCBCDecrypter(block, c.aesKey[:aes.BlockSize]).CryptBlocks(plain, cipherData)

	plain, err = pkcs7Unpad(plain)
	if err != nil {
		return nil, "", fmt.Errorf("wxcrypto.Decrypt: %w", err)
	}
	if len(plain) < 20 {
		return nil, "", fmt.Errorf("wxcrypto.Decrypt: 明文长度 %d 不足 20 字节", len(plain))
	}

	msgLen := int(binary.BigEndian.Uint32(plain[16:20]))
	if msgLen < 0 || 20+msgLen > len(plain) {
		return nil, "", fmt.Errorf("wxcrypto.Decrypt: 报文长度字段 %d 越界（明文 %d 字节）", msgLen, len(plain))
	}

	msg := plain[20 : 20+msgLen]
	appID := string(plain[20+msgLen:])
	return msg, appID, nil
}

// Encrypt 按微信格式加密：random(16) + msgLen(4, 大端) + msg + appid，
// PKCS7 补齐后 AES-256-CBC 加密，再 base64。
//
// 本轮的唯一调用方是测试（回调一律返回明文 success，不需要加密回包）；
// S4 做授权方被动回复时，加密回包走的就是这里。
func (c *Crypto) Encrypt(plaintext []byte, appID string) (string, error) {
	var random [16]byte
	if _, err := rand.Read(random[:]); err != nil {
		return "", fmt.Errorf("wxcrypto.Encrypt: 生成随机前缀: %w", err)
	}

	var buf bytes.Buffer
	buf.Write(random[:])
	if err := binary.Write(&buf, binary.BigEndian, uint32(len(plaintext))); err != nil {
		return "", fmt.Errorf("wxcrypto.Encrypt: 写长度: %w", err)
	}
	buf.Write(plaintext)
	buf.WriteString(appID)

	padded := pkcs7Pad(buf.Bytes(), aes.BlockSize)
	block, err := aes.NewCipher(c.aesKey)
	if err != nil {
		return "", fmt.Errorf("wxcrypto.Encrypt: 构造 cipher: %w", err)
	}
	out := make([]byte, len(padded))
	cipher.NewCBCEncrypter(block, c.aesKey[:aes.BlockSize]).CryptBlocks(out, padded)

	return base64.StdEncoding.EncodeToString(out), nil
}

func pkcs7Pad(data []byte, blockSize int) []byte {
	n := blockSize - len(data)%blockSize
	return append(data, bytes.Repeat([]byte{byte(n)}, n)...)
}

func pkcs7Unpad(data []byte) ([]byte, error) {
	if len(data) == 0 {
		return nil, fmt.Errorf("pkcs7Unpad: 空数据")
	}
	n := int(data[len(data)-1])
	if n < 1 || n > aes.BlockSize || n > len(data) {
		return nil, fmt.Errorf("pkcs7Unpad: 非法填充长度 %d", n)
	}
	for _, b := range data[len(data)-n:] {
		if int(b) != n {
			return nil, fmt.Errorf("pkcs7Unpad: 填充字节不一致")
		}
	}
	return data[:len(data)-n], nil
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `go test ./pkg/wxcrypto/ -v`
Expected: PASS（5 个用例，含多个子用例）

- [ ] **Step 5: 质量门控并提交**

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add pkg/wxcrypto/
git commit -m "feat(wxcrypto): 回调报文 AES-CBC 解密与 PKCS7 校验

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 11: component_secret 表与仓储

**Files:**
- Modify: `sqls/develop/develop.sql`（追加建表）
- Create: `internal/component/model.go`
- Create: `internal/component/repository.go`

**Interfaces:**
- Consumes: `idgen.Generator`（Task 5）、`database.IsDuplicateKey`（Task 8）
- Produces:
  - `component.Secret{ID int64; ComponentAppID, Kind, Value string; ExpiresAt *time.Time; CreatedAt, UpdatedAt time.Time}`
  - 常量 `component.KindVerifyTicket = "verify_ticket"`、`component.KindAccessToken = "access_token"`
  - `component.NewRepository(db *sql.DB, ids *idgen.Generator) *component.Repository`
  - `(*Repository).Upsert(ctx, s *Secret) error`
  - `(*Repository).Get(ctx, componentAppID, kind string) (*Secret, error)`；未找到返回 `component.ErrNotFound`

- [ ] **Step 1: 追加 DDL**

在 `sqls/develop/develop.sql` 末尾追加：

```sql

-- 服务商级单例凭据：verify_ticket / access_token 各一行。
-- 覆盖式写入；ticket 历史排障靠日志，不做流水表。
CREATE TABLE component_secret (
  id              BIGINT       NOT NULL,
  component_appid VARCHAR(32)  NOT NULL COMMENT '防呆：换服务商 appid 后不会读到残留凭据',
  kind            VARCHAR(32)  NOT NULL COMMENT 'verify_ticket | access_token',
  value           VARCHAR(512) NOT NULL,
  expires_at      DATETIME(6)  NULL COMMENT 'access_token 为微信给的过期时刻；ticket 为收到时间 +12h',
  created_at      DATETIME(6)  NOT NULL,
  updated_at      DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_component_secret (component_appid, kind)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='服务商级单例凭据';
```

> **[重要] 本任务不写集成测试**：本机无 MySQL，且项目已决定不写需要真服务的测试代码。
> 本任务产出的 `Repository` 全是纯 SQL，脱离真库**无法用单测覆盖**，也不得用 mock 框架替代
> （项目规则禁止引入 mock 框架）。因此以下代码将**未经执行**进入仓库，这是已知且记录在案的缺口：
> 建表语句本身、`Get` 的列顺序与 `Scan` 目标类型是否匹配、`ExpiresAt` 的 `*time.Time` 与
> `DATETIME(6)` NULL 的互转、`Upsert` 的先查后写与并发撞唯一键回退分支。
> **实现时请格外仔细逐字核对 SQL 与结构体字段的对应关系**——没有测试会替你兜底。
> 等有可用数据库时统一补集成测试。


- [ ] **Step 2: 实现模型与仓储**

创建 `internal/component/model.go`：

```go
// Package component 承载服务商自身的域逻辑：票据接收、令牌签发。
package component

import (
	"errors"
	"time"
)

// 服务商级凭据的种类。
const (
	KindVerifyTicket = "verify_ticket"
	KindAccessToken  = "access_token"
)

// ErrNotFound 表示凭据尚未落库（如服务刚上线、还没收到第一张 ticket）。
var ErrNotFound = errors.New("component: secret not found")

// Secret 是一条服务商级单例凭据。
type Secret struct {
	ID             int64
	ComponentAppID string
	Kind           string
	Value          string
	ExpiresAt      *time.Time
	CreatedAt      time.Time
	UpdatedAt      time.Time
}
```

创建 `internal/component/repository.go`：

```go
package component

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

// NewRepository 构造仓储。idgen 由上层共享注入，不在此处新建。
func NewRepository(db *sql.DB, ids *idgen.Generator) *Repository {
	return &Repository{db: db, ids: ids}
}

// Get 按服务商 appid + 种类取凭据；不存在返回 ErrNotFound。
func (r *Repository) Get(ctx context.Context, componentAppID, kind string) (*Secret, error) {
	const q = `SELECT id, component_appid, kind, value, expires_at, created_at, updated_at
		FROM component_secret WHERE component_appid = ? AND kind = ?`

	var s Secret
	err := r.db.QueryRowContext(ctx, q, componentAppID, kind).Scan(
		&s.ID, &s.ComponentAppID, &s.Kind, &s.Value, &s.ExpiresAt, &s.CreatedAt, &s.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("component.Repository.Get: %w", err)
	}
	return &s, nil
}

// Upsert 覆盖写入凭据：同一 (component_appid, kind) 只保留一行。
//
// 本项目禁止 INSERT ... ON DUPLICATE KEY UPDATE，一律先查后写：
// 存在则 UPDATE（不取号，避免每次推送都白烧一个 id），不存在才取号 INSERT。
// 并发下两个实例可能同时判定"不存在"，后到者会撞 uk_component_secret ——
// 捕获该唯一键冲突后回查并转 UPDATE，不向上报错。
func (r *Repository) Upsert(ctx context.Context, s *Secret) error {
	now := time.Now()

	existing, err := r.Get(ctx, s.ComponentAppID, s.Kind)
	switch {
	case err == nil:
		return r.update(ctx, existing, s, now)
	case !errors.Is(err, ErrNotFound):
		return fmt.Errorf("component.Repository.Upsert 查重: %w", err)
	}

	const insertQ = `INSERT INTO component_secret
		(id, component_appid, kind, value, expires_at, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?)`

	insertErr := r.ids.Insert(ctx, "component_secret", func(id int64) error {
		if _, err := r.db.ExecContext(ctx, insertQ,
			id, s.ComponentAppID, s.Kind, s.Value, s.ExpiresAt, now, now); err != nil {
			return err
		}
		s.ID = id
		s.CreatedAt = now
		s.UpdatedAt = now
		return nil
	})
	if insertErr == nil {
		return nil
	}

	// 并发插入撞唯一键：别人刚插进去，改走 UPDATE。
	// 注意判的是业务唯一键名而非裸 1062，否则会把主键冲突一起吞掉。
	if !database.IsDuplicateKey(insertErr, "uk_component_secret") {
		return fmt.Errorf("component.Repository.Upsert(%s): %w", s.Kind, insertErr)
	}
	existing, err = r.Get(ctx, s.ComponentAppID, s.Kind)
	if err != nil {
		return fmt.Errorf("component.Repository.Upsert 冲突后回查: %w", err)
	}
	return r.update(ctx, existing, s, now)
}

// update 原地更新已存在的凭据行：不换行、不改 id、不取号。
func (r *Repository) update(ctx context.Context, existing, s *Secret, now time.Time) error {
	const q = `UPDATE component_secret SET value = ?, expires_at = ?, updated_at = ? WHERE id = ?`

	if _, err := r.db.ExecContext(ctx, q, s.Value, s.ExpiresAt, now, existing.ID); err != nil {
		return fmt.Errorf("component.Repository.update(%d): %w", existing.ID, err)
	}
	s.ID = existing.ID
	s.CreatedAt = existing.CreatedAt
	s.UpdatedAt = now
	return nil
}
```

- [ ] **Step 3: 编译确认与质量门控并提交**

```bash
go build ./...
go test ./...
```
Expected: 编译通过；已有单测不受影响（本包无测试，原因见 Step 1 上方说明）。

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add sqls/develop/develop.sql internal/component/
git commit -m "feat(component): component_secret 表与凭据仓储

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 12: callback_event 表与幂等仓储

**Files:**
- Modify: `sqls/develop/develop.sql`（追加建表）
- Create: `internal/callback/model.go`
- Create: `internal/callback/repository.go`

**Interfaces:**
- Consumes: `idgen.Generator`（Task 5）、`database.IsDuplicateKey`（Task 8）
- Produces:
  - `callback.Event{ID int64; Source int8; AuthorizerAppID, InfoType, MsgType, IdempotencyKey, RawEncrypted string; Payload []byte; ProcessStatus int8; ProcessError string; ReceivedAt time.Time}`
  - 常量 `callback.SourceComponent int8 = 1`、`callback.SourceAuthorizer int8 = 2`；`StatusReceived int8 = 0`、`StatusSucceeded int8 = 1`、`StatusFailed int8 = 2`
  - `callback.NewRepository(db *sql.DB, ids *idgen.Generator) *callback.Repository`
  - `(*Repository).Insert(ctx, e *Event) (inserted bool, err error)` —— 幂等键冲突时返回 `false, nil`
  - `(*Repository).MarkProcessed(ctx, id int64, status int8, processErr string) error`

- [ ] **Step 1: 追加 DDL**

在 `sqls/develop/develop.sql` 末尾追加：

```sql

-- 回调流水与第二道幂等（Redis SETNX 之外的兜底）。
-- payload 无条件落全量解密内容（含 ticket 等凭据），有意为之：完整流水支撑审计与重放。
CREATE TABLE callback_event (
  id               BIGINT       NOT NULL,
  source           TINYINT      NOT NULL COMMENT '1 服务商全局 / 2 授权方',
  authorizer_appid VARCHAR(32)  NOT NULL DEFAULT '',
  info_type        VARCHAR(64)  NOT NULL DEFAULT '',
  msg_type         VARCHAR(64)  NOT NULL DEFAULT '',
  idempotency_key  VARCHAR(128) NOT NULL,
  raw_encrypted    TEXT         NULL COMMENT '原始密文，支持从验签起点完整重放',
  payload          JSON         NULL COMMENT '解密后全量内容，含凭据，有意为之',
  process_status   TINYINT      NOT NULL DEFAULT 0 COMMENT '0 收到 / 1 成功 / 2 失败',
  process_error    VARCHAR(512) NOT NULL DEFAULT '',
  received_at      DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_callback_idem (idempotency_key),
  KEY idx_callback_received (received_at),
  KEY idx_callback_appid_received (authorizer_appid, received_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='回调流水与幂等兜底';
```

> **[重要] 本任务不写集成测试**：本机无 MySQL，且项目已决定不写需要真服务的测试代码。
> 本任务产出的 `Repository` 全是纯 SQL，脱离真库**无法用单测覆盖**，也不得用 mock 框架替代。
> 因此以下代码将**未经执行**进入仓库，这是已知且记录在案的缺口：
> 建表语句、`payload` 的 `JSON` 列写入、`received_at` 的 `DATETIME(6)` 精度、
> 以及最关键的 **`uk_callback_idem` 唯一键冲突判定**（`IsDuplicateKey` 依赖 MySQL 错误消息里的索引名，
> 而该消息格式只有真库能验证）。
> **实现时逐字核对 SQL 与结构体字段**；唯一键冲突这条是幂等兜底的命门，写错了会让重复回调被当成新事件处理。
> 等有可用数据库时统一补集成测试。


- [ ] **Step 2: 实现模型与仓储**

创建 `internal/callback/model.go`：

```go
// Package callback 承载微信回调的接收管线：验签、解密、幂等、落库、路由。
package callback

import "time"

// 回调来源。
const (
	SourceComponent  int8 = 1 // 服务商全局回调
	SourceAuthorizer int8 = 2 // 授权方消息与事件
)

// 处理状态。
const (
	StatusReceived  int8 = 0
	StatusSucceeded int8 = 1
	StatusFailed    int8 = 2
)

// Event 是一条回调流水。
// Payload 落全量解密内容（含凭据），用于审计与重放，这是明确的产品决定。
type Event struct {
	ID              int64
	Source          int8
	AuthorizerAppID string
	InfoType        string
	MsgType         string
	IdempotencyKey  string
	RawEncrypted    string
	Payload         []byte
	ProcessStatus   int8
	ProcessError    string
	ReceivedAt      time.Time
}
```

创建 `internal/callback/repository.go`：

```go
package callback

import (
	"context"
	"database/sql"
	"fmt"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/database"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

// Repository 只做 SQL。
type Repository struct {
	db  *sql.DB
	ids *idgen.Generator
}

// NewRepository 构造仓储。
func NewRepository(db *sql.DB, ids *idgen.Generator) *Repository {
	return &Repository{db: db, ids: ids}
}

// Insert 落一条流水。幂等键冲突时返回 (false, nil) —— 表示这条回调已处理过，调用方应跳过。
// 这是 Redis SETNX 之外的第二道幂等，Redis 丢键也不会重复处理。
func (r *Repository) Insert(ctx context.Context, e *Event) (bool, error) {
	const q = `INSERT INTO callback_event
		(id, source, authorizer_appid, info_type, msg_type, idempotency_key,
		 raw_encrypted, payload, process_status, process_error, received_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`

	var duplicated bool
	err := r.ids.Insert(ctx, "callback_event", func(id int64) error {
		var payload any
		if len(e.Payload) > 0 {
			payload = string(e.Payload)
		}

		_, err := r.db.ExecContext(ctx, q,
			id, e.Source, e.AuthorizerAppID, e.InfoType, e.MsgType, e.IdempotencyKey,
			e.RawEncrypted, payload, e.ProcessStatus, e.ProcessError, e.ReceivedAt)
		if err != nil {
			// 幂等键撞了 = 这条回调已处理过，不是错误。
			// 判的是索引名而非裸 1062，否则主键冲突会被一起吞掉。
			if database.IsDuplicateKey(err, "uk_callback_idem") {
				duplicated = true
				return nil
			}
			return err
		}
		e.ID = id
		return nil
	})
	if err != nil {
		return false, fmt.Errorf("callback.Repository.Insert: %w", err)
	}
	return !duplicated, nil
}

// MarkProcessed 更新处理结果。
func (r *Repository) MarkProcessed(ctx context.Context, id int64, status int8, processErr string) error {
	const q = `UPDATE callback_event SET process_status = ?, process_error = ? WHERE id = ?`

	// 不用 RowsAffected 判断"存在与否"：驱动默认返回"已变更"而非"已匹配"行数，
	// 原值写入会得到 0，导致误报不存在。
	if _, err := r.db.ExecContext(ctx, q, status, truncate(processErr, 512), id); err != nil {
		return fmt.Errorf("callback.Repository.MarkProcessed(%d): %w", id, err)
	}
	return nil
}

func truncate(s string, max int) string {
	if len(s) <= max {
		return s
	}
	return s[:max]
}
```

- [ ] **Step 3: 编译确认与质量门控并提交**

```bash
go build ./...
go test ./...
```
Expected: 编译通过；已有单测不受影响（本包此时尚无测试，Task 13 会补管线单测）。

```bash
gofmt -l . && go vet ./... && golangci-lint run
git add sqls/develop/develop.sql internal/callback/
git commit -m "feat(callback): callback_event 表与幂等仓储

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

---

### Task 13: 回调管线与 ticket 落库（S0 收口）

**Files:**
- Create: `internal/callback/message.go`
- Create: `internal/callback/pipeline.go`
- Create: `internal/callback/handler.go`
- Create: `internal/component/service.go`
- Modify: `internal/router/router.go`（挂 `/wx` 路由组）
- Modify: `cmd/server/main.go`（装配 wxcrypto、repository、pipeline）
- Test: `internal/callback/pipeline_test.go`

**Interfaces:**
- Consumes: `wxcrypto.Crypto`（Task 9/10）、`callback.Repository`（Task 12）、`component.Repository`（Task 11）、`cache.Cache`（Task 3）
- Produces:
  - `callback.Message` 结构（XML 解析结果）
  - `callback.Handler` 接口：`Handle(ctx context.Context, m *Message) error`
  - `callback.NewPipeline(deps PipelineDeps) *Pipeline`；`PipelineDeps{Crypto *wxcrypto.Crypto; Repo *Repository; MC cache.Cache; Logger *slog.Logger}`
  - `(*Pipeline).Register(infoType string, h Handler)`
  - `(*Pipeline).Process(ctx context.Context, in Incoming) error`；`Incoming{Source int8; AuthorizerAppID, Signature, Timestamp, Nonce string; Body []byte}`
  - `callback.NewGinHandler(p *Pipeline, source int8, logger *slog.Logger) gin.HandlerFunc`
  - `component.NewTicketHandler(repo *component.Repository, mc cache.Cache, componentAppID string) callback.Handler`
  - 缓存键 `component.CacheKeyVerifyTicket = "wxc:comp:ticket"`

- [ ] **Step 1: 写失败的测试**

创建 `internal/callback/pipeline_test.go`：

```go
package callback_test

import (
	"context"
	"io"
	"log/slog"
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxcrypto"
)

const (
	testToken  = "mytoken"
	testAESKey = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ"
	testAppID  = "wx1234567890abcdef"
)

// recordingRepo 记录落库调用，替代真实 MySQL。
type recordingRepo struct {
	events    []*callback.Event
	duplicate bool
}

func (r *recordingRepo) Insert(_ context.Context, e *callback.Event) (bool, error) {
	if r.duplicate {
		return false, nil
	}
	e.ID = int64(len(r.events) + 1)
	r.events = append(r.events, e)
	return true, nil
}

func (r *recordingRepo) MarkProcessed(context.Context, int64, int8, string) error { return nil }

// countingHandler 记录被调用次数。
type countingHandler struct {
	calls    int
	lastType string
}

func (h *countingHandler) Handle(_ context.Context, m *callback.Message) error {
	h.calls++
	h.lastType = m.InfoType
	return nil
}

func newPipeline(t *testing.T, repo callback.EventStore) (*callback.Pipeline, *wxcrypto.Crypto) {
	t.Helper()
	c, err := wxcrypto.New(testToken, testAESKey, testAppID)
	if err != nil {
		t.Fatalf("wxcrypto.New() error = %v", err)
	}
	return callback.NewPipeline(callback.PipelineDeps{
		Crypto: c,
		Repo:   repo,
		MC:     cache.NewLocal(),
		Logger: slog.New(slog.NewTextHandler(io.Discard, nil)),
	}), c
}

// buildIncoming 构造一条与微信同构的加密投递。
func buildIncoming(t *testing.T, c *wxcrypto.Crypto, appID, innerXML string) callback.Incoming {
	t.Helper()
	encrypted, err := c.Encrypt([]byte(innerXML), appID)
	if err != nil {
		t.Fatalf("Encrypt() error = %v", err)
	}
	const ts, nonce = "1409304348", "abc123"
	return callback.Incoming{
		Source:    callback.SourceComponent,
		Signature: wxcrypto.Sign(testToken, ts, nonce, encrypted),
		Timestamp: ts,
		Nonce:     nonce,
		Body: []byte("<xml><AppId><![CDATA[" + appID + "]]></AppId><Encrypt><![CDATA[" +
			encrypted + "]]></Encrypt></xml>"),
	}
}

const ticketXML = `<xml><AppId><![CDATA[wx1234567890abcdef]]></AppId>` +
	`<CreateTime>1413192605</CreateTime>` +
	`<InfoType><![CDATA[component_verify_ticket]]></InfoType>` +
	`<ComponentVerifyTicket><![CDATA[ticket@@@abc]]></ComponentVerifyTicket></xml>`

func TestProcessRoutesToHandlerAndPersists(t *testing.T) {
	repo := &recordingRepo{}
	p, c := newPipeline(t, repo)

	h := &countingHandler{}
	p.Register("component_verify_ticket", h)

	if err := p.Process(context.Background(), buildIncoming(t, c, testAppID, ticketXML)); err != nil {
		t.Fatalf("Process() error = %v", err)
	}

	if h.calls != 1 || h.lastType != "component_verify_ticket" {
		t.Fatalf("handler calls = %d lastType = %q, want 1 component_verify_ticket", h.calls, h.lastType)
	}
	if len(repo.events) != 1 {
		t.Fatalf("落库条数 = %d, want 1", len(repo.events))
	}
	if got := string(repo.events[0].Payload); !strings.Contains(got, "ticket@@@abc") {
		t.Fatalf("payload = %s, want 含全量 ticket 明文", got)
	}
}

func TestProcessRejectsBadSignature(t *testing.T) {
	repo := &recordingRepo{}
	p, c := newPipeline(t, repo)

	in := buildIncoming(t, c, testAppID, ticketXML)
	in.Signature = "deadbeef"

	if err := p.Process(context.Background(), in); err == nil {
		t.Fatal("Process() error = nil, want 验签失败")
	}
	if len(repo.events) != 0 {
		t.Fatalf("验签失败仍落库 %d 条, want 0", len(repo.events))
	}
}

func TestProcessIgnoresForeignAppID(t *testing.T) {
	repo := &recordingRepo{}
	p, c := newPipeline(t, repo)
	h := &countingHandler{}
	p.Register("component_verify_ticket", h)

	// 解出的 AppId 与本服务配置不一致：直接忽略，防串数据。
	foreign := strings.ReplaceAll(ticketXML, testAppID, "wxOTHERAPPID")
	if err := p.Process(context.Background(), buildIncoming(t, c, "wxOTHERAPPID", foreign)); err != nil {
		t.Fatalf("Process() error = %v, want nil（忽略而非报错）", err)
	}
	if h.calls != 0 {
		t.Fatalf("handler calls = %d, want 0", h.calls)
	}
	if len(repo.events) != 0 {
		t.Fatalf("异己 appid 仍落库 %d 条, want 0", len(repo.events))
	}
}

func TestProcessSkipsDuplicateDelivery(t *testing.T) {
	repo := &recordingRepo{}
	p, c := newPipeline(t, repo)
	h := &countingHandler{}
	p.Register("component_verify_ticket", h)

	in := buildIncoming(t, c, testAppID, ticketXML)
	if err := p.Process(context.Background(), in); err != nil {
		t.Fatalf("首次 Process() error = %v", err)
	}
	// 同一报文重投：Redis 幂等键已存在，不应再次路由。
	if err := p.Process(context.Background(), in); err != nil {
		t.Fatalf("重复 Process() error = %v", err)
	}
	if h.calls != 1 {
		t.Fatalf("handler calls = %d, want 1（重复投递应跳过）", h.calls)
	}
}

func TestProcessUnknownInfoTypeIsNotAnError(t *testing.T) {
	repo := &recordingRepo{}
	p, _ := newPipeline(t, repo)

	c, err := wxcrypto.New(testToken, testAESKey, testAppID)
	if err != nil {
		t.Fatalf("wxcrypto.New() error = %v", err)
	}
	unknown := strings.ReplaceAll(ticketXML, "component_verify_ticket", "brand_new_event")

	if err := p.Process(context.Background(), buildIncoming(t, c, testAppID, unknown)); err != nil {
		t.Fatalf("Process() error = %v, want nil（未知类型只落库+告警）", err)
	}
	if len(repo.events) != 1 {
		t.Fatalf("落库条数 = %d, want 1", len(repo.events))
	}
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `go test ./internal/callback/ -v`
Expected: FAIL —— `undefined: callback.NewPipeline`

- [ ] **Step 3: 实现报文解析**

创建 `internal/callback/message.go`：

```go
package callback

import (
	"encoding/json"
	"encoding/xml"
	"fmt"
	"strconv"
)

// envelope 是回调外层信封：只有 AppId 与密文。
type envelope struct {
	XMLName xml.Name `xml:"xml"`
	AppID   string   `xml:"AppId"`
	Encrypt string   `xml:"Encrypt"`
}

// Message 是解密后的报文。字段覆盖服务商事件与授权方消息的公共部分，
// 未列出的字段由 Raw 保留原文，不丢信息。
type Message struct {
	AppID                 string `xml:"AppId"`
	CreateTime            int64  `xml:"CreateTime"`
	InfoType              string `xml:"InfoType"`
	MsgType               string `xml:"MsgType"`
	MsgID                 string `xml:"MsgId"`
	FromUserName          string `xml:"FromUserName"`
	ToUserName            string `xml:"ToUserName"`
	ComponentVerifyTicket string `xml:"ComponentVerifyTicket"`
	AuthorizerAppid       string `xml:"AuthorizerAppid"`
	AuthorizationCode     string `xml:"AuthorizationCode"`

	Raw []byte `xml:"-"`
}

// parseEnvelope 解析外层信封。
func parseEnvelope(body []byte) (*envelope, error) {
	var e envelope
	if err := xml.Unmarshal(body, &e); err != nil {
		return nil, fmt.Errorf("callback: 解析外层信封: %w", err)
	}
	if e.Encrypt == "" {
		return nil, fmt.Errorf("callback: 外层信封缺少 Encrypt")
	}
	return &e, nil
}

// parseMessage 解析解密后的报文。
func parseMessage(plain []byte) (*Message, error) {
	var m Message
	if err := xml.Unmarshal(plain, &m); err != nil {
		return nil, fmt.Errorf("callback: 解析报文: %w", err)
	}
	m.Raw = plain
	return &m, nil
}

// idempotencyKey 构造幂等键：
// 有 MsgId 用 MsgId；ticket 推送没有 MsgId，用 createTime；
// 其余事件用 appid + fromUser + createTime 组合。
func (m *Message) idempotencyKey() string {
	switch {
	case m.MsgID != "":
		return "msg:" + m.MsgID
	case m.InfoType == InfoTypeComponentVerifyTicket:
		return "ticket:" + strconv.FormatInt(m.CreateTime, 10)
	default:
		return "evt:" + m.AppID + ":" + m.FromUserName + ":" + strconv.FormatInt(m.CreateTime, 10)
	}
}

// payloadJSON 把报文转成 JSON 落库。
// 全量落值（含 ticket 等凭据）是明确的产品决定：完整流水支撑审计与重放。
func (m *Message) payloadJSON() ([]byte, error) {
	b, err := json.Marshal(m)
	if err != nil {
		return nil, fmt.Errorf("callback: 序列化 payload: %w", err)
	}
	return b, nil
}
```

- [ ] **Step 4: 实现管线**

创建 `internal/callback/pipeline.go`：

```go
package callback

import (
	"context"
	"fmt"
	"log/slog"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxcrypto"
)

// 已知的 InfoType。
const (
	InfoTypeComponentVerifyTicket = "component_verify_ticket"
	InfoTypeAuthorized            = "authorized"
	InfoTypeUpdateAuthorized      = "updateauthorized"
	InfoTypeUnauthorized          = "unauthorized"
)

// idempotencyTTL 是 Redis 幂等键的存活时间。
// 微信重推窗口远小于此，DB 唯一键则是永久兜底。
const idempotencyTTL = 5 * time.Minute

// Handler 处理一类回调。返回错误只影响流水的处理状态，不影响给微信的响应。
type Handler interface {
	Handle(ctx context.Context, m *Message) error
}

// EventStore 是管线需要的落库能力，便于测试替换。
type EventStore interface {
	Insert(ctx context.Context, e *Event) (bool, error)
	MarkProcessed(ctx context.Context, id int64, status int8, processErr string) error
}

// Incoming 是一次原始投递。
type Incoming struct {
	Source          int8
	AuthorizerAppID string
	Signature       string
	Timestamp       string
	Nonce           string
	Body            []byte
}

// PipelineDeps 是管线依赖。
type PipelineDeps struct {
	Crypto *wxcrypto.Crypto
	Repo   EventStore
	MC     cache.Cache
	Logger *slog.Logger
}

// Pipeline 串起验签 → 解密 → AppId 校验 → 幂等 → 落库 → 路由。
type Pipeline struct {
	crypto   *wxcrypto.Crypto
	repo     EventStore
	mc       cache.Cache
	logger   *slog.Logger
	handlers map[string]Handler
}

// NewPipeline 构造管线。
func NewPipeline(d PipelineDeps) *Pipeline {
	return &Pipeline{
		crypto:   d.Crypto,
		repo:     d.Repo,
		mc:       d.MC,
		logger:   d.Logger,
		handlers: make(map[string]Handler),
	}
}

// Register 注册某个 InfoType 的处理器。
func (p *Pipeline) Register(infoType string, h Handler) {
	p.handlers[infoType] = h
}

// Process 处理一次投递。
// 返回错误仅用于日志与流水状态：调用方对微信一律返回 success。
func (p *Pipeline) Process(ctx context.Context, in Incoming) error {
	env, err := parseEnvelope(in.Body)
	if err != nil {
		return err
	}

	// 先验签再解密：顺序不能颠倒，否则等于拿未经验证的数据做密码学运算。
	if !wxcrypto.VerifySignature(p.crypto.Token(), in.Timestamp, in.Nonce, env.Encrypt, in.Signature) {
		return fmt.Errorf("callback: 签名校验失败")
	}

	plain, msgAppID, err := p.crypto.Decrypt(env.Encrypt)
	if err != nil {
		return err
	}

	// 解出的 AppId 与本服务配置的服务商 appid 不一致：直接忽略，防串数据。
	if msgAppID != p.crypto.AppID() {
		p.logger.Warn("callback: 忽略非本服务商的报文",
			"msg_appid", msgAppID, "self_appid", p.crypto.AppID())
		return nil
	}

	m, err := parseMessage(plain)
	if err != nil {
		return err
	}

	key := m.idempotencyKey()
	fresh, err := p.mc.SetNX(ctx, "wxc:cbidem:"+key, "1", idempotencyTTL)
	if err != nil {
		return fmt.Errorf("callback: 幂等判定: %w", err)
	}
	if !fresh {
		p.logger.Info("callback: 重复投递已跳过", "idempotency_key", key)
		return nil
	}

	payload, err := m.payloadJSON()
	if err != nil {
		return err
	}

	event := &Event{
		Source:          in.Source,
		AuthorizerAppID: in.AuthorizerAppID,
		InfoType:        m.InfoType,
		MsgType:         m.MsgType,
		IdempotencyKey:  key,
		RawEncrypted:    env.Encrypt,
		Payload:         payload,
		ProcessStatus:   StatusReceived,
		ReceivedAt:      time.Now(),
	}
	inserted, err := p.repo.Insert(ctx, event)
	if err != nil {
		return err
	}
	if !inserted {
		// DB 唯一键兜底命中：Redis 键丢了但这条其实处理过。
		p.logger.Info("callback: 幂等兜底命中，跳过", "idempotency_key", key)
		return nil
	}

	h, ok := p.handlers[m.InfoType]
	if !ok {
		p.logger.Warn("callback: 未注册的 InfoType，已落库未处理",
			"info_type", m.InfoType, "msg_type", m.MsgType)
		return nil
	}

	if err := h.Handle(ctx, m); err != nil {
		if markErr := p.repo.MarkProcessed(ctx, event.ID, StatusFailed, err.Error()); markErr != nil {
			p.logger.Error("callback: 标记处理失败状态出错", "err", markErr)
		}
		return fmt.Errorf("callback: 处理 %s: %w", m.InfoType, err)
	}
	if err := p.repo.MarkProcessed(ctx, event.ID, StatusSucceeded, ""); err != nil {
		p.logger.Error("callback: 标记处理成功状态出错", "err", err)
	}
	return nil
}
```

- [ ] **Step 5: 运行管线测试确认通过**

Run: `go test ./internal/callback/ -v`
Expected: PASS（5 个用例）

- [ ] **Step 6: 实现 HTTP handler 与 ticket 处理器**

创建 `internal/callback/handler.go`：

```go
package callback

import (
	"io"
	"log/slog"
	"net/http"

	"github.com/gin-gonic/gin"
)

// maxCallbackBody 限制回调体大小，防止异常大包拖垮进程。
const maxCallbackBody = 64 << 10

// NewGinHandler 返回微信回调的 HTTP 处理器。
// 无论内部处理成败，一律返回明文 success —— 否则微信会重推。
func NewGinHandler(p *Pipeline, source int8, logger *slog.Logger) gin.HandlerFunc {
	return func(c *gin.Context) {
		body, err := io.ReadAll(io.LimitReader(c.Request.Body, maxCallbackBody))
		if err != nil {
			logger.Error("callback: 读取请求体失败", "err", err)
			c.String(http.StatusOK, "success")
			return
		}

		in := Incoming{
			Source:          source,
			AuthorizerAppID: c.Param("appid"),
			Timestamp:       c.Query("timestamp"),
			Nonce:           c.Query("nonce"),
			Body:            body,
		}
		// 第三方平台推送用 msg_signature；部分投递沿用 signature，两者取其一。
		if sig := c.Query("msg_signature"); sig != "" {
			in.Signature = sig
		} else {
			in.Signature = c.Query("signature")
		}

		if err := p.Process(c.Request.Context(), in); err != nil {
			logger.Error("callback: 处理失败",
				"err", err, "source", source, "authorizer_appid", in.AuthorizerAppID)
		}

		c.String(http.StatusOK, "success")
	}
}
```

创建 `internal/component/service.go`：

```go
package component

import (
	"context"
	"fmt"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"
)

// CacheKeyVerifyTicket 是当前 ticket 的缓存键。
const CacheKeyVerifyTicket = "wxc:comp:ticket"

// ticketTTL 是微信 ticket 的有效期。
const ticketTTL = 12 * time.Hour

// ticketHandler 处理 component_verify_ticket 推送：落库 + 写缓存。
type ticketHandler struct {
	repo           *Repository
	mc             cache.Cache
	componentAppID string
}

// NewTicketHandler 构造 ticket 处理器。
func NewTicketHandler(repo *Repository, mc cache.Cache, componentAppID string) callback.Handler {
	return &ticketHandler{repo: repo, mc: mc, componentAppID: componentAppID}
}

func (h *ticketHandler) Handle(ctx context.Context, m *callback.Message) error {
	if m.ComponentVerifyTicket == "" {
		return fmt.Errorf("component: ticket 推送缺少 ComponentVerifyTicket 字段")
	}

	expires := time.Now().Add(ticketTTL)
	secret := &Secret{
		ComponentAppID: h.componentAppID,
		Kind:           KindVerifyTicket,
		Value:          m.ComponentVerifyTicket,
		ExpiresAt:      &expires,
	}
	if err := h.repo.Upsert(ctx, secret); err != nil {
		return err
	}

	// 缓存失败不算致命：DB 已是真相源，下次读会回源。
	if err := h.mc.Set(ctx, CacheKeyVerifyTicket, m.ComponentVerifyTicket, ticketTTL); err != nil {
		return fmt.Errorf("component: 写 ticket 缓存: %w", err)
	}
	return nil
}
```

- [ ] **Step 7: 挂路由并装配**

在 `internal/router/router.go` 的 `Deps` 中增加字段：

```go
	// CallbackPipeline 为空时不注册 /wx 路由（便于单测只验 /health）。
	CallbackPipeline *callback.Pipeline
```

并在 `New` 的 `/health` 之后追加：

```go
	// 微信回调：无信封，一律返回明文 success。
	if d.CallbackPipeline != nil {
		wx := r.Group("/wx")
		wx.POST("/isv/callback.do",
			callback.NewGinHandler(d.CallbackPipeline, callback.SourceComponent, d.Logger))
		wx.POST("/isv/app/:appid/callback",
			callback.NewGinHandler(d.CallbackPipeline, callback.SourceAuthorizer, d.Logger))
	}
```

同时 import `"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"`。

在 `cmd/server/main.go` 的 `run()` 中，构造 `router.Deps` 之前插入：

```go
	crypto, err := wxcrypto.New(
		cfg.Component.Token, cfg.Component.EncodingAESKey, cfg.Component.AppID)
	if err != nil {
		return err
	}

	componentRepo := component.NewRepository(db, ids)
	callbackRepo := callback.NewRepository(db, ids)

	pipeline := callback.NewPipeline(callback.PipelineDeps{
		Crypto: crypto,
		Repo:   callbackRepo,
		MC:     mc,
		Logger: logger,
	})
	pipeline.Register(
		callback.InfoTypeComponentVerifyTicket,
		component.NewTicketHandler(componentRepo, mc, cfg.Component.AppID),
	)
```

并把 `router.Deps` 补上 `CallbackPipeline: pipeline,`，import 补 `internal/callback`、`internal/component`、`pkg/wxcrypto`。

- [ ] **Step 8: 全量测试与质量门控**

```bash
go test ./...
gofmt -l . && go vet ./... && golangci-lint run
go build ./...
```
Expected: 全部 PASS，门控无输出/无 issue。

- [ ] **Step 9: 端到端手工验证（需真实环境，本机暂不具备则跳过并如实记录）**

> 本步骤需要真实的 MySQL 与微信服务商凭据。**开发机当前不具备，实现者跳过本步并在报告里如实写明"未执行"**，
> 不要伪造结果、不要为了让它跑起来去改代码。以下是待环境就绪后的验证脚本，原样保留供部署时使用。

```bash
cp .env.example .env
# 编辑 .env 填入真实的 COMPONENT_* 四件套与数据库连接
mysql -h<host> -u<user> -e "CREATE DATABASE IF NOT EXISTS wx_component_pro DEFAULT CHARSET utf8mb4 COLLATE utf8mb4_unicode_ci"
mysql -h<host> -u<user> wx_component_pro < sqls/develop/develop.sql
go run ./cmd/server
```

另开终端：

```bash
curl -s localhost:8080/health
```
Expected: `{"status":"ok"}`

**S0 验收**：把 Java 侧的回调转发指向本服务的 `/wx/isv/callback.do`，等待 10 分钟内的一次微信推送，然后：

```bash
mysql -h127.0.0.1 -uroot wx_component_pro \
  -e "SELECT kind, LEFT(value,6) AS head, CHAR_LENGTH(value) AS len, updated_at FROM component_secret;"
mysql -h127.0.0.1 -uroot wx_component_pro \
  -e "SELECT id, info_type, process_status, received_at FROM callback_event ORDER BY received_at DESC LIMIT 5;"
```
Expected: `component_secret` 有一行 `verify_ticket` 且 `updated_at` 在 10 分钟内；`callback_event` 有对应流水且 `process_status = 1`。

- [ ] **Step 10: 提交**

```bash
git add internal/callback/ internal/component/ internal/router/router.go cmd/server/main.go
git commit -m "feat(callback): 回调管线与 ticket 落库，S0 收口

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

- [ ] **Step 11: 同步父仓子模块指针**

```bash
cd ..
git add wx-component-pro-server
git commit -m "chore: bump wx-component-pro-server 指针至 S0 完成（回调管线与 ticket 落库）

Co-Authored-By: Claude Opus 5 (1M context) <noreply@anthropic.com>"
```

（子模块若尚未 push，父仓指针**只提交不推送**。）

---

## 完成标志

- `go test ./...` 全绿，三项质量门控零问题
- 服务能启动，`/health` 返回真实 HTTP 状态码

以下两条**依赖真实环境，本轮无法在开发机验证**，属交付到有库环境后才能确认的部分：

- Java 侧转发的微信推送能持续落进 `component_secret`（`verify_ticket`）与 `callback_event`
- 重复投递不产生第二条流水，异己 `AppId` 的报文被忽略

即能力清单的 **S0 完成标志：本服务能持续收到 ticket** —— 代码层面本轮完成，
**真实链路验证待环境就绪**。仓储层与 `database.Open` 未经执行进入仓库，
补集成测试是 Plan 2 开工前的第一件事。

## 下一份计划

Plan 2 覆盖 S1 + S2：`component_access_token` 签发（提前刷新 + 单飞）、`/inner/component-access-token`、
存量导入 `admin-cli import-legacy --schema <老库schema>`、`authorizer_access_token` 刷新与
`/inner/authorizer-access-token`。完成标志：Java 侧可打开 `use-wx-component`，全部 token 走本服务。
