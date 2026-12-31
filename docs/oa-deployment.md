# 公众号开放平台 v1 部署

三个 OA 组件独立部署，生产对外 HTTPS。不要暴露 MySQL、Redis、应用端口或服务商 `/api/v1/internal/oa/` 到公网入口。配置凭据只写部署侧环境变量。

## 构建顺序

1. 确认公共库 `c90caee` 对应的伪版本 `v0.0.0-20261218080437-c90caeeb6139` 已在远端可下载，再构建服务商与 OA Server。维护者授权发布前不得推送。若仅本地联编，在仓外新建临时目录，在其中运行 `go work init /路径/wx-component-pro-common /路径/wx-component-pro-server /路径/wx-component-pro-oa-server`；进入相应子目录时以 `GOWORK=/临时目录/go.work` 指定它，不改 `go.mod`。
2. 分别在 OA Web、OA H5 子仓运行 `pnpm install --frozen-lockfile && pnpm build`，或使用各自 `Dockerfile`。OA Web 仅支持独立域根路径 `/`，静态资源使用 `/assets/`。H5 提供授权回跳页 `/oauth/callback` 和小程序备用网页 `/wechat-upgrade`。
3. 新库由初始化流水线在独立 MySQL 8 实例或库空间执行 `wx-component-pro-oa-server/sqls/init.sql`。OA 数据库账号仅访问 `wxcp_oa`，具备业务读写和流水线所需的 DDL 权限。配置启用持久化的 Redis；避免逐出计数器 `wxcp:oa:idseq:*`；不要用共享实例的 `FLUSHDB` 清 OA 临时状态。

## 独立工作台域名

服务商先执行本版增量 SQL。管理端「平台设置 → 系统设置」是以下地址的配置入口。保存后新请求直接生效，无需重启服务或重新构建前端。

| 配置键 | 迁移及用途 |
| --- | --- |
| `user_auth_public_origins` | 官网来源。英文逗号分隔，第一项用作工作台的官网入口。留空关闭官网登录态查询。 |
| `oa_auth_origin` | 公众号网页授权地址。填写独立 HTTPS 根地址，不含回调路径。留空暂停发起和完成网页授权。 |
| `console_origin` | 微信工作台地址。升级时从原官网设置的 `platform_setting.console_url` 复制一次，此后官网设置和系统设置共用这个键。 |
| `oa_console_origin` | 独立公众号工作台 HTTPS 地址。与微信工作台同站、不同主机、均不带端口。留空会停用公众号工作台入口。 |
| `user_auth_redirect_hosts` | 留空使用微信工作台主机。需要多主机时填完整列表，英文逗号分隔，首项用于扫码回调。 |
| `project_mcp_origin` | 留空跟随微信工作台，独立提供工作空间个人 MCP 时填其根地址。 |

升级时先执行增量 SQL，在系统设置中把原 `USER_AUTH_PUBLIC_ORIGINS` 和 `OA_AUTH_ORIGIN` 的值分别填入「官网来源」和「公众号网页授权地址」。新装时两项默认留空。先升级服务商再升级 OA 服务，确认新请求使用正确域名后移除旧环境变量。旧版服务回滚时须保留原配置。更换授权域名后，尚未完成的微信授权可能需要重新发起。

1. 准备 DNS、TLS 和两个主机的 Nginx 路由。保留现有域，先验证新域和待切换的服务版本；如需新旧并行，独立部署新配置的后端和 OA Web，勿在旧流量上先行切换单个后端。
2. 先核对微信平台回调白名单、扫码登录和 MCP 客户端。官网登录态查询只允许系统设置中列出的完整来源。
3. OA Web 独立站就绪探针使用 `/`。控制台 `/` 转控制台服务，保留现有 `/api/v1/`、`/api/public/v1/site`、流式及上传路径，禁止 `/api/v1/internal/oa/` 公网访问。新 OA 主机 `/api/oa/v1/` 原样转 OA Server，`/` 转 OA Web。不要把控制台 `/oa-entry` 交给 OA Web。
4. 所有反代保留浏览器原始 Host、Origin、方法和请求体；独立 OA 运营路由核验 Host，控制台来源须允许向固定 OA 域表单 POST（CSP `form-action`，控制台用 `strict-origin` 以保留 Origin）。交接路径关闭缓存及访问日志，禁止记录正文、Cookie 和参数。Nginx 示例见 [独立站路由片段](oa-console-nginx.md)。不转发旧 OA 地址、登录参数或微信回调票据。
5. 新域通过内部预验后统一切换外部反代，核对官网返回的 `console_url` 与新控制台一致。首次访问新域需登录一次。微信工作台、OA Web、服务商和 OA Server 必须配套切换或回滚。验证控制台内容管理进入 `/content/drafts`、五个内容子页刷新和登录恢复、账号切换、退出、H5 路径和无权响应。旧 `/content?view=…` 不再跳转，旧版未完成的交接需要从新版控制台重新发起。

## 配置及反代

| 位置 | 配置 |
| --- | --- |
| 服务商 | `MC_TYPE=redis`；`OA_INBOUND_ACCESS_KEY=ak_…` 和 `OA_INBOUND_ACCESS_SECRET` 同时设置；独立生成至少 32 字符高熵密钥。留空时不挂服务间接口，工作台不显示 OA 入口。 |
| OA Server | `PROVIDER_URL` 指向服务商内网 HTTPS 来源，`PROVIDER_ACCESS_KEY`/`PROVIDER_ACCESS_SECRET` 与服务商入站值对应；`OA_ENCRYPTION_KEY` 用独立 32 字节 hex 主密钥，不得和服务商共用；其余见子仓 `.env.example`。 |
| 统一授权域 | `/oauth/callback` 和 H5 `/assets/` 到 OA H5；`/oauth/authorize`、`/oauth/wechat/complete`、`/oauth/exchange` 与 `/jssdk/sign` 到 OA Server。勿开放运营管理接口。 |
| 公众号 H5 域 | 提供小程序备用网页 `/wechat-upgrade` 和同源 `/assets/`。与授权域共用 OA H5 构建产物，分别配置入口。 |

微信工作台容器内的 Nginx 仍负责 `/oa-entry` SPA fallback。若部署在上层反代，`proxy_pass` 不附 URI，保留签名路径。只把运营 Cookie 转发到运营入口，授权域上不使用该 Cookie。授权回跳、OAuth、JS-SDK 和服务间路由不记录请求查询串、签名头、Cookie、请求/响应正文或带参数的 Location；包括最外层访问日志、错误日志、APM 和调试代理。不要在授权域重写 `/oauth/callback` 的路径或触发二次跳转；部署边缘与 H5 服务都设置 `Referrer-Policy: no-referrer` 和 `Cache-Control: no-store`。示例（放在授权域 HTTPS `server` 块；按本地 DNS 改后端名）：

```nginx
location = /oauth/callback {
    access_log off;
    error_log /dev/null crit;
    proxy_pass http://oa-h5;
}
location /assets/ { proxy_pass http://oa-h5; }
location ~ ^/(oauth/(authorize|wechat/complete|exchange)|jssdk/sign)$ {
    access_log off;
    error_log /dev/null crit;
    client_max_body_size 16k;
    proxy_pass http://oa-server:8084;
}
location / { return 404; }
```

直接托管时，授权域用 `location = /oauth/callback { try_files /h5/oauth/callback/index.html =503; }` 提供回跳页。保留原有回跳日志和响应头限制。构建目录中的 `h5/` 不属于公开路径。

公众号 H5 域直接托管 OA H5 的 `dist/` 时，在该域独立的 HTTPS `server` 块中保留微信校验文件规则，将 `root` 指向构建产物目录，并配置以下入口。若与小程序 H5 域共用配置，先拆分域名，避免同时开放页面。

```nginx
location = /wechat-upgrade { try_files /h5/wechat-upgrade/index.html =404; }
location /assets/ { try_files $uri =404; }
location / { return 404; }
```

确认公众号 H5 域能直接显示升级提示、加载同源脚本和样式，再手动填写小程序备用网页。保留原有授权域和回跳地址。

## 二进制滚动部署

生产 Jenkins 从 OA 的 AEC 发布版领取 `.env` 和 `.lb.conf`，校验后在首台执行增量 SQL。两台 OA 的 8099 均需有备用上游，`FIREWALL_SCRIPT` 应支持 nat 和 unat，备选地址应固定返回 502。流水线在目标目录通过标准输入执行本版 server.sh 的 stop，先核验进程并摘流，确认旧进程退出后才 rsync。启动后本机 /health 通过才回流，状态复核成功才更新部署记录。单台失败会阻止下一台发布，排查时核对摘流状态和 PID，不要对不明进程发送信号。

## MCP 授权与单篇草稿升级

服务商流水线先应用本版增量，完成[两张 MCP 授权表迁移](deployment.md#mcp-授权表升级)，新增平台调用审计目标和两端的工具说明。OA 流水线在 `file-storage.sql` 之后执行 [draft-push.sql](../wx-component-pro-oa-server/sqls/draft-push.sql)。OA Server 各实例均升级后再更新 OA 编辑器，避免单篇保存请求命中旧实例。旧页面应先保留未保存内容再刷新。两个后端准备就绪后再给个人令牌开放 OA 动作。旧授权只保留原先工具。确认服务间双向签名、OA 登录交接、工具枚举、单篇版本冲突和推送前整组核对。历史推送没有原稿快照时逐篇核对全文。

### 工作台和管理端确认流程

服务商、OA Server 和两个令牌页面配套更新。服务商全部实例切换后再启用新的令牌管理页面，平台端按字符串权限键收发授权。通过工作台登录地址和管理端对外地址打开各自的确认页。不要在接入日志、埋点或错误追踪中记录确认请求号、文章正文和访问密钥。

验收时先用空权限、只读和指定账号令牌对比工具列表。使用测试账号分别验证取消、过期、撤权、跨账号拒绝和重复确认。涉及真实消息、费用、客户状态或线上版本的验证需单独安排授权。存储测试由浏览器使用服务端签发的表单直传，需核对上传回执、客户端读取和对应内部读取结果。

## 统一生图升级

按[公众号生图部署说明](deployment.md#公众号生图)协调服务商与 OA 的升级。由 OA 流水线创建 `official_image_link`。下方旧运营表迁移仅用于历史切换，不用于接管旧版在途生图任务。

## 运营数据切换

1. 先备份两库并记录两端当前镜像。服务商优先使用 `OA_SERVICE_URL`，填写 OA 服务的内部来源，不带路径或末尾斜线。生产用 HTTPS。双方复用已配的服务间密钥对，签名包含方向不同的路径，防重放分开存储。公网入口不暴露 `/internal/oa/`。OA 直接调用微信，切换前核对出口 IP 白名单。
2. 由 OA 初始化流水线执行 [init.sql](../wx-component-pro-oa-server/sqls/init.sql)。存量库升级由部署流水线执行本版增量脚本，使用 OA 库已获相应 DDL 权限的账号。禁止本机直连或手动执行。确认新旧后端已构建、切换期间暂停公众号运营写入、账号归属变更、图片回执与定时补偿。暂停发布与回复回调消费时保留可重试响应，排空在途请求。
3. 由迁移流水线在旧服务商库执行 [prepare-source.sql](../wx-component-pro-oa-server/sqls/prepare-source.sql) 保护已冻结的异步任务。按[迁移命令](../wx-component-pro-oa-server/cmd/migrate-operations/README.md)预览、执行、再次预览 15 张表，确认每表 `new=0`、无差异并核对取号。图片保留在原 GFS。运营表导入后由流水线执行[文件存储迁移](deployment.md#文件存储)，两库核验通过后再切换。
4. 保持暂停期间先切 OA 服务，再切服务商，确认两端旧副本退出。核对草稿、菜单、回复、在途发布和图片任务。验证授权身份、跨空间拒绝、操作日志、未命中下推和回执幂等，再恢复入口和补偿。
5. 新库接受写入前可回滚两端镜像及配置。接受写入后，先停两端写入，对账回补新增数据、任务、发布锁与取号。禁止重放已经交给微信或模型的写请求。迁移工具不会清理任何源表。

## 上线前验收

- 初始化 `wxcp_oa`，检查 OA Server `GET /health` 在 MySQL、Redis 正常时返回 200，依赖断开时返 503。工作台所有者可为管理员授予「管理公众号开放接口访问密钥」。
- 对照[网页授权协议](oa-web-authorization.md)验收两把测试密钥、正式域上的回跳、同账号和不同账号的切换；核对代理与应用日志脱敏。
- 微信开放平台核对公众号权限集 4、公众号开发域名、第三方平台接口 IP 白名单；公众号网页授权分别验证关注和未关注用户，拒绝授权、UnionID 有无以及 PKCE 兑换。JS-SDK 每个实际来源用真机 `wx.config` 核验，不假设第三方平台父域覆盖子域。
- 用无持久业务数据的本地 MySQL/Redis 运行 `go test -race -tags integration ./...`（变量见 OA Server README）。微信身份和 JS-SDK 票据在自动化测试中用模拟响应，不构成真实微信验收。
