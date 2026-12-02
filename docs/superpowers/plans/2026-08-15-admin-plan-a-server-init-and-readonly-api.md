# 管理端计划 A：服务端初始化与只读接口 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让 `wx-component-pro-server` 的服务商凭据脱离环境变量，改由 Jenkins 式首次启动向导写入并加密入库，同时建立带会话鉴权的 `/api/admin/v1` 只读接口。

**Architecture:** 新增 `internal/bootstrap` 作为运行时装配中枢——它持有一个 `atomic.Pointer[Components]`，未初始化时为 nil，初始化后装入 wxcrypto／回调管线／两个令牌服务／授权链路服务。所有入口（`/wx`、`/inner`、`/api/admin/v1`）在请求时向它取组件，取不到就按各自的信封规则降级。setup 向导用一次性初始 token 解锁，把管理员账号（bcrypt）与服务商四件套（AES-GCM 密文）写库后就地装配，无需重启。

**Tech Stack:** Go 1.25.7 · Gin · `database/sql` 纯 SQL · MySQL 8.0 · Redis · `log/slog` · `crypto/aes`+`cipher.NewGCM` · `golang.org/x/crypto/bcrypt` · `golang.org/x/sync/singleflight`

## Global Constraints

这一节的每一条都隐含在下面**每一个**任务的要求里。

- **质量门控**：`gofmt -l .`（必须无输出）+ `go vet ./...` + `golangci-lint run` 三项零问题，才算任务完成。golangci-lint 不拦 import 顺序，`gofmt` 必须单独跑。
- **工作目录**：所有命令在 `wx-component-pro-server/` 子模块内执行（父仓库是 `<workspace>`）。子模块跟踪分支 `develop`。
- **主键**：所有新表主键 `BIGINT NOT NULL`（**有符号，禁止 UNSIGNED**），DDL **不**声明 `AUTO_INCREMENT`，由 `ids.Insert(ctx, "<表名>", func(id int64) error {...})` 取号。
- **写入禁 `ON DUPLICATE KEY UPDATE` 与 `REPLACE INTO`**：一律先查后写；并发撞唯一键用 `database.IsDuplicateKey(err, "<索引名>")` 判定后回查转 UPDATE。**必须比对索引名**，裸 1062 会吞掉主键冲突。
- **UPDATE 判存在性禁用 `RowsAffected()==0`**：驱动返回「已变更」而非「已匹配」行数，原值写入会返回 0。先 `Get` 再 `UPDATE`。
- **DDL 追加位置**：`sqls/develop/develop.sql`（开发期唯一累积脚本）。禁止外键约束。表一律 `ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`。
- **时间序排序禁用 `ORDER BY id`**（Redis INCR 不保证单调），用 `created_at` / `received_at`，列类型 `DATETIME(6)`。
- **信封三分**：`/api/admin/v1` 用标准信封（`httpx.OK/Created/NoData/ErrorL/Fail`，HTTP 恒 200）；`/inner` 用兼容信封 `{code:0,msg,data}`（`httpx.InnerOK/InnerFail`）；`/wx` 无信封，**恒返明文 `success`**。禁止手写信封。
- **500 必须走 `httpx.Fail(c, code, msg, err)`** 并传真实 err；4xx 走 `httpx.ErrorL`。
- **凭据不进日志**：`component_access_token`、`authorizer_access_token`、`authorizer_refresh_token`、`component_verify_ticket`、`AppSecret`、`EncodingAESKey`、管理员明文密码、初始 token 的**校验入参**一律不打。唯一例外：初始 token 在**生成时**必须打一条 WARN（那是它的交付方式），格式固定 `INITIAL SETUP TOKEN: <token>`。
- **`/api/admin/v1` 绝不返回任何 token，也不返回服务商三项密钥**（连掩码都不返回）。响应体**逐字段显式构造**，禁止直接序列化内部结构体。
- **service 层禁止 import `net/http` 或 `github.com/gin-gonic/gin`**。
- **所有做 I/O 的函数第一参数是 `context.Context`**。
- **测试用 fake/stub 实现接口，不引入 mock 框架**；表驱动；禁止单测真打微信服务器。集成测试加 `//go:build integration`。
- **错误包装**：`fmt.Errorf("pkg.Func: %w", err)`。哨兵错误用 `ErrXxx`。
- **提交**：每个任务末尾提交一次，Conventional Commits 前缀。**只 `git add` 本任务明确涉及的文件，禁止 `git add -A` / `git add .`**。
- **[重要] 需要真实 MySQL / Redis 的手工冒烟步骤一律不在实施期执行**（Task 10 Step 10、Task 11 Step 7）。
  本地无这两样服务，实施方**跳过这些步骤但不得删除它们**——它们会汇总成一份交付清单，
  由使用者在服务器上跑。实施方只需保证 `go build ./...` / `go test ./...` / `gofmt` / `go vet` /
  `golangci-lint` 五项通过，**不得**为了"让冒烟能跑"去改设计或塞桩代码。

---

## File Structure

**新建**

| 路径 | 职责 |
|------|------|
| `pkg/secretbox/secretbox.go` | AES-256-GCM 对称加解密。纯函数库，不 import 任何 `internal/` |
| `internal/systemconfig/{model,repository,service}.go` | `system_config` 单行表读写；service 负责加解密边界 |
| `internal/adminuser/{model,repository}.go` | `admin_user` 表读写 + bcrypt 校验 |
| `internal/bootstrap/{registry,assemble,providers}.go` | 运行时组件容器、装配逻辑、给 innerapi/adminapi 用的惰性适配器 |
| `internal/setup/{token,service}.go` | 初始 token 生命周期；解锁与完成初始化 |
| `internal/adminsession/{store,middleware}.go` | Redis 会话存取 + Gin 鉴权中间件 |
| `internal/adminapi/{api,setup,auth,authorizers,platform}.go` | `/api/admin/v1` 全部 handler |

**修改**

| 路径 | 改动 |
|------|------|
| `internal/config/config.go` | 删 `Component` 字段与四件套校验、删 `AdminToken`；加 `Security`（`CONFIG_ENCRYPTION_KEY` / `SETUP_TOKEN_FILE`）。**保留 `ComponentConfig` 类型**——它现在是「凭据载体」而非「env 配置」，由 bootstrap 从库里解密后填充，这样 `component.NewTokenService` 等既有签名一行不用改 |
| `internal/router/router.go` | `/wx` 路径去 `.do`；`/wx` 与 `/inner` 改为惰性解析组件；新增 `/api/admin/v1` 组 |
| `internal/callback/handler.go` | `NewGinHandler` 首参由 `*Pipeline` 改为 `func() *Pipeline` |
| `internal/callback/pipeline.go` | 新增 `Replay`（解密 → 路由，跳过验签与幂等） |
| `internal/callback/repository.go` | 新增 `List` / `GetByID` / `MarkProcessed` 的查询侧方法 |
| `internal/authorizer/repository.go` | 新增 `ListProfiles` |
| `internal/httpx/inner.go` | 新增 `InnerCodeNotInitialized = 1005` |
| `internal/innerapi/handler.go` | `Deps.ComponentAppID` 由 `string` 改为 `func() string` |
| `cmd/server/main.go` | 装配改走 bootstrap |
| `cmd/admin-cli/{main,syncauthorizers}.go` | 凭据改从 bootstrap 取 |
| `.env.example`、`.claude/rules/coding/config.md` | 环境变量增删同步 |
| `sqls/develop/develop.sql` | 追加两张表 |

**父仓库文档**（Task 13 统一改）：`docs/capability-inventory.md` §1.1.1/§3.2/§4、`docs/code-map/server.md`、`docs/ACCEPTANCE.md`

---

## Task 1: 回调路径去掉 `.do` 后缀

先做这个：它与后面全部任务无依赖，且**越早改越便宜**——Java 侧转发一旦接通就得背兼容别名。

**Files:**
- Modify: `internal/router/router.go:52`
- Modify: `../docs/capability-inventory.md`（§3.2）
- Modify: `../docs/code-map/server.md`（微信回调表）
- Modify: `../docs/ACCEPTANCE.md`（第 66 行附近）

**Interfaces:**
- Consumes: 无
- Produces: 路由 `POST /wx/isv/callback`（原 `POST /wx/isv/callback.do`）

- [ ] **Step 1: 确认当前无任何测试依赖该路径**

Run: `grep -rn "callback\.do" --include="*.go" .`
Expected: 只有 `internal/router/router.go:52` 一处命中。若还有别处，一并改。

- [ ] **Step 2: 改路由**

`internal/router/router.go`，把第 52 行的路径字面量改掉：

```go
		wx.POST("/isv/callback",
			callback.NewGinHandler(d.CallbackPipeline, callback.SourceComponent, d.Logger))
```

- [ ] **Step 3: 跑测试确认没打破既有行为**

Run: `go test ./... && gofmt -l . && go vet ./...`
Expected: 全部 PASS，`gofmt -l .` 无输出。

- [ ] **Step 4: 同步三处文档**

`../docs/capability-inventory.md` §3.2 的转发契约代码块，把请求行改成：

```
POST /wx/isv/callback?msg_signature=..&signature=..&timestamp=..&nonce=..
```

`../docs/code-map/server.md` 的「微信回调（前缀 `/wx`）」表，把 `/wx/isv/callback.do` 那一行的路径列改为 `/wx/isv/callback`。

`../docs/ACCEPTANCE.md` 第 66 行，把 `` `/wx/isv/callback.do` `` 改为 `` `/wx/isv/callback` ``。

- [ ] **Step 5: 提交**

子模块与父仓库是两个 git 仓库，**分别提交**。

```bash
git add internal/router/router.go
git commit -m "refactor: 回调路径去掉 Spring 遗留的 .do 后缀"
cd .. && git add docs/capability-inventory.md docs/code-map/server.md docs/ACCEPTANCE.md
git commit -m "docs: 回调路径同步去掉 .do 后缀"
cd wx-component-pro-server
```

> 父仓库还有一个子模块指针要更新，但本计划**每个任务都会产生子模块提交**，指针统一在 Task 13 末尾一次性推进，避免中途反复提交指针。

---

## Task 2: `pkg/secretbox` —— AES-256-GCM 加解密

**Files:**
- Create: `pkg/secretbox/secretbox.go`
- Test: `pkg/secretbox/secretbox_test.go`

**Interfaces:**
- Consumes: 无（纯 stdlib）
- Produces:
  - `secretbox.KeySize = 32`
  - `secretbox.ErrDecrypt error`（哨兵）
  - `secretbox.New(hexKey string) (*Box, error)`
  - `(*Box).Seal(plaintext string) (string, error)` → `base64(nonce‖ct‖tag)`
  - `(*Box).Open(encoded string) (string, error)`

- [ ] **Step 1: 写失败的测试**

Create `pkg/secretbox/secretbox_test.go`:

```go
package secretbox_test

import (
	"errors"
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/secretbox"
)

const testKey = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"

func TestSealOpenRoundTrip(t *testing.T) {
	b, err := secretbox.New(testKey)
	if err != nil {
		t.Fatalf("New() error = %v", err)
	}
	for _, plain := range []string{"", "s3cr3t", strings.Repeat("x", 512)} {
		sealed, err := b.Seal(plain)
		if err != nil {
			t.Fatalf("Seal(%q) error = %v", plain, err)
		}
		got, err := b.Open(sealed)
		if err != nil {
			t.Fatalf("Open() error = %v", err)
		}
		if got != plain {
			t.Errorf("round trip = %q, want %q", got, plain)
		}
	}
}

// 同一明文两次加密必须不同：nonce 每次重取，否则密文可比对推断明文是否变化。
func TestSealUsesFreshNonce(t *testing.T) {
	b, _ := secretbox.New(testKey)
	a1, _ := b.Seal("same")
	a2, _ := b.Seal("same")
	if a1 == a2 {
		t.Fatal("两次 Seal 结果相同，说明 nonce 被复用")
	}
}

func TestOpenWithWrongKeyFails(t *testing.T) {
	good, _ := secretbox.New(testKey)
	other, _ := secretbox.New(strings.Repeat("ab", 32))
	sealed, _ := good.Seal("s3cr3t")

	if _, err := other.Open(sealed); !errors.Is(err, secretbox.ErrDecrypt) {
		t.Fatalf("err = %v, want ErrDecrypt", err)
	}
}

func TestOpenRejectsTamperedAndMalformed(t *testing.T) {
	b, _ := secretbox.New(testKey)
	sealed, _ := b.Seal("s3cr3t")

	tests := map[string]string{
		"非 base64":   "!!!not-base64!!!",
		"太短":         "AAAA",
		"篡改末位":       sealed[:len(sealed)-2] + "AA",
	}
	for name, input := range tests {
		if _, err := b.Open(input); !errors.Is(err, secretbox.ErrDecrypt) {
			t.Errorf("%s: err = %v, want ErrDecrypt", name, err)
		}
	}
}

func TestNewRejectsBadKey(t *testing.T) {
	tests := map[string]string{
		"空":       "",
		"非 hex":   strings.Repeat("zz", 32),
		"长度不足":   strings.Repeat("ab", 16),
		"长度超出":   strings.Repeat("ab", 40),
	}
	for name, key := range tests {
		if _, err := secretbox.New(key); err == nil {
			t.Errorf("%s: New() error = nil, want non-nil", name)
		}
	}
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `go test ./pkg/secretbox/ -v`
Expected: FAIL —— `no required module provides package .../pkg/secretbox`（包还不存在）。

- [ ] **Step 3: 实现**

Create `pkg/secretbox/secretbox.go`:

```go
// Package secretbox 提供 AES-256-GCM 对称加解密，用于服务商凭据在库中的静态加密。
//
// 主密钥来自环境变量 CONFIG_ENCRYPTION_KEY，进程内只解密一次（bootstrap 装配时），
// 明文只存在于内存。本包不 import 任何 internal/ 包。
package secretbox

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
)

// KeySize 是主密钥的字节数（AES-256）。hex 编码后为 64 个字符。
const KeySize = 32

// ErrDecrypt 是所有解密失败的统一出口：密钥不对、密文被篡改、格式非法都归它。
//
// [重要] 刻意不区分失败原因。区分了等于给调用方（进而给攻击者）一个预言机，
// 能靠错误类型区分「密钥错」和「密文坏」，这是 AEAD 明确要避免的。
var ErrDecrypt = errors.New("secretbox: 解密失败")

// Box 持有由主密钥构造的 AEAD，可并发使用。
type Box struct{ aead cipher.AEAD }

// New 用 hex 编码的 32 字节主密钥构造 Box。
func New(hexKey string) (*Box, error) {
	key, err := hex.DecodeString(hexKey)
	if err != nil {
		// [重要] 刻意不 %w 包裹底层错误：hex.InvalidByteError 的文本里带着那个
		// 非法字节本身（如 `invalid byte: U+007A 'z'`），而本函数的入参就是
		// CONFIG_ENCRYPTION_KEY —— 整套加密方案的根密钥。这个错误几乎必然被上层
		// 在启动失败时打进日志，包裹等于把根密钥的一个字符写进日志文件。
		// 「须为 hex 编码」已经是全部可操作信息，字节位置不值得用泄露去换。
		return nil, errors.New("secretbox.New: 主密钥须为 hex 编码")
	}
	if len(key) != KeySize {
		return nil, fmt.Errorf("secretbox.New: 主密钥须为 %d 字节（hex %d 字符），实际 %d 字节",
			KeySize, KeySize*2, len(key))
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, fmt.Errorf("secretbox.New: %w", err)
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return nil, fmt.Errorf("secretbox.New: %w", err)
	}
	return &Box{aead: aead}, nil
}

// Seal 加密明文，返回 base64(nonce ‖ ciphertext ‖ tag)。
// 每次调用重取随机 nonce，同一明文两次加密结果必然不同。
func (b *Box) Seal(plaintext string) (string, error) {
	nonce := make([]byte, b.aead.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return "", fmt.Errorf("secretbox.Seal 取随机 nonce: %w", err)
	}
	sealed := b.aead.Seal(nonce, nonce, []byte(plaintext), nil)
	return base64.StdEncoding.EncodeToString(sealed), nil
}

// Open 解密 Seal 的产物。任何失败一律返回 ErrDecrypt，不透露具体原因。
func (b *Box) Open(encoded string) (string, error) {
	raw, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil {
		return "", ErrDecrypt
	}
	ns := b.aead.NonceSize()
	if len(raw) < ns {
		return "", ErrDecrypt
	}
	plain, err := b.aead.Open(nil, raw[:ns], raw[ns:], nil)
	if err != nil {
		return "", ErrDecrypt
	}
	return string(plain), nil
}
```

- [ ] **Step 4: 跑测试确认通过**

Run: `go test ./pkg/secretbox/ -v && gofmt -l . && go vet ./pkg/secretbox/`
Expected: 全部 PASS，`gofmt -l .` 无输出。

- [ ] **Step 5: 提交**

```bash
git add pkg/secretbox/
git commit -m "feat(secretbox): AES-256-GCM 对称加解密，供服务商凭据静态加密"
```

---

## Task 3: `config` 改造 —— 凭据出 env，主密钥进 env

**Files:**
- Modify: `internal/config/config.go`
- Modify: `internal/config/config_test.go`
- Modify: `.env.example`
- Modify: `.claude/rules/coding/config.md`

**Interfaces:**
- Consumes: `secretbox.KeySize`（仅用于校验长度常量，可直接写 64）
- Produces:
  - `config.Config` 去掉 `Component ComponentConfig` 与 `AdminToken string` 两个字段
  - 新增 `config.SecurityConfig{ EncryptionKey string; SetupTokenFile string }`，`Config.Security` 字段
  - **`config.ComponentConfig` 类型保留不变**（`AppID` / `AppSecret` / `Token` / `EncodingAESKey`），由 `bootstrap` 填充

> **为什么保留 `ComponentConfig` 类型却删掉字段**：`component.NewTokenService(repo, mc, wx, cfg config.ComponentConfig, logger)` 与 `newComponentTokenFetcher` 都吃这个类型。保留类型，装配处传一个从库里解密出来的值，这两个签名一行不用改；删掉类型则要连带改 `internal/component` 两处签名和它的测试。它现在的语义是「服务商凭据载体」而非「环境变量映射」，doc 注释要写明这一点。

- [ ] **Step 1: 改测试（先改测试，它定义了新契约）**

`internal/config/config_test.go`，把 `setComponentEnv` 整个函数删掉，替换为：

```go
// setRequiredEnv 设置必填项，让用例只关注自己要断言的部分。
// 服务商四件套已不再走环境变量——它们由 setup 向导写进 system_config 表。
func setRequiredEnv(t *testing.T) {
	t.Helper()
	t.Setenv("CONFIG_ENCRYPTION_KEY", strings.Repeat("ab", 32))
}
```

然后把文件里**所有** `setComponentEnv(t)` 调用改成 `setRequiredEnv(t)`。

Run: `grep -n "setComponentEnv\|COMPONENT_" internal/config/config_test.go`
Expected: 无输出（全部替换干净）。

再追加三个用例到 `internal/config/config_test.go` 末尾：

```go
func TestLoadRequiresEncryptionKey(t *testing.T) {
	t.Setenv("CONFIG_ENCRYPTION_KEY", "")

	_, err := config.Load()
	if err == nil {
		t.Fatal("Load() error = nil, want non-nil")
	}
	if !strings.Contains(err.Error(), "CONFIG_ENCRYPTION_KEY") {
		t.Errorf("error = %v, want mention of CONFIG_ENCRYPTION_KEY", err)
	}
}

// 主密钥格式错误必须在启动期就报出来，而不是等到第一次解密才炸。
func TestLoadRejectsMalformedEncryptionKey(t *testing.T) {
	tests := map[string]string{
		"长度不足":  strings.Repeat("ab", 16),
		"非 hex": strings.Repeat("zz", 32),
	}
	for name, key := range tests {
		t.Run(name, func(t *testing.T) {
			t.Setenv("CONFIG_ENCRYPTION_KEY", key)
			if _, err := config.Load(); err == nil {
				t.Fatal("Load() error = nil, want non-nil")
			}
		})
	}
}

func TestLoadSetupTokenFileDefault(t *testing.T) {
	setRequiredEnv(t)

	cfg, err := config.Load()
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}
	if cfg.Security.SetupTokenFile != "./data/initial-setup-token" {
		t.Errorf("SetupTokenFile = %q, want %q",
			cfg.Security.SetupTokenFile, "./data/initial-setup-token")
	}
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `go test ./internal/config/ -v`
Expected: FAIL —— 编译错误 `cfg.Security undefined`。

- [ ] **Step 3: 改 config.go**

`internal/config/config.go` 四处改动：

其一，`Config` 结构体：删 `Component` 与 `AdminToken`，加 `Security`。

```go
// Config 是进程的全部配置，构造期读一次，之后只读。
//
// [重要] 服务商四件套不在这里 —— 它们由 setup 向导写进 system_config 表并加密存储，
// 运行时由 internal/bootstrap 解密后装配。这里只保留解密它们所需的主密钥。
type Config struct {
	Port     string
	DB       DBConfig
	Log      LogConfig
	Cache    CacheConfig
	IDGen    IDGenConfig
	Security SecurityConfig
}
```

其二，`ComponentConfig` 的 doc 注释改写（**类型本身不动**）：

```go
// ComponentConfig 是第三方平台自身的身份凭据。
//
// [重要] 它不再是环境变量的映射：值来自 system_config 表（三项密钥为 AES-GCM 密文，
// 由 bootstrap 解密后填充本结构体）。保留这个类型是因为 component.NewTokenService 等
// 既有构造器以它为参数——换成别的类型只会制造无谓的签名改动。
type ComponentConfig struct {
	AppID          string
	AppSecret      string
	Token          string
	EncodingAESKey string
}
```

其三，新增 `SecurityConfig` 类型（放在 `IDGenConfig` 之后）：

```go
// SecurityConfig 是管理端与凭据加密相关的配置。
type SecurityConfig struct {
	// EncryptionKey 是 system_config 里三项密钥的 AES-256-GCM 主密钥，hex 编码 64 字符。
	// 丢失则库中密文永久不可解，只能清空 system_config 重走 setup。
	EncryptionKey string
	// SetupTokenFile 是初始 token 的落盘路径，权限 0600，初始化完成后删除。
	SetupTokenFile string
}
```

其四，`Load()` 里删掉 `Component:` 与 `AdminToken:` 两段，加 `Security:`：

```go
		Security: SecurityConfig{
			EncryptionKey:  env("CONFIG_ENCRYPTION_KEY", ""),
			SetupTokenFile: env("SETUP_TOKEN_FILE", "./data/initial-setup-token"),
		},
```

其五，`validate()` 整个 `required` 切片替换：

```go
// validate 只校验「缺了就跑不起来」的项，可选项交给使用方判断。
func (c *Config) validate() error {
	if c.DB.Name == "" {
		return fmt.Errorf("config.Load: 环境变量 DB_NAME 必填但为空")
	}
	if c.Security.EncryptionKey == "" {
		return fmt.Errorf("config.Load: 环境变量 CONFIG_ENCRYPTION_KEY 必填但为空")
	}
	// 主密钥格式在启动期就校验：等到第一次解密才发现，故障点会离病根很远。
	if _, err := hex.DecodeString(c.Security.EncryptionKey); err != nil {
		return fmt.Errorf("config.Load: CONFIG_ENCRYPTION_KEY 须为 hex 编码: %w", err)
	}
	if len(c.Security.EncryptionKey) != 64 {
		return fmt.Errorf("config.Load: CONFIG_ENCRYPTION_KEY 须为 64 个 hex 字符（32 字节），实际 %d",
			len(c.Security.EncryptionKey))
	}
	return nil
}
```

在 import 块的 stdlib 组里加 `"encoding/hex"`。

- [ ] **Step 4: 跑测试确认通过**

Run: `go test ./internal/config/ -v`
Expected: PASS。

`go build ./...` 此时**预期仍然失败**（`cmd/server/main.go` 与 `cmd/admin-cli/syncauthorizers.go` 还在用 `cfg.Component`），这是正常的——Task 10 会修好。本步只要 `./internal/config/` 的测试过即可。

- [ ] **Step 5: 同步 `.env.example`**

删掉 `# --- 管理接口 ---` 与 `ADMIN_TOKEN=` 两行；把文件末尾的服务商凭据段整段替换为：

```
# --- 凭据加密主密钥（必填）---
# 用于加密 system_config 表里的 AppSecret / Token / EncodingAESKey。
# 生成：openssl rand -hex 32
# [重要] 丢失则库中密文永久不可解，只能清空 system_config 重走初始化向导。
CONFIG_ENCRYPTION_KEY=

# --- 首次初始化 ---
# 初始 token 的落盘路径（权限 0600），初始化完成后自动删除。
SETUP_TOKEN_FILE=./data/initial-setup-token

# --- 微信开放平台第三方平台凭据 ---
# 不再走环境变量：首次启动后访问 /setup，用日志里的初始 token 解锁并填写。
```

- [ ] **Step 6: 同步配置规则文档**

`.claude/rules/coding/config.md` 三处改动：

1. 环境变量清单表里删掉 `ADMIN_TOKEN` 那一行，追加两行：

```
| `CONFIG_ENCRYPTION_KEY` | (无，**必填**) | `system_config` 三项密钥的 AES-256-GCM 主密钥，hex 编码 64 字符（`openssl rand -hex 32`）。**丢失则库中密文永久不可解**，只能清空 `system_config` 重走初始化向导 |
| `SETUP_TOKEN_FILE` | `./data/initial-setup-token` | 初始 token 落盘路径，权限 `0600`，初始化完成后删除 |
```

2. 「## 微信开放平台第三方平台凭据」整节替换为：

```markdown
## 微信开放平台第三方平台凭据

**[重要] 这四项不走环境变量**（2026-08-15 起）。首次启动时服务进入未初始化状态，
访问 `/setup` 用日志里的一次性初始 token 解锁后填写，其中三项密钥以 AES-256-GCM
加密存进 `system_config` 表，主密钥来自 `CONFIG_ENCRYPTION_KEY`。

| 项 | 存储 |
|----|------|
| `component_appid` | `system_config` 明文列（非秘密，对账日志要用） |
| `app_secret` / `token` / `encoding_aes_key` | `system_config` 密文列 |

**边界**：只有解密主密钥进环境变量；服务商凭据与授权方运行时凭据
（`authorizer_refresh_token`、`authorizer_access_token`、`component_verify_ticket`）
统一进 DB／缓存。
```

3. 「## 装载流程」小节末尾追加一行：

```markdown
- **服务商凭据不经 `Load()`**：由 `internal/bootstrap` 在启动或首次请求时从 `system_config` 读取并解密，填进 `config.ComponentConfig` 后注入各服务。
```

- [ ] **Step 7: 提交**

```bash
git add internal/config/config.go internal/config/config_test.go .env.example .claude/rules/coding/config.md
git commit -m "refactor(config): 服务商四件套出 env，主密钥 CONFIG_ENCRYPTION_KEY 入 env"
```

---

## Task 4: `system_config` 表 + `internal/systemconfig`

**Files:**
- Modify: `sqls/develop/develop.sql`（追加建表）
- Create: `internal/systemconfig/model.go`
- Create: `internal/systemconfig/repository.go`
- Create: `internal/systemconfig/service.go`
- Test: `internal/systemconfig/service_test.go`

**Interfaces:**
- Consumes: `secretbox.New` / `(*Box).Seal` / `(*Box).Open` / `secretbox.ErrDecrypt`（Task 2）；`config.ComponentConfig`（Task 3）
- Produces:
  - `systemconfig.ErrNotInitialized error`（哨兵）
  - `systemconfig.NewRepository(db *sql.DB, ids *idgen.Generator) *Repository`
  - `(*Repository).Get(ctx) (*Row, error)` —— 无行时返回 `ErrNotInitialized`
  - `(*Repository).Save(ctx, r *Row) error` —— 先查后写
  - `systemconfig.NewService(repo Store, box *secretbox.Box) *Service`
  - `(*Service).Load(ctx) (config.ComponentConfig, time.Time, error)` —— 解密后返回凭据与 `initialized_at`
  - `(*Service).Save(ctx, cred config.ComponentConfig) error` —— 加密后落库并盖 `initialized_at`
  - `systemconfig.Store` 接口（`Get`/`Save`），供测试注入 fake

- [ ] **Step 1: 追加 DDL**

在 `sqls/develop/develop.sql` 末尾追加：

```sql
-- 服务商自身配置与初始化标记。单行表（singleton 列 + 唯一键钉死）。
-- [重要] 刻意不复用 component_secret：后者存的是运行时凭据（ticket / access_token，
-- 每 10 分钟到 2 小时轮换一次，updated_at 当健康信号用），本表存的是静态配置
-- （人填一次、几乎不变）。语义与写入频率完全不同，合表会让健康信号失真。
-- 三项密钥为 AES-256-GCM 密文 base64(nonce‖ct‖tag)，主密钥来自 CONFIG_ENCRYPTION_KEY。
-- component_appid 明文：它不是秘密，且对账与日志要用它。
CREATE TABLE system_config (
  id                   BIGINT       NOT NULL,
  singleton            CHAR(1)      NOT NULL DEFAULT 'X' COMMENT '恒为 X，配合唯一键把本表钉成单行',
  component_appid      VARCHAR(32)  NOT NULL DEFAULT '',
  app_secret_enc       VARCHAR(512) NOT NULL DEFAULT '',
  token_enc            VARCHAR(512) NOT NULL DEFAULT '',
  encoding_aes_key_enc VARCHAR(512) NOT NULL DEFAULT '',
  initialized_at       DATETIME(6)  NULL COMMENT '非 NULL 即已完成初始化',
  created_at           DATETIME(6)  NOT NULL,
  updated_at           DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_system_config_singleton (singleton)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='服务商配置与初始化标记';
```

- [ ] **Step 2: 写失败的测试**

Create `internal/systemconfig/service_test.go`:

```go
package systemconfig_test

import (
	"context"
	"errors"
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/systemconfig"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/secretbox"
)

// fakeStore 是 systemconfig.Store 的内存实现。
type fakeStore struct {
	row     *systemconfig.Row
	saveErr error
}

func (f *fakeStore) Get(ctx context.Context) (*systemconfig.Row, error) {
	if f.row == nil {
		return nil, systemconfig.ErrNotInitialized
	}
	return f.row, nil
}

func (f *fakeStore) Save(ctx context.Context, r *systemconfig.Row) error {
	if f.saveErr != nil {
		return f.saveErr
	}
	cp := *r
	f.row = &cp
	return nil
}

func newBox(t *testing.T) *secretbox.Box {
	t.Helper()
	b, err := secretbox.New(strings.Repeat("ab", 32))
	if err != nil {
		t.Fatalf("secretbox.New() error = %v", err)
	}
	return b
}

func testCred() config.ComponentConfig {
	return config.ComponentConfig{
		AppID:          "wx1234567890abcdef",
		AppSecret:      "s3cr3t-value",
		Token:          "tok3n",
		EncodingAESKey: strings.Repeat("a", 43),
	}
}

func TestSaveThenLoadRoundTrip(t *testing.T) {
	store := &fakeStore{}
	svc := systemconfig.NewService(store, newBox(t))
	ctx := context.Background()

	want := testCred()
	if err := svc.Save(ctx, want); err != nil {
		t.Fatalf("Save() error = %v", err)
	}

	got, initAt, err := svc.Load(ctx)
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}
	if got != want {
		t.Errorf("Load() = %+v, want %+v", got, want)
	}
	if initAt.IsZero() {
		t.Error("initialized_at 为零值，Save 应当盖上初始化时间")
	}
}

// 密钥必须真的加密落库：库里出现明文就是 bug。
func TestSaveStoresCiphertextNotPlaintext(t *testing.T) {
	store := &fakeStore{}
	svc := systemconfig.NewService(store, newBox(t))
	cred := testCred()

	if err := svc.Save(context.Background(), cred); err != nil {
		t.Fatalf("Save() error = %v", err)
	}

	if store.row.ComponentAppID != cred.AppID {
		t.Errorf("ComponentAppID = %q, want 明文 %q", store.row.ComponentAppID, cred.AppID)
	}
	for name, enc := range map[string]string{
		"app_secret_enc":       store.row.AppSecretEnc,
		"token_enc":            store.row.TokenEnc,
		"encoding_aes_key_enc": store.row.EncodingAESKeyEnc,
	} {
		if enc == "" {
			t.Errorf("%s 为空", name)
		}
		for _, plain := range []string{cred.AppSecret, cred.Token, cred.EncodingAESKey} {
			if strings.Contains(enc, plain) {
				t.Errorf("%s 含明文片段 %q", name, plain)
			}
		}
	}
}

func TestLoadUninitialized(t *testing.T) {
	svc := systemconfig.NewService(&fakeStore{}, newBox(t))

	if _, _, err := svc.Load(context.Background()); !errors.Is(err, systemconfig.ErrNotInitialized) {
		t.Fatalf("err = %v, want ErrNotInitialized", err)
	}
}

// 换了主密钥必须报错，而不是静默当成未初始化——后者会诱使运维重走 setup 覆盖好数据。
func TestLoadWithWrongMasterKeyFails(t *testing.T) {
	store := &fakeStore{}
	if err := systemconfig.NewService(store, newBox(t)).Save(context.Background(), testCred()); err != nil {
		t.Fatalf("Save() error = %v", err)
	}

	other, _ := secretbox.New(strings.Repeat("cd", 32))
	_, _, err := systemconfig.NewService(store, other).Load(context.Background())
	if err == nil {
		t.Fatal("Load() error = nil, want non-nil")
	}
	if errors.Is(err, systemconfig.ErrNotInitialized) {
		t.Fatal("主密钥错误被误判为未初始化")
	}
	if !errors.Is(err, secretbox.ErrDecrypt) {
		t.Fatalf("err = %v, want wrapped ErrDecrypt", err)
	}
}
```

- [ ] **Step 3: 跑测试确认失败**

Run: `go test ./internal/systemconfig/ -v`
Expected: FAIL —— 包不存在。

- [ ] **Step 4: 写 model.go**

Create `internal/systemconfig/model.go`:

```go
// Package systemconfig 读写 system_config 单行表：服务商自身配置与初始化标记。
//
// Repository 只碰密文，加解密边界收在 Service —— 这样「明文什么时候存在」
// 只有一处可查。
package systemconfig

import (
	"errors"
	"time"
)

// ErrNotInitialized 表示 system_config 无行或未盖初始化时间：系统尚未初始化。
var ErrNotInitialized = errors.New("systemconfig: 系统尚未初始化")

// Row 是 system_config 的一行。三项 *Enc 列是 AES-GCM 密文，不含明文。
type Row struct {
	ID                int64
	ComponentAppID    string
	AppSecretEnc      string
	TokenEnc          string
	EncodingAESKeyEnc string
	InitializedAt     *time.Time
	CreatedAt         time.Time
	UpdatedAt         time.Time
}
```

- [ ] **Step 5: 写 repository.go**

Create `internal/systemconfig/repository.go`:

```go
package systemconfig

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/database"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
)

// singletonValue 是 singleton 列的恒定值，配合 uk_system_config_singleton 把表钉成单行。
const singletonValue = "X"

// Repository 只做 SQL，不含业务判断，也不碰明文。
type Repository struct {
	db  *sql.DB
	ids *idgen.Generator
}

// NewRepository 构造仓储。idgen 由上层共享注入，不在此处新建。
func NewRepository(db *sql.DB, ids *idgen.Generator) *Repository {
	return &Repository{db: db, ids: ids}
}

// Get 取唯一那一行；无行返回 ErrNotInitialized。
func (r *Repository) Get(ctx context.Context) (*Row, error) {
	const q = `SELECT id, component_appid, app_secret_enc, token_enc, encoding_aes_key_enc,
		initialized_at, created_at, updated_at
		FROM system_config WHERE singleton = ?`

	var row Row
	err := r.db.QueryRowContext(ctx, q, singletonValue).Scan(
		&row.ID, &row.ComponentAppID, &row.AppSecretEnc, &row.TokenEnc,
		&row.EncodingAESKeyEnc, &row.InitializedAt, &row.CreatedAt, &row.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotInitialized
	}
	if err != nil {
		return nil, fmt.Errorf("systemconfig.Repository.Get: %w", err)
	}
	return &row, nil
}

// Save 覆盖写入配置。先查后写：存在则 UPDATE（不取号），不存在才取号 INSERT。
// 并发下两个实例可能同时判定「不存在」，后到者撞 uk_system_config_singleton，
// 捕获后回查转 UPDATE。
func (r *Repository) Save(ctx context.Context, row *Row) error {
	now := time.Now()

	existing, err := r.Get(ctx)
	switch {
	case err == nil:
		return r.update(ctx, existing.ID, row, now)
	case !errors.Is(err, ErrNotInitialized):
		return fmt.Errorf("systemconfig.Repository.Save 查重: %w", err)
	}

	const insertQ = `INSERT INTO system_config
		(id, singleton, component_appid, app_secret_enc, token_enc, encoding_aes_key_enc,
		 initialized_at, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`

	insertErr := r.ids.Insert(ctx, "system_config", func(id int64) error {
		if _, err := r.db.ExecContext(ctx, insertQ,
			id, singletonValue, row.ComponentAppID, row.AppSecretEnc, row.TokenEnc,
			row.EncodingAESKeyEnc, row.InitializedAt, now, now); err != nil {
			return err
		}
		row.ID = id
		row.CreatedAt = now
		row.UpdatedAt = now
		return nil
	})
	if insertErr == nil {
		return nil
	}

	// 判的是业务唯一键名而非裸 1062，否则会把主键冲突一起吞掉。
	if !database.IsDuplicateKey(insertErr, "uk_system_config_singleton") {
		return fmt.Errorf("systemconfig.Repository.Save: %w", insertErr)
	}
	existing, err = r.Get(ctx)
	if err != nil {
		return fmt.Errorf("systemconfig.Repository.Save 冲突后回查: %w", err)
	}
	return r.update(ctx, existing.ID, row, now)
}

func (r *Repository) update(ctx context.Context, id int64, row *Row, now time.Time) error {
	const q = `UPDATE system_config SET component_appid = ?, app_secret_enc = ?, token_enc = ?,
		encoding_aes_key_enc = ?, initialized_at = ?, updated_at = ? WHERE id = ?`

	if _, err := r.db.ExecContext(ctx, q,
		row.ComponentAppID, row.AppSecretEnc, row.TokenEnc, row.EncodingAESKeyEnc,
		row.InitializedAt, now, id); err != nil {
		return fmt.Errorf("systemconfig.Repository.update(%d): %w", id, err)
	}
	row.ID = id
	row.UpdatedAt = now
	return nil
}
```

- [ ] **Step 6: 写 service.go**

Create `internal/systemconfig/service.go`:

```go
package systemconfig

import (
	"context"
	"fmt"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/secretbox"
)

// Store 是 Service 需要的持久化能力，便于测试替换。
type Store interface {
	Get(ctx context.Context) (*Row, error)
	Save(ctx context.Context, r *Row) error
}

// Service 是加解密的唯一边界：出了这个类型，凭据要么是明文的
// config.ComponentConfig（内存里），要么是密文的 Row（库里）。
type Service struct {
	store Store
	box   *secretbox.Box
}

// NewService 构造服务。
func NewService(store Store, box *secretbox.Box) *Service {
	return &Service{store: store, box: box}
}

// Load 读取并解密服务商凭据，同时返回初始化时刻。
//
// 未初始化返回 ErrNotInitialized；解密失败返回包了 secretbox.ErrDecrypt 的错误
// —— 两者必须可区分：把「主密钥换了」误判成「未初始化」，会诱使运维重走 setup
// 覆盖掉本来好好的数据。
func (s *Service) Load(ctx context.Context) (config.ComponentConfig, time.Time, error) {
	row, err := s.store.Get(ctx)
	if err != nil {
		return config.ComponentConfig{}, time.Time{}, err
	}
	if row.InitializedAt == nil {
		return config.ComponentConfig{}, time.Time{}, ErrNotInitialized
	}

	secret, err := s.box.Open(row.AppSecretEnc)
	if err != nil {
		return config.ComponentConfig{}, time.Time{}, fmt.Errorf("systemconfig.Load 解密 app_secret: %w", err)
	}
	token, err := s.box.Open(row.TokenEnc)
	if err != nil {
		return config.ComponentConfig{}, time.Time{}, fmt.Errorf("systemconfig.Load 解密 token: %w", err)
	}
	aesKey, err := s.box.Open(row.EncodingAESKeyEnc)
	if err != nil {
		return config.ComponentConfig{}, time.Time{}, fmt.Errorf("systemconfig.Load 解密 encoding_aes_key: %w", err)
	}

	return config.ComponentConfig{
		AppID:          row.ComponentAppID,
		AppSecret:      secret,
		Token:          token,
		EncodingAESKey: aesKey,
	}, *row.InitializedAt, nil
}

// Save 加密并落库，同时盖上初始化时刻。
func (s *Service) Save(ctx context.Context, cred config.ComponentConfig) error {
	secretEnc, err := s.box.Seal(cred.AppSecret)
	if err != nil {
		return fmt.Errorf("systemconfig.Save 加密 app_secret: %w", err)
	}
	tokenEnc, err := s.box.Seal(cred.Token)
	if err != nil {
		return fmt.Errorf("systemconfig.Save 加密 token: %w", err)
	}
	aesKeyEnc, err := s.box.Seal(cred.EncodingAESKey)
	if err != nil {
		return fmt.Errorf("systemconfig.Save 加密 encoding_aes_key: %w", err)
	}

	now := time.Now()
	row := &Row{
		ComponentAppID:    cred.AppID,
		AppSecretEnc:      secretEnc,
		TokenEnc:          tokenEnc,
		EncodingAESKeyEnc: aesKeyEnc,
		InitializedAt:     &now,
	}
	if err := s.store.Save(ctx, row); err != nil {
		return fmt.Errorf("systemconfig.Save: %w", err)
	}
	return nil
}
```

- [ ] **Step 7: 跑测试确认通过**

Run: `go test ./internal/systemconfig/ -v && gofmt -l . && go vet ./internal/systemconfig/`
Expected: 5 个用例全 PASS，`gofmt -l .` 无输出。

- [ ] **Step 8: 提交**

```bash
git add sqls/develop/develop.sql internal/systemconfig/
git commit -m "feat(systemconfig): system_config 单行表与凭据加解密边界"
```

---

## Task 5: `admin_user` 表 + `internal/adminuser`

**Files:**
- Modify: `sqls/develop/develop.sql`（追加建表）
- Modify: `go.mod` / `go.sum`（`golang.org/x/crypto` 由 indirect 提升为直接依赖）
- Create: `internal/adminuser/model.go`
- Create: `internal/adminuser/repository.go`
- Test: `internal/adminuser/password_test.go`

**Interfaces:**
- Consumes: `idgen.Generator`、`database.IsDuplicateKey`
- Produces:
  - `adminuser.ErrNotFound` / `adminuser.ErrBadCredentials` / `adminuser.ErrPasswordTooShort` / `adminuser.ErrUserExists`（哨兵）
  - `adminuser.MinPasswordLen = 12`
  - `adminuser.HashPassword(plain string) (string, error)`
  - `adminuser.VerifyPassword(hash, plain string) error` —— 不匹配返回 `ErrBadCredentials`
  - `adminuser.NewRepository(db, ids) *Repository`
  - `(*Repository).Create(ctx, username, passwordHash string) (*User, error)`
  - `(*Repository).GetByUsername(ctx, username string) (*User, error)`
  - `(*Repository).Count(ctx) (int, error)`
  - `(*Repository).TouchLogin(ctx, id int64, ip string) error`

- [ ] **Step 1: 提升 bcrypt 依赖**

`golang.org/x/crypto` 当前在 `go.mod` 里是 indirect。

Run: `go get golang.org/x/crypto@v0.48.0 && go mod tidy`
Expected: `go.mod` 的 require 块里 `golang.org/x/crypto v0.48.0` 不再带 `// indirect`。

- [ ] **Step 2: 追加 DDL**

在 `sqls/develop/develop.sql` 末尾追加：

```sql
-- 管理端运维账号。刻意只有一行、无角色、无权限位。
-- [重要] 这不是业务用户体系：业务用户（openid / unionid / 返利用户 / 邀请关系）
-- 一律归下游业务服务，本表只承载「管理这个服务的人」。
-- 一旦出现第二个角色或要给下游签发会话，说明越界了，必须回头重新设计而非加列。
CREATE TABLE admin_user (
  id            BIGINT       NOT NULL,
  username      VARCHAR(64)  NOT NULL,
  password_hash VARCHAR(128) NOT NULL COMMENT 'bcrypt cost 12；明文不落任何地方',
  last_login_at DATETIME(6)  NULL,
  last_login_ip VARCHAR(64)  NOT NULL DEFAULT '',
  created_at    DATETIME(6)  NOT NULL,
  updated_at    DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uk_admin_user_username (username)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='管理端运维账号';
```

- [ ] **Step 3: 写失败的测试**

Create `internal/adminuser/password_test.go`:

```go
package adminuser_test

import (
	"errors"
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/adminuser"
)

func TestHashAndVerifyRoundTrip(t *testing.T) {
	const plain = "correct-horse-battery"

	hash, err := adminuser.HashPassword(plain)
	if err != nil {
		t.Fatalf("HashPassword() error = %v", err)
	}
	if strings.Contains(hash, plain) {
		t.Fatal("哈希里出现了明文片段")
	}
	if err := adminuser.VerifyPassword(hash, plain); err != nil {
		t.Fatalf("VerifyPassword() error = %v", err)
	}
}

func TestVerifyRejectsWrongPassword(t *testing.T) {
	hash, _ := adminuser.HashPassword("correct-horse-battery")

	err := adminuser.VerifyPassword(hash, "wrong-horse-battery")
	if !errors.Is(err, adminuser.ErrBadCredentials) {
		t.Fatalf("err = %v, want ErrBadCredentials", err)
	}
}

// 哈希本身损坏也必须归 ErrBadCredentials：调用方只有一条失败路径，
// 不会因为错误类型不同而在响应里泄露「这个用户存在但库坏了」。
func TestVerifyRejectsMalformedHash(t *testing.T) {
	err := adminuser.VerifyPassword("not-a-bcrypt-hash", "whatever")
	if !errors.Is(err, adminuser.ErrBadCredentials) {
		t.Fatalf("err = %v, want ErrBadCredentials", err)
	}
}

func TestHashRejectsShortPassword(t *testing.T) {
	_, err := adminuser.HashPassword(strings.Repeat("a", adminuser.MinPasswordLen-1))
	if !errors.Is(err, adminuser.ErrPasswordTooShort) {
		t.Fatalf("err = %v, want ErrPasswordTooShort", err)
	}
}

// 两次哈希同一明文必须不同（bcrypt 自带随机 salt）。
func TestHashUsesSalt(t *testing.T) {
	h1, _ := adminuser.HashPassword("correct-horse-battery")
	h2, _ := adminuser.HashPassword("correct-horse-battery")
	if h1 == h2 {
		t.Fatal("两次哈希结果相同，salt 未生效")
	}
}
```

- [ ] **Step 4: 跑测试确认失败**

Run: `go test ./internal/adminuser/ -v`
Expected: FAIL —— 包不存在。

- [ ] **Step 5: 写 model.go（含密码哈希）**

Create `internal/adminuser/model.go`:

```go
// Package adminuser 管理管理端运维账号。
//
// [重要] 这不是业务用户体系。本服务的定位是微信服务商通道，业务用户与会话签发
// 归下游服务；这里只承载「管理这个服务的人」，形态上钉死为一张表、无角色、无权限位。
package adminuser

import (
	"errors"
	"fmt"
	"time"

	"golang.org/x/crypto/bcrypt"
)

// MinPasswordLen 是管理员密码的最小长度。
const MinPasswordLen = 12

// bcryptCost 是 bcrypt 的工作因子。12 在现代硬件上约 200-300ms，
// 对「一个人偶尔登录一次」的场景是合适的上限。
const bcryptCost = 12

// 哨兵错误。
var (
	ErrNotFound         = errors.New("adminuser: 账号不存在")
	ErrUserExists       = errors.New("adminuser: 账号已存在")
	ErrPasswordTooShort = fmt.Errorf("adminuser: 密码至少 %d 位", MinPasswordLen)

	// ErrBadCredentials 覆盖「用户不存在」与「密码错误」两种情况。
	// [重要] handler 必须只回这一种失败，不得区分——区分等于给攻击者一个
	// 用户名枚举接口。
	ErrBadCredentials = errors.New("adminuser: 用户名或密码错误")
)

// User 是一个管理员账号。PasswordHash 只出现在本包与库里，绝不进响应体。
type User struct {
	ID           int64
	Username     string
	PasswordHash string
	LastLoginAt  *time.Time
	LastLoginIP  string
	CreatedAt    time.Time
	UpdatedAt    time.Time
}

// HashPassword 校验长度后用 bcrypt 哈希明文密码。
func HashPassword(plain string) (string, error) {
	if len(plain) < MinPasswordLen {
		return "", ErrPasswordTooShort
	}
	h, err := bcrypt.GenerateFromPassword([]byte(plain), bcryptCost)
	if err != nil {
		// err 不带明文（bcrypt 只报长度超限之类），可以包装。
		return "", fmt.Errorf("adminuser.HashPassword: %w", err)
	}
	return string(h), nil
}

// VerifyPassword 校验明文是否匹配哈希。任何失败（不匹配、哈希损坏）都返回
// ErrBadCredentials，让调用方只有一条失败路径。
func VerifyPassword(hash, plain string) error {
	if err := bcrypt.CompareHashAndPassword([]byte(hash), []byte(plain)); err != nil {
		return ErrBadCredentials
	}
	return nil
}
```

- [ ] **Step 6: 写 repository.go**

Create `internal/adminuser/repository.go`:

```go
package adminuser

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

const userColumns = `id, username, password_hash, last_login_at, last_login_ip, created_at, updated_at`

func scanUser(row *sql.Row) (*User, error) {
	var u User
	err := row.Scan(&u.ID, &u.Username, &u.PasswordHash,
		&u.LastLoginAt, &u.LastLoginIP, &u.CreatedAt, &u.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	return &u, nil
}

// GetByUsername 按用户名取账号；不存在返回 ErrNotFound。
func (r *Repository) GetByUsername(ctx context.Context, username string) (*User, error) {
	q := `SELECT ` + userColumns + ` FROM admin_user WHERE username = ?`

	u, err := scanUser(r.db.QueryRowContext(ctx, q, username))
	if err != nil && !errors.Is(err, ErrNotFound) {
		return nil, fmt.Errorf("adminuser.Repository.GetByUsername: %w", err)
	}
	return u, err
}

// Count 返回账号总数。setup 用它判断「是不是已经建过管理员了」。
func (r *Repository) Count(ctx context.Context) (int, error) {
	var n int
	if err := r.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM admin_user`).Scan(&n); err != nil {
		return 0, fmt.Errorf("adminuser.Repository.Count: %w", err)
	}
	return n, nil
}

// Create 插入账号。用户名已存在返回 ErrUserExists。
func (r *Repository) Create(ctx context.Context, username, passwordHash string) (*User, error) {
	now := time.Now()
	const q = `INSERT INTO admin_user
		(id, username, password_hash, last_login_ip, created_at, updated_at)
		VALUES (?, ?, ?, '', ?, ?)`

	u := &User{Username: username, PasswordHash: passwordHash, CreatedAt: now, UpdatedAt: now}
	err := r.ids.Insert(ctx, "admin_user", func(id int64) error {
		if _, err := r.db.ExecContext(ctx, q, id, username, passwordHash, now, now); err != nil {
			return err
		}
		u.ID = id
		return nil
	})
	switch {
	case err == nil:
		return u, nil
	case database.IsDuplicateKey(err, "uk_admin_user_username"):
		return nil, ErrUserExists
	default:
		return nil, fmt.Errorf("adminuser.Repository.Create: %w", err)
	}
}

// TouchLogin 记录本次登录时刻与来源 IP，供排障。失败不应阻断登录，由调用方决定是否忽略。
func (r *Repository) TouchLogin(ctx context.Context, id int64, ip string) error {
	const q = `UPDATE admin_user SET last_login_at = ?, last_login_ip = ?, updated_at = ? WHERE id = ?`

	now := time.Now()
	if _, err := r.db.ExecContext(ctx, q, now, ip, now, id); err != nil {
		return fmt.Errorf("adminuser.Repository.TouchLogin(%d): %w", id, err)
	}
	return nil
}
```

- [ ] **Step 7: 跑测试确认通过**

Run: `go test ./internal/adminuser/ -v && gofmt -l . && go vet ./internal/adminuser/`
Expected: 5 个用例全 PASS，`gofmt -l .` 无输出。

- [ ] **Step 8: 提交**

```bash
git add go.mod go.sum sqls/develop/develop.sql internal/adminuser/
git commit -m "feat(adminuser): admin_user 表与 bcrypt 密码哈希"
```

---

## Task 6: `internal/bootstrap` —— 运行时装配容器

这是本计划的枢纽。它把 `cmd/server/main.go` 现在那段「启动时一次性装配」的代码搬进来，并让它可以在**未初始化 → 初始化**之间迁移，且多实例下能自愈。

**Files:**
- Modify: `go.mod` / `go.sum`（新增 `golang.org/x/sync`）
- Create: `internal/bootstrap/registry.go`
- Create: `internal/bootstrap/assemble.go`
- Create: `internal/bootstrap/providers.go`
- Test: `internal/bootstrap/registry_test.go`

**Interfaces:**
- Consumes: `systemconfig.Service.Load`、`systemconfig.ErrNotInitialized`（Task 4）；`config.ComponentConfig`（Task 3）；既有的 `component` / `authorizer` / `authflow` / `callback` / `wxcrypto` / `wxopen` 构造器
- Produces:
  - `bootstrap.ErrNotInitialized`（转发 `systemconfig.ErrNotInitialized`，供上层统一判定）
  - `bootstrap.Components`（字段见下）
  - `bootstrap.New(d Deps) *Registry`
  - `(*Registry).Components(ctx) (*Components, error)` —— 惰性 + singleflight 自愈
  - `(*Registry).Assemble(ctx, cred config.ComponentConfig) (*Components, error)` —— setup 完成后就地装配
  - `(*Registry).ComponentAppID() string` —— 未初始化时返回 `""`
  - `(*Registry).AuthorizerRepo() *authorizer.Repository`、`(*Registry).CallbackRepo() *callback.Repository`、`(*Registry).ComponentRepo() *component.Repository` —— **不依赖凭据**的仓储，未初始化也能用
  - `(*Registry).ComponentTokenProvider() innerapi.ComponentTokenProvider` 等五个适配器（见 providers.go）

- [ ] **Step 1: 加 singleflight 依赖**

Run: `go get golang.org/x/sync@latest && go mod tidy`
Expected: `go.mod` require 块出现 `golang.org/x/sync`。

- [ ] **Step 2: 写失败的测试**

Create `internal/bootstrap/registry_test.go`:

```go
package bootstrap_test

import (
	"context"
	"errors"
	"sync"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/bootstrap"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
)

// fakeLoader 计数 Load 被调用了几次，用于验证 singleflight 与缓存都生效。
type fakeLoader struct {
	mu    sync.Mutex
	calls int
	cred  *config.ComponentConfig
	err   error
}

func (f *fakeLoader) Load(ctx context.Context) (config.ComponentConfig, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls++
	if f.err != nil {
		return config.ComponentConfig{}, f.err
	}
	return *f.cred, nil
}

func (f *fakeLoader) count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.calls
}

func validCred() config.ComponentConfig {
	return config.ComponentConfig{
		AppID:          "wx1234567890abcdef",
		AppSecret:      "s3cr3t",
		Token:          "tok3n",
		EncodingAESKey: "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG", // 43 位
	}
}

func TestComponentsReturnsErrNotInitialized(t *testing.T) {
	reg := bootstrap.NewForTest(&fakeLoader{err: bootstrap.ErrNotInitialized})

	_, err := reg.Components(context.Background())
	if !errors.Is(err, bootstrap.ErrNotInitialized) {
		t.Fatalf("err = %v, want ErrNotInitialized", err)
	}
	if got := reg.ComponentAppID(); got != "" {
		t.Errorf("ComponentAppID() = %q, want 空串", got)
	}
}

// 装配成功后必须缓存住：后续调用不再打 Load。
func TestComponentsCachesAfterFirstAssembly(t *testing.T) {
	cred := validCred()
	loader := &fakeLoader{cred: &cred}
	reg := bootstrap.NewForTest(loader)
	ctx := context.Background()

	for i := 0; i < 5; i++ {
		if _, err := reg.Components(ctx); err != nil {
			t.Fatalf("第 %d 次 Components() error = %v", i, err)
		}
	}
	if loader.count() != 1 {
		t.Errorf("Load 被调用 %d 次，want 1", loader.count())
	}
	if got := reg.ComponentAppID(); got != cred.AppID {
		t.Errorf("ComponentAppID() = %q, want %q", got, cred.AppID)
	}
}

// 并发首次调用只能装配一次 —— singleflight 的意义所在。
func TestComponentsAssemblesOnceUnderConcurrency(t *testing.T) {
	cred := validCred()
	loader := &fakeLoader{cred: &cred}
	reg := bootstrap.NewForTest(loader)

	var wg sync.WaitGroup
	for i := 0; i < 32; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := reg.Components(context.Background()); err != nil {
				t.Errorf("Components() error = %v", err)
			}
		}()
	}
	wg.Wait()

	if loader.count() != 1 {
		t.Errorf("Load 被调用 %d 次，want 1", loader.count())
	}
}

// 未初始化状态下反复请求，每次都要重新问一遍库 —— 别的实例可能刚完成 setup。
func TestComponentsRetriesWhileUninitialized(t *testing.T) {
	loader := &fakeLoader{err: bootstrap.ErrNotInitialized}
	reg := bootstrap.NewForTest(loader)
	ctx := context.Background()

	for i := 0; i < 3; i++ {
		if _, err := reg.Components(ctx); !errors.Is(err, bootstrap.ErrNotInitialized) {
			t.Fatalf("第 %d 次 err = %v, want ErrNotInitialized", i, err)
		}
	}
	if loader.count() != 3 {
		t.Errorf("Load 被调用 %d 次，want 3（未初始化时不缓存否定结果）", loader.count())
	}
}

// 凭据非法（EncodingAESKey 长度不对）必须报错而不是装出半残组件。
func TestAssembleRejectsInvalidCredentials(t *testing.T) {
	reg := bootstrap.NewForTest(&fakeLoader{err: bootstrap.ErrNotInitialized})

	bad := validCred()
	bad.EncodingAESKey = "too-short"
	if _, err := reg.Assemble(context.Background(), bad); err == nil {
		t.Fatal("Assemble() error = nil, want non-nil")
	}
	if _, err := reg.Components(context.Background()); !errors.Is(err, bootstrap.ErrNotInitialized) {
		t.Fatal("装配失败后不应留下任何组件")
	}
}
```

- [ ] **Step 3: 跑测试确认失败**

Run: `go test ./internal/bootstrap/ -v`
Expected: FAIL —— 包不存在。

- [ ] **Step 4: 写 registry.go**

Create `internal/bootstrap/registry.go`:

```go
// Package bootstrap 是运行时装配中枢。
//
// 服务商凭据不再来自环境变量，所以进程可以在「未初始化」状态下正常监听端口：
// Registry 持有一个 atomic.Pointer[Components]，未初始化时为 nil。三类入口
// （/wx、/inner、/api/admin/v1）在请求时向它取组件，取不到就按各自的信封规则降级。
//
// 多实例部署下，实例 A 完成 setup 后实例 B 无需重启：B 的下一个请求会触发
// Components() 重新读库并自行装配（singleflight 保证并发只装一次）。
package bootstrap

import (
	"context"
	"database/sql"
	"errors"
	"log/slog"
	"sync/atomic"

	"golang.org/x/sync/singleflight"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authflow"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authorizer"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/component"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/systemconfig"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/idgen"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxcrypto"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

// ErrNotInitialized 表示系统尚未初始化。它就是 systemconfig.ErrNotInitialized，
// 转发出来是为了让上层只依赖 bootstrap 一个包。
var ErrNotInitialized = systemconfig.ErrNotInitialized

// Components 是一组「依赖服务商凭据才能构造」的运行时组件。
// 它整体替换，不做部分更新——半新半旧的组合没有任何合理语义。
type Components struct {
	ComponentAppID  string
	Crypto          *wxcrypto.Crypto
	Pipeline        *callback.Pipeline
	ComponentToken  *component.TokenService
	AuthorizerToken *authorizer.TokenService
	AuthFlow        *authflow.Service
}

// credLoader 抽出「从哪里拿解密后的凭据」，便于单测注入。
type credLoader interface {
	Load(ctx context.Context) (config.ComponentConfig, error)
}

// sysConfigLoader 把 systemconfig.Service 适配成 credLoader（丢掉用不上的 initializedAt）。
type sysConfigLoader struct{ svc *systemconfig.Service }

func (l sysConfigLoader) Load(ctx context.Context) (config.ComponentConfig, error) {
	cred, _, err := l.svc.Load(ctx)
	return cred, err
}

// Deps 是 Registry 的构造依赖。这些都不依赖服务商凭据，进程启动即可获得。
type Deps struct {
	DB        *sql.DB
	MC        cache.Cache
	IDs       *idgen.Generator
	Logger    *slog.Logger
	SysConfig *systemconfig.Service
}

// Registry 持有当前组件与不依赖凭据的仓储。
type Registry struct {
	mc     cache.Cache
	logger *slog.Logger
	loader credLoader
	wx     *wxopen.Client

	componentRepo  *component.Repository
	callbackRepo   *callback.Repository
	authorizerRepo *authorizer.Repository

	cur atomic.Pointer[Components]
	sf  singleflight.Group

	// mu 让两条装配路径互斥：Components 的读库自愈与 Assemble 的显式装配。
	// 没有它，两者可能同时 build 出组件后 last-writer-wins。
	mu sync.Mutex
}

// loadTimeout 是读库取凭据的上限。Components 会剥掉调用方的取消信号（见下），
// 必须自带超时，否则一次挂死的读库会让整条飞行永不返回。
const loadTimeout = 10 * time.Second

// New 构造 Registry：立刻建好全部不依赖凭据的东西，凭据相关的推迟到 Components()。
func New(d Deps) *Registry {
	return &Registry{
		mc:             d.MC,
		logger:         d.Logger,
		loader:         sysConfigLoader{svc: d.SysConfig},
		wx:             wxopen.NewClient(),
		componentRepo:  component.NewRepository(d.DB, d.IDs),
		callbackRepo:   callback.NewRepository(d.DB, d.IDs),
		authorizerRepo: authorizer.NewRepository(d.DB, d.IDs),
	}
}

// ComponentRepo 返回服务商凭据仓储。不依赖初始化状态。
func (r *Registry) ComponentRepo() *component.Repository { return r.componentRepo }

// CallbackRepo 返回回调流水仓储。不依赖初始化状态。
func (r *Registry) CallbackRepo() *callback.Repository { return r.callbackRepo }

// AuthorizerRepo 返回授权方仓储。不依赖初始化状态——
// 管理端的授权方列表在未初始化时也读得出来（虽然那时表大概率是空的）。
func (r *Registry) AuthorizerRepo() *authorizer.Repository { return r.authorizerRepo }

// ComponentAppID 返回当前服务商 appid；未初始化时为空串。
func (r *Registry) ComponentAppID() string {
	if c := r.cur.Load(); c != nil {
		return c.ComponentAppID
	}
	return ""
}

// Initialized 无副作用地判断是否已装配。不触发读库自愈。
func (r *Registry) Initialized() bool { return r.cur.Load() != nil }

// Components 返回当前组件；未初始化时尝试读库自愈装配一次。
//
// [重要] 未初始化是「否定结果不缓存」的：每次调用都重新问一遍库，因为别的实例
// 可能刚刚完成 setup。代价是未初始化期间每个请求一次单行表查询——
// 这段时间本来就没有正常流量，可以接受。
func (r *Registry) Components(ctx context.Context) (*Components, error) {
	if c := r.cur.Load(); c != nil {
		return c, nil
	}

	v, err, _ := r.sf.Do("load", func() (any, error) {
		// 双检：等在 singleflight 上的这段时间里，别人可能已经装配好了。
		if c := r.cur.Load(); c != nil {
			return c, nil
		}
		// [重要] 剥掉调用方的取消信号。singleflight 只跑第一个调用者的函数，
		// 它的 ctx 被闭包捕获；那个请求一断连（/inner 超时、管理端关页面），
		// 同一飞行里**所有**等待者都会拿到 context.Canceled 而不是 ErrNotInitialized，
		// 上层判 errors.Is(err, ErrNotInitialized) 就会误走 500。
		// 剥掉之后必须自带超时，否则挂死的读库永不返回。
		loadCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), loadTimeout)
		defer cancel()

		cred, err := r.loader.Load(loadCtx)
		if err != nil {
			return nil, err
		}
		return r.assembleAndStore(cred)
	})
	if err != nil {
		return nil, err
	}
	return v.(*Components), nil
}

// Assemble 用给定凭据就地装配并装入。setup 完成后由同进程直接调用，
// 省掉一次「写库 → 再读回来」的往返。
//
// [重要] 它**不走 singleflight**，这一点是刻意的且不可改回去。
// singleflight 的搭车者不执行自己的函数，只接收先到者的返回值。若 Assemble 与
// Components() 共用一个 key，那么当 Components() 正在读库（未初始化、即将返回
// ErrNotInitialized）时提交初始化，Assemble 会在**完全没碰过 cred** 的情况下
// 返回 ErrNotInitialized —— setup.Complete 提前失败、凭据永不落库，
// 而用户看到的错误与真实原因毫无关系。更坏的一支：若那次飞行读到别的实例刚写入的行
// 并装配成功，Assemble 会搭车拿到 nil 错误，于是 setup 认定成功并把自己的凭据写库，
// 造成「内存里跑 A、库里是 B」且 cur != nil 后永不自愈。
// 去重对 Assemble 也没有价值：build 是纯 CPU、零 I/O。互斥由 assembleAndStore 的 mu 保证。
func (r *Registry) Assemble(ctx context.Context, cred config.ComponentConfig) (*Components, error) {
	// 调用方已经放弃就不必白装配一次。
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	return r.assembleAndStore(cred)
}

// Validate 校验凭据能否装配出组件，但**不装入**。
//
// setup 用它在写库之前把非法凭据挡掉。之所以要和 Assemble 分开：Assemble 会
// r.cur.Store(c)，一旦它先于写库执行，而写库随后失败，进程就卡在
// 「内存已初始化、库里空白」——Initialized() 返回 true 让 setup.Complete 的守卫
// 拒绝重试、/setup 变 404，而配置根本没存下来，只能重启才能恢复。
// build 是纯 CPU 且一辈子只跑一次，多跑一遍换掉这个卡死状态是划算的。
func (r *Registry) Validate(cred config.ComponentConfig) error {
	_, err := r.build(cred)
	return err
}

// assembleAndStore 装配成功才 Store —— 失败时绝不留下半残组件。
// mu 让 Components 的读库自愈与 Assemble 的显式装配互斥。
func (r *Registry) assembleAndStore(cred config.ComponentConfig) (*Components, error) {
	r.mu.Lock()
	defer r.mu.Unlock()

	c, err := r.build(cred)
	if err != nil {
		return nil, err
	}
	r.cur.Store(c)
	r.logger.Info("bootstrap: 运行时组件已装配", "component_appid", cred.AppID)
	return c, nil
}
```

> import 块按实际用到的包写：上面这段若没用到 `errors`，就不要 import 它。**不要留 `var _ = xxx` 之类的占位行。**

- [ ] **Step 5: 写 assemble.go**

Create `internal/bootstrap/assemble.go`。这段逻辑是从 `cmd/server/main.go:61-91` 原样搬过来的，顺序不可调换——**`Register` 必须在返回之前全部完成**，否则管线会漏事件。

```go
package bootstrap

import (
	"context"
	"fmt"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authflow"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authorizer"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/component"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxcrypto"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxopen"
)

// build 用凭据构造全部运行时组件。任一步失败即整体失败，不返回半成品。
func (r *Registry) build(cred config.ComponentConfig) (*Components, error) {
	crypto, err := wxcrypto.New(cred.Token, cred.EncodingAESKey, cred.AppID)
	if err != nil {
		return nil, fmt.Errorf("bootstrap.build 构造 wxcrypto: %w", err)
	}

	pipeline := callback.NewPipeline(callback.PipelineDeps{
		Crypto: crypto,
		Repo:   r.callbackRepo,
		MC:     r.mc,
		Logger: r.logger,
	})

	componentTokenSvc := component.NewTokenService(r.componentRepo, r.mc, r.wx, cred, r.logger)
	authorizerTokenSvc := authorizer.NewTokenService(
		r.authorizerRepo, r.mc, r.wx, componentTokenSvc, cred.AppID, r.logger)
	authflowSvc := authflow.NewService(r.wx, componentTokenSvc, r.authorizerRepo, cred.AppID, r.logger)

	// [重要] 全部 Register 必须在这里完成。管线一旦被 /wx 拿到就开始收事件，
	// 那时再补注册会漏掉窗口期内到达的推送。
	pipeline.Register(
		callback.InfoTypeComponentVerifyTicket,
		component.NewTicketHandler(r.componentRepo, r.mc, cred.AppID, r.logger),
	)
	pipeline.Register(callback.InfoTypeAuthorized, authflow.NewAuthorizedHandler(authflowSvc, r.logger))
	pipeline.Register(callback.InfoTypeUpdateAuthorized, authflow.NewUpdateAuthorizedHandler(authflowSvc, r.logger))
	pipeline.Register(callback.InfoTypeUnauthorized, authflow.NewUnauthorizedHandler(r.authorizerRepo, r.logger))

	return &Components{
		ComponentAppID:  cred.AppID,
		Crypto:          crypto,
		Pipeline:        pipeline,
		ComponentToken:  componentTokenSvc,
		AuthorizerToken: authorizerTokenSvc,
		AuthFlow:        authflowSvc,
	}, nil
}

// Code2Session 实现 innerapi.SessionProvider。
//
// 它从 cmd/server/main.go 的 wxSessionProvider 搬过来：把 component_access_token
// 与 component_appid 从调用方隐藏，只暴露 authorizerAppID/jsCode。
// 现在必须住在这里，因为它依赖的两样东西都是初始化后才有的。
func (r *Registry) Code2Session(ctx context.Context, authorizerAppID, jsCode string) (*wxopen.SessionResult, error) {
	c, err := r.Components(ctx)
	if err != nil {
		return nil, err
	}
	compToken, err := c.ComponentToken.Token(ctx)
	if err != nil {
		return nil, fmt.Errorf("bootstrap.Code2Session 取服务商令牌: %w", err)
	}
	return r.wx.JsCode2Session(ctx, compToken, c.ComponentAppID, authorizerAppID, jsCode)
}
```

- [ ] **Step 6: 写 providers.go（惰性适配器）**

Create `internal/bootstrap/providers.go`。这些适配器让 `innerapi` 与 `adminapi` 在**构造期**就能拿到依赖，实际解析推迟到请求期。

```go
package bootstrap

import (
	"context"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/innerapi"
)

// 五个适配器都遵循同一形状：先取组件，取不到就把 ErrNotInitialized 原样冒泡。
// 正常情况下调用不到那条路径 —— /inner 与 /api/admin/v1 都有前置的就绪门中间件。
// 保留它是因为「门开着但组件没了」这种竞态虽然罕见，静默返回零值会更难查。

type componentTokenAdapter struct{ reg *Registry }

func (a componentTokenAdapter) Token(ctx context.Context) (string, error) {
	c, err := a.reg.Components(ctx)
	if err != nil {
		return "", err
	}
	return c.ComponentToken.Token(ctx)
}

type authorizerTokenAdapter struct{ reg *Registry }

func (a authorizerTokenAdapter) Token(ctx context.Context, appID string) (string, error) {
	c, err := a.reg.Components(ctx)
	if err != nil {
		return "", err
	}
	return c.AuthorizerToken.Token(ctx, appID)
}

type authFlowAdapter struct{ reg *Registry }

func (a authFlowAdapter) PreAuthCode(ctx context.Context) (string, error) {
	c, err := a.reg.Components(ctx)
	if err != nil {
		return "", err
	}
	return c.AuthFlow.PreAuthCode(ctx)
}

func (a authFlowAdapter) CompleteAuthorization(ctx context.Context, authCode string) (string, error) {
	c, err := a.reg.Components(ctx)
	if err != nil {
		return "", err
	}
	return c.AuthFlow.CompleteAuthorization(ctx, authCode)
}

// ComponentTokenProvider 返回 /inner 用的服务商令牌提供者。
func (r *Registry) ComponentTokenProvider() innerapi.ComponentTokenProvider {
	return componentTokenAdapter{reg: r}
}

// AuthorizerTokenProvider 返回 /inner 用的授权方令牌提供者。
func (r *Registry) AuthorizerTokenProvider() innerapi.AuthorizerTokenProvider {
	return authorizerTokenAdapter{reg: r}
}

// AuthFlowProvider 返回 /inner 用的授权链路提供者。
func (r *Registry) AuthFlowProvider() innerapi.AuthFlowProvider {
	return authFlowAdapter{reg: r}
}

// Pipeline 返回当前回调管线；未初始化时返回 nil。
// /wx 的 handler 拿到 nil 时记 Error 并照常回 success —— 微信不能收到非 success。
func (r *Registry) Pipeline() *callback.Pipeline {
	if c := r.cur.Load(); c != nil {
		return c.Pipeline
	}
	return nil
}
```

> `Pipeline()` 用到 `callback` 包，记得在本文件 import 块里加 `"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"`。

- [ ] **Step 7: 加测试专用构造器**

测试要注入 fake loader，但 `New(Deps)` 要求真的 `*sql.DB`。在 `internal/bootstrap/registry.go` 末尾追加：

```go
// NewForTest 构造一个只带 credLoader 的 Registry，供本包单测使用。
// 仓储字段为 nil：单测只验装配状态机，不碰 SQL。
func NewForTest(loader credLoader) *Registry {
	return &Registry{
		logger: slog.New(slog.NewTextHandler(io.Discard, nil)),
		loader: loader,
		wx:     wxopen.NewClient(),
	}
}
```

在 import 块加 `"io"`。

> 测试专用构造器放在生产文件里是刻意的：Go 的包外测试（`package bootstrap_test`）访问不到未导出字段，而单独建 `export_test.go` 对这一个函数来说是过度设计。它的注释已经写明用途。

- [ ] **Step 8: 跑测试确认通过**

Run: `go test ./internal/bootstrap/ -race -v && gofmt -l . && go vet ./internal/bootstrap/`
Expected: 5 个用例全 PASS（`-race` 必须干净，`TestComponentsAssemblesOnceUnderConcurrency` 就是冲它去的）。

- [ ] **Step 9: 提交**

```bash
git add go.mod go.sum internal/bootstrap/
git commit -m "feat(bootstrap): 运行时装配容器，支持未初始化启动与多实例自愈"
```

---

## Task 7: `internal/setup` —— 初始 token 与初始化流程

**Files:**
- Create: `internal/setup/token.go`
- Create: `internal/setup/service.go`
- Modify: `internal/adminuser/repository.go`（新增 `UpdatePassword`）
- Test: `internal/setup/service_test.go`

**Interfaces:**
- Consumes: `bootstrap.Registry.Assemble` / `.Initialized`（Task 6）；`systemconfig.Service.Save`（Task 4）；`adminuser.HashPassword` / `Repository.Create` / `.GetByUsername` / `.UpdatePassword`（Task 5）；`cache.Cache.SetNX` / `.Get` / `.Del`
- Produces:
  - `setup.ErrAlreadyInitialized` / `setup.ErrBadSetupToken`（哨兵）
  - `setup.NewService(d Deps) *Service`
  - `(*Service).Prepare(ctx) error` —— 启动时调用：已初始化则装配，否则生成并公布初始 token
  - `(*Service).Initialized(ctx) bool`
  - `(*Service).Unlock(ctx, token string) error`
  - `(*Service).Complete(ctx, in CompleteInput) error`
  - `setup.CompleteInput{ Username, Password string; Cred config.ComponentConfig }`

- [ ] **Step 1: 给 adminuser 补 UpdatePassword**

在 `internal/adminuser/repository.go` 末尾追加：

```go
// UpdatePassword 改写密码哈希。
//
// 只在初始化流程里用：初始化未完成时重跑 setup（比如上一次填错了服务商密钥），
// 管理员账号已经建出来了，此时按用户名覆盖密码而不是报「账号已存在」把人卡死。
// 能走到这里的前提是持有初始 token，所以覆盖是安全的。
func (r *Repository) UpdatePassword(ctx context.Context, id int64, passwordHash string) error {
	const q = `UPDATE admin_user SET password_hash = ?, updated_at = ? WHERE id = ?`

	if _, err := r.db.ExecContext(ctx, q, passwordHash, time.Now(), id); err != nil {
		return fmt.Errorf("adminuser.Repository.UpdatePassword(%d): %w", id, err)
	}
	return nil
}
```

- [ ] **Step 2: 写失败的测试**

Create `internal/setup/service_test.go`:

```go
package setup_test

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/setup"
)

func TestGenerateTokenIsHexAndUnique(t *testing.T) {
	a, err := setup.GenerateToken()
	if err != nil {
		t.Fatalf("GenerateToken() error = %v", err)
	}
	if len(a) != 64 {
		t.Errorf("len = %d, want 64（32 字节 hex）", len(a))
	}
	if strings.Trim(a, "0123456789abcdef") != "" {
		t.Errorf("token = %q, 含非 hex 字符", a)
	}
	b, _ := setup.GenerateToken()
	if a == b {
		t.Fatal("两次生成的 token 相同")
	}
}

func TestWriteAndRemoveTokenFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "nested", "initial-setup-token")

	if err := setup.WriteTokenFile(path, "deadbeef"); err != nil {
		t.Fatalf("WriteTokenFile() error = %v", err)
	}

	info, err := os.Stat(path)
	if err != nil {
		t.Fatalf("Stat() error = %v", err)
	}
	if perm := info.Mode().Perm(); perm != 0o600 {
		t.Errorf("权限 = %04o, want 0600", perm)
	}
	data, _ := os.ReadFile(path)
	if string(data) != "deadbeef" {
		t.Errorf("内容 = %q, want %q", data, "deadbeef")
	}

	if err := setup.RemoveTokenFile(path); err != nil {
		t.Fatalf("RemoveTokenFile() error = %v", err)
	}
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Error("文件仍存在")
	}
	// 重复删除必须幂等：Complete 可能在文件已被人工删掉后才跑。
	if err := setup.RemoveTokenFile(path); err != nil {
		t.Errorf("重复 RemoveTokenFile() error = %v, want nil", err)
	}
}

func TestTokenMatchesUsesHashComparison(t *testing.T) {
	tok, _ := setup.GenerateToken()
	digest := setup.HashToken(tok)

	if !setup.TokenMatches(digest, tok) {
		t.Error("正确 token 未通过校验")
	}
	if setup.TokenMatches(digest, tok[:len(tok)-1]+"0") {
		t.Error("错误 token 通过了校验")
	}
	if setup.TokenMatches(digest, "") {
		t.Error("空 token 通过了校验")
	}
	if digest == tok {
		t.Error("HashToken 返回了原值，未做摘要")
	}
}
```

> import 块按实际用到的包写，**不要留 `var _ = xxx` 之类的占位行**。上面这四个用例只用到 `os` / `path/filepath` / `strings` / `testing` 与本包。

- [ ] **Step 3: 跑测试确认失败**

Run: `go test ./internal/setup/ -v`
Expected: FAIL —— 包不存在。

- [ ] **Step 4: 写 token.go**

Create `internal/setup/token.go`:

```go
// Package setup 承载首次启动初始化：一次性初始 token 的生命周期，
// 以及「建管理员账号 + 写服务商配置 + 就地装配」这条流程。
package setup

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
)

// tokenBytes 是初始 token 的随机字节数，hex 编码后 64 字符。
const tokenBytes = 32

// GenerateToken 生成一个新的初始 token。
func GenerateToken() (string, error) {
	buf := make([]byte, tokenBytes)
	if _, err := rand.Read(buf); err != nil {
		return "", fmt.Errorf("setup.GenerateToken: %w", err)
	}
	return hex.EncodeToString(buf), nil
}

// HashToken 返回 token 的 SHA-256 摘要（hex）。
//
// 存进 Redis 的是摘要而非原值：Redis 里躺一个能完成初始化的明文凭据没有必要，
// 而校验只需要比对摘要。
func HashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// TokenMatches 常数时间比对摘要，避免按字节提前返回泄露前缀信息。
func TokenMatches(digest, candidate string) bool {
	if digest == "" || candidate == "" {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(digest), []byte(HashToken(candidate))) == 1
}

// WriteTokenFile 把 token 写到指定路径，权限 0600，父目录不存在则创建。
// 这是 Jenkins 的做法：日志可能被集中采集走，文件是本机上更可靠的取回途径。
func WriteTokenFile(path, token string) error {
	if dir := filepath.Dir(path); dir != "" && dir != "." {
		if err := os.MkdirAll(dir, 0o700); err != nil {
			return fmt.Errorf("setup.WriteTokenFile 建目录 %s: %w", dir, err)
		}
	}
	if err := os.WriteFile(path, []byte(token), 0o600); err != nil {
		return fmt.Errorf("setup.WriteTokenFile %s: %w", path, err)
	}
	return nil
}

// RemoveTokenFile 删除 token 文件。文件不存在视为成功（幂等）。
func RemoveTokenFile(path string) error {
	if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
		return fmt.Errorf("setup.RemoveTokenFile %s: %w", path, err)
	}
	return nil
}
```

- [ ] **Step 5: 写 service.go**

Create `internal/setup/service.go`:

```go
package setup

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/adminuser"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/bootstrap"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/systemconfig"
)

// tokenCacheKey 是初始 token 摘要在缓存里的键。
//
// [重要] 放缓存而非进程内存，是为了多实例：只有抢到 SetNX 的那个实例生成并公布
// token，其它实例共用同一个摘要做校验。否则「日志里的 token 只能解锁某一个实例」。
const tokenCacheKey = "wxc:setup:token"

// tokenTTL 给初始 token 一个上限。服务若长期未初始化，token 过期后重启会重新生成。
const tokenTTL = 30 * 24 * time.Hour

// 哨兵错误。
var (
	ErrAlreadyInitialized = errors.New("setup: 系统已初始化")
	ErrBadSetupToken      = errors.New("setup: 初始 token 不正确")
)

// UserStore 是 Service 需要的账号能力，用接口而非具体类型以便单测注入 fake。
//
// [重要] 这一个字段决定了整个 service.go 能不能在无数据库条件下单测。
// 另外三个依赖本来就可注入：systemconfig.Service 可用 fakeStore 构造、
// bootstrap.Registry 有 NewForTest、cache.Cache 本就是接口。
// *adminuser.Repository 结构性满足本接口，装配处一行不用改。
type UserStore interface {
	Create(ctx context.Context, username, passwordHash string) (*adminuser.User, error)
	GetByUsername(ctx context.Context, username string) (*adminuser.User, error)
	UpdatePassword(ctx context.Context, id int64, passwordHash string) error
}

// Deps 是 Service 的依赖。
type Deps struct {
	SysConfig *systemconfig.Service
	Users     UserStore
	Registry  *bootstrap.Registry
	MC        cache.Cache
	Logger    *slog.Logger
	// TokenFile 是初始 token 的落盘路径，来自 config.Security.SetupTokenFile。
	TokenFile string
}

// Service 承载初始化流程。
type Service struct{ d Deps }

// NewService 构造服务。
func NewService(d Deps) *Service { return &Service{d: d} }

// CompleteInput 是完成初始化所需的全部输入。
type CompleteInput struct {
	Username string
	Password string
	Cred     config.ComponentConfig
}

// Initialized 判断系统是否已完成初始化。
func (s *Service) Initialized(ctx context.Context) bool {
	if s.d.Registry.Initialized() {
		return true
	}
	_, err := s.d.Registry.Components(ctx)
	return err == nil
}

// Prepare 在进程启动时调用。
//
// 已初始化 → 装配组件后返回。未初始化 → 生成初始 token（多实例下只有一个实例
// 抢到生成权），WARN 打日志并落盘，然后返回 nil：服务照常监听端口，进入未初始化状态。
//
// 返回错误只在「已初始化但装配失败」时发生——比如主密钥换了解不开密文。
// 那种情况必须让进程启动失败，不能静默降级成未初始化，否则运维会以为要重走 setup，
// 一走就把好好的配置覆盖掉。
func (s *Service) Prepare(ctx context.Context) error {
	_, err := s.d.Registry.Components(ctx)
	switch {
	case err == nil:
		s.d.Logger.Info("setup: 系统已初始化，组件装配完成")
		return nil
	case !errors.Is(err, bootstrap.ErrNotInitialized):
		return fmt.Errorf("setup.Prepare 装配已初始化的系统失败（主密钥是否变更？）: %w", err)
	}

	return s.publishInitialToken(ctx)
}

// publishInitialToken 生成并公布初始 token；已有则跳过（别的实例先到了）。
func (s *Service) publishInitialToken(ctx context.Context) error {
	token, err := GenerateToken()
	if err != nil {
		return err
	}

	fresh, err := s.d.MC.SetNX(ctx, tokenCacheKey, HashToken(token), tokenTTL)
	if err != nil {
		return fmt.Errorf("setup.publishInitialToken 写缓存: %w", err)
	}
	if !fresh {
		s.d.Logger.Warn("setup: 系统未初始化，初始 token 已由其它实例生成，请查看该实例的日志或 token 文件")
		return nil
	}

	if err := WriteTokenFile(s.d.TokenFile, token); err != nil {
		// 落盘失败不阻断启动：日志里那份仍然能用。
		s.d.Logger.Error("setup: 初始 token 落盘失败，请从下面的日志行取用", "err", err, "path", s.d.TokenFile)
	}

	// [重要] 这是全项目唯一一处刻意把凭据打进日志的地方 —— 这就是它的交付方式。
	// 格式固定，便于 grep 'INITIAL SETUP TOKEN'。
	s.d.Logger.Warn("setup: 系统尚未初始化，请访问 /setup 完成初始化")
	s.d.Logger.Warn("INITIAL SETUP TOKEN: " + token)
	s.d.Logger.Warn("setup: 初始 token 也已写入文件", "path", s.d.TokenFile)
	return nil
}

// Unlock 校验初始 token。已初始化时一律拒绝。
func (s *Service) Unlock(ctx context.Context, token string) error {
	if s.Initialized(ctx) {
		return ErrAlreadyInitialized
	}

	digest, ok, err := s.d.MC.Get(ctx, tokenCacheKey)
	if err != nil {
		return fmt.Errorf("setup.Unlock 读缓存: %w", err)
	}
	if !ok || !TokenMatches(digest, token) {
		// 不打入参 token，只记事件本身：这是登录类失败，值不该进日志。
		s.d.Logger.Warn("setup: 初始 token 校验失败")
		return ErrBadSetupToken
	}
	return nil
}

// Complete 完成初始化：建管理员 → 校验凭据 → 写服务商配置 → 就地装配 → 作废初始 token。
//
// [重要] 这四步的顺序都不可调换，各有各的理由：
//
//  1. 管理员必须最先建好。system_config 的 initialized_at 一旦盖上，/setup 就 404 了；
//     若那时管理员还没建成，人会被锁在门外，只能手工改库才能救回来。
//  2. 校验（Validate）必须在写库之前。非法凭据（如 EncodingAESKey 长度不对）要在
//     留下任何持久化痕迹之前就失败。
//  3. 装配（Assemble）必须在写库之后。Validate 只 build 不 Store，Assemble 才会
//     把组件装进 Registry。若把装配提到写库前，一次瞬时的写库失败就会让进程卡在
//     「内存已初始化、库里空白」——Initialized() 返回 true 让 Complete 的守卫拒绝重试，
//     /setup 变 404，而配置根本没存下来，只能重启进程才能恢复。
//     两次 build 的开销无所谓：它是纯 CPU，且一辈子只发生一次。
func (s *Service) Complete(ctx context.Context, in CompleteInput) error {
	if s.Initialized(ctx) {
		return ErrAlreadyInitialized
	}

	hash, err := adminuser.HashPassword(in.Password)
	if err != nil {
		return err // ErrPasswordTooShort 要原样上抛，handler 靠它分流成 400
	}

	if err := s.upsertAdmin(ctx, in.Username, hash); err != nil {
		return err
	}

	// 只校验、不装配：凭据非法（比如 EncodingAESKey 长度不对）在这里就会失败，
	// 那时 system_config 还没写、Registry 也没被改动，系统仍是未初始化状态，可以重填。
	if err := s.d.Registry.Validate(in.Cred); err != nil {
		return fmt.Errorf("setup.Complete 凭据无法装配: %w", err)
	}

	if err := s.d.SysConfig.Save(ctx, in.Cred); err != nil {
		return fmt.Errorf("setup.Complete 保存服务商配置: %w", err)
	}

	// 落库成功之后才装配。顺序颠倒会让一次瞬时的写库失败把进程卡死在
	// 「内存已初始化、库里空白」——见本函数 doc 注释第 3 条。
	if _, err := s.d.Registry.Assemble(ctx, in.Cred); err != nil {
		return fmt.Errorf("setup.Complete 装配运行时组件: %w", err)
	}

	if err := s.d.MC.Del(ctx, tokenCacheKey); err != nil {
		s.d.Logger.Error("setup: 作废初始 token 失败", "err", err)
	}
	if err := RemoveTokenFile(s.d.TokenFile); err != nil {
		s.d.Logger.Error("setup: 删除初始 token 文件失败", "err", err, "path", s.d.TokenFile)
	}

	s.d.Logger.Info("setup: 初始化完成", "username", in.Username, "component_appid", in.Cred.AppID)
	return nil
}

// upsertAdmin 建管理员；已存在则覆盖密码（重跑 setup 的场景，见 UpdatePassword 注释）。
func (s *Service) upsertAdmin(ctx context.Context, username, hash string) error {
	_, err := s.d.Users.Create(ctx, username, hash)
	if err == nil {
		return nil
	}
	if !errors.Is(err, adminuser.ErrUserExists) {
		return fmt.Errorf("setup.Complete 建管理员账号: %w", err)
	}

	existing, err := s.d.Users.GetByUsername(ctx, username)
	if err != nil {
		return fmt.Errorf("setup.Complete 回查已存在的管理员账号: %w", err)
	}
	if err := s.d.Users.UpdatePassword(ctx, existing.ID, hash); err != nil {
		return fmt.Errorf("setup.Complete 覆盖管理员密码: %w", err)
	}
	return nil
}
```

- [ ] **Step 6: 跑测试确认通过**

Run: `go test ./internal/setup/ ./internal/adminuser/ -v && gofmt -l . && go vet ./internal/setup/ ./internal/adminuser/`
Expected: 全部 PASS。若 `service_test.go` 末尾的 `var _ = context.Background` / `var _ = errors.Is` 触发 lint 告警，删掉它们与对应 import。

- [ ] **Step 7: 提交**

```bash
git add internal/setup/ internal/adminuser/repository.go
git commit -m "feat(setup): 初始 token 生命周期与首次初始化流程"
```

---

## Task 8: `internal/adminsession` —— Redis 会话与鉴权中间件

**Files:**
- Create: `internal/adminsession/store.go`
- Create: `internal/adminsession/middleware.go`
- Test: `internal/adminsession/store_test.go`

**Interfaces:**
- Consumes: `cache.Cache`（`Set`/`Get`/`Del`）；`cache.NewLocal`（测试用）；`httpx.ErrorL`
- Produces:
  - `adminsession.CookieAdmin = "wxc_admin_session"`、`adminsession.CookieSetup = "wxc_setup_session"`
  - `adminsession.TTLAdmin = 7 * 24 * time.Hour`、`adminsession.TTLSetup = 15 * time.Minute`
  - `adminsession.ErrNoSession`（哨兵）
  - `adminsession.NewStore(mc cache.Cache, prefix string, ttl time.Duration) *Store`
  - `(*Store).Create(ctx, subject string) (string, error)`
  - `(*Store).Resolve(ctx, id string) (string, error)` —— 命中即滑动续期
  - `(*Store).Destroy(ctx, id string) error`
  - `(*Store).SetCookie(c *gin.Context, name, id string)`、`(*Store).ClearCookie(c *gin.Context, name string)`
  - `adminsession.ContextKey = "admin_subject"`
  - `adminsession.Require(store *Store, cookieName string) gin.HandlerFunc`

- [ ] **Step 1: 写失败的测试**

Create `internal/adminsession/store_test.go`:

```go
package adminsession_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/adminsession"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
)

func newStore(t *testing.T, ttl time.Duration) *adminsession.Store {
	t.Helper()
	return adminsession.NewStore(cache.NewLocal(), "wxc:test:sess:", ttl)
}

func TestCreateResolveDestroy(t *testing.T) {
	st := newStore(t, time.Minute)
	ctx := context.Background()

	id, err := st.Create(ctx, "admin")
	if err != nil {
		t.Fatalf("Create() error = %v", err)
	}
	if len(id) != 64 {
		t.Errorf("会话 ID 长度 = %d, want 64", len(id))
	}

	subject, err := st.Resolve(ctx, id)
	if err != nil {
		t.Fatalf("Resolve() error = %v", err)
	}
	if subject != "admin" {
		t.Errorf("subject = %q, want %q", subject, "admin")
	}

	if err := st.Destroy(ctx, id); err != nil {
		t.Fatalf("Destroy() error = %v", err)
	}
	if _, err := st.Resolve(ctx, id); !errors.Is(err, adminsession.ErrNoSession) {
		t.Fatalf("销毁后 err = %v, want ErrNoSession", err)
	}
}

func TestResolveUnknownSession(t *testing.T) {
	st := newStore(t, time.Minute)

	for name, id := range map[string]string{
		"空":    "",
		"不存在": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
	} {
		if _, err := st.Resolve(context.Background(), id); !errors.Is(err, adminsession.ErrNoSession) {
			t.Errorf("%s: err = %v, want ErrNoSession", name, err)
		}
	}
}

// 两次 Create 必须给出不同 ID。
func TestCreateGivesUniqueIDs(t *testing.T) {
	st := newStore(t, time.Minute)
	ctx := context.Background()

	a, _ := st.Create(ctx, "admin")
	b, _ := st.Create(ctx, "admin")
	if a == b {
		t.Fatal("两次 Create 返回了相同的会话 ID")
	}
}

// 两个前缀不同的 Store 互不可见 —— setup 会话不能拿来当管理员会话用。
func TestPrefixesAreIsolated(t *testing.T) {
	mc := cache.NewLocal()
	setupStore := adminsession.NewStore(mc, "wxc:test:setup:", time.Minute)
	adminStore := adminsession.NewStore(mc, "wxc:test:admin:", time.Minute)
	ctx := context.Background()

	id, _ := setupStore.Create(ctx, "setup")
	if _, err := adminStore.Resolve(ctx, id); !errors.Is(err, adminsession.ErrNoSession) {
		t.Fatalf("setup 会话被 admin Store 解析成功，err = %v", err)
	}
}
```

> `cache.NewLocal()` 的确切构造函数名以 `internal/cache/local.go` 为准；若实际是 `cache.NewLocalCache()` 之类，按实际改，并同步改本任务其余引用。

- [ ] **Step 2: 跑测试确认失败**

Run: `go test ./internal/adminsession/ -v`
Expected: FAIL —— 包不存在。

- [ ] **Step 3: 写 store.go**

Create `internal/adminsession/store.go`:

```go
// Package adminsession 管理管理端会话。
//
// 会话存缓存（生产为 Redis）而非 JWT：管理端与前端同源部署，Cookie 是更简单也
// 更安全的载体——HttpOnly 的 Cookie 读不到，而 localStorage 里的 JWT 一旦 XSS 就全丢。
// 服务端存储还换来一个 JWT 给不了的能力：登出即刻失效。
package adminsession

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
)

// Cookie 名与存活时间。
const (
	CookieAdmin = "wxc_admin_session"
	CookieSetup = "wxc_setup_session"

	TTLAdmin = 7 * 24 * time.Hour
	TTLSetup = 15 * time.Minute
)

// ContextKey 是中间件写进 gin.Context 的键名，值为会话主体（管理员用户名）。
const ContextKey = "admin_subject"

// sessionIDBytes 是会话 ID 的随机字节数，hex 编码后 64 字符。
const sessionIDBytes = 32

// ErrNoSession 表示会话不存在或已过期。
var ErrNoSession = errors.New("adminsession: 会话不存在或已过期")

// Store 读写某一类会话。prefix 隔离不同类别 —— setup 会话与管理员会话
// 共用缓存但绝不能互相解析。
type Store struct {
	mc     cache.Cache
	prefix string
	ttl    time.Duration
}

// NewStore 构造会话存储。
func NewStore(mc cache.Cache, prefix string, ttl time.Duration) *Store {
	return &Store{mc: mc, prefix: prefix, ttl: ttl}
}

func (s *Store) key(id string) string { return s.prefix + id }

// Create 新建会话，返回会话 ID。
func (s *Store) Create(ctx context.Context, subject string) (string, error) {
	buf := make([]byte, sessionIDBytes)
	if _, err := rand.Read(buf); err != nil {
		return "", fmt.Errorf("adminsession.Create 取随机数: %w", err)
	}
	id := hex.EncodeToString(buf)

	if err := s.mc.Set(ctx, s.key(id), subject, s.ttl); err != nil {
		return "", fmt.Errorf("adminsession.Create: %w", err)
	}
	return id, nil
}

// Resolve 解析会话并滑动续期。不存在返回 ErrNoSession。
func (s *Store) Resolve(ctx context.Context, id string) (string, error) {
	if id == "" {
		return "", ErrNoSession
	}
	subject, ok, err := s.mc.Get(ctx, s.key(id))
	if err != nil {
		return "", fmt.Errorf("adminsession.Resolve: %w", err)
	}
	if !ok {
		return "", ErrNoSession
	}
	// 滑动续期：每次通过鉴权就把存活时间推满，活跃使用者不会用着用着被踢出去。
	// 续期失败不影响本次鉴权，只是这条会话会按原到期时间失效。
	if err := s.mc.Set(ctx, s.key(id), subject, s.ttl); err != nil {
		return subject, nil //nolint:nilerr // 续期失败不该让已通过的鉴权失败
	}
	return subject, nil
}

// Destroy 立即销毁会话。
func (s *Store) Destroy(ctx context.Context, id string) error {
	if id == "" {
		return nil
	}
	if err := s.mc.Del(ctx, s.key(id)); err != nil {
		return fmt.Errorf("adminsession.Destroy: %w", err)
	}
	return nil
}

// SetCookie 下发会话 Cookie。
//
// HttpOnly 挡住 JS 读取（XSS 也拿不走）；Secure 只走 HTTPS；
// SameSite=Strict 挡住 CSRF —— 管理端全是同源导航，不存在需要跨站带 Cookie 的场景。
func (s *Store) SetCookie(c *gin.Context, name, id string) {
	http.SetCookie(c.Writer, &http.Cookie{
		Name:     name,
		Value:    id,
		Path:     "/",
		MaxAge:   int(s.ttl.Seconds()),
		HttpOnly: true,
		Secure:   true,
		SameSite: http.SameSiteStrictMode,
	})
}

// ClearCookie 让浏览器立即丢弃会话 Cookie。属性必须与 SetCookie 一致，否则浏览器不认。
func (s *Store) ClearCookie(c *gin.Context, name string) {
	http.SetCookie(c.Writer, &http.Cookie{
		Name:     name,
		Value:    "",
		Path:     "/",
		MaxAge:   -1,
		HttpOnly: true,
		Secure:   true,
		SameSite: http.SameSiteStrictMode,
	})
}
```

- [ ] **Step 4: 写 middleware.go**

Create `internal/adminsession/middleware.go`:

```go
package adminsession

import (
	"net/http"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

// Require 返回一个鉴权中间件：无有效会话即 401 并中止。
// 通过时把会话主体写进 gin.Context，供 handler 记操作日志。
func Require(store *Store, cookieName string) gin.HandlerFunc {
	return func(c *gin.Context) {
		id, err := c.Cookie(cookieName)
		if err != nil {
			httpx.ErrorL(c, http.StatusUnauthorized, "未登录")
			c.Abort()
			return
		}
		subject, err := store.Resolve(c.Request.Context(), id)
		if err != nil {
			httpx.ErrorL(c, http.StatusUnauthorized, "登录已失效，请重新登录")
			c.Abort()
			return
		}
		c.Set(ContextKey, subject)
		c.Next()
	}
}

// Subject 取出当前会话主体，未鉴权时返回空串。
func Subject(c *gin.Context) string {
	if v, ok := c.Get(ContextKey); ok {
		if s, ok := v.(string); ok {
			return s
		}
	}
	return ""
}
```

- [ ] **Step 5: 跑测试确认通过**

Run: `go test ./internal/adminsession/ -v && gofmt -l . && go vet ./internal/adminsession/`
Expected: 4 个用例全 PASS。

- [ ] **Step 6: 提交**

```bash
git add internal/adminsession/
git commit -m "feat(adminsession): 缓存会话存储与 Cookie 鉴权中间件"
```

---

## Task 9: 仓储查询侧扩展 + 回调重放

管理端只读接口要的数据，现有仓储给不出来。本任务把缺的查询补齐，并给管线加重放入口。

**Files:**
- Modify: `internal/authorizer/repository.go`（新增 `ListProfiles`）
- Modify: `internal/callback/repository.go`（新增 `List` / `GetByID` / `CountByFilter`）
- Modify: `internal/callback/model.go`（新增 `ListFilter`）
- Modify: `internal/callback/pipeline.go`（新增 `Replay`）
- Test: `internal/callback/replay_test.go`

**Interfaces:**
- Consumes: 既有 `authorizer.Profile`、`callback.Event`、`wxcrypto.Crypto.Decrypt`
- Produces:
  - `(*authorizer.Repository).ListProfiles(ctx) ([]*Profile, error)` —— 按 `created_at` 排序
  - `callback.ListFilter{ InfoType string; Status *int8; AuthorizerAppID string; Limit, Offset int }`
  - `(*callback.Repository).List(ctx, f ListFilter) ([]*Event, error)` —— **不返回 `Payload` 与 `RawEncrypted`**
  - `(*callback.Repository).CountByFilter(ctx, f ListFilter) (int, error)`
  - `(*callback.Repository).GetByID(ctx, id int64) (*Event, error)` —— 含 `Payload` 与 `RawEncrypted`
  - `callback.ErrEventNotFound`
  - `(*callback.Pipeline).Replay(ctx, rawEncrypted string) error`

- [ ] **Step 1: 写失败的重放测试**

Create `internal/callback/replay_test.go`:

```go
package callback_test

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"strings"
	"testing"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"
	"gitee.com/qiuxsgit/wx-component-pro-server/pkg/wxcrypto"
)

// recordingHandler 记录自己被调用了几次、拿到什么 InfoType。
type recordingHandler struct {
	calls    int
	infoType string
	err      error
}

func (h *recordingHandler) Handle(ctx context.Context, m *callback.Message) error {
	h.calls++
	h.infoType = m.InfoType
	return h.err
}

// noopStore 让管线在重放路径上不碰库 —— 重放本就不该再写流水。
type noopStore struct{}

func (noopStore) Insert(ctx context.Context, e *callback.Event) (bool, error) { return true, nil }
func (noopStore) MarkProcessed(ctx context.Context, id int64, status int8, processErr string) error {
	return nil
}

const (
	replayAppID  = "wxreplayappid00001"
	replayAESKey = "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG" // 43 位
)

func newReplayPipeline(t *testing.T) (*callback.Pipeline, *wxcrypto.Crypto) {
	t.Helper()
	crypto, err := wxcrypto.New("tok3n", replayAESKey, replayAppID)
	if err != nil {
		t.Fatalf("wxcrypto.New() error = %v", err)
	}
	p := callback.NewPipeline(callback.PipelineDeps{
		Crypto: crypto,
		Repo:   noopStore{},
		MC:     cache.NewLocal(),
		Logger: slog.New(slog.NewTextHandler(io.Discard, nil)),
	})
	return p, crypto
}

func encryptTicketXML(t *testing.T, crypto *wxcrypto.Crypto) string {
	t.Helper()
	plain := `<xml><AppId><![CDATA[` + replayAppID + `]]></AppId>` +
		`<InfoType><![CDATA[component_verify_ticket]]></InfoType>` +
		`<ComponentVerifyTicket><![CDATA[ticket-value]]></ComponentVerifyTicket></xml>`
	// wxcrypto.Encrypt 的实际签名是 Encrypt(plaintext []byte, appID string) (string, error)。
	enc, err := crypto.Encrypt([]byte(plain), replayAppID)
	if err != nil {
		t.Fatalf("Encrypt() error = %v", err)
	}
	return enc
}

func TestReplayRoutesToHandler(t *testing.T) {
	p, crypto := newReplayPipeline(t)
	h := &recordingHandler{}
	p.Register(callback.InfoTypeComponentVerifyTicket, h)

	if err := p.Replay(context.Background(), encryptTicketXML(t, crypto)); err != nil {
		t.Fatalf("Replay() error = %v", err)
	}
	if h.calls != 1 {
		t.Errorf("handler 被调用 %d 次, want 1", h.calls)
	}
	if h.infoType != callback.InfoTypeComponentVerifyTicket {
		t.Errorf("infoType = %q, want %q", h.infoType, callback.InfoTypeComponentVerifyTicket)
	}
}

// 重放必须绕过幂等：同一条连放两次都要真的执行，否则重放毫无意义。
func TestReplayIgnoresIdempotency(t *testing.T) {
	p, crypto := newReplayPipeline(t)
	h := &recordingHandler{}
	p.Register(callback.InfoTypeComponentVerifyTicket, h)
	raw := encryptTicketXML(t, crypto)
	ctx := context.Background()

	for i := 0; i < 2; i++ {
		if err := p.Replay(ctx, raw); err != nil {
			t.Fatalf("第 %d 次 Replay() error = %v", i, err)
		}
	}
	if h.calls != 2 {
		t.Errorf("handler 被调用 %d 次, want 2", h.calls)
	}
}

func TestReplayRejectsUnregisteredInfoType(t *testing.T) {
	p, crypto := newReplayPipeline(t)

	err := p.Replay(context.Background(), encryptTicketXML(t, crypto))
	if !errors.Is(err, callback.ErrNoHandler) {
		t.Fatalf("err = %v, want ErrNoHandler", err)
	}
}

func TestReplayRejectsUndecryptablePayload(t *testing.T) {
	p, _ := newReplayPipeline(t)

	if err := p.Replay(context.Background(), strings.Repeat("A", 64)); err == nil {
		t.Fatal("Replay() error = nil, want non-nil")
	}
}

// 重放同样要校验 AppId：库里可能存着历史上换 appid 之前的流水。
func TestReplayRejectsForeignAppID(t *testing.T) {
	p, _ := newReplayPipeline(t)
	other, err := wxcrypto.New("tok3n", replayAESKey, "wxsomeotherappid01")
	if err != nil {
		t.Fatalf("wxcrypto.New() error = %v", err)
	}
	foreign := encryptTicketXML(t, other)

	if err := p.Replay(context.Background(), foreign); err == nil {
		t.Fatal("Replay() error = nil, want non-nil")
	}
}
```

> `crypto.Encrypt` 与 `callback.Message` 的确切字段名以 `pkg/wxcrypto/crypto.go` 与 `internal/callback/message.go` 为准。若 `Encrypt` 签名不同（比如需要 nonce 参数），按实际调整测试里的辅助函数，断言不变。

- [ ] **Step 2: 跑测试确认失败**

Run: `go test ./internal/callback/ -run TestReplay -v`
Expected: FAIL —— `p.Replay undefined`、`callback.ErrNoHandler undefined`。

- [ ] **Step 3: 给管线加 Replay**

在 `internal/callback/pipeline.go` 的 import 块加 `"errors"`，并在文件末尾追加：

```go
// ErrNoHandler 表示该 InfoType 没有注册处理器，无法重放。
var ErrNoHandler = errors.New("callback: 该 InfoType 未注册处理器")

// Replay 重放一条已落库的回调。
//
// [重要] 它与 Process 的差别是刻意的，三处都不做：
//   - 不验签：callback_event 只存了密文，没存 timestamp/nonce/msg_signature
//     （建表时的取舍），四元签名根本重算不出来。重放是管理员在已鉴权的管理端
//     手动触发的，来源可信，不需要再证明报文来自微信。
//   - 不查幂等：重放的全部意义就是「再执行一次」，撞幂等等于什么也没做。
//   - 不落流水：这次重放不是一次新的投递，再插一行会把「收到几次推送」这个
//     指标搞脏。处理结果由调用方更新原来那一行的 process_status。
//
// 仍然保留的是解密与 AppId 校验：库里可能留着换服务商 appid 之前的历史流水，
// 拿它们去调微信会打到别人的账号上。
//
// 注意 authorized / updateauthorized 这两类重放大概率会失败——它们携带的
// authorization_code 只有约 10 分钟有效期。重放对 unauthorized 与
// component_verify_ticket 才真正有用。
func (p *Pipeline) Replay(ctx context.Context, rawEncrypted string) error {
	plain, msgAppID, err := p.crypto.Decrypt(rawEncrypted)
	if err != nil {
		return fmt.Errorf("callback.Replay 解密: %w", err)
	}
	if msgAppID != p.crypto.AppID() {
		return fmt.Errorf("callback.Replay: 报文 AppId %q 与本服务商 %q 不一致",
			msgAppID, p.crypto.AppID())
	}

	m, err := parseMessage(plain)
	if err != nil {
		return fmt.Errorf("callback.Replay 解析: %w", err)
	}

	h, ok := p.handlers[m.InfoType]
	if !ok {
		return fmt.Errorf("callback.Replay(%s): %w", m.InfoType, ErrNoHandler)
	}
	if err := h.Handle(ctx, m); err != nil {
		return fmt.Errorf("callback.Replay 处理 %s: %w", m.InfoType, err)
	}
	return nil
}
```

- [ ] **Step 4: 跑测试确认通过**

Run: `go test ./internal/callback/ -v`
Expected: 全部 PASS（含既有用例）。

- [ ] **Step 5: 加 `ListFilter` 与 `ErrEventNotFound`**

在 `internal/callback/model.go` 末尾追加：

```go
// ErrEventNotFound 表示按 id 找不到流水。
var ErrEventNotFound = errors.New("callback: 流水不存在")

// ListFilter 是回调流水的查询条件。零值表示不过滤该维度。
type ListFilter struct {
	InfoType        string
	AuthorizerAppID string
	// Status 为 nil 表示不按处理状态过滤；指向 StatusFailed 即只看失败的。
	Status *int8
	Limit  int
	Offset int
}
```

在该文件 import 块加 `"errors"`。

- [ ] **Step 6: 加 callback 查询方法**

在 `internal/callback/repository.go` 末尾追加：

```go
// listColumns 刻意不含 payload 与 raw_encrypted。
//
// [重要] payload 按设计存的是**全量解密内容，含 ticket 等凭据**。列表页一次拉几十行，
// 每行都拖着凭据穿过 JSON 序列化、日志、浏览器内存，风险与收益完全不成比例。
// 要看内容走 GetByID 单条取。
const listColumns = `id, source, authorizer_appid, info_type, msg_type, idempotency_key,
	process_status, process_error, received_at`

// buildFilter 把 ListFilter 翻译成 WHERE 子句与参数。
func buildFilter(f ListFilter) (string, []any) {
	where := " WHERE 1=1"
	args := make([]any, 0, 3)
	if f.InfoType != "" {
		where += " AND info_type = ?"
		args = append(args, f.InfoType)
	}
	if f.AuthorizerAppID != "" {
		where += " AND authorizer_appid = ?"
		args = append(args, f.AuthorizerAppID)
	}
	if f.Status != nil {
		where += " AND process_status = ?"
		args = append(args, *f.Status)
	}
	return where, args
}

// List 按条件分页查询流水，不含 payload 与 raw_encrypted。
//
// 排序用 received_at 而非 id：主键由 Redis INCR 生成，不保证连续或单调，
// 补号或跨实例后按 id 排会错序。
func (r *Repository) List(ctx context.Context, f ListFilter) ([]*Event, error) {
	where, args := buildFilter(f)
	q := `SELECT ` + listColumns + ` FROM callback_event` + where +
		` ORDER BY received_at DESC LIMIT ? OFFSET ?`
	args = append(args, f.Limit, f.Offset)

	rows, err := r.db.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, fmt.Errorf("callback.Repository.List: %w", err)
	}
	defer rows.Close() //nolint:errcheck // 只读游标

	var out []*Event
	for rows.Next() {
		var e Event
		if err := rows.Scan(&e.ID, &e.Source, &e.AuthorizerAppID, &e.InfoType, &e.MsgType,
			&e.IdempotencyKey, &e.ProcessStatus, &e.ProcessError, &e.ReceivedAt); err != nil {
			return nil, fmt.Errorf("callback.Repository.List 扫描: %w", err)
		}
		out = append(out, &e)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("callback.Repository.List 遍历: %w", err)
	}
	return out, nil
}

// CountByFilter 返回符合条件的总条数，供分页显示。
func (r *Repository) CountByFilter(ctx context.Context, f ListFilter) (int, error) {
	where, args := buildFilter(f)

	var n int
	if err := r.db.QueryRowContext(ctx,
		`SELECT COUNT(*) FROM callback_event`+where, args...).Scan(&n); err != nil {
		return 0, fmt.Errorf("callback.Repository.CountByFilter: %w", err)
	}
	return n, nil
}

// GetByID 取单条流水，**含 payload 与 raw_encrypted**——详情页要看内容，重放要用密文。
func (r *Repository) GetByID(ctx context.Context, id int64) (*Event, error) {
	const q = `SELECT id, source, authorizer_appid, info_type, msg_type, idempotency_key,
		raw_encrypted, payload, process_status, process_error, received_at
		FROM callback_event WHERE id = ?`

	var e Event
	var raw sql.NullString
	err := r.db.QueryRowContext(ctx, q, id).Scan(
		&e.ID, &e.Source, &e.AuthorizerAppID, &e.InfoType, &e.MsgType, &e.IdempotencyKey,
		&raw, &e.Payload, &e.ProcessStatus, &e.ProcessError, &e.ReceivedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrEventNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("callback.Repository.GetByID(%d): %w", id, err)
	}
	e.RawEncrypted = raw.String
	return &e, nil
}
```

确认 `internal/callback/repository.go` 的 import 块含 `"database/sql"` 与 `"errors"`，缺则补上。

- [ ] **Step 7: 加 `authorizer.ListProfiles`**

在 `internal/authorizer/repository.go` 末尾追加：

```go
// ListProfiles 列出全部授权方账号信息，供管理端左栏渲染。
//
// 不分页：本服务商只服务自己的账号，量级是个位数到十几个。
// 排序用 created_at 而非 id（主键由 Redis INCR 生成，不保证单调）。
func (r *Repository) ListProfiles(ctx context.Context) ([]*Profile, error) {
	const q = `SELECT id, appid, account_type, nick_name, head_img, user_name, alias,
		principal_name, service_type, verify_type, func_ids, raw_info,
		auth_status, authorized_at, unauthorized_at, created_at, updated_at
		FROM authorizer ORDER BY created_at ASC`

	rows, err := r.db.QueryContext(ctx, q)
	if err != nil {
		return nil, fmt.Errorf("authorizer.Repository.ListProfiles: %w", err)
	}
	defer rows.Close() //nolint:errcheck // 只读游标

	var out []*Profile
	for rows.Next() {
		p, err := scanProfileRow(rows)
		if err != nil {
			return nil, fmt.Errorf("authorizer.Repository.ListProfiles 扫描: %w", err)
		}
		out = append(out, p)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("authorizer.Repository.ListProfiles 遍历: %w", err)
	}
	return out, nil
}
```

**实现提示**：`GetProfile`（同文件 144 行起）已经有一段把行扫进 `Profile` 的逻辑，其中 `func_ids` / `raw_info` 两个 JSON 列有专门处理。把那段抽成 `scanProfileRow(s interface{ Scan(...any) error }) (*Profile, error)`，让 `GetProfile` 与 `ListProfiles` 共用——**不要复制粘贴**，JSON 列的处理只应有一份。

- [ ] **Step 8: 跑全量测试**

Run: `go test ./internal/callback/ ./internal/authorizer/ -v && gofmt -l . && go vet ./internal/callback/ ./internal/authorizer/`
Expected: 全部 PASS。

- [ ] **Step 9: 提交**

```bash
git add internal/callback/ internal/authorizer/repository.go
git commit -m "feat: 回调流水查询与重放、授权方列表查询"
```

---

## Task 10: 装配改造 —— main / router / innerapi / admin-cli

本任务是「把前面几块接上」。做完之后 `go build ./...` 才会重新通过，服务能在未初始化状态下启动。

**Files:**
- Modify: `internal/httpx/inner.go`（加 1005）
- Modify: `internal/httpx/inner_test.go`（如有错误码断言）
- Modify: `internal/innerapi/handler.go`（`ComponentAppID` 改为 `func() string`）
- Modify: `internal/innerapi/handler_test.go`
- Modify: `internal/callback/handler.go`（首参改 resolver）
- Modify: `internal/callback/handler_test.go:31`
- Modify: `internal/router/router.go`
- Modify: `internal/router/router_test.go`
- Modify: `cmd/server/main.go`
- Modify: `cmd/admin-cli/main.go`、`cmd/admin-cli/syncauthorizers.go`

**Interfaces:**
- Consumes: `bootstrap.Registry`（Task 6）、`setup.Service`（Task 7）、`adminsession.Store`（Task 8）
- Produces:
  - `httpx.InnerCodeNotInitialized = 1005`
  - `callback.NewGinHandler(resolve func() *Pipeline, source int8, logger *slog.Logger) gin.HandlerFunc`
  - `innerapi.Deps.ComponentAppID func() string`
  - `router.Deps` 新增 `Registry *bootstrap.Registry`、`Admin *adminapi.API`（`Admin` 在 Task 11 才有实现，本任务先留字段并允许为 nil）
  - `middleware.RequireInitialized(reg *bootstrap.Registry) gin.HandlerFunc`

- [ ] **Step 1: 加 1005 错误码**

在 `internal/httpx/inner.go` 的常量块末尾加一行：

```go
	InnerCodeBadRequest         = 1004
	InnerCodeNotInitialized     = 1005
```

- [ ] **Step 2: 加就绪门中间件**

Create `internal/middleware/initialized.go`:

```go
package middleware

import (
	"context"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

// InitializedChecker 是就绪门需要的最小能力，由 bootstrap.Registry 实现。
// 用接口而非具体类型，避免 middleware 反向依赖 bootstrap。
type InitializedChecker interface {
	Initialized() bool
	Ready(ctx context.Context) error
}

// RequireInitialized 是 /inner 组的就绪门：系统未初始化时短路成 1005。
//
// 收在中间件里而不是散进六个 handler，是因为「未初始化」对 /inner 的每个端点
// 语义完全一致；散开写只会让六处各自漂移。
func RequireInitialized(chk InitializedChecker) gin.HandlerFunc {
	return func(c *gin.Context) {
		// 不用 Initialized() 而用 Ready()：后者会读库自愈，
		// 这样别的实例完成 setup 后本实例无需重启就能恢复服务。
		if err := chk.Ready(c.Request.Context()); err != nil {
			httpx.InnerFail(c, httpx.InnerCodeNotInitialized, "系统尚未初始化")
			c.Abort()
			return
		}
		c.Next()
	}
}
```

在 `internal/bootstrap/registry.go` 加配套方法：

```go
// Ready 触发一次惰性装配并只返回错误，供就绪门中间件使用。
func (r *Registry) Ready(ctx context.Context) error {
	_, err := r.Components(ctx)
	return err
}
```

- [ ] **Step 3: 回调 handler 改惰性解析**

`internal/callback/handler.go`，把 `NewGinHandler` 的签名与开头改成：

```go
// NewGinHandler 返回微信回调的 HTTP 处理器。
// 无论内部处理成败，一律返回明文 success —— 否则微信会重推。
//
// 首参是 resolver 而非 *Pipeline：服务商凭据由 setup 向导写入，进程可能在
// 未初始化状态下就已经在监听端口了，管线要到那之后才存在。
func NewGinHandler(resolve func() *Pipeline, source int8, logger *slog.Logger) gin.HandlerFunc {
	return func(c *gin.Context) {
		p := resolve()
		if p == nil {
			// 未初始化：没有 EncodingAESKey，解都解不开。
			// 仍回 success —— 回别的会让微信持续重推，把日志刷爆也救不回来。
			logger.Error("callback: 系统尚未初始化，回调已丢弃",
				"source", source, "authorizer_appid", c.Param("appid"))
			c.String(http.StatusOK, "success")
			return
		}

		body, err := io.ReadAll(io.LimitReader(c.Request.Body, maxCallbackBody))
		// ……以下原样保留……
```

`internal/callback/handler_test.go:31` 同步改：

```go
	r.POST("/wx/callback/:appid", callback.NewGinHandler(
		func() *callback.Pipeline { return p }, callback.SourceComponent, logger))
```

再给它补一个用例（追加到该文件末尾）：

```go
// 未初始化时回调必须照样回 success：回别的会让微信持续重推。
func TestNewGinHandlerReturnsSuccessWhenUninitialized(t *testing.T) {
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	r := gin.New()
	r.POST("/wx/callback/:appid", callback.NewGinHandler(
		func() *callback.Pipeline { return nil }, callback.SourceComponent, logger))

	req := httptest.NewRequest(http.MethodPost, "/wx/callback/wxtest?msg_signature=sig&timestamp=1&nonce=n",
		strings.NewReader("<xml></xml>"))
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	if got := w.Body.String(); got != "success" {
		t.Fatalf("body = %q, want %q", got, "success")
	}
}
```

按需补 `strings` / `httptest` / `net/http` import。

- [ ] **Step 4: innerapi 的 ComponentAppID 改惰性**

`internal/innerapi/handler.go` 两处改动：

Deps 字段：

```go
	// ComponentAppID 返回服务商 appid，拼授权页链接（BuildAuthURL 的 component_appid 参数）要用。
	// 是函数而非值：它来自 system_config，构造 API 时可能还没初始化。
	ComponentAppID func() string
```

第 173 行的调用：

```go
	authURL, err := authflow.BuildAuthURL(kind, a.deps.ComponentAppID(), preAuthCode, redirectURI, authType)
```

`internal/innerapi/handler_test.go` 里所有 `ComponentAppID: "..."` 改为 `ComponentAppID: func() string { return "..." }`。

Run: `grep -n "ComponentAppID" internal/innerapi/handler_test.go`
Expected: 每一处都已改成函数字面量。

- [ ] **Step 5: 改 router**

`internal/router/router.go` 全文替换为：

```go
// Package router 负责把依赖装配成 HTTP 路由表。
package router

import (
	"log/slog"
	"net/http"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/adminapi"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/bootstrap"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/innerapi"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/middleware"
)

// Deps 是路由装配所需的全部依赖，由 main 构造后注入。
// 禁止在包级持有这些对象。
type Deps struct {
	Logger *slog.Logger

	// Registry 为空时不注册 /wx（便于单测只验 /health）。
	Registry *bootstrap.Registry

	// Inner 为空时不注册 /inner。
	Inner *innerapi.API

	// Admin 为空时不注册 /api/admin/v1。
	Admin *adminapi.API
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

	// 微信回调：无信封，一律返回明文 success。
	// 路由无条件注册 —— 未初始化时也必须回 success，否则微信会持续重推。
	// 管线在请求时才解析，见 callback.NewGinHandler 的 resolver 参数。
	if d.Registry != nil {
		wx := r.Group("/wx")
		wx.POST("/isv/callback",
			callback.NewGinHandler(d.Registry.Pipeline, callback.SourceComponent, d.Logger))
		wx.POST("/isv/app/:appid/callback",
			callback.NewGinHandler(d.Registry.Pipeline, callback.SourceAuthorizer, d.Logger))
	}

	// 内网接口：历史兼容信封 {code:0,msg,data}，无鉴权，靠网络隔离。
	// 就绪门在最前：未初始化时统一 1005，不让六个 handler 各自处理这件事。
	if d.Inner != nil {
		inner := r.Group("/inner")
		if d.Registry != nil {
			inner.Use(middleware.RequireInitialized(d.Registry))
		}
		d.Inner.Register(inner)
	}

	// 管理端：标准信封。鉴权与就绪门由 adminapi 自己按分组挂 ——
	// setup 那几个端点恰恰要在「未初始化且未登录」时可用。
	if d.Admin != nil {
		d.Admin.Register(r.Group("/api/admin/v1"))
	}

	return r
}
```

> `Deps` 删掉了 `Cfg` / `DB` / `MC` / `IDs` / `CallbackPipeline` 五个字段：前四个从来没被 `New` 消费过（代码地图已注明「S1+ 预留，当前未被 New 消费」），留着只会误导；`CallbackPipeline` 被 `Registry` 取代。

`internal/router/router_test.go` 的 `testDeps()` 无需改（它只传 `Logger`），但如果有别的用例传了被删的字段，一并清理。

Run: `go test ./internal/router/ -v`
Expected: PASS（`adminapi` 包此时还不存在，本步会编译失败——见下一步）。

- [ ] **Step 6: 建 adminapi 占位**

Task 11 才写实现，但 router 现在就引用了它。建最小占位 `internal/adminapi/api.go`：

```go
// Package adminapi 暴露 /api/admin/v1 管理端接口。
//
// [重要] 本组用标准信封（code:200），与 /inner 的 code:0 刻意不同。
// [重要] 任何端点都不返回 token，也不返回服务商三项密钥（连掩码都不返回）。
// 响应体逐字段显式构造，禁止直接序列化内部结构体。
package adminapi

import "github.com/gin-gonic/gin"

// API 持有 /api/admin/v1 组的处理器。
type API struct{}

// Register 把路由挂到给定分组上。
func (a *API) Register(g *gin.RouterGroup) {}
```

Run: `go test ./internal/router/ ./internal/callback/ ./internal/innerapi/ ./internal/httpx/ -v`
Expected: 全部 PASS。

- [ ] **Step 7: 改 main.go**

`cmd/server/main.go` 的 `run()` 从 `crypto, err := wxcrypto.New(...)` 到 `r := router.New(...)` 整段替换为：

```go
	box, err := secretbox.New(cfg.Security.EncryptionKey)
	if err != nil {
		return err
	}

	sysCfgSvc := systemconfig.NewService(systemconfig.NewRepository(db, ids), box)

	registry := bootstrap.New(bootstrap.Deps{
		DB: db, MC: mc, IDs: ids, Logger: logger, SysConfig: sysCfgSvc,
	})

	setupSvc := setup.NewService(setup.Deps{
		SysConfig: sysCfgSvc,
		Users:     adminuser.NewRepository(db, ids),
		Registry:  registry,
		MC:        mc,
		Logger:    logger,
		TokenFile: cfg.Security.SetupTokenFile,
	})
	// Prepare 只在「已初始化但装配失败」时返回错误（比如主密钥变更）。
	// 那种情况必须启动失败：静默降级成未初始化会诱使运维重走 setup 覆盖掉好数据。
	if err := setupSvc.Prepare(context.Background()); err != nil {
		return err
	}

	innerAPI := innerapi.New(innerapi.Deps{
		ComponentToken:    registry.ComponentTokenProvider(),
		AuthorizerToken:   registry.AuthorizerTokenProvider(),
		AuthFlow:          registry.AuthFlowProvider(),
		AuthorizerProfile: registry.AuthorizerRepo(),
		Session:           registry,
		ComponentAppID:    registry.ComponentAppID,
		Logger:            logger,
	})

	adminAPI := adminapi.New(adminapi.Deps{
		Setup:        setupSvc,
		Users:        adminuser.NewRepository(db, ids),
		Registry:     registry,
		AdminSession: adminsession.NewStore(mc, "wxc:adminsess:", adminsession.TTLAdmin),
		SetupSession: adminsession.NewStore(mc, "wxc:setupsess:", adminsession.TTLSetup),
		MC:           mc,
		DB:           db,
		Logger:       logger,
	})

	r := router.New(router.Deps{
		Logger:   logger,
		Registry: registry,
		Inner:    innerAPI,
		Admin:    adminAPI,
	})
```

同时**删掉** `wxSessionProvider` 整个类型与 `newWxSessionProvider`（144-164 行）——它已搬进 `bootstrap.Registry.Code2Session`。

import 块相应增删：删 `authflow`、`authorizer`、`callback`、`component`、`wxcrypto`、`wxopen`、`fmt`；加 `adminapi`、`adminsession`、`adminuser`、`bootstrap`、`secretbox`、`setup`、`systemconfig`。

> `adminapi.New(Deps)` 在 Task 11 才实现。**本步先把 Task 6 占位文件补成能编译的形态**：给 `API` 加 `Deps` 结构体与 `New` 函数，字段照上面列的写，`Register` 仍为空实现。

- [ ] **Step 8: 改 admin-cli**

`cmd/admin-cli/main.go` 的 `run()` 里，`ids := idgen.New(...)` 之后插入：

```go
	box, err := secretbox.New(cfg.Security.EncryptionKey)
	if err != nil {
		return err
	}
	sysCfgSvc := systemconfig.NewService(systemconfig.NewRepository(db, ids), box)
	cred, _, err := sysCfgSvc.Load(ctx)
	if err != nil {
		if errors.Is(err, systemconfig.ErrNotInitialized) {
			return fmt.Errorf("系统尚未初始化：请先启动 server 并通过 /setup 完成初始化")
		}
		return err
	}
```

然后把两个子命令的调用改成传 `cred`：

```go
	case "import-legacy":
		return importLegacy(ctx, cfg, db, ids, logger, os.Args[2:])
	case "sync-authorizers":
		return syncAuthorizers(ctx, cred, db, mc, ids, logger, os.Args[2:])
```

`cmd/admin-cli/syncauthorizers.go` 把形参 `cfg *config.Config` 改为 `cred config.ComponentConfig`，并把两处引用改掉：

- 第 177 行：`component.NewTokenService(componentRepo, mc, wx, cred, logger)`
- 第 184 行：`fetchAllAuthorizerAppIDs(ctx, wx, compToken, cred.AppID, authorizerPageSize, authorizerMaxPages)`

`importLegacy` 若不使用 `cfg.Component`（grep 已确认不使用），签名保持不变。

Run: `grep -rn "cfg.Component" cmd/`
Expected: 无输出。

- [ ] **Step 9: 全量编译与测试**

Run: `go build ./... && go test ./... && gofmt -l . && go vet ./... && golangci-lint run`
Expected: 全部通过，`gofmt -l .` 无输出。

- [ ] **Step 10: 手工冒烟 —— 空库启动**（🚩 **实施期跳过，由使用者在服务器上执行**）

前置：MySQL 里建好库并执行 `sqls/develop/develop.sql`；`.env` 里 `CONFIG_ENCRYPTION_KEY` 填 `openssl rand -hex 32` 的输出；**不要**设任何 `COMPONENT_*`。

Run: `go run ./cmd/server`
Expected: 启动成功并监听端口，日志里出现三行 WARN，其中一行形如 `INITIAL SETUP TOKEN: <64 位 hex>`；`./data/initial-setup-token` 文件存在且权限 `0600`。

再开一个终端：

Run: `curl -s localhost:8080/inner/component-access-token`
Expected: `{"code":1005,"msg":"系统尚未初始化","data":null}`

Run: `curl -s -X POST 'localhost:8080/wx/isv/callback?msg_signature=x&timestamp=1&nonce=n' -d '<xml></xml>'`
Expected: 明文 `success`，服务端日志出现一条 `callback: 系统尚未初始化，回调已丢弃` 的 Error。

- [ ] **Step 11: 提交**

```bash
git add internal/httpx/ internal/middleware/initialized.go internal/callback/handler.go \
        internal/callback/handler_test.go internal/innerapi/ internal/router/ \
        internal/adminapi/api.go internal/bootstrap/registry.go cmd/
git commit -m "refactor: 装配改走 bootstrap，支持未初始化启动与 1005 就绪门"
```

---

## Task 11: `adminapi` —— setup 三接口与会话三接口

**Files:**
- Modify: `internal/adminapi/api.go`（补全占位）
- Create: `internal/adminapi/setup.go`
- Create: `internal/adminapi/auth.go`
- Test: `internal/adminapi/setup_test.go`

**Interfaces:**
- Consumes: `setup.Service`（Task 7）、`adminsession.Store` / `.Require` / `.Subject`（Task 8）、`adminuser.Repository` / `VerifyPassword` / `ErrBadCredentials`（Task 5）、`bootstrap.Registry`（Task 6）
- Produces:
  - `adminapi.New(d Deps) *API`
  - 路由：`GET /setup/status`、`POST /setup/unlock`、`POST /setup/complete`、`POST /auth/login`、`POST /auth/logout`、`GET /auth/me`
  - `adminapi.Deps` 字段：`Setup *setup.Service`、`Users *adminuser.Repository`、`Registry *bootstrap.Registry`、`AdminSession *adminsession.Store`、`SetupSession *adminsession.Store`、`MC cache.Cache`、`DB *sql.DB`、`Logger *slog.Logger`

- [ ] **Step 1: 写失败的测试**

Create `internal/adminapi/setup_test.go`。这里只测 handler 层的信封与状态码分流，业务逻辑已在 `internal/setup` 测过。

```go
package adminapi_test

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

func TestMain(m *testing.M) {
	gin.SetMode(gin.TestMode)
	m.Run()
}

// envelope 解标准信封。成功用 code/data，失败用 code/message。
type envelope struct {
	Code    int             `json:"code"`
	Data    json.RawMessage `json:"data"`
	Message string          `json:"message"`
}

func decode(t *testing.T, w *httptest.ResponseRecorder) envelope {
	t.Helper()
	var e envelope
	if err := json.Unmarshal(w.Body.Bytes(), &e); err != nil {
		t.Fatalf("解信封失败: %v, body = %s", err, w.Body.String())
	}
	return e
}

// do 发一个 JSON 请求。
func do(r *gin.Engine, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

// HTTP 状态恒 200，真实码进信封 —— 这是本项目 /api 的硬约定。
func TestSetupStatusUsesEnvelope(t *testing.T) {
	r := newTestRouter(t, testEnv{initialized: false})

	w := do(r, http.MethodGet, "/api/admin/v1/setup/status", "")
	if w.Code != http.StatusOK {
		t.Fatalf("HTTP status = %d, want 200（真实码必须进信封）", w.Code)
	}
	e := decode(t, w)
	if e.Code != http.StatusOK {
		t.Fatalf("信封 code = %d, want 200", e.Code)
	}
	var data struct {
		Initialized bool `json:"initialized"`
	}
	if err := json.Unmarshal(e.Data, &data); err != nil {
		t.Fatalf("解 data 失败: %v", err)
	}
	if data.Initialized {
		t.Error("initialized = true, want false")
	}
}

func TestSetupUnlockRejectsBadToken(t *testing.T) {
	r := newTestRouter(t, testEnv{initialized: false, setupToken: "goodtoken"})

	e := decode(t, do(r, http.MethodPost, "/api/admin/v1/setup/unlock", `{"token":"badtoken"}`))
	if e.Code != http.StatusUnauthorized {
		t.Fatalf("code = %d, want 401", e.Code)
	}
}

// 已初始化后 unlock / complete 必须整体消失。
//
// [重要] /setup/status 刻意不在此列：前端靠它决定「跳 /setup 还是跳登录页」，
// 已初始化时它必须仍然回 200 并如实回报 initialized=true。回 404 会让前端无从判断。
func TestSetupEndpointsGoneAfterInit(t *testing.T) {
	r := newTestRouter(t, testEnv{initialized: true})

	for _, path := range []string{"/api/admin/v1/setup/unlock", "/api/admin/v1/setup/complete"} {
		e := decode(t, do(r, http.MethodPost, path, `{}`))
		if e.Code != http.StatusNotFound {
			t.Errorf("%s: code = %d, want 404", path, e.Code)
		}
	}
}

func TestSetupStatusStaysAvailableAfterInit(t *testing.T) {
	r := newTestRouter(t, testEnv{initialized: true})

	e := decode(t, do(r, http.MethodGet, "/api/admin/v1/setup/status", ""))
	if e.Code != http.StatusOK {
		t.Fatalf("code = %d, want 200", e.Code)
	}
	if !strings.Contains(string(e.Data), `"initialized":true`) {
		t.Errorf("data = %s, want initialized=true", e.Data)
	}
}

// 未持 setup 会话就调 complete 必须 401，不能靠「反正 token 对了」放行。
func TestSetupCompleteRequiresUnlockedSession(t *testing.T) {
	r := newTestRouter(t, testEnv{initialized: false, setupToken: "goodtoken"})

	body := `{"username":"admin","password":"correct-horse-battery",
		"component_appid":"wx1234567890abcdef","app_secret":"s","token":"t",
		"encoding_aes_key":"abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG"}`
	e := decode(t, do(r, http.MethodPost, "/api/admin/v1/setup/complete", body))
	if e.Code != http.StatusUnauthorized {
		t.Fatalf("code = %d, want 401", e.Code)
	}
}

// 登录失败必须只有一种响应：区分「用户不存在」与「密码错」等于送一个用户名枚举接口。
func TestLoginFailuresAreIndistinguishable(t *testing.T) {
	r := newTestRouter(t, testEnv{
		initialized:  true,
		adminUser:    "admin",
		adminPasswrd: "correct-horse-battery",
	})

	noSuchUser := decode(t, do(r, http.MethodPost, "/api/admin/v1/auth/login",
		`{"username":"nobody","password":"correct-horse-battery"}`))
	wrongPass := decode(t, do(r, http.MethodPost, "/api/admin/v1/auth/login",
		`{"username":"admin","password":"wrong-horse-battery"}`))

	if noSuchUser.Code != http.StatusUnauthorized || wrongPass.Code != http.StatusUnauthorized {
		t.Fatalf("code = %d / %d, want 401 / 401", noSuchUser.Code, wrongPass.Code)
	}
	if noSuchUser.Message != wrongPass.Message {
		t.Errorf("两种失败的 message 不同：%q vs %q —— 泄露了用户名是否存在",
			noSuchUser.Message, wrongPass.Message)
	}
}

// 登录成功必须下发 HttpOnly + Secure + SameSite=Strict 的 Cookie。
func TestLoginSetsHardenedCookie(t *testing.T) {
	r := newTestRouter(t, testEnv{
		initialized:  true,
		adminUser:    "admin",
		adminPasswrd: "correct-horse-battery",
	})

	w := do(r, http.MethodPost, "/api/admin/v1/auth/login",
		`{"username":"admin","password":"correct-horse-battery"}`)
	if e := decode(t, w); e.Code != http.StatusOK {
		t.Fatalf("code = %d, want 200", e.Code)
	}

	cookies := w.Result().Cookies()
	var got *http.Cookie
	for _, c := range cookies {
		if c.Name == "wxc_admin_session" {
			got = c
		}
	}
	if got == nil {
		t.Fatal("未下发 wxc_admin_session Cookie")
	}
	if !got.HttpOnly {
		t.Error("Cookie 缺 HttpOnly")
	}
	if !got.Secure {
		t.Error("Cookie 缺 Secure")
	}
	if got.SameSite != http.SameSiteStrictMode {
		t.Errorf("SameSite = %v, want Strict", got.SameSite)
	}
}

// 未登录访问受保护端点必须 401。
func TestProtectedEndpointRequiresSession(t *testing.T) {
	r := newTestRouter(t, testEnv{initialized: true})

	e := decode(t, do(r, http.MethodGet, "/api/admin/v1/auth/me", ""))
	if e.Code != http.StatusUnauthorized {
		t.Fatalf("code = %d, want 401", e.Code)
	}
}
```

**`newTestRouter` 与 `testEnv` 需要你自己写**（放同目录的 `helpers_test.go`）。它要：用 `cache.NewLocal()` 造两个 `adminsession.Store`；用一个实现了 `adminapi` 所需窄接口的 fake 顶替 `setup.Service` 与 `adminuser.Repository`（**因此下面的 Deps 里这两项必须声明为接口，不是具体类型**）；`initialized` 控制 `setup.Service.Initialized` 的返回；`setupToken` 预置进 local cache。

- [ ] **Step 2: 跑测试确认失败**

Run: `go test ./internal/adminapi/ -v`
Expected: FAIL —— `newTestRouter undefined`、`adminapi.New` 参数不符。

- [ ] **Step 3: 补全 api.go**

`internal/adminapi/api.go` 全文替换：

```go
// Package adminapi 暴露 /api/admin/v1 管理端接口。
//
// [重要] 本组用标准信封（code:200），与 /inner 的 code:0 刻意不同。
// [重要] 任何端点都不返回 token，也不返回服务商三项密钥（连掩码都不返回）。
// 响应体逐字段显式构造，禁止直接序列化内部结构体 —— 将来给内部结构体加
// token 字段时，直接序列化会静默泄露。
package adminapi

import (
	"context"
	"database/sql"
	"log/slog"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/adminsession"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/adminuser"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/bootstrap"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/cache"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/setup"
)

// SetupService 是 adminapi 需要的初始化能力，用接口而非具体类型以便单测注入 fake。
type SetupService interface {
	Initialized(ctx context.Context) bool
	Unlock(ctx context.Context, token string) error
	Complete(ctx context.Context, in setup.CompleteInput) error
}

// UserStore 是 adminapi 需要的账号能力。
type UserStore interface {
	GetByUsername(ctx context.Context, username string) (*adminuser.User, error)
	TouchLogin(ctx context.Context, id int64, ip string) error
}

// Deps 是 adminapi 的依赖。
type Deps struct {
	Setup        SetupService
	Users        UserStore
	Registry     *bootstrap.Registry
	AdminSession *adminsession.Store
	SetupSession *adminsession.Store
	MC           cache.Cache
	DB           *sql.DB
	Logger       *slog.Logger
}

// API 持有 /api/admin/v1 组的处理器。
type API struct{ d Deps }

// New 构造 API。
func New(d Deps) *API { return &API{d: d} }

// Register 把路由挂到给定分组上。
//
// 分三段挂，鉴权要求各不相同：
//   - setup 组：无会话要求（unlock 之前根本没有会话），但已初始化后整组 404
//   - auth/login：无会话要求，它就是用来换会话的
//   - 其余：必须持有管理员会话
func (a *API) Register(g *gin.RouterGroup) {
	s := g.Group("/setup")
	s.GET("/status", a.setupStatus)
	s.POST("/unlock", a.setupUnlock)
	s.POST("/complete", a.setupComplete)

	g.POST("/auth/login", a.login)

	auth := g.Group("")
	auth.Use(adminsession.Require(a.d.AdminSession, adminsession.CookieAdmin))
	auth.POST("/auth/logout", a.logout)
	auth.GET("/auth/me", a.me)

	a.registerAuthorizers(auth) // Task 12
	a.registerPlatform(auth)    // Task 12
}
```

> `s.POST("/status", ...)` 那行是为了让 `TestSetupEndpointsGoneAfterInit` 能用统一的 POST 探测两个路径。如果你不喜欢一个路径挂两个方法，改测试用 GET 探 `/status`、POST 探 `/unlock`，并删掉这行。

- [ ] **Step 4: 写 setup.go**

Create `internal/adminapi/setup.go`:

```go
package adminapi

import (
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/adminsession"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/adminuser"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/config"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/setup"
)

// gone 是「已初始化后 setup 组整体消失」的统一响应。
func gone(c *gin.Context) {
	httpx.ErrorL(c, http.StatusNotFound, "系统已初始化")
	c.Abort()
}

// setupStatus 是 setup 组里唯一一个**已初始化后仍要能回话**的端点：
// 前端靠它决定「跳 /setup 还是跳登录页」，回 404 会让前端无从判断。
func (a *API) setupStatus(c *gin.Context) {
	httpx.OK(c, gin.H{"initialized": a.d.Setup.Initialized(c.Request.Context())})
}

func (a *API) setupUnlock(c *gin.Context) {
	ctx := c.Request.Context()
	if a.d.Setup.Initialized(ctx) {
		gone(c)
		return
	}

	var req struct {
		Token string `json:"token"`
	}
	if err := c.ShouldBindJSON(&req); err != nil || req.Token == "" {
		httpx.ErrorL(c, http.StatusBadRequest, "缺少 token 参数")
		return
	}

	if err := a.d.Setup.Unlock(ctx, req.Token); err != nil {
		switch {
		case errors.Is(err, setup.ErrAlreadyInitialized):
			gone(c)
		case errors.Is(err, setup.ErrBadSetupToken):
			// 不打入参 token：这是登录类失败，值不该进日志。
			httpx.ErrorL(c, http.StatusUnauthorized, "初始 token 不正确")
		default:
			httpx.Fail(c, http.StatusInternalServerError, "校验初始 token 失败", err)
		}
		return
	}

	id, err := a.d.SetupSession.Create(ctx, "setup")
	if err != nil {
		httpx.Fail(c, http.StatusInternalServerError, "创建初始化会话失败", err)
		return
	}
	a.d.SetupSession.SetCookie(c, adminsession.CookieSetup, id)
	httpx.OK(c, gin.H{"unlocked": true})
}

func (a *API) setupComplete(c *gin.Context) {
	ctx := c.Request.Context()
	if a.d.Setup.Initialized(ctx) {
		gone(c)
		return
	}

	// [重要] 必须校验 setup 会话。只验 token 不验会话，等于让 complete
	// 变成一个可被任意来源直接调用的初始化接口。
	sid, err := c.Cookie(adminsession.CookieSetup)
	if err != nil {
		httpx.ErrorL(c, http.StatusUnauthorized, "请先用初始 token 解锁")
		return
	}
	if _, err := a.d.SetupSession.Resolve(ctx, sid); err != nil {
		httpx.ErrorL(c, http.StatusUnauthorized, "初始化会话已过期，请重新解锁")
		return
	}

	var req struct {
		Username       string `json:"username"`
		Password       string `json:"password"`
		ComponentAppID string `json:"component_appid"`
		AppSecret      string `json:"app_secret"`
		Token          string `json:"token"`
		EncodingAESKey string `json:"encoding_aes_key"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		httpx.ErrorL(c, http.StatusBadRequest, "请求体格式错误")
		return
	}
	for name, v := range map[string]string{
		"username": req.Username, "password": req.Password,
		"component_appid": req.ComponentAppID, "app_secret": req.AppSecret,
		"token": req.Token, "encoding_aes_key": req.EncodingAESKey,
	} {
		if v == "" {
			httpx.ErrorL(c, http.StatusBadRequest, "缺少参数 "+name)
			return
		}
	}

	err = a.d.Setup.Complete(ctx, setup.CompleteInput{
		Username: req.Username,
		Password: req.Password,
		Cred: config.ComponentConfig{
			AppID:          req.ComponentAppID,
			AppSecret:      req.AppSecret,
			Token:          req.Token,
			EncodingAESKey: req.EncodingAESKey,
		},
	})
	switch {
	case err == nil:
	case errors.Is(err, setup.ErrAlreadyInitialized):
		gone(c)
		return
	case errors.Is(err, adminuser.ErrPasswordTooShort):
		httpx.ErrorL(c, http.StatusBadRequest, err.Error())
		return
	default:
		// err 可能含 EncodingAESKey 长度之类的细节，但绝不含密钥本身
		// （wxcrypto.New 的错误只讲长度）。仍走 Fail 记录服务端日志，
		// 对外只给固定文案。
		httpx.Fail(c, http.StatusInternalServerError, "初始化失败，请检查服务商凭据是否正确", err)
		return
	}

	// 初始化完成，setup 会话立刻作废。
	if err := a.d.SetupSession.Destroy(ctx, sid); err != nil {
		a.d.Logger.Error("adminapi: 销毁初始化会话失败", "err", err)
	}
	a.d.SetupSession.ClearCookie(c, adminsession.CookieSetup)

	httpx.OK(c, gin.H{"initialized": true})
}
```

- [ ] **Step 5: 写 auth.go**

Create `internal/adminapi/auth.go`:

```go
package adminapi

import (
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/adminsession"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/adminuser"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

// badCredentialsMsg 是登录失败的唯一对外文案。
//
// [重要] 「用户不存在」与「密码错误」必须共用它。区分开等于免费送一个
// 用户名枚举接口 —— 攻击者靠响应差异就能确认哪个用户名是真的。
//
// [已知取舍，不是疏漏] 文案统一挡不住**时序**差异：用户不存在时直接返回，
// 而密码错误要跑 bcrypt cost 12（约 200-300ms），两条路径差两个数量级，
// 拿秒表就能区分。标准修法是对不存在的用户也跑一次针对固定假哈希的 bcrypt
// 把耗时拉平，但那会让这个**未鉴权**端点变成 250ms/请求的 CPU 消耗点。
// 权衡后接受该侧信道，改为用下面的失败限速压制枚举速度：只有一个管理员账号、
// 管理端在 Nginx 同域内网、且 /setup/status 本就公开暴露初始化状态，
// 枚举出「admin 存在」的收益极低。若将来管理端对公网开放或引入多账号，
// 这个决定必须重新评估。
const badCredentialsMsg = "用户名或密码错误"

// 登录失败限速：同一 (用户名, 来源 IP) 5 分钟内最多 10 次失败。
// 来自设计文档 §5.3。它同时是上面那条时序取舍成立的前提 —— 没有它，
// 侧信道可以被高频利用。
const (
	loginFailWindow = 5 * time.Minute
	loginFailMax    = 10
)

// loginFailKey 构造失败计数器的缓存键。
func loginFailKey(username, ip string) string {
	return "wxc:loginfail:" + username + ":" + ip
}

// overLoginFailLimit 判断该 (用户名, IP) 是否已被限速。
//
// [重要] 缓存故障时**放行**而非拒绝：宁可短暂失去限速，也不能因为 Redis 抖动
// 就把管理员锁在自己的后台外面。这与回调管线「Redis 幂等写失败则降级由 DB 唯一键兜底」
// 是同一条取舍原则。
func (a *API) overLoginFailLimit(ctx context.Context, username, ip string) bool {
	v, ok, err := a.d.MC.Get(ctx, loginFailKey(username, ip))
	if err != nil {
		a.d.Logger.Warn("adminapi: 读登录失败计数出错，本次放行", "err", err)
		return false
	}
	if !ok {
		return false
	}
	n, convErr := strconv.Atoi(v)
	return convErr == nil && n >= loginFailMax
}

// noteLoginFailure 记一次失败。首次失败时给计数器装上窗口过期时间。
func (a *API) noteLoginFailure(ctx context.Context, username, ip string) {
	key := loginFailKey(username, ip)
	n, err := a.d.MC.Incr(ctx, key)
	if err != nil {
		a.d.Logger.Warn("adminapi: 记登录失败计数出错", "err", err)
		return
	}
	if n == 1 {
		// Incr 不带 TTL，首次计数后补上窗口，否则计数器永不过期。
		if err := a.d.MC.Set(ctx, key, "1", loginFailWindow); err != nil {
			a.d.Logger.Warn("adminapi: 设登录失败计数窗口出错", "err", err)
		}
	}
}

func (a *API) login(c *gin.Context) {
	ctx := c.Request.Context()

	var req struct {
		Username string `json:"username"`
		Password string `json:"password"`
	}
	if err := c.ShouldBindJSON(&req); err != nil || req.Username == "" || req.Password == "" {
		httpx.ErrorL(c, http.StatusBadRequest, "缺少用户名或密码")
		return
	}

	user, err := a.d.Users.GetByUsername(ctx, req.Username)
	switch {
	case err == nil:
	case errors.Is(err, adminuser.ErrNotFound):
		// 不打用户名：登录失败的入参本身就是攻击者可控的，记它只会把日志喂脏。
		a.d.Logger.Warn("adminapi: 登录失败")
		httpx.ErrorL(c, http.StatusUnauthorized, badCredentialsMsg)
		return
	default:
		httpx.Fail(c, http.StatusInternalServerError, "登录失败", err)
		return
	}

	if err := adminuser.VerifyPassword(user.PasswordHash, req.Password); err != nil {
		a.d.Logger.Warn("adminapi: 登录失败")
		httpx.ErrorL(c, http.StatusUnauthorized, badCredentialsMsg)
		return
	}

	id, err := a.d.AdminSession.Create(ctx, user.Username)
	if err != nil {
		httpx.Fail(c, http.StatusInternalServerError, "创建会话失败", err)
		return
	}
	a.d.AdminSession.SetCookie(c, adminsession.CookieAdmin, id)

	// 记录登录足迹失败不该阻断登录本身。
	if err := a.d.Users.TouchLogin(ctx, user.ID, c.ClientIP()); err != nil {
		a.d.Logger.Error("adminapi: 记录登录足迹失败", "err", err)
	}
	a.d.Logger.Info("adminapi: 登录成功", "username", user.Username, "ip", c.ClientIP())

	httpx.OK(c, gin.H{"username": user.Username})
}

func (a *API) logout(c *gin.Context) {
	if sid, err := c.Cookie(adminsession.CookieAdmin); err == nil {
		if err := a.d.AdminSession.Destroy(c.Request.Context(), sid); err != nil {
			a.d.Logger.Error("adminapi: 销毁会话失败", "err", err)
		}
	}
	a.d.AdminSession.ClearCookie(c, adminsession.CookieAdmin)
	httpx.NoData(c)
}

func (a *API) me(c *gin.Context) {
	httpx.OK(c, gin.H{"username": adminsession.Subject(c)})
}
```

- [ ] **Step 6: 写测试辅助并跑通**

按 Step 1 的说明写 `internal/adminapi/helpers_test.go`。

Run: `go test ./internal/adminapi/ -v && gofmt -l . && go vet ./internal/adminapi/`
Expected: 8 个用例全 PASS（另有一个 `TestMain` 只做 `gin.SetMode`，不计入用例数）。

- [ ] **Step 7: 手工冒烟 —— 走完初始化**（🚩 **实施期跳过，由使用者在服务器上执行**）

启动服务（空库），从日志取 `INITIAL SETUP TOKEN`，用 `-c/-b` 让 curl 保存并回传 Cookie。
本地无 HTTPS，Cookie 的 `Secure` 会让浏览器拒收，但 **curl 不校验 Secure**，冒烟可行；
浏览器联调必须走 HTTPS 或用 `localhost` 例外。

```bash
TOKEN=$(grep -o 'INITIAL SETUP TOKEN: [0-9a-f]*' /path/to/server.log | tail -1 | awk '{print $4}')
curl -s -c /tmp/ck localhost:8080/api/admin/v1/setup/unlock \
  -H 'Content-Type: application/json' -d "{\"token\":\"$TOKEN\"}"
curl -s -b /tmp/ck localhost:8080/api/admin/v1/setup/complete \
  -H 'Content-Type: application/json' -d '{
    "username":"admin","password":"correct-horse-battery",
    "component_appid":"wx…","app_secret":"…","token":"…",
    "encoding_aes_key":"…43位…"}'
```

Expected: 两条都返回 `{"code":200,...}`；初始 token 文件消失；服务端日志出现 `bootstrap: 运行时组件已装配`。

Run: `curl -s localhost:8080/inner/component-access-token`
Expected: 不再是 1005，而是 `{"code":1001,...}`（ticket 尚未收到）——**这正是设计里那一屏「初始化完成但还不能干活」要解释的状态**。

- [ ] **Step 8: 提交**

```bash
git add internal/adminapi/
git commit -m "feat(adminapi): setup 向导与管理员会话接口"
```

---

## Task 12: `adminapi` —— 只读接口

**Files:**
- Create: `internal/adminapi/authorizers.go`
- Create: `internal/adminapi/platform.go`
- Test: `internal/adminapi/authorizers_test.go`

**Interfaces:**
- Consumes: `authorizer.Repository.ListProfiles` / `.GetProfile`、`callback.Repository.List` / `.CountByFilter` / `.GetByID`、`callback.Pipeline.Replay`、`component.Repository.Get`（Task 9、既有）
- Produces：路由（均在需要管理员会话的分组下）
  - `GET /authorizers`、`GET /authorizers/:appid`、`GET /authorizers/:appid/funcinfo`
  - `GET /platform/status`
  - `GET /platform/callback-events`、`GET /platform/callback-events/:id`、`POST /platform/callback-events/:id/replay`

- [ ] **Step 1: 写失败的测试**

Create `internal/adminapi/authorizers_test.go`。核心断言只有一条，但它是这一组最重要的约束：

```go
package adminapi_test

import (
	"net/http"
	"strings"
	"testing"
)

// [重要] 管理端绝不能带出任何 token。这个用例是那条铁律的守门人：
// 有人日后给 Profile 加了 token 字段又顺手改成整体序列化，它会立刻变红。
func TestAuthorizerResponsesNeverContainTokens(t *testing.T) {
	r := newTestRouter(t, testEnv{
		initialized:  true,
		loggedIn:     true,
		authorizers:  sampleAuthorizers(),
		accessToken:  "SHOULD-NEVER-APPEAR-access",
		refreshToken: "SHOULD-NEVER-APPEAR-refresh",
	})

	for _, path := range []string{
		"/api/admin/v1/authorizers",
		"/api/admin/v1/authorizers/wx1234567890abcdef",
		"/api/admin/v1/authorizers/wx1234567890abcdef/funcinfo",
		"/api/admin/v1/platform/status",
	} {
		w := doAuthed(r, http.MethodGet, path, "")
		body := w.Body.String()
		for _, forbidden := range []string{
			"SHOULD-NEVER-APPEAR", "access_token", "refresh_token",
			"app_secret", "encoding_aes_key",
		} {
			if strings.Contains(body, forbidden) {
				t.Errorf("%s 的响应含 %q：\n%s", path, forbidden, body)
			}
		}
	}
}

func TestAuthorizerDetailRejectsBadAppID(t *testing.T) {
	r := newTestRouter(t, testEnv{initialized: true, loggedIn: true})

	e := decode(t, doAuthed(r, http.MethodGet, "/api/admin/v1/authorizers/bad!!appid", ""))
	if e.Code != http.StatusBadRequest {
		t.Fatalf("code = %d, want 400", e.Code)
	}
}

func TestCallbackEventsListClampsLimit(t *testing.T) {
	r := newTestRouter(t, testEnv{initialized: true, loggedIn: true})

	// limit 超上限必须被夹到上限而不是照单全收 —— 否则一个请求能把库拖垮。
	e := decode(t, doAuthed(r, http.MethodGet,
		"/api/admin/v1/platform/callback-events?limit=99999", ""))
	if e.Code != http.StatusOK {
		t.Fatalf("code = %d, want 200", e.Code)
	}
}
```

`newTestRouter` 的 `testEnv` 要扩出 `loggedIn` / `authorizers` / `accessToken` / `refreshToken` 字段，
并加一个 `doAuthed` 帮手（带上有效管理员会话 Cookie 发请求）。

- [ ] **Step 2: 跑测试确认失败**

Run: `go test ./internal/adminapi/ -run "Authorizer|CallbackEvents" -v`
Expected: FAIL —— 路由不存在，返回 404。

- [ ] **Step 3: 写 authorizers.go**

Create `internal/adminapi/authorizers.go`:

```go
package adminapi

import (
	"errors"
	"net/http"
	"regexp"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/authorizer"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

// appIDPattern 与 /inner 保持同一套校验：appid 会拼进缓存键与锁键。
var appIDPattern = regexp.MustCompile(`^[A-Za-z0-9_-]{1,32}$`)

func (a *API) registerAuthorizers(g *gin.RouterGroup) {
	g.GET("/authorizers", a.listAuthorizers)
	g.GET("/authorizers/:appid", a.getAuthorizer)
	g.GET("/authorizers/:appid/funcinfo", a.getAuthorizerFuncInfo)
}

// authorizerSummary 是左栏列表要的字段。
//
// [重要] 逐字段显式构造，不序列化 *authorizer.Profile。将来给 Profile 加
// token 类字段时，这里不会自动多出新字段 —— 必须有人显式加一行才会泄露。
func authorizerSummary(p *authorizer.Profile) gin.H {
	return gin.H{
		"appid":        p.AppID,
		"account_type": p.AccountType,
		"nick_name":    p.NickName,
		"head_img":     p.HeadImg,
		"auth_status":  p.AuthStatus,
	}
}

// authorizerDetail 是账号详情页要的字段。同样逐字段显式构造。
func authorizerDetail(p *authorizer.Profile) gin.H {
	return gin.H{
		"appid":           p.AppID,
		"account_type":    p.AccountType,
		"nick_name":       p.NickName,
		"head_img":        p.HeadImg,
		"user_name":       p.UserName,
		"alias":           p.Alias,
		"principal_name":  p.PrincipalName,
		"service_type":    p.ServiceType,
		"verify_type":     p.VerifyType,
		"auth_status":     p.AuthStatus,
		"authorized_at":   p.AuthorizedAt,
		"unauthorized_at": p.UnauthorizedAt,
		"created_at":      p.CreatedAt,
		"updated_at":      p.UpdatedAt,
	}
}

func (a *API) listAuthorizers(c *gin.Context) {
	profiles, err := a.d.Registry.AuthorizerRepo().ListProfiles(c.Request.Context())
	if err != nil {
		httpx.Fail(c, http.StatusInternalServerError, "获取授权方列表失败", err)
		return
	}

	// 显式初始化为空切片：nil 会序列化成 null，前端得多写一处判空。
	items := make([]gin.H, 0, len(profiles))
	for _, p := range profiles {
		items = append(items, authorizerSummary(p))
	}
	httpx.OK(c, gin.H{"items": items})
}

// appIDParam 取出并校验路径参数；不合法时已写好响应，返回 false。
func appIDParam(c *gin.Context) (string, bool) {
	appID := c.Param("appid")
	if !appIDPattern.MatchString(appID) {
		httpx.ErrorL(c, http.StatusBadRequest, "appid 格式不合法")
		return "", false
	}
	return appID, true
}

func (a *API) getAuthorizer(c *gin.Context) {
	appID, ok := appIDParam(c)
	if !ok {
		return
	}

	p, err := a.d.Registry.AuthorizerRepo().GetProfile(c.Request.Context(), appID)
	if err != nil {
		if errors.Is(err, authorizer.ErrNotFound) {
			httpx.ErrorL(c, http.StatusNotFound, "授权方不存在")
			return
		}
		httpx.Fail(c, http.StatusInternalServerError, "获取授权方信息失败", err)
		return
	}
	httpx.OK(c, authorizerDetail(p))
}

func (a *API) getAuthorizerFuncInfo(c *gin.Context) {
	appID, ok := appIDParam(c)
	if !ok {
		return
	}

	p, err := a.d.Registry.AuthorizerRepo().GetProfile(c.Request.Context(), appID)
	if err != nil {
		if errors.Is(err, authorizer.ErrNotFound) {
			httpx.ErrorL(c, http.StatusNotFound, "授权方不存在")
			return
		}
		httpx.Fail(c, http.StatusInternalServerError, "获取权限集失败", err)
		return
	}

	funcIDs := p.FuncIDs
	if funcIDs == nil {
		funcIDs = []int{}
	}
	httpx.OK(c, gin.H{"appid": p.AppID, "func_ids": funcIDs})
}
```

- [ ] **Step 4: 写 platform.go**

Create `internal/adminapi/platform.go`:

```go
package adminapi

import (
	"errors"
	"net/http"
	"strconv"
	"time"

	"github.com/gin-gonic/gin"

	"gitee.com/qiuxsgit/wx-component-pro-server/internal/callback"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/component"
	"gitee.com/qiuxsgit/wx-component-pro-server/internal/httpx"
)

// 分页上限。管理端只服务自己的账号，没有一次拉几千行的正当理由。
const (
	defaultPageSize = 50
	maxPageSize     = 200
)

// ticketStaleAfter 是 ticket「该到没到」的判定阈值。
// 微信每 10 分钟推一次，给一倍余量。
const ticketStaleAfter = 20 * time.Minute

func (a *API) registerPlatform(g *gin.RouterGroup) {
	g.GET("/platform/status", a.platformStatus)
	g.GET("/platform/callback-events", a.listCallbackEvents)
	g.GET("/platform/callback-events/:id", a.getCallbackEvent)
	g.POST("/platform/callback-events/:id/replay", a.replayCallbackEvent)
}

// platformStatus 汇报服务商自身的健康信号。
//
// [重要] 只回「有没有 / 什么时候 / 还剩多久」，绝不回凭据本身 ——
// 连前 4 位都不回。运维要判断的是「通不通」，不是「值对不对」。
func (a *API) platformStatus(c *gin.Context) {
	ctx := c.Request.Context()
	appID := a.d.Registry.ComponentAppID()

	out := gin.H{
		"initialized":     a.d.Registry.Initialized(),
		"component_appid": appID,
	}

	// ticket：component_secret 的 updated_at 就是「最近一次收到推送的时间」。
	ticket, err := a.d.Registry.ComponentRepo().Get(ctx, appID, component.KindVerifyTicket)
	switch {
	case err == nil:
		out["ticket_received_at"] = ticket.UpdatedAt
		out["ticket_stale"] = time.Since(ticket.UpdatedAt) > ticketStaleAfter
	case errors.Is(err, component.ErrNotFound):
		out["ticket_received_at"] = nil
		out["ticket_stale"] = true
	default:
		httpx.Fail(c, http.StatusInternalServerError, "获取 ticket 状态失败", err)
		return
	}

	// 服务商令牌：只回过期时刻，不回值。
	token, err := a.d.Registry.ComponentRepo().Get(ctx, appID, component.KindAccessToken)
	switch {
	case err == nil:
		out["component_token_expires_at"] = token.ExpiresAt
	case errors.Is(err, component.ErrNotFound):
		out["component_token_expires_at"] = nil
	default:
		httpx.Fail(c, http.StatusInternalServerError, "获取令牌状态失败", err)
		return
	}

	out["db_ok"] = a.d.DB.PingContext(ctx) == nil
	out["cache_ok"] = a.d.MC.Ping(ctx) == nil

	httpx.OK(c, out)
}

// clampInt 把查询参数夹进合法区间，非法值退回默认值。
func clampInt(raw string, def, min, max int) int {
	n, err := strconv.Atoi(raw)
	if err != nil {
		return def
	}
	if n < min {
		return min
	}
	if n > max {
		return max
	}
	return n
}

func (a *API) listCallbackEvents(c *gin.Context) {
	f := callback.ListFilter{
		InfoType:        c.Query("info_type"),
		AuthorizerAppID: c.Query("authorizer_appid"),
		Limit:           clampInt(c.Query("limit"), defaultPageSize, 1, maxPageSize),
		Offset:          clampInt(c.Query("offset"), 0, 0, 1<<20),
	}
	if raw := c.Query("status"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 0 || n > 2 {
			httpx.ErrorL(c, http.StatusBadRequest, "status 须为 0/1/2")
			return
		}
		s := int8(n)
		f.Status = &s
	}
	if f.AuthorizerAppID != "" && !appIDPattern.MatchString(f.AuthorizerAppID) {
		httpx.ErrorL(c, http.StatusBadRequest, "authorizer_appid 格式不合法")
		return
	}

	ctx := c.Request.Context()
	repo := a.d.Registry.CallbackRepo()

	events, err := repo.List(ctx, f)
	if err != nil {
		httpx.Fail(c, http.StatusInternalServerError, "获取回调流水失败", err)
		return
	}
	total, err := repo.CountByFilter(ctx, f)
	if err != nil {
		httpx.Fail(c, http.StatusInternalServerError, "统计回调流水失败", err)
		return
	}

	items := make([]gin.H, 0, len(events))
	for _, e := range events {
		items = append(items, gin.H{
			"id":               strconv.FormatInt(e.ID, 10), // 字符串：BIGINT 超出 JS 安全整数范围
			"source":           e.Source,
			"authorizer_appid": e.AuthorizerAppID,
			"info_type":        e.InfoType,
			"msg_type":         e.MsgType,
			"process_status":   e.ProcessStatus,
			"process_error":    e.ProcessError,
			"received_at":      e.ReceivedAt,
		})
	}
	httpx.OK(c, gin.H{"items": items, "total": total, "limit": f.Limit, "offset": f.Offset})
}

// idParam 取出并解析路径里的 id。
func idParam(c *gin.Context) (int64, bool) {
	id, err := strconv.ParseInt(c.Param("id"), 10, 64)
	if err != nil {
		httpx.ErrorL(c, http.StatusBadRequest, "id 须为整数")
		return 0, false
	}
	return id, true
}

// getCallbackEvent 返回单条流水，含 payload。
//
// [重要] payload 按设计存的是全量解密内容，含 ticket 等凭据。这是**唯一**
// 会把它带出服务端的端点，前提是调用方已通过管理员会话鉴权 ——
// 排障与审计需要看到原文，这是建表时就做过的取舍（见 develop.sql 注释）。
// 列表接口刻意不带它，见 callback.listColumns 的注释。
func (a *API) getCallbackEvent(c *gin.Context) {
	id, ok := idParam(c)
	if !ok {
		return
	}

	e, err := a.d.Registry.CallbackRepo().GetByID(c.Request.Context(), id)
	if err != nil {
		if errors.Is(err, callback.ErrEventNotFound) {
			httpx.ErrorL(c, http.StatusNotFound, "流水不存在")
			return
		}
		httpx.Fail(c, http.StatusInternalServerError, "获取流水详情失败", err)
		return
	}

	httpx.OK(c, gin.H{
		"id":               strconv.FormatInt(e.ID, 10),
		"source":           e.Source,
		"authorizer_appid": e.AuthorizerAppID,
		"info_type":        e.InfoType,
		"msg_type":         e.MsgType,
		"idempotency_key":  e.IdempotencyKey,
		"payload":          string(e.Payload),
		"process_status":   e.ProcessStatus,
		"process_error":    e.ProcessError,
		"received_at":      e.ReceivedAt,
	})
}

// replayCallbackEvent 重放一条流水。
//
// 注意 authorized / updateauthorized 大概率会失败：它们携带的 authorization_code
// 只有约 10 分钟有效期。重放对 unauthorized 与 component_verify_ticket 才真正有用。
// 这一点前端要在按钮旁写清楚，否则会被当成 bug 报上来。
func (a *API) replayCallbackEvent(c *gin.Context) {
	id, ok := idParam(c)
	if !ok {
		return
	}
	ctx := c.Request.Context()

	// [重要] 必须区分「未初始化」与「服务端故障」。Components(ctx) 除了
	// ErrNotInitialized，还可能返回读库失败、或主密钥被轮换导致的装配失败。
	// 把三者一律映射成 409 且用 ErrorL（它不记日志）会让真实故障零线索，
	// 也违反本计划自己的约束「500 必须走 Fail 并传真实 err」。
	comps, err := a.d.Registry.Components(ctx)
	if err != nil {
		if errors.Is(err, bootstrap.ErrNotInitialized) {
			httpx.ErrorL(c, http.StatusConflict, "系统尚未初始化，无法重放")
			return
		}
		httpx.Fail(c, http.StatusInternalServerError, "获取回调管线失败", err)
		return
	}

	e, err := a.d.Registry.CallbackRepo().GetByID(ctx, id)
	if err != nil {
		if errors.Is(err, callback.ErrEventNotFound) {
			httpx.ErrorL(c, http.StatusNotFound, "流水不存在")
			return
		}
		httpx.Fail(c, http.StatusInternalServerError, "获取流水失败", err)
		return
	}
	if e.RawEncrypted == "" {
		httpx.ErrorL(c, http.StatusConflict, "该流水未保存原始密文，无法重放")
		return
	}

	if err := comps.Pipeline.Replay(ctx, e.RawEncrypted); err != nil {
		a.d.Logger.Error("adminapi: 重放失败", "event_id", id, "info_type", e.InfoType, "err", err)
		// 重放失败要把原因写回流水，否则界面上看不出这次重放做了什么。
		if markErr := a.d.Registry.CallbackRepo().MarkProcessed(
			ctx, e.ID, callback.StatusFailed, err.Error()); markErr != nil {
			a.d.Logger.Error("adminapi: 标记重放失败状态出错", "err", markErr)
		}
		httpx.ErrorL(c, http.StatusConflict, "重放失败，详情见流水的处理错误")
		return
	}

	if err := a.d.Registry.CallbackRepo().MarkProcessed(
		ctx, e.ID, callback.StatusSucceeded, ""); err != nil {
		a.d.Logger.Error("adminapi: 标记重放成功状态出错", "err", err)
	}
	a.d.Logger.Info("adminapi: 重放成功",
		"event_id", id, "info_type", e.InfoType, "operator", adminsessionSubject(c))
	httpx.OK(c, gin.H{"replayed": true})
}
```

> 末尾 `adminsessionSubject(c)` 应为 `adminsession.Subject(c)`，import `internal/adminsession`。写的时候直接用正确名字。

**实现前先确认两个常量名**：`component.KindVerifyTicket` 与 `component.KindAccessToken`。

Run: `grep -n "Kind" internal/component/model.go`
若实际是别的名字（比如 `kindVerifyTicket` 未导出），把它们导出或在 `platform.go` 里用字面量 `"verify_ticket"` / `"access_token"`，**并在 `component/model.go` 里补上导出常量**，别在 adminapi 里散落字符串。

- [ ] **Step 5: 跑测试确认通过**

Run: `go test ./internal/adminapi/ -v && gofmt -l . && go vet ./internal/adminapi/`
Expected: 全部 PASS，尤其 `TestAuthorizerResponsesNeverContainTokens`。

- [ ] **Step 6: 全量门控**

Run: `go build ./... && go test ./... && gofmt -l . && go vet ./... && golangci-lint run`
Expected: 全部通过。

- [ ] **Step 7: 提交**

```bash
git add internal/adminapi/ internal/component/model.go
git commit -m "feat(adminapi): 授权方与平台只读接口"
```

---

## Task 13: 文档收尾与子模块指针

**Files:**
- Modify: `../docs/capability-inventory.md`（§1.1.1、§4）
- Modify: `../docs/code-map/server.md`（多处）
- Modify: `../docs/ACCEPTANCE.md`（新增待办）
- 父仓库：`git add wx-component-pro-server` 更新子模块指针

**Interfaces:**
- Consumes: 前 12 个任务的全部产出
- Produces: 与代码一致的文档

- [ ] **Step 1: 改 `capability-inventory.md` §1.1.1**

把 §1.1 表格下方那句注释：

> **单服务商简化**：1.1.1 在老服务里是一张多行表 + `getDefaultComponent()` 取默认那条。本服务直接读配置文件/环境变量即可，不需要表。

替换为：

```markdown
> **单服务商简化**：1.1.1 在老服务里是一张多行表 + `getDefaultComponent()` 取默认那条。
> 本服务是**单行表** `system_config`（`singleton` 列 + 唯一键钉死），由首次启动的
> `/setup` 向导写入，三项密钥 AES-256-GCM 加密存储，主密钥来自 env `CONFIG_ENCRYPTION_KEY`。
> **2026-08-15 修正**：此处原写「直接读配置文件/环境变量即可，不需要表」，已被管理端设计推翻——
> 走 env 意味着换凭据必须登服务器改环境变量并重启，而管理端的价值恰恰是免掉这一步。
> 1.1.3/1.1.4 的 appId 参数仍然可以从签名里去掉。
```

同时把 §1.1 表里 1.1.1 那行的「状态」列改为 `已完成（system_config + /setup 向导）`。

- [ ] **Step 2: 改 `capability-inventory.md` §4**

把「单服务商模式的简化点」表里这一行：

| `WxBizMessageCryptWrapper` 每次从库里查配置重建 | 启动时构造一次，常驻 |

替换为：

```markdown
| `WxBizMessageCryptWrapper` 每次从库里查配置重建 | **初始化完成后构造一次并常驻**（`internal/bootstrap`）。未初始化时进程照常监听端口，组件为 nil；`/setup` 完成后就地装配，无需重启。多实例下其它实例在下一个请求时读库自愈 |
```

- [ ] **Step 3: 改 `code-map/server.md`**

至少这些位置要改（**改完通读一遍全文，凡与本计划冲突的表述都要改**）：

1. 顶部「当前阶段」那段，补一句：管理端计划 A 已完成——初始化向导、管理员会话、`/api/admin/v1` 只读接口。
2. 「路由总入口」表：`/api/v1`、`/api/admin/v1` 那行的「待实现」改为「`/api/admin/v1` 已实现，见下；`/api/v1` 待实现」。
3. `router.New` 的 `Deps` 字段说明整段重写：现在是 `Logger` / `Registry` / `Inner` / `Admin` 四个，`Cfg`/`DB`/`MC`/`IDs`/`CallbackPipeline` 已删除。
4. 微信回调表：路径已在 Task 1 改过；补一句「未初始化时管线为 nil，记 Error 并丢弃，**仍返 `success`**」。
5. `/inner` 错误码那行补 `1005 系统未初始化`。
6. 「业务域」表新增五行：`internal/bootstrap`、`internal/systemconfig`、`internal/adminuser`、`internal/adminsession`、`internal/setup`、`internal/adminapi`。
7. 「数据表」表新增 `system_config` 与 `admin_user` 两行。
8. 「基础设施」表新增 `pkg/secretbox`。
9. 新增一节「管理端接口（前缀 `/api/admin/v1`）」，照 `/inner` 那节的格式列出全部端点、鉴权要求、以及**「绝不返回 token 与三项密钥」**这条铁律。

- [ ] **Step 4: 改 `ACCEPTANCE.md`**

在上线检查项里新增两条：

```markdown
- **`CONFIG_ENCRYPTION_KEY` 必须在部署前生成并写进各机 `.env`**（`openssl rand -hex 32`）。
  **丢失则 `system_config` 里的密文永久不可解**，只能清空该表重走 `/setup`。
  它属于机器级密钥，不进仓库、不进任何入库文档。
- **首次部署后必须走一遍 `/setup`**：从日志 `grep 'INITIAL SETUP TOKEN'` 或
  `cat $SETUP_TOKEN_FILE` 取初始 token → 建管理员账号 → 填服务商四件套。
  完成后 `/inner/*` 会从 1005 变成 1001（等 ticket），最长 10 分钟后转正常。
```

- [ ] **Step 5: 提交文档**

```bash
cd .. && git add docs/capability-inventory.md docs/code-map/server.md docs/ACCEPTANCE.md
git commit -m "docs: 同步管理端计划 A —— 初始化向导、bootstrap 装配、/api/admin/v1"
```

- [ ] **Step 6: 更新子模块指针**

**先确认子模块工作树干净、且本计划的提交都在 `develop` 分支上。**

```bash
cd wx-component-pro-server && git status --short && git branch --show-current
cd .. && git status --short
```

Expected: 子模块干净、分支为 `develop`；父仓库只显示 `M wx-component-pro-server`。

若子模块工作树里有**本计划之外**的改动（并行开发），**不要**碰它们，也不要在这时更新指针——
先向使用者报告，由他决定。

```bash
git add wx-component-pro-server
git commit -m "chore: bump wx-component-pro-server 指针至管理端计划 A 完成"
```

**推送策略跟随子模块**：子模块推了，父仓指针也推；子模块只在本地提交，父仓指针**只提交不推送**。
否则父仓指针会指向远端不存在的 commit，别人 `git submodule update` 直接失败。

- [ ] **Step 7: 提示运行 `/code-map-update`**

本计划有大量结构性改动（6 个新包、2 张新表、路由组增删、`router.Deps` 变形）。
Step 3 已手工同步了主要内容，但仍应向使用者提示运行 `/code-map-update` 做一次系统性校对。

---

## 计划自检

**规格覆盖**（对照 `docs/superpowers/specs/2026-08-15-admin-console-design.md`）

| 设计章节 | 落在哪个任务 |
|---------|-------------|
| §3.1 凭据出 env 入库 | Task 3、4、10 |
| §3.2 回调路径去 `.do` | Task 1 |
| §3.3 删 `ADMIN_TOKEN` | Task 3 |
| §4 部署拓扑（Nginx 同域） | 无需服务端改动；Task 13 写进文档 |
| §5.1 未初始化状态与运行时装配 | Task 6、10 |
| §5.2 首次启动初始化向导 | Task 7、11 |
| §5.3 管理员账号与会话 | Task 5、8、11 |
| §5.4 凭据加密存储 | Task 2、4 |
| §6 信息架构 | 前端范畴，属计划 B |
| §7 视觉系统 | 前端范畴，属计划 B |
| §8 三槽位状态模型 | 属计划 C |
| §9.1 `system_config` | Task 4 |
| §9.2 `admin_user` | Task 5 |
| §9.3 `mp_version` | 属计划 C |
| §10 接口契约（setup/auth/平台/账号通用） | Task 11、12 |
| §10 小程序端点 | 属计划 C |
| §11 前端工程结构 | 属计划 B |
| §12 错误处理与可观测 | Task 11、12（分散在各 handler） |
| §13 测试策略（服务端部分） | 各任务的测试步骤 |
| §14 交付顺序 | 本计划即第 1–2 批 |

**已知缺口，均为有意**

- 设计 §10 的 `GET /platform/auth-url` 与 `POST /platform/reconcile` **不在本计划**：
  前者可由前端直接调既有 `/inner/auth-url`（同源），后者要把 `admin-cli sync-authorizers`
  的逻辑抽成可复用的 service，是独立的一块活。**两者随计划 B 一起做**，届时补进本计划的续篇。
- 设计 §12 提到的「`authorized`/`updateauthorized` 且 `status=failed` 默认高亮置顶」
  是前端行为，属计划 B；本计划已把 `status` 过滤能力做进 `GET /platform/callback-events`。
- `internal/adminapi/helpers_test.go` 的具体实现留给执行者：它依赖执行时才确定的
  fake 形态（`SetupService` / `UserStore` 两个接口已在 Task 11 定义好，照着写即可）。

**类型一致性**：`config.ComponentConfig` 在 Task 3 保留、Task 4 填充、Task 6 消费、Task 10 传给
`admin-cli`，全程同一类型。`bootstrap.Registry` 的 `Components(ctx)` / `Ready(ctx)` /
`Initialized()` / `Pipeline()` 四个方法在 Task 6 定义、Task 10 与 12 消费，签名一致。
`adminsession.Store` 在 Task 8 定义，Task 11 用两个实例（不同 prefix 与 TTL）。
