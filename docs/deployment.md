# 生产部署

本文讲如何把 wx-component-pro 部署到生产环境并接上真实微信。只想在本机看一眼，用根目录 README 的「快速上手」即可。

文中示例统一使用：

| 项 | 示例值 |
|----|--------|
| 管理端与微信回调的域名 | `wxcp.example.com` |
| 公开站域名 | `www.example.com` |
| 微信工作台域名 | `console.example.com` |
| 服务商开放接口域名 | `api.example.com` |
| 服务端部署目录（下文记作 `$APP_DIR`） | `/web/deploy/wx-component-pro-server` |
| 管理端静态目录 | `/web/deploy/wx-component-pro-admin` |
| 公开站静态目录 | `/web/deploy/wx-component-pro-public` |

部署顺序：准备依赖 → 建库 → 写配置 → 部署服务端 → 配 Nginx 与静态文件 → 首次初始化 → 在微信开放平台填回调地址 → 接入下游。

## 1. 前置条件

| 组件 | 要求 |
|------|------|
| MySQL | 8.0，字符集 utf8mb4 |
| Redis | **必需**，单实例部署也一样。所有表的主键由 Redis 计数器 `wxcp:idseq:<表名>` 生成，令牌缓存与分布式锁也在 Redis。要开启持久化：计数器归零后，新的 INSERT 会撞上已有主键 |
| 公网 HTTPS 域名 | 微信只能推送到公网可达的地址；管理端会话 Cookie 带 `Secure`，纯 HTTP 下登录不了 |
| 固定出口 IP | 服务端调用微信接口的出口 IP 要填进微信开放平台的白名单 |
| 服务器 | 二进制路线：Linux（默认构建 amd64），装有 `bash` 与 `curl`（`server.sh` 用它做健康检查）。用 `deploy.sh` 时目标机还需要 `rsync` 和免密 ssh |

多实例部署时，所有实例共用同一个 MySQL 库、同一个 Redis，以及同一个 `CONFIG_ENCRYPTION_KEY`。

## 2. 建库

`wx-component-pro-server/sqls/` 下有三类脚本：

| 路径 | 用途 |
|------|------|
| `sqls/full/v<版本>.sql` | 该版本的完整 schema，**新装**在空库上执行一次 |
| `sqls/release/v<版本>.sql` | 该版本相对上一版的增量，**升级**用。已冻结，不再修改 |
| `sqls/develop/develop.sql` | 上次归档之后新增、还没归档的 DDL |

生产环境的数据库初始化、升级、迁移和回滚统一走流水线。禁止从本机直连环境库进行查询或写入，禁止手动执行 SQL。以下数据库操作描述流水线的执行顺序，结果以对应构建日志为准。

### 2.1 新装

初始化流水线创建目标库，字符集 `utf8mb4`、排序规则 `utf8mb4_unicode_ci`。按版本号选出 `sqls/full/` 中最新的全量脚本，导入空库，再执行 `sqls/develop/develop.sql`。数据库连接信息由流水线从目标环境的配置中读取。

在构建记录中保留两项信息：用的是哪个 `full/` 版本，以及当时 `develop.sql` 对应的提交（`git log -1 --format=%h -- sqls/develop/develop.sql`）。升级时要靠它们判断库里已经有什么。

### 2.2 升级

1. 确认目标库现在的状态。库里没有记录 schema 版本的表，以你自己的记录为准。用 `deploy.sh` 部署过的机器上，`$APP_DIR/.deployed-rev` 记着上次部署的完整提交号，可以用 `git diff <该提交> HEAD -- sqls/` 看这之后 SQL 变了什么。
2. 由发布流水线按版本号从小到大执行 `sqls/release/` 中比当前库新的文件。
3. 执行 `sqls/develop/develop.sql` 中还没执行过的语句。
4. 先执行 DDL，再部署新版本的服务端。DDL 只做向后兼容的改动（加表、加带默认值的列），旧代码在新 schema 上照常运行。

首次切到自动发布或跨过版本升级时，先按版本顺序补齐目标库缺少的历史增量。仍在开发的 DDL 要设计成可重跑，便于安装后按 tag 发布或在失败后重跑同一版。

## 3. 配置

服务端的基础设施配置来自环境变量。模板是 `wx-component-pro-server/.env.example`，复制成 `$APP_DIR/.env`（权限 `0600`）后修改。

服务端和 `admin-cli` 启动时会自己找 `.env`：先看 `ENV_FILE` 指定的路径，再看可执行文件上一级目录（即 `$APP_DIR/.env`），最后看当前目录。已经存在的环境变量优先，文件只补缺的项。

### 3.1 必填与生产相关项

| 变量 | 说明 |
|------|------|
| `CONFIG_ENCRYPTION_KEY` | **必填**。加密库中 AppSecret、Token、EncodingAESKey 的主密钥，64 位十六进制，用 `openssl rand -hex 32` 生成。所有实例必须同值；`server` 与 `admin-cli` 缺了它都起不来 |
| `DB_HOST` `DB_PORT` `DB_USER` `DB_PASSWORD` `DB_NAME` | MySQL 连接。库名默认 `wxcp` |
| `MC_TYPE` | 生产必须是 `redis`。`local` 是进程内缓存，重启即丢主键计数器，只适合本地开发 |
| `REDIS_ADDR` `REDIS_PASSWORD` `REDIS_DB` | Redis 连接 |
| `LOG_FILE` | 生产必须填**绝对路径**，如 `/web/deploy/wx-component-pro-server/logs/app.log`。非空时日志写该文件并在应用内轮转（`LOG_MAX_SIZE_MB` `LOG_MAX_BACKUPS` `LOG_MAX_AGE_DAYS` `LOG_COMPRESS`）。留空则写 stdout |
| `SETUP_TOKEN_FILE` | 初始 token 落盘路径，生产必须填**绝对路径**，如 `/web/deploy/wx-component-pro-server/data/initial-setup-token`。初始化完成后自动删除 |
| `OPS_TOKEN` | 可选。`/ops` 运维接口的密钥，用 `openssl rand -hex 32` 生成。留空则 `/ops` 整组不注册 |
| `DISPATCH_TIMEOUT_MS` | 事件下推的整体超时，默认 `3500`，取值 1–5000，越界启动失败。微信只等 5 秒 |
| `PORT` | 监听端口，默认 `8080`。服务端监听所有网卡 |

`LOG_FILE` 与 `SETUP_TOKEN_FILE` 必须用绝对路径，是因为 `server.sh` 启动进程前不切换目录，相对路径会按执行脚本时所在的目录解析。

其余变量（`LOG_LEVEL`、`IDGEN_*`、`TOKEN_AUDIT_*`）保持默认即可，含义见 `.env.example`。`IDGEN_HEAL` 目前没有接线，设了也不生效。

老版本的 `COMPONENT_APPID` 等四个 `COMPONENT_*` 变量已经删除，留在 `.env` 里不会被读取，也不会报错。服务商凭据只通过 `/setup` 向导填写。

在管理端的「短信供应商」配置阿里云 AccessKey、签名和模板后启用。凭据写入数据库前使用 `CONFIG_ENCRYPTION_KEY` 加密。旧 `.env` 中的 `ALIYUN_SMS_*` 已停止读取，升级后通过管理端重新录入。短信日额度及限频仍由平台统一控制。

两个 MCP 入口分别读取管理端已有的站点地址，保存后下一次请求就会使用新地址。升级前请核对以下两项。

| 入口 | 管理端设置 | 示例 |
| --- | --- | --- |
| 服务商管理 MCP `/mcp` | 平台设置 → 系统设置 → 平台对外访问地址（`platform_base_url`） | `https://admin.example.com` |
| 工作空间个人 MCP `/api/v1/mcp` | 平台设置 → 系统设置 → 个人 MCP 来源（`project_mcp_origin`），留空跟随微信工作台地址（`console_origin`） | `https://console.example.com` |

地址只填协议、主机和非默认端口。地址为空、格式无效或读取失败时，对应入口返回 503。反代两个 MCP 接口时保留外部 Host 和端口，个人 MCP 与项目节点接口的请求体上限设为 15 MB。详见[个人令牌接入](integration.md#工作空间个人-mcp)。

升级资料库与写作助手时，先使用新版 `admin-cli execute-sql --file` 执行本版 SQL。保留 SQL 中的共享提示词标记，命令会校验现有 Agent 的配置和组装长度。如报告超限，根据 Agent 名称及 ID 在管理端精简对应配置后重试。手动将 SQL 导入 MySQL 会跳过这项校验。初次建库还需执行 `admin-cli migrate-platform-settings` 初始化平台额度。图片依赖[文件存储](#文件存储)，多实例部署要共用 Redis。

微信工作台独立托管。参照工作台的 `docker/nginx.conf.template` 同源反代 `/api/v1/` 并配置 SPA 回落。在「平台设置 → 系统设置」填写微信工作台地址。授权回跳主机和个人 MCP 来源留空时跟随工作台地址。需要允许多个主机时，填写完整的逗号分隔列表，第一项用于生成微信扫码回调。电脑授权回跳 `/tenants/:tid/authorizers/return` 和扫码回调 `/api/v1/auth/wechat/scan/callback` 的反代访问日志须省略查询字符串。生产切换微信授权发起域名前先确认管理端及 `/inner/auth-url` 的在用调用方已适配。

代注册使用登记的微信工作台 HTTPS 域名，工作台主机须在系统设置的有效回跳范围内。两端复用公众号主体时经工作台 `/api/v1/auth/mini-program-registration/launch` 发起，`/api/v1/auth/mini-program-registration/return` 接收微信回跳。两处均反代至服务商，禁用缓存。沿途各层关闭这两处及旧回跳 `/tenants/:tid/mini-program-registration/:attempt_id` 的访问日志，错误日志也不得记录查询串、票据和 Referer。保留发起页的 `strict-origin` 和回跳页的 `no-referrer`。确认及接续接口（`confirm`、`resume`）读取超时设为 75 秒或更长。

升级时由流水线先执行注册表增量。已有工作空间需由所有者在团队权限里为管理员单独开启「注册小程序」，补授权还需要账号授权权限。开放平台账号的列表和入口需单独授权。企业及个人直注册使用原有授权事件接收 URL，核对 `notify_third_fasteregister` 事件流水、注册详情和最终绑定空间。只用已获明确许可的主体进行真实注册。

碰到注册结果待确认时，请先由公众号管理员在微信公众平台的「小程序管理」核对是否已创建。平台可按尝试编号查询只读摘要。需要按来源核对时，使用 `source_appid` 和发起时间筛选。

```sql
SELECT id, tenant_id, source_appid, status, registration_appid, recovery, request_id, created_at
FROM mp_registration_attempt
WHERE id = :attempt_id;
```

缺少小程序授权凭据时，由小程序管理员回到原工作空间授权该已有账号。已有凭据而归属未完成时，平台在管理端核对后处理归属。

官网与工作台共用会话时，使用同一主域下的 HTTPS 子域，例如 `www.example.com` 和 `console.example.com`。在管理端「平台 → 官网设置」填 `https://console.example.com`。官网在同源 `/api/public/v1/site` 读取该地址；留空时隐藏工作台和登录入口。在「平台设置 → 系统设置 → 官网来源」填 `https://www.example.com`。多个官网访问地址以逗号分隔，每项填浏览器使用的完整来源，包含协议和必要的端口。请将承载接口文档的官网放在第一项。服务端通过官网配置接口的 `public_url` 返回首项，工作台「访问密钥」据此打开令牌接口文档。未配置时隐藏文档入口。官网通过工作台的 `/api/v1/auth/site-session` 读取脱敏登录状态。工作区 Compose 可在管理端填 `http://localhost:8083`，官网从 `http://localhost:8082` 访问。

### 3.2 每台机专属的值：`.env.host`

`GOMEMLIMIT` 由 Go 运行时直接读取，每台机按自己的内存现算，写在 `$APP_DIR/.env.host`。`server.sh` 在 `.env` 之后加载它，部署脚本从不覆盖它。它只对 `server.sh` 启动的进程生效。

生产机没有 swap 时必须配，否则内存尖峰时进程会被 OOM killer 杀掉。在目标机上计算：

1. `free -k` 看总内存与余量。
2. `ps -o rss=,cmd= -p "$(cat $APP_DIR/run/server.pid)"` 看本进程当前占用。
3. 进程预算 = 总内存 − 系统预留（约 150M）− 同机其它进程。
4. `GOMEMLIMIT` ≈ 进程预算 × 0.9，例如 `GOMEMLIMIT=420MiB`。

`GOGC` 保持默认，不要设成 `off`。

### 3.3 主密钥保管与恢复

`CONFIG_ENCRYPTION_KEY` 丢失，库里的密文就永久解不开。请离线备份，不要放进任何代码仓库。

`deploy.sh` 下发 `.env` 时会比对主密钥：目标机已有的值与新配置不同，就拒绝覆盖、不重启（见 4.4）。

**主密钥配错**（比如某台机的 `.env` 写错了）：服务端启动失败，日志里有 `setup.Prepare 装配已初始化的系统失败（主密钥是否变更？）`。这时把主密钥改回正确的值即可，**不要**清表。

**服务商凭据填错，或主密钥确实丢了**：向导只能校验 EncodingAESKey 的格式，AppID 与 AppSecret 要等 ticket 到了才验得出来，那时 `/setup` 已经关闭。恢复步骤缺一不可：

1. 在库里执行 `DELETE FROM system_config WHERE singleton = 'X';`。保留管理员账号和系统设置。若更换了丢失的加密主密钥，完成初始化后重新录入文件存储密钥和短信供应商凭据。
2. **重启每一个实例。** 已经装配过的实例会一直用内存里的旧凭据，漏重启一台，就会表现为「改完还是老样子」。
3. 新的初始 token 出现在抢到生成权的那台机上：日志里 `grep 'INITIAL SETUP TOKEN'`，或读它的 `SETUP_TOKEN_FILE`。
4. 重走 `/setup` 向导，输入现任所有者的用户名和新密码。恢复后所有者重新登录，管理员的角色、状态和会话保留。

### 3.4 平台管理员角色升级

已初始化的实例升级前，先完成正在进行的服务商凭据恢复，并暂停旧版的 `GET /api/admin/v1/admin-users`、`POST /api/admin/v1/admin-users` 和 `PATCH /api/admin/v1/admin-users/:id`。执行发布增量 SQL 后，查询当前管理员身份。

```sql
SELECT id, username, role, status, created_at FROM admin_user ORDER BY id;
```

已有且仅有一条正常管理员记录时，增量 SQL 会把它设为所有者。已有多条记录或唯一账号已停用时，先从原初始化记录核实所有者，再按确认的账号 ID 设置 `role = 'owner'` 和 `status = 1`。已初始化但账号记录缺失时，先从备份恢复原账号。确认恰有一位已启用的所有者，再升级全部服务端实例，随后发布管理端并恢复上述端点。尚未初始化的实例由向导创建所有者。

回滚到旧版服务端时，保留角色迁移和账号记录，暂停上述管理员管理端点，直到重新部署支持角色鉴权的版本。

## MCP 授权表升级

本次服务商增量增加两张授权表。个人令牌的项目和微信账号逐条写入 `mcp_project_grant`。个人及平台令牌的每个功能权限各占 `mcp_function_grant` 一行。两端令牌编号允许相同，按来源区分。旧授权列仅供迁移读取，迁移成功后旧集合和掩码清为 NULL，旧开关置为关闭。新服务只访问授权表，不再向旧列写入授权数据。

1. 在切换前保留数据库备份，暂停 MCP 令牌签发、改权和相关调用。旧实例无法识别新授权。避免混合版本期间继续向旧列写入权限。
2. 由服务商发布流水线执行本版增量。镜像内 `admin-cli execute-sql` 识别 `-- MCP relational grants.` 标记，建表后自动迁移存量。存在待迁移令牌时使用与服务相同的完整配置、Redis 和 ID 生成参数（`MC_TYPE=redis`）。没有旧行时无需为此加载 Redis。禁止单独手工运行 SQL，单跑 SQL 不会执行授权回填。
3. 每枚令牌加锁后，在同一事务中写入对应授权并清空旧值，原 ID、摘要、版本及吊销状态不变。失败后由流水线重试，仅处理还有旧值的记录。已迁移的空授权不重新赋权。不要在分批迁移后仅回退二进制并恢复旧入口，旧版本无法读取已迁移的授权。
4. 待全部实例和后台页面完成切换，核对两端同编号令牌、指定项目、全部项目、只读和空权限的 `tools/list` 结果。验证编辑其中一个账号只影响范围，编辑功能对该令牌的全部账号生效，随后恢复使用。


## 4. 路线一：二进制部署

### 4.1 构建

在装有 Go 1.25.7 的机器上：

```bash
cd wx-component-pro-server
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' -o bin/server ./cmd/server
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' -o bin/admin-cli ./cmd/admin-cli
```

产物是静态二进制，目标机不需要匹配的 glibc。`scripts/deploy.sh` 用同样的参数构建，另外把版本号与构建时间写进二进制。

### 4.2 目录布局

```
/web/deploy/wx-component-pro-server/      $APP_DIR
├── bin/
│   ├── server
│   └── admin-cli
├── scripts/server.sh                      控制脚本
├── .env                                   共用配置，权限 0600
├── .env.host                              本机专属（GOMEMLIMIT），部署从不覆盖
├── .lb.conf                               可选，发布时摘流量；只随 wxc_config_dir 下发时覆盖
├── logs/
│   ├── app.log                            应用日志（LOG_FILE）
│   ├── server.log                         进程的 stdout/stderr
│   └── backup/                            每次启动前轮转出的旧 server.log
├── run/server.pid
├── data/initial-setup-token               初始化完成后自动删除
├── .deployed-rev                          deploy.sh 写入：本机跑的完整提交号
└── .deployed-config-version               deploy.sh 写入：下发配置的版本标识
```

### 4.3 手工安装与启停

```bash
APP_DIR=/web/deploy/wx-component-pro-server
mkdir -p "$APP_DIR"/{bin,scripts,logs,run,data}
cp bin/server bin/admin-cli "$APP_DIR/bin/"
cp scripts/server.sh "$APP_DIR/scripts/"
cp .env.example "$APP_DIR/.env" && chmod 600 "$APP_DIR/.env"
vi "$APP_DIR/.env"    # 按第 3 节填写

bash "$APP_DIR/scripts/server.sh" start
```

`server.sh` 的四个子命令：

| 命令 | 行为 |
|------|------|
| `start` | 加载 `.env` 与 `.env.host`，后台启动，轮询 `/health` 最多 60 秒（`START_TIMEOUT`）。进程中途退出或超时，打印日志末尾 30 行并以非零退出 |
| `stop` | 发 SIGTERM，最多等 30 秒（`STOP_TIMEOUT`），仍未退出则 SIGKILL |
| `restart` | `stop` 后 `start` |
| `status` | 健康返回 0，进程在但不健康返回 1，未运行返回 3 |

`start` 与 `status` 成功后会再查一次初始化状态。尚未初始化时，它会提示初始 token 去哪里取。

启动失败的常见原因：`CONFIG_ENCRYPTION_KEY` 缺失或格式不对；连不上 MySQL 或 Redis；已初始化但主密钥变了。

`server.sh` 只负责启停，不会在进程崩溃后自动拉起。需要守护时请自行用进程管理工具托管，并保证它加载同一份 `.env`。

### 4.4 用 `deploy.sh` 批量部署

`scripts/deploy.sh` 在构建机上运行：构建两个二进制，然后逐台 ssh 到目标机完成同步与重启。

```bash
cd wx-component-pro-server
wxc_server_host=root@web1,root@web2 \
wxc_deploy_path=/web/deploy/wx-component-pro-server \
bash scripts/deploy.sh
```

每台目标机先核对主密钥，再调用原有 `server.sh stop` 摘流并停止进程。确认停止后用 rsync 同步程序、控制脚本和配置，运行 `server.sh start`，健康检查通过后恢复流量。最后用 `server.sh status` 复核并记录版本。首次安装没有控制脚本和 PID 文件时跳过停服。任一步失败即中止，保留后续实例。

| 变量 | 说明 |
|------|------|
| `wxc_server_host` | **必填**。ssh 目标，逗号分隔，如 `root@web1,root@web2` |
| `wxc_deploy_path` | **必填**。目标机上的部署目录绝对路径 |
| `wxc_tag` | 已检出的 `vX.Y.Z-YYYYMMDD` 注解 tag。若 tag 含对应版本的增量文件，在首台目标机执行一次再进行滚动部署。首次补齐历史增量时按 2.2 节配置流水线 |
| `wxc_env_file` | 可选。构建机上一份准备好的 `.env`，重启前同步到每台的 `$APP_DIR/.env`（权限 0600）。不给则沿用目标机现有的 `.env` |
| `wxc_config_dir` | 可选，与 `wxc_env_file` 二选一。构建机上的一个配置目录（如 `.env` 加 `.lb.conf`），重启前把顶层文件逐个同步到每台的 `$APP_DIR/`（权限 0600），**不删**目标机上目录里没有的文件。目录必须含 `.env`（且有 `CONFIG_ENCRYPTION_KEY`），只收普通文件，拒绝子目录、符号链接，以及 `bin` `scripts` `logs` `run` `data` `.env.host` `.deployed-*` 这些部署自己管的名字。构建前就校验 |
| `wxc_config_version` | 可选。配置的版本标识（任意字符串，如 `v3`），下发成功后写进 `.deployed-config-version`，只作记录 |
| `wxc_allow_key_change` | 设为 `1` 才允许新配置的 `CONFIG_ENCRYPTION_KEY` 与目标机现有值不同 |
| `ONLY_ADMIN` | 设为 `1` 时只构建并部署 `admin-cli`，不动 `server`、不下发配置、不重启。用于先在目标机上跑 `sync-authorizers` 这类命令 |
| `GOOS` / `GOARCH` | 交叉编译目标，默认 `linux` / `amd64` |
| `SSH_OPTS` | 附加 ssh 参数，默认 `-o BatchMode=yes` |

迁移使用本次下发的 `.env`，配置沿用场景下使用首台机已有的 `.env`，再按服务启动顺序加载首台机的 `.env.host`。滚动部署的实例须共用同一个数据库。SQL 失败会中止部署，已成功的 MySQL DDL 可能保留。排除错误后可重跑同一个 tag。`.lb.conf` 随配置目录按需同步。

首次发布多租户功能时，先执行本次增量 DDL。启用 `/api/admin/v1` 和 `/api/v1` 前，将这两组 API 和 `/wx` 全部路由到已升级的实例。共用 upstream 且无法单独切换时，暂停两组 API，等全部实例升级后恢复。切换后，账号停用或改密可使旧会话失效，回调实例统一执行公网下推、租户快照和授权码兑换策略。

需要回滚时，保留具备多租户策略的实例处理 `/wx`。两组 API 只可切换到保留租户隔离、账号状态和会话版本校验的实例。如果回滚版本缺少这些校验，暂停两组 API，直至恢复兼容版本。

### 4.5 发布时摘流量（可选）

多实例部署时，可以让 `server.sh stop` 先把本机从负载均衡里摘掉，`start` 健康后再放回。没有 `$APP_DIR/.lb.conf` 就不摘。需要时在每台机上写这个文件（也可以放进 `wxc_config_dir` 随配置下发，各台拿到同一份）：

```bash
LB_NAT=on
FIREWALL_SCRIPT=/usr/local/bin/firewall.sh
LB_BACKUP_HOST=10.0.0.90
LB_BACKUP_PORT=8090
```

| 键 | 说明 |
|----|------|
| `LB_NAT` | `on` 才启用，缺省 `off` |
| `FIREWALL_SCRIPT` | 你自己提供的可执行脚本，接受 `nat <端口> <主机> <端口>` 与 `unat <端口> <主机> <端口>` 两种调用 |
| `LB_BACKUP_HOST` / `LB_BACKUP_PORT` | 一个**固定返回 502** 的地址。不是另一台服务实例 |

原理：`stop` 时调用 `FIREWALL_SCRIPT nat $PORT $LB_BACKUP_HOST $LB_BACKUP_PORT`，把本机服务端口转发到那个 502 地址；Nginx 收到 502 后把请求交给下一台 upstream（需要配 `proxy_next_upstream`，见第 6 节）。`start` 健康后调用 `unat` 恢复。启动失败时**不会**自动恢复，脚本会提示本机仍处于摘流状态以及手工恢复的命令。

只有一台 upstream 时摘流量没有意义：Nginx 无处可转，客户端照样拿到 502。

## 5. 路线二：容器部署

三个子仓各有一个 `Dockerfile`：

```bash
docker build -t wx-component-pro-server ./wx-component-pro-server
docker build -t wx-component-pro-admin  ./wx-component-pro-admin
docker build -t wx-component-pro-public ./wx-component-pro-public
```

| 镜像 | 内容 | 要点 |
|------|------|------|
| `wx-component-pro-server` | `/app/bin/server` 与 `/app/bin/admin-cli`，非 root 用户运行，监听 8080 | 日志写 stdout（`LOG_FILE` 为空），`SETUP_TOKEN_FILE=/app/data/initial-setup-token`，`/app/data` 是数据卷，`MC_TYPE` 默认 `redis`，自带探 `/health` 的 `HEALTHCHECK` |
| `wx-component-pro-admin` | Nginx 托管管理端静态文件，监听 80 | `/api/admin/v1/` 与 `/wx/` 反代到环境变量 `API_UPSTREAM`（默认 `http://server:8080`）；`/inner/` 与 `/ops/` 返回 404 |
| `wx-component-pro-public` | Nginx 托管公开站静态文件，监听 80 | 多页站，未知路径返回 404 页 |

服务端容器的运行示例，配置放在一份 env 文件里：

```bash
docker run -d --name wxcp-server \
  --env-file /secure/wxcp-server.env \
  -v wxcp-server-data:/app/data \
  -p 127.0.0.1:8080:8080 \
  wx-component-pro-server
```

`/secure/wxcp-server.env` 至少包含 `CONFIG_ENCRYPTION_KEY`、`DB_*`、`REDIS_*`，写法见第 3 节。`GOMEMLIMIT` 也可以直接作为容器环境变量传入。

注意 `docker run --env-file` 不处理引号，每行写成 `KEY=value`。

根目录的 `docker-compose.yml` 可以作为编排参考，但它是本地体验环境，用于生产时要改：

- MySQL 与 Redis 换成生产实例，按第 2 节通过初始化流水线建库。compose 里的建表脚本只在数据卷首次创建时执行，不处理升级。
- 在管理端容器前加一层 HTTPS 终结（外层 Nginx、负载均衡或网关）。管理端容器本身只提供 HTTP。这层外部终结必须用覆盖写法设置 `X-Forwarded-For: $remote_addr`，不能用追加写法——管理端容器自己也会往这个头上追加一段，原因见第 6 节末尾关于 `X-Forwarded-For` 的说明。
- 管理端容器不转发 `/inner/` 与 `/ops/`。下游业务服务与定时任务要在内网直接访问服务端容器的 8080 端口，或由外层代理按第 6 节的规则转发。
- 服务端的 8080 端口不能对公网开放，原因见第 6 节。

容器里运行 `admin-cli`：

```bash
docker exec wxcp-server /app/bin/admin-cli sync-authorizers
```

## 6. Nginx

推荐同源部署：管理端静态文件、管理端接口、微信回调共用一个域名 `wxcp.example.com`。前端不需要 CORS，会话 Cookie 也不必跨站。服务端不托管静态文件。

下面是完整示例，按实际地址、证书路径和内网网段修改：

```nginx
# ---- http 块内 ----

upstream wx_component_pro {
    server 10.0.0.11:8080;
    server 10.0.0.12:8080;    # 单实例只留一行
}

server {
    listen 80;
    server_name wxcp.example.com;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    server_name wxcp.example.com;

    ssl_certificate     /etc/nginx/cert/wxcp.example.com.crt;
    ssl_certificate_key /etc/nginx/cert/wxcp.example.com.key;

    # 管理端静态文件，与部署管理端时的静态目录一致
    root /web/deploy/wx-component-pro-admin;

    # 透传原始 Host 与来源。X-Forwarded-For 用 $remote_addr 覆盖而不是追加，原因见下文
    proxy_set_header Host              $host;
    proxy_set_header X-Real-IP         $remote_addr;
    proxy_set_header X-Forwarded-For   $remote_addr;
    proxy_set_header X-Forwarded-Proto $scheme;

    # 只在用 .lb.conf 摘流量、且有两台以上 upstream 时打开，见下文
    # proxy_next_upstream error http_502 non_idempotent;

    # SPA：未知路径回落到 index.html，否则刷新 /platform/status 会 404
    location / {
        try_files $uri $uri/ /index.html;
    }
    # index.html 引用带 hash 的资源文件名，不能缓存
    location = /index.html {
        add_header Cache-Control "no-store";
    }
    location /assets/ {
        add_header Cache-Control "public, max-age=31536000, immutable";
    }

    # 管理端接口
    location /api/admin/v1/ {
        proxy_pass http://wx_component_pro;
    }

    # 微信回调，必须公网可达
    location /wx/ {
        proxy_pass http://wx_component_pro;
    }

    # 内网接口：没有鉴权，只允许内网来源
    # 下面三段是示例网段，生产环境要收紧成下游业务服务实际所在的网段，不要照抄整段私有地址空间。
    location /inner/ {
        allow 10.0.0.0/8;
        allow 172.16.0.0/12;
        allow 192.168.0.0/16;
        deny  all;
        proxy_pass http://wx_component_pro;
    }

    # 运维接口由内网直接调用
    location /ops/ { return 404; }
}
```

几点说明：

- **`/inner/*` 没有鉴权**，安全完全依赖网络隔离。`allow` 只写下游业务服务所在的网段。服务端监听所有网卡，所以服务端端口（默认 8080）本身也必须用防火墙或安全组挡住公网访问，否则绕过 Nginx 就能直接调用。下游也可以在内网直连服务端端口，不经过 Nginx。`allow`/`deny` 认的是 `$remote_addr`，要先确认这个值就是真实来源 IP：如果 Nginx 跑在 Docker 里且走了 NAT，公网客户端在 Nginx 看到的 `$remote_addr` 可能是容器网关这个私有地址，而不是客户端真实 IP，这种情况下 `allow` 私有网段会放行所有公网请求，必须先核实再上线。
- 公网入口拒绝访问 `/ops/*`。定时任务通过运维内网直连服务商，使用 `X-Ops-Token` 鉴权。未设置 `OPS_TOKEN` 时不注册运维路由。
- **`X-Forwarded-For` 用覆盖写法**：服务端取客户端 IP 时信任 `X-Forwarded-For` 的最左一项，管理端登录失败限速按这个 IP 计。最外层的 Nginx 用 `$proxy_add_x_forwarded_for` 追加的话，客户端可以自己伪造这一项。如果 Nginx 前面还有一层你信任的负载均衡，按那一层的做法透传真实 IP。
- **`proxy_next_upstream`**：Nginx 默认不把已经发出的 POST 请求重试到下一台。用 `.lb.conf` 摘流量时，被摘的那台返回 502，要加 `http_502 non_idempotent` 才会把 `/wx` 回调与管理端写操作转给另一台。代价是与上游连接中途出错的 POST 也可能被重发一次；`/wx` 回调有幂等保护，管理端的写操作不保证幂等。不摘流量就不必打开。

### 6.1 公开站

公开站是多页静态站，不是 SPA：找不到的路径返回 404 页，**不要**回落到 `/index.html`。

```nginx
server {
    listen 443 ssl;
    server_name www.example.com;

    ssl_certificate     /etc/nginx/cert/www.example.com.crt;
    ssl_certificate_key /etc/nginx/cert/www.example.com.key;

    root /web/deploy/wx-component-pro-public;

    location = /api/public/v1/site {
        proxy_set_header Cookie "";
        proxy_pass http://wx_component_pro;
    }

    # 仅在服务商接口地址与官网同源时需要。
    location = /api/v1/integration/authorizer-access-token {
        proxy_set_header Cookie "";
        proxy_cache off;
        add_header Cache-Control "no-store" always;
        proxy_pass http://wx_component_pro;
    }

    location / {
        try_files $uri $uri/ =404;
    }
    error_page 404 /404.html;

    # HTML 引用带 hash 的资源文件名，不缓存
    location ~ \.html$ {
        add_header Cache-Control "no-cache";
    }
    location /_astro/ {
        add_header Cache-Control "public, max-age=31536000, immutable";
    }
}
```

#### 下游服务调用入口

官网请求示例和在线测试均使用系统设置中的服务商接口地址。跨域时请将下方允许的来源替换为实际官网根地址，允许浏览器预检和读取 POST 响应。在开放接口域名的 HTTPS `server` 中按前缀转发工作空间密钥请求。保留完整路径供签名校验。新增该前缀下的接口时，服务端必须校验访问密钥和业务权限。

```nginx
location ^~ /api/v1/integration/ {
    add_header Access-Control-Allow-Origin "https://www.example.com" always;
    add_header Access-Control-Allow-Methods "POST" always;
    add_header Access-Control-Allow-Headers "Content-Type, X-Access-Key, X-Timestamp, X-Nonce, X-Signature" always;
    if ($request_method = OPTIONS) { return 204; }
    if ($request_method != POST) { return 405; }
    client_max_body_size 4k;
    proxy_set_header Host $host;
    proxy_set_header Cookie "";
    proxy_hide_header Set-Cookie;
    proxy_cache off;
    proxy_hide_header Cache-Control;
    add_header Cache-Control "no-store" always;
    proxy_pass http://wx_component_pro;
}
location / { return 404; }
```

在管理端「平台设置 → 系统设置 → 服务商接口地址」填写 `https://api.example.com`（`integration_origin`），不含接口路径。保存后刷新工作台「访问密钥」和官网令牌文档，核对两处复制的根地址。留空时不推断地址。用空 JSON 向已部署的签名接口发送未签名 POST，应收到业务码 401。正式联调按[下游接入说明](integration.md#工作空间访问密钥)验证签名请求。

### 6.2 发布管理端与公开站的静态文件

两个前端仓各有一个 `scripts/deploy.sh`：`npm ci` → `npm run build` → 把 `dist/` rsync 到目标机的静态目录。同步带 `--delete`，目标目录里不要放别的文件。

```bash
cd wx-component-pro-admin
wxc_admin_host=root@nginx1 \
wxc_admin_path=/web/deploy/wx-component-pro-admin \
bash scripts/deploy.sh

cd ../wx-component-pro-public
wxc_public_host=root@nginx1 \
wxc_public_path=/web/deploy/wx-component-pro-public \
bash scripts/deploy.sh
```

管理端用 Node 20，公开站用 Node 24，版本见各仓的 `.nvmrc`。公开站发布前需要准备品牌名、联系方式、ICP 备案号等站点资料，见 `wx-component-pro-public/README.md`。部署后访问 `/version.json` 可以确认线上是哪个提交。

## 7. 首次初始化

服务端第一次启动时处于**未初始化**状态：端口照常监听，`/inner/*` 一律返回 `1005`，微信回调被丢弃（仍回 `success`）。按下面的顺序完成初始化。

1. **取初始 token。** 它是 64 位十六进制字符串，二选一：

   ```bash
   grep 'INITIAL SETUP TOKEN' /web/deploy/wx-component-pro-server/logs/app.log
   cat /web/deploy/wx-component-pro-server/data/initial-setup-token
   ```

   第一条的路径是你配的 `LOG_FILE`，`LOG_FILE` 留空时 token 打在 stdout（二进制路线是 `logs/server.log`，容器路线用 `docker logs`）。多实例时只有一台会生成 token，其它实例的日志会写「初始 token 已由其它实例生成」，去生成的那台取。

   token 在 Redis 里保存最长 30 天，**重启不会换新**。如果 token 外泄过，执行 `redis-cli DEL wxcp:setup:token`（`REDIS_DB` 不是 0 时加 `-n <库号>`）后重启，才会生成新的。

2. **走 `/setup` 向导。** 浏览器打开 `https://wxcp.example.com/`，未初始化时会自动进入 `/setup`。必须经 HTTPS 访问。三步：
   1. 解锁：粘贴初始 token。解锁后的会话有效 15 分钟。
   2. 创建管理员：用户名与密码。密码 6–72 **字节**，一个汉字算 3 字节。
   3. 填服务商凭据：AppID、AppSecret、消息校验 Token、EncodingAESKey，来自微信开放平台第三方平台的详情页。核对「微信回调根地址」与对外提供 `/wx/` 的 HTTPS 站点一致，再复制两项接收 URL。已初始化的环境通过升级流水线补齐 `wechat_callback_origin` 空设置后，在「平台设置 → 系统设置」填写实际根地址，无需重新初始化。

   完成后向导接口关闭（再打开 `/setup` 会跳到登录页），初始 token 文件被删除，`/inner/*` 从 `1005` 变成 `1001`（等待 ticket）。

3. **在微信开放平台填回调地址**，并确认 Token、EncodingAESKey 与向导里填的一致。逐项说明见 [`wechat-platform-setup.md`](wechat-platform-setup.md)。

4. **等 ticket。** 微信每 10 分钟推送一次 `component_verify_ticket`，最长要等约 10 分钟。在管理端「平台 → 服务商状态」页查看，或在内网执行：

   ```bash
   curl -s http://127.0.0.1:8080/inner/component-access-token
   ```

   `code` 从 `1001` 变成 `0` 就说明 ticket 到了、服务商令牌签发成功。十几分钟后还是 `1001`，见 `wechat-platform-setup.md` 的常见问题。

5. **多实例时逐台触发装配。** 微信回调入口 `/wx/*` 不会主动读库：别的实例完成初始化后，本实例要等收到第一个 `/inner` 或管理端请求才会装配，之前打到它上面的授权事件会被丢弃。所以要绕开负载均衡，逐台直接请求一次：

   ```bash
   for host in 10.0.0.11 10.0.0.12; do
     curl -s "http://$host:8080/inner/component-access-token"; echo
   done
   ```

   每台都返回 `1001` 或 `0`（不再是 `1005`）才算完成。单实例部署跳过这一步。

6. **最后接入下游业务服务**，见 [`integration.md`](integration.md)。然后就可以在管理端「平台 → 授权新账号」授权商户。

## 8. 运维

### 公众号生图

1. 升级前暂停旧生图入口，完成在途任务、冻结点数与账务核对。新流程不接管旧任务，也不删除历史表或草稿资产。关闭供应商默认 Webhook，移除旧回调路由。由各自部署流水线执行服务商增量 SQL 与 OA 的 `sqls/image-link.sql`，再切换服务商、OA、管理端和公众号工作台。两端接口须配套更新，切换完成前保持暂停。
2. 在服务商管理端「平台设置 → 文件存储」配置 GFS 或 OSS，在「AI 配置 → 提示词库」配置封面和正文指令。在「模型提供商」保存 API 基础地址及密钥。生图可使用单独的连接。图片接口会在基础地址后追加 `/images/generations`。
3. 在「AI 用量与计费 → 模型定价」从目录选择或手填模型 ID，设置生图适配器。OpenAI 兼容与 Seedream 同步生成，ToAPIs 异步查询且仅按张计费。启用匹配规格的图片价格，在「当前生图模型」保存全局选择。存量型号需要显式配置适配器。停用生图不影响文本。
4. 服务商每 5 秒轮询已受理任务，启动时不执行专项恢复。保留外部 CronJob，每分钟从运维内网调用 `POST /ops/official-image-jobs/reconcile`，使用 `X-Ops-Token` 传入 `OPS_TOKEN`，请求体 `{"limit":10}`。返回的 processed 是已领取数。未设置令牌时不挂载运维入口。未运行 CronJob 时普通任务仍可执行，但异常任务可能滞留。服务恢复后下一轮补偿过期执行权、延迟查询及中断结算。提交结果不明确时，在管理端工作空间的 AI 额度流水核对单张或实际 Token 用量。确认未收费后可填写依据并释放冻结，禁止直接重新提交。不要对公网开放 `/ops/`。
5. 预览由 OA 鉴权后跳转至限时公网对象地址，草稿仍保存资产 ID。封面再裁剪需最终 OSS 或 CDN 的 CORS 允许实际 OA 工作台 HTTPS 来源执行 GET。微信素材上传通过 GFS 或已启用内网的 OSS 读取时，生产 OA 主机须能解析并通过 HTTPS 访问对应 Bucket 的内网端点。核验预览跳转、裁剪保存和首次推送时的微信封面素材 ID、正文图片 URL；禁止记录签名地址。长期密钥仅在服务商维护。

### 8.1 `admin-cli`

`admin-cli` 与服务端读同一份 `.env`。`execute-sql --file PATH` 和 `migrate-platform-settings` 只读取数据库连接配置，初始化前也可执行。`sync-authorizers` 读取已保存的服务商凭据，需先完成 `/setup`。

#### 平台设置数据迁移

新装完成建表后，由流水线执行 `admin-cli migrate-platform-settings`，再启动服务。已有部署先暂停旧版额度写入，由流水线执行本版 DDL 和迁移命令。确认成功后触发服务端滚动部署，待实例全部切换后发布管理端并恢复写入。命令可重跑，保留已配置的值与备注。

回滚前暂停额度写入，由回滚流水线运行 `admin-cli migrate-platform-settings --rollback`，再切换到旧版服务。若旧版运行期间修改过额度，重新升级前先暂停写入并运行 `admin-cli migrate-platform-settings --from-legacy`，同步两个值并保留备注。

#### 文件存储

「平台设置 → 文件存储」全局生效。选择一个平台，填写配置后选择一张 512 KB 以内的 PNG 或 JPEG 测试直传、服务端核验和公网预览。测试不保存配置或关联业务，会留下测试对象。确认后保存。原密钥不回显，身份不变时可留空。换平台、桶或应用前先安排迁移。单一配置无法同时读取多个来源，切回原来源并恢复访问权限可再次读取。

- **GFS** 使用已开放 V2 读取的服务地址、原 App ID 与 App Secret，应用绑定原 Bucket。上传使用 `/v1/upload`，读取只用 `/v2/read/{policy}` 和 `/v2/read/url/{policy}`。上传确认还需开放应用鉴权的 `/alioss/objects/{id}/metadata`。不需要公开读取密钥。签发方与 GFS 保持时钟同步。浏览器和服务端均须能访问入口。使用无签名 GET 探测 `/v2/read/url/eyJmaWxlSWQiOjQyfQ`，已部署 V2 应返回业务码 30016。
- **阿里云 OSS** 使用私有 Bucket、Region（例如 `cn-hangzhou`）、独立 RAM 的 AccessKey ID 和 Secret。为对象前缀（默认 `wxcp/`）授予读写及图片信息处理所需权限。使用从未开启版本控制的桶，已开启或暂停版本控制的桶无法保证[直传禁止覆盖](https://help.aliyun.com/zh/oss/developer-reference/postobject)，检测到版本号时系统会拒绝绑定。按[公网域名限制](https://help.aliyun.com/zh/oss/user-guide/access-and-network-overview)配置已绑定 Bucket 的 HTTPS 自定义域名。启用内网访问前分别从服务商和 OA 核验同地域域名解析和 HTTPS 可达性。内网失败不回退公网。
- **客户端** 将实际管理端、微信工作台、公众号工作台的 HTTPS 来源按需加入 GFS 的 `server.origins` 和 OSS CORS。若应用单独设置了 `allowedOrigins`，上传 POST 还须在该列表内，预检与读取仍按 `server.origins` 校验。直传允许 POST。普通图片展示仍可由 GFS 302 到 OSS。项目下载、引用项目图片、封面再裁剪和小程序审核截图下载使用业务响应中的公网 OSS 短时地址，浏览器直接 GET 且不携带会话。OSS 的读取规则按行填写实际管理端、微信工作台和公众号工作台来源（协议、域名和非默认端口），允许 GET，勾选 `Vary: Origin`，无需通配符。核验最终域名返回与请求来源一致的 `Access-Control-Allow-Origin`。公开站和管理端同源提供 `GET /api/public/v1/site`。跨域文件请求不携带业务会话。涉及小程序时单独核验请求、上传及下载合法域名，按目标端验证真机下载和分享。
- **验收** 检查确认后的文件 ID、实际图片内容、项目图片下载文件名、封面裁剪导出、公众号历史图预览与首次及重复推送。服务商内网测试不代表 OA 可用。仅 HTTP 200 不足以判定成功，GFS 业务错误也可能是 HTTP 200。禁止记录签名查询串。

##### 小程序认证与备案

由服务商部署流水线先执行本版增量，核对 `mp_filing_application`、`mp_filing_material` 和 `mp_filing_phone` 配置项。在管理端系统设置填写服务商联系电话，未填写时无法申请微信认证或二合一。认证费由商家在微信内自行支付。

核对小程序实际授权范围。认证和二合一提交需要权限集 18，单独备案接口需要 18 或 156，资料查询和名称检测分别按权限集 30 和 31 核对。工作空间由所有者在团队权限中分别授予办理、查看复用及删除权限，管理员删除还需查看权限。平台代办不能删除资料库原件。

使用专门授权的测试账号核对微信授权事件接收地址，验证核身、授权、支付、认证结果和备案结果能更新原申请。微信结果不明时先查原单，确认依据后才可由平台核实处理。不能仅凭超时重提、关闭或强制迁移。办理中的小程序要等微信流程结束后才能移除或迁移。

认证证件及备案材料保存在工作空间资料库，客户可主动删除。使用私有存储，禁止给证件目录配置匿名访问。上线前用专用测试账号和无敏感信息的测试材料核对以下链路。

1. 微信工作台和管理端各自验证签名直传、元数据确认、按权限预览。核对浏览器请求的实际来源、读取入口和跳转后的对象域名。切换账号、失去查看权限后不应再签发原件地址。
2. GFS 需要支持 V2 的 `internalFlag=1` 及应用鉴权的 `POST /alioss/sdk/objects/delete`。OSS 直连配置启用内网，账号须能删除指定目录下的对象。检查服务商所有实例到目标桶内网地址的 DNS 和 HTTPS 访问。验证备案 MP4 文件头读取和实际上传，内网失败时保留草稿，不走公网重试。
3. 核对微信受理结果和表单对应的材料标识。用明确授权删除的测试对象验证发送期间无法删除、删除后关联草稿提示补件、原件不可再次取得。存储清理失败时恢复原来源和权限后重试，不能把业务记录消失视为原件已清除。不要使用真实客户证件做删除验收。

OSS 直传确认后一分钟内删除，资料先停用，待上传凭证过期后再重试清理。确认原件已删除后才算完成。

##### 已有 GFS 部署的升级

1. 仅在切换前执行一次。备份两库和版本，暂停文件业务写入与推送，排空在途生图并暂停补偿。新装无旧数据时跳过引用迁移。
2. 两库各自通过部署流水线执行本版增量 SQL。OA 的 `cmd/execute-sql` 包含 `sqls/file-storage.sql`。如需首次从旧服务商库导入运营表，先完成 `migrate-operations`。保持旧服务摘流，等引用核验通过再协调切换。不要从本机直连环境数据库。
3. 迁移流水线使用本版服务商 CLI、原加密主密钥、同一 Redis 取号配置及服务商数据库。仅向迁移任务注入 OA 库连接 `OA_MYSQL_DSN`，需要读取草稿、资产、回执和生图关联并更新文件引用。未部署 OA 的环境在以下每个命令末尾加 `--server-only`。流水线按顺序执行，任一步非零退出都停止发布。

```bash
admin-cli migrate-file-storage
admin-cli migrate-file-storage --execute
admin-cli migrate-file-storage --verify
admin-cli migrate-file-storage
```

4. 预检不取号、不写库。核对来源、记录数、唯一对象数、草稿资产和生图关联，最后一次预检要求 `pending=0`。异常按报告的表和行处理，再从预检重跑。命令保留旧列和原文件，只转换配置与引用，不复制实际文件，不覆盖冲突数据。迁移后不再通过旧列读写。
5. 协调升级两端服务与相关前端，抽验历史文件和新上传后开放写入。开放前可回到旧镜像和原配置，必要时从备份恢复。开放后须先暂停写入、对账新增文件及业务关联，禁止直接回退覆盖新增数据或重复执行已发送的微信发布、生图请求。

#### 授权方对账

```bash
/web/deploy/wx-component-pro-server/bin/admin-cli sync-authorizers
```

`sync-authorizers [--dry-run]` 拉取微信侧全部已授权的 appid，与本地库对账，结果分三类输出：

| 输出 | 含义与处理 |
|------|-----------|
| `[需要商户重新授权]` | 微信侧有、本地没有 `refresh_token`。微信不提供查回 `refresh_token` 的接口，只能让商户重新授权 |
| `[建议核实]` | 本地有 `refresh_token`、微信侧没有。可能已取消授权，但取消事件丢了 |
| `[可后续补拉账号信息]` | 凭据完好，只缺账号信息，**不需要**商户重新授权。管理端「平台 → 对账」会顺带补齐 |

这个命令只读，不写库。`--dry-run` 是为将来预留的开关，目前不改变行为。管理端「对账」页用的是同一套比对逻辑，并且会把账号信息刷新成最新。

### 8.2 定时清理令牌审计

令牌审计流水（表 `token_audit`）只增不减，需要定时清理。配好 `OPS_TOKEN` 后，让定时任务每天调用一次：

```bash
curl -fsS -X POST \
  -H "X-Ops-Token: $OPS_TOKEN" \
  "https://wxcp.internal.example.com/ops/token-audit/prune?days=90" | tee /dev/stderr | grep -q '"code":200'
```

最后的 `grep` 让命令在失败时以非零退出，便于定时任务平台报警。

- `days` 必传，没有默认值，取值 1–3650，表示保留最近多少天。也可以放在 JSON body 里：`{"days":90}`。
- 返回 `{"code":200,"data":{"deleted":<删除条数>,"truncated":<是否没删完>,"before":<截止时刻>}}`。单次最多删 100 万行，`truncated` 为 `true` 时再调一次。
- 密钥错误时信封 `code` 为 `401`，`days` 不合法时为 `400`，HTTP 状态码都仍是 200，所以 `curl -f` 发现不了。定时任务要检查响应体里的 `"code":200`。
- 服务端没配 `OPS_TOKEN` 时 `/ops` 整组不存在，返回真正的 HTTP 404。

### 8.3 回调流水的留存

表 `callback_event` 记录每一条回调，`payload` 列**有意**保存解密后的完整报文（含 ticket），用于审计与重放。请把数据库访问权限当作敏感数据管理。

目前没有内置的清理命令。按你的留存期定期删除，可以分批执行直到影响行数为 0：

```sql
DELETE FROM callback_event WHERE received_at < NOW() - INTERVAL 90 DAY LIMIT 5000;
```

删掉的流水无法再在管理端查看或重放。

### 8.4 日志

| 部署方式 | 位置 |
|----------|------|
| 二进制，`LOG_FILE` 非空 | 应用日志（JSON 格式）在 `LOG_FILE`，例如 `$APP_DIR/logs/app.log`，按 `LOG_MAX_*` 在应用内轮转。进程的 stdout/stderr（启动失败、崩溃信息）在 `$APP_DIR/logs/server.log`，每次 `start` 前轮转到 `logs/backup/` |
| 二进制，`LOG_FILE` 为空 | 全部在 `$APP_DIR/logs/server.log` |
| 容器 | `docker logs <容器名>`，compose 下是 `docker compose logs server` |

日志里不会出现令牌、AppSecret、EncodingAESKey 等凭据。唯一的例外是初始化前的那一行 `INITIAL SETUP TOKEN`。

### 8.5 建议配置的告警

下面三条 SQL 可以直接用于定时巡检：

```sql
-- 1) 下游不可用：授权方消息处理失败（可能仍在等待微信重推）
SELECT authorizer_appid, COUNT(*), MAX(received_at)
FROM callback_event
WHERE source = 2 AND process_status = 2 AND received_at > NOW() - INTERVAL 10 MINUTE
GROUP BY authorizer_appid;

-- 2) 有授权方没配事件下推地址，它的消息没有转发
SELECT authorizer_appid, COUNT(*), MAX(received_at)
FROM callback_event
WHERE process_status = 3 AND process_error LIKE '%未配置事件下推地址%'
GROUP BY authorizer_appid;

-- 3) 残留的「已接收」记录：某个实例处理到一半退出，这类不会被微信重推救回
SELECT id, authorizer_appid, info_type, received_at
FROM callback_event
WHERE process_status = 0 AND received_at < NOW() - INTERVAL 5 MINUTE;
```

另外建议对 `info_type IN ('authorized','updateauthorized') AND process_status = 2` 报警：这表示一次授权在微信重推后仍处理失败。

`process_status` 的取值：`0` 已接收、`1` 成功、`2` 失败、`3` 跳过（`process_error` 里是跳过的理由，不是错误）。第 2、3 类的补救都是：在管理端处理好原因后，到「平台 → 回调流水」筛出这些记录逐条重放。

### 8.6 发布新版本

1. 在父仓执行 `bash scripts/server-release.sh` 查看计划。首发显式传 `--version X.Y.Z`，本仓 `v0.0.10` 已作为历史基线，例如可从 `--version 0.0.20` 开始。
2. 加 `--execute` 后，命令归档本次待发布 SQL，创建并推送注解 tag，再同步父仓指针。纯代码版也打 tag。
3. 在 Jenkins 构建参数中填写输出的 `RELEASE_TAG`。流水线使用本版 `admin-cli` 执行对应增量，再部署服务。`ONLY_ADMIN` 从指定 tag 只部署 CLI。首次补历史增量见 2.2 节。
4. 每台执行 `server.sh status`，确认健康且「已初始化」，再发布管理端与公开站的静态文件。

### 8.7 公众号定时发布与群发

上线运营工作空间时，OA 镜像内的 `cmd/execute-sql` 已包含 `sqls/operations.sql`。由 OA 部署流水线在滚动更新前创建 `official_topic` 和 `official_content_plan`，失败时保留旧版。核对流水线结果和服务启动时的 Redis 取号初始化。无需手动导入 SQL。服务商与 OA 实例全部更新后再开放两个工作台的新入口。

未设置 `OA_PUBLISH_SCHEDULER` 或设为 `internal` 时，OA 每 10 秒检查到期任务，运维接口只报告状态。设为 `external` 时，仅首次定时提交由外部触发。立即执行、提前执行、恢复、已开始的批次、微信明确拒绝后的既有重试、回执核对、超时处理及粉丝和统计同步仍走原流程。存量非整档任务保留原时间，在不早于该时间的首次扫描处理。

**仅在生产上线时按以下顺序切换。**

1. 先核对存量未执行任务。部署 OA 与服务商，全部 OA 实例保留 `internal`，等旧版本退出。核对服务商 `OPS_TOKEN`、OA 地址和双方签名配置。只允许内网访问。由服务商签名调用 `POST /internal/oa/publish/run-due`，OA 校验签名和防重放凭据。运维入口未就绪时不建任务。
2. 在 Tickd 查重后只建一个 `publish-due-official-articles`，仅选 `only_envs: ["prod"]`，测试环境不创建。设置 `Asia/Shanghai`、`*/5 * * * *`、`overlap_policy=SKIP`、`catchup_mode=ONCE`。由运维内网向服务商发送 `POST /ops/official-publish-jobs/run-due`，使用环境中已有的 `X-Ops-Token` 头，正文为空或 `{}`。不在任务参数中保存稿件、受众或凭据。OA 在 180 秒后停止开启新批次，扫描超时 240 秒，服务商等待最多 250 秒。上线前核对链路超时，建议调用方设置 260 秒。
3. 新建即启用。确认只展开生产环境，未来三次执行间隔五分钟，首次调用响应体 `code=200`、`data.mode=internal`、`claimed=0`。鉴权失败可能返回 HTTP 200 且信封 `code=401`，必须检查响应体。验收通过后，将生产 OA 全部实例切到 `OA_PUBLISH_SCHEDULER=external` 并重启，核对旧实例退出、返回 `mode=external`，仅 Tickd 触发首次定时提交。切换期间两个模式可能并存，同一版本仅可领取一次。验收不新增真实群发。
4. 结合执行记录核对 `data.due`（本轮开始时到期）、`claimed`（已进入提交）、`failed`（复核或执行异常，含暂停、待重试和结果未知）、`backlog`（扫描截止时间内仍待领取）。每页 40 项，按到期时间和 ID 翻页，每组最多并发 4 项。已领取后结果未知可同时计入失败，最终结果以 OA 任务为准。积压在下一轮继续扫描。
5. 异常时先恢复 OA 全部实例为 `internal` 并确认内部扫描恢复，再暂停 Tickd。核对在途任务和微信回执，禁止直接重发已提交、部分成功或结果不明的批次。
