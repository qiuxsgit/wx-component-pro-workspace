# 参与贡献

感谢你愿意改进 wx-component-pro。提 Issue、改文档、修 bug、加功能都欢迎。安全问题请按 [`SECURITY.md`](SECURITY.md) 私下报告，不要发公开 Issue。参与社区请遵守 [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md)。

## 开发环境

| 工具 | 版本 | 用于 |
|------|------|------|
| Go | 1.25.7 | 服务端 |
| golangci-lint | — | 服务端质量门控 |
| Node.js | 20，`wx-component-pro-admin/.nvmrc` 固定为 20.19.4 | 管理端 |
| Node.js | 24，`wx-component-pro-public/.nvmrc` 固定为 24.22.1（Astro 6 要求 22.12+） | 公开站 |
| MySQL 8.0、Redis | — | 服务端本地开发 |
| Docker（含 Compose） | — | 根目录的一键体验环境 |

管理端和公开站的 Node 版本不同，进入目录后先 `nvm use`。

各仓的本地启动方式：

```bash
# 服务端：复制配置，至少填 CONFIG_ENCRYPTION_KEY 与 DB_*；本地可以把 LOG_FILE 留空，日志写 stdout
cd wx-component-pro-server
cp .env.example .env
go run ./cmd/server

# 管理端：http://localhost:5173，/api 代理到 127.0.0.1:8080
cd wx-component-pro-admin
nvm use && npm install && npm run dev

# 公开站：http://localhost:4321
cd wx-component-pro-public
nvm use && npm install && npm run dev
```

服务端的 `.env.example` 里 `LOG_FILE` 与 `SETUP_TOKEN_FILE` 写的是生产路径，本地开发时改成本机可写的路径或留空。建表方法见 [`docs/deployment.md`](docs/deployment.md) 第 2 节。

## 克隆与子模块

工作区的[八个子项目](README.md#仓库结构)均为独立的 Git 子模块。`.gitmodules` 跟踪各仓的发布基线 `master`。

```bash
git clone --recursive https://gitee.com/qiuxsgit/wx-component-pro-workspace.git
cd wx-component-pro-workspace
git config submodule.recurse true
```

按父仓记录的版本初始化子模块用 `git submodule update --init`。日常开发进入目标子仓，切换到已有的 `develop` 分支并用 `git pull` 同步。`git submodule update --remote --merge` 使用 `.gitmodules` 中的发布基线。

**提交与推送要进对应的子模块目录操作。** 改哪个子项目，就向哪个子项目的仓库提 PR。

## 分支模型

- 日常开发和功能 PR 使用对应仓库的 `develop`，正式发布基线为 `master`。
- 公众号服务端、管理前端和微信内 H5 目前仅有文档，职责和开发规范见各自的 `README.md` 和 `CLAUDE.md`。
- 公共 Go 库独立维护，模块状态与检查命令见[公共库说明](wx-component-pro-common/README.md)。
- Gitee 是主仓库，GitHub 是镜像。

## 提交信息

用前缀说明改动类型，中英文都可以：

| 前缀 | 用于 |
|------|------|
| `feat:` | 新功能 |
| `fix:` | 修复 bug |
| `docs:` | 只改文档 |
| `refactor:` | 不改行为的重构 |
| `test:` | 只改测试 |
| `chore:` | 构建、脚本、依赖、杂项 |

可以带范围，例如 `fix(docker): /inner 与 /ops 显式 404`。一个提交只做一件事，提交信息写清楚改了什么、为什么改。

## 质量门控

提交前在改动的仓库里跑完对应的检查，全部通过才算完成：

server `gofmt -l .`（无输出）+ `go vet ./...` + `golangci-lint run`（另跑 `go test ./...`）；admin `npm run typecheck && npm run lint && npm run test && npm run build`；public `npm run typecheck && npm run lint && npm run build`。

```bash
# wx-component-pro-server
gofmt -l .            # 必须没有输出
go vet ./...
golangci-lint run
go test ./...

# wx-component-pro-admin
npm run typecheck && npm run lint && npm run test && npm run build

# wx-component-pro-public
npm run typecheck && npm run lint && npm run build
```

仓库没有配置 CI，这些检查要在本地完成。

## 数据库变更

规则来自 `wx-component-pro-server/.claude/rules/coding/database.md`：

- 新的 DDL **只追加到** `sqls/develop/develop.sql`。`sqls/release/` 与 `sqls/full/` 由归档流程生成，不要手改。
- 所有表的主键是 `BIGINT NOT NULL`（有符号，不要 `UNSIGNED`），由 Redis 取号后再 INSERT。DDL 里**不要写 `AUTO_INCREMENT`**。
- **不要声明外键**（`FOREIGN KEY` / `REFERENCES`），参照完整性由应用层保证，按需建索引。
- 表用 `ENGINE=InnoDB`、`utf8mb4`、`utf8mb4_unicode_ci`。按时间排序用 `created_at` 之类的时间列，不要 `ORDER BY id`。
- 不用 `INSERT ... ON DUPLICATE KEY UPDATE` 与 `REPLACE INTO`，写入走「先查后写」。
- 给已有表加列必须带 `DEFAULT`，存量数据在同一个 SQL 文件里用 `UPDATE ... WHERE ...` 补齐。

## `/inner` 接口的兼容要求

下游业务服务一旦接入，对外接口的改动默认必须向后兼容：

- 可以：加字段、加可选参数、加新接口、放宽校验。老的调用方忽略即可。
- 不可以：删字段、改字段语义、改返回结构、改路径、收紧请求校验。
- `/inner/*` 的 `{code:0, msg, data}` 信封与 1001–1005 错误码是固定契约，不要和管理端的 `code:200` 信封统一。

事件下推的请求头与签名算法（`internal/dispatch/forwarder.go`）同样是对下游的契约，改动要按同样的标准对待。

## 子模块指针

在子模块里提交之后，父仓库会出现 `M <子模块>` 的指针变更，需要在父仓库再提交一次：

1. 回到工作区根目录，`git add <子模块目录>`。同一改动如果还改了父仓的文档，放进同一个提交。
2. 提交信息用 `chore:` 前缀并写明子模块推进到了什么，例如 `chore: bump wx-component-pro-server 指针至 事件下推`。
3. 推送跟随子模块：子模块推送了，父仓指针才推送。指针指向远端不存在的提交时，别人执行 `git submodule update` 会直接失败。

向父仓提 PR 时，如果它依赖子模块的新提交，先等子模块的 PR 合并，再更新指针。

## 代码导航与设计文档

- 改代码前先看 [`docs/code-map/`](docs/code-map/)，它列出接口、业务域与对应文件。新增、删除、重命名接口或业务域这类结构性改动，请同步更新代码地图。
- 能力范围与实施顺序见 [`docs/capability-inventory.md`](docs/capability-inventory.md)，较大的改动先在 Issue 里讨论，再对照 [`docs/superpowers/specs/`](docs/superpowers/specs/) 里的设计文档动手。

## 关于 `CLAUDE.md` 与 `.claude/`

各仓库里的 `CLAUDE.md` 与 `.claude/` 目录是给 AI 编码助手读的规则，工作区根目录的 `AGENTS.md` 是 `CLAUDE.md` 的链接。它们记录的分层约定、编码规范、凭据安全要求同样适用于人类贡献者，可以当作编码规范阅读。服务端的细则在 `wx-component-pro-server/.claude/rules/`：`coding/go.md`、`coding/database.md`、`coding/config.md`。

根目录的 `.mcp.json.example` 是 MCP 配置示例；需要时复制为 `.mcp.json` 并改成你自己的 MCP 服务，可选（`.mcp.json` 已被 git 忽略）。
