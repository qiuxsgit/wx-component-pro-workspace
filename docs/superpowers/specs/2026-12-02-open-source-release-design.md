# 开源发布准备 设计

日期：2026-12-02

## 目标

把工作区与三个子仓库（public / server / admin）作为开源项目发布：

- 写出面向外部使用者的完整文档（README、部署、微信平台配置、下游接入）与社区文件（贡献指南、PR/Issue 模板等）。
- 提供容器化的一键体验环境。
- 从**当前文件与全部 git 历史**中移除个人与生产环境信息。

## 已定决策

| 项 | 决定 |
|----|------|
| 发布方式 | 原仓库上用 `git filter-repo` 重写历史后强推，保留逐个提交；不删库重建 |
| 托管 | Gitee 为主仓，GitHub 做镜像（Gitee「仓库镜像管理」推送）；Go module 路径不变 |
| Jenkinsfile | 从仓库与历史中删除；三个 Jenkins job 改为「Pipeline script」内联脚本，由实施者通过 Jenkins API 修改 |
| AI 协作文件 | CLAUDE.md、`.claude/`、`.agents/`、`docs/superpowers`、`docs/code-map` 保留并脱敏；`.mcp.json` 从历史删除并加入 `.gitignore`，本地文件保留 |
| 语言 | 中文为主；四个仓库各加一份 `README.en.md`，其余文档只写中文 |
| 容器化 | 三个子仓库各一个 Dockerfile，工作区根目录一个 compose 起全套；不推镜像仓库、不写 k8s 清单 |
| 完整 SQL | 每个归档版本额外生成 `sqls/full/v<版本>.sql`，由「上一版完整脚本 + 本版增量」拼接而成 |
| 提交作者邮箱 | 保留不改 |

## 1. 脱敏

### 1.1 需要处理的信息类别

| 类别 | 处理 |
|------|------|
| 管理端与公开站的真实域名（临时域名与正式域名） | 换成 `wxcp.example.com` / `www.example.com` |
| 带品牌名的默认库名 | 换成 `wxcp`（含 `config.go` 默认值、测试、`.env.example`、文档） |
| 部署机主机名 | 服务端换成 `web1` / `web2`，Nginx 机换成 `nginx1` |
| 内网网段与具体内网 IP | 换成 `10.0.0.0/8` 这类示例值 |
| `server.sh` 中写死的发布摘流量配置（备用地址、防火墙脚本路径） | 改成可选配置，默认关闭 |
| 配置中心（应用名、凭据 ID、拉取命令、部署版本变量） | 文档改成通用说法「由你的发布流程把 `.env` 放到部署目录」；变量改名为 `wxc_config_version`，标记文件改名为 `.deployed-config-version` |
| 其他个人项目名、全局 Nginx 应用名、个人 k8s 集群名 | 删除 |
| 本机绝对路径（如技能文件里的工作区路径） | 改成相对路径 |
| `.mcp.json`（个人 MCP 服务地址） | 从历史删除 |
| `Jenkinsfile` ×3 | 从历史删除 |

**保留**：Gitee 仓库地址与 Go module 路径、`/web/deploy/...` 部署目录、ICP 备案相关的通用说明、提交作者信息。

### 1.2 替换表与敏感词表

具体字符串只放在仓库外：`~/codes/wx-component-pro-backup-2026-12-02/` 下的
`replacements.txt`（filter-repo `--replace-text` 格式）与 `sensitive-patterns.txt`（验证用 grep 模式）。
本 spec 本身不出现任何真实值，避免它在重写后变得前后矛盾。

### 1.3 私有信息的去处

真实域名、部署机、配置中心与 Jenkins job 信息写进 Claude 项目记忆；父仓 CLAUDE.md 的部署章节改成通用写法。

## 2. 文档

### 2.1 工作区（父仓库）

- `README.md` / `README.en.md`：项目定位（只做服务商通道）、已完成能力清单（取自 `capability-inventory.md`）、
  ASCII 架构图（微信 → `/wx`，下游 → `/inner`，管理端 → `/api/admin/v1`，定时任务 → `/ops`）、
  子仓库说明与 `git clone --recursive`、5 分钟快速上手、文档索引、贡献方式、GPLv3。
- `docs/deployment.md`：生产部署。二进制 + `server.sh` + Nginx 与容器两条路线；HTTPS 要求、
  `CONFIG_ENCRYPTION_KEY` 保管、建库（新装用 `sqls/full/`，升级用 `sqls/release/` 增量）。
- `docs/wechat-platform-setup.md`：微信开放平台创建第三方平台时各字段怎么填（授权事件接收 URL、
  消息与事件接收 URL、授权发起页域名、IP 白名单），以及 `/setup` 页怎么填。
- `docs/integration.md`：下游业务服务接入。`/inner` 接口契约、事件下推格式、被动回复，
  由 `capability-inventory.md` 第 3 节整理成对外版本。
- `CONTRIBUTING.md`：开发环境、分支与提交规范、各仓质量门控、子模块指针提交规则。
- `SECURITY.md`：私下报告漏洞的渠道。
- `CODE_OF_CONDUCT.md`：Contributor Covenant 中文版。

### 2.2 三个子仓库

- `README.md` / `README.en.md`
  - server：接口分组与三类信封、配置项速查（细节指向 `.env.example`）、建库与 DDL、`admin-cli` 子命令、构建运行、容器镜像。
  - admin：本地开发、Safari 与 `Secure` Cookie、同源部署与 Nginx 片段。改写现有 README，去掉 Jenkins 与真实主机。
  - public：本地开发、`site.ts` 品牌与备案配置。改写现有 README，去掉 Jenkins 与真实主机。
- `CONTRIBUTING.md`：一行，指向工作区那份。

### 2.3 PR / Issue 模板（四个仓库各两套，内容一致）

- `.gitee/`：`PULL_REQUEST_TEMPLATE.zh-CN.md`；`ISSUE_TEMPLATE/` 下 bug 报告与功能建议两种。替换现有的单文件模板。
- `.github/`：`PULL_REQUEST_TEMPLATE.md`；`ISSUE_TEMPLATE/` 下 `bug_report.yml`、`feature_request.yml`、
  `config.yml`（安全问题引导到 SECURITY）。
- PR 模板的核对清单按仓库列出各自的质量门控命令。

### 2.4 不做

CHANGELOG（单分支、不打 tag）、GitHub Actions（主仓在 Gitee）。

## 3. 容器化

### 3.1 Dockerfile（各子仓一个，配 `.dockerignore`）

| 仓库 | 构建阶段 | 运行阶段 | 要点 |
|------|----------|----------|------|
| server | `golang:1.25` 编出 `server` 与 `admin-cli` | `alpine`，非 root | 日志走 stdout（`LOG_FILE` 留空）；`SETUP_TOKEN_FILE=/app/data/initial-setup-token`，`/app/data` 为数据卷；`HEALTHCHECK` 探 `/health` |
| admin | `node:20` `npm run build` | `nginx:alpine` | SPA 回落 `index.html`；`/api/admin/v1` 与 `/wx` 反代到 `API_UPSTREAM`（nginx 模板 envsubst）；**不反代 `/inner`**，`/ops` 默认不反代 |
| public | `node:24` 构建 | `nginx:alpine` | 多页站，未知路径回 `404.html` |

### 3.2 工作区 `docker-compose.yml`

- 服务：`mysql:8.0`、`redis:7`、`server`、`admin`（`localhost:8081`）、`public`（`localhost:8082`）。
  下游服务在容器网络里直连 `server:8080`。
- 建库：一个初始化脚本挂进 `/docker-entrypoint-initdb.d`，执行 `sqls/full/` 下版本号最大的完整脚本，再执行 `sqls/develop/develop.sql`。
  只在首次建库时生效；升级流程见 `deployment.md`。
- 工作区根放 `.env.example`；`CONFIG_ENCRYPTION_KEY` 用 `${...:?}`，缺失时 compose 报错并提示 `openssl rand -hex 32`。
- 快速上手：`cp .env.example .env` 填密钥 → `docker compose up -d --build` →
  `docker compose exec server cat /app/data/initial-setup-token` → 打开 `http://localhost:8081/setup`。
- README 注明：会话 Cookie 带 `Secure`，本地用 Chrome / Firefox 访问 localhost；生产必须在前面加 HTTPS。

### 3.3 验证

实跑 `docker compose up`：`/health` 正常、9 张表齐全（`v0.0.10` 8 张 + `develop.sql` 1 张审计表）、
`/setup` 页能打开；结束后 `docker compose down -v`。

## 4. 完整 SQL

- 新目录 `sqls/full/`。`full/v<版本>.sql` = `full/v<上一版>.sql` 正文 + `release/v<版本>.sql` 正文，带说明来源的文件头。
  在空库上执行一次即得该版本的完整 schema。
- 基线：`full/v0.0.10.sql` 内容等同 `release/v0.0.10.sql`。
- `/sql-archive` 技能与 `archive-sql.sh` 同步更新：归档时一并生成完整版，`git add` 范围仍只限 `sqls/`。
- 新装用 `full/`，存量库升级用 `release/` 增量，写进 `deployment.md` 与 server README。

## 5. 执行顺序

1. **备份**：四个仓库各 `git clone --mirror` 到 `~/codes/wx-component-pro-backup-2026-12-02/`。
2. **Jenkins**：通过 API 导出三个 job 的 `config.xml` 存进备份目录；改为 Pipeline script，
   内容取对应 Jenkinsfile，部署版本变量同步改用 `wxc_config_version`；
   用声明式流水线校验接口检查语法。**不触发构建**，首次构建由用户执行。拿不到 Jenkins 地址或凭据时询问用户。
3. **普通提交**：各子仓完成脱敏、文档、模板、Dockerfile、完整 SQL 并提交，跑过各自质量门控；
   compose 实跑通过；父仓提交文档与子模块指针。此时四个仓库 HEAD 已干净。
4. **重写历史**：`brew install git-filter-repo`。先三个子仓（`--replace-text` + 删除 `Jenkinsfile`、`.mcp.json`），
   保存 commit-map；再父仓（同样处理 + commit-callback 按子仓 commit-map 改写子模块指针）。
5. **验证**：
   - 每个仓库 `git log -p --all` 按敏感词表 grep，零命中。
   - 子仓重写前后 HEAD 的 `git diff` 为空（证明替换表没有误改代码）。
   - 父仓前后只有子模块指针不同。
6. **推送（先停下来经用户确认）**：加回 origin，强推四个仓库 master，删除远端三个停滞的 `develop` 分支。
7. **用户网页操作**：Gitee 仓库设为公开；GitHub 建四个空仓；Gitee 配置推送镜像。实施者给出操作步骤。
8. **收尾**：私有信息写入项目记忆；父仓 CLAUDE.md 部署章节改为通用写法；
   本次有结构性改动（Dockerfile、compose、`sqls/full/`、新文档），提示用户运行 `/code-map-update`。

## 6. 风险

| 风险 | 应对 |
|------|------|
| 替换表误改代码 | 第 5 步 HEAD diff 必须为空 |
| 历史里漏掉某个旧文件中的敏感信息 | 全历史 grep；敏感词表覆盖类别而不只是 HEAD 里出现过的值 |
| 删掉 Jenkinsfile 后流水线失效 | 先改 job，再删文件 |
| 强推后旧提交在 Gitee 上仍可按 SHA 访问 | 仓库当前私有、外部无人知道旧 SHA，接受此风险 |
| 本地其他克隆与新历史冲突 | 只有本机一份工作副本；备份目录可整库还原 |
