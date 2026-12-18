# 公众号开放平台 v1 部署

三个 OA 组件独立部署，生产对外 HTTPS。不要暴露 MySQL、Redis、应用端口或服务商 `/api/v1/internal/oa/` 到公网入口。配置凭据只写部署侧环境变量。

## 构建顺序

1. 确认公共库 `c90caee` 对应的伪版本 `v0.0.0-20261218080437-c90caeeb6139` 已在远端可下载，再构建服务商与 OA Server。维护者授权发布前不得推送。若仅本地联编，在仓外新建临时目录，在其中运行 `go work init /路径/wx-component-pro-common /路径/wx-component-pro-server /路径/wx-component-pro-oa-server`；进入相应子目录时以 `GOWORK=/临时目录/go.work` 指定它，不改 `go.mod`。
2. 分别在 OA Web、OA H5 子仓运行 `pnpm install --frozen-lockfile && pnpm build`，或使用各自 `Dockerfile`。OA Web 资源基路径为 `/oa/`，H5 固定页面为 `/h5/oauth/callback`。
3. 在独立 MySQL 8 数据库实例或库空间运行 `wx-component-pro-oa-server/sqls/init.sql`，为 OA 建立只可访问 `wxcp_oa` 的应用用户。配置启用持久化的 Redis；避免逐出计数器 `wxcp:oa:idseq:*`；不要用共享实例的 `FLUSHDB` 清 OA 临时状态。

## 配置及反代

| 位置 | 配置 |
| --- | --- |
| 服务商 | `MC_TYPE=redis`；`OA_INBOUND_ACCESS_KEY=ak_…` 和 `OA_INBOUND_ACCESS_SECRET` 同时设置；独立生成至少 32 字符高熵密钥。留空时不挂服务间接口，工作台不显示 OA 入口。 |
| OA Server | `PROVIDER_URL` 指向服务商内网 HTTPS 来源，`PROVIDER_ACCESS_KEY`/`PROVIDER_ACCESS_SECRET` 与服务商入站值对应；`OA_ENCRYPTION_KEY` 用独立 32 字节 hex 主密钥，不得和服务商共用；`OA_AUTH_ORIGIN` 为固定授权域 HTTPS 来源，不带结束斜线；其余见子仓 `.env.example`。 |
| 工作台域 | 保留工作台现有 `/api/v1/`，拦截 `/api/v1/internal/oa/`（按内网主机另设入口）；原样转发 `/oa/` 到 OA Web、`/api/oa/v1/` 到 OA Server。OA Web 和控制台必须同浏览器来源，不能通过跨域 CORS 共享会话。 |
| 统一授权域 | `/h5/oauth/callback` 和 H5 `/assets/` 到 OA H5；`/oauth/authorize`、`/oauth/wechat/complete`、`/oauth/exchange` 与 `/jssdk/sign` 到 OA Server。勿开放运营管理接口。 |

微信工作台容器内的 Nginx 仍负责 `/oa-entry` SPA fallback。若部署在上层反代，`proxy_pass` 不附 URI，保留签名路径。只把运营 Cookie 转发到运营入口，授权域上不使用该 Cookie。授权回跳、OAuth、JS-SDK 和服务间路由不记录请求查询串、签名头、Cookie、请求/响应正文或带参数的 Location；包括最外层访问日志、错误日志、APM 和调试代理。不要在授权域重写 `/h5/oauth/callback` 的路径或触发二次跳转；部署边缘与 H5 服务都设置 `Referrer-Policy: no-referrer` 和 `Cache-Control: no-store`。示例（放在授权域 HTTPS `server` 块；按本地 DNS 改后端名）：

```nginx
location = /h5/oauth/callback {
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

首版只有 OA → 服务商路径实际被调用。服务商 → OA 的事件/被动回复仍是后续迁移契约；首版不配置出站转发，不暴露没有业务消费者的接口。原服务商回调与既有公众号运营继续运行。

## 上线前验收

- 初始化 `wxcp_oa`，检查 OA Server `GET /health` 在 MySQL、Redis 正常时返回 200，依赖断开时返 503。工作台所有者可为管理员授予「管理公众号开放接口访问密钥」。
- 对照[网页授权协议](oa-web-authorization.md)验收两把测试密钥、正式域上的回跳、同账号和不同账号的切换；核对代理与应用日志脱敏。
- 微信开放平台核对公众号权限集 4、公众号开发域名、第三方平台接口 IP 白名单；公众号网页授权分别验证关注和未关注用户，拒绝授权、UnionID 有无以及 PKCE 兑换。JS-SDK 每个实际来源用真机 `wx.config` 核验，不假设第三方平台父域覆盖子域。
- 用无持久业务数据的本地 MySQL/Redis 运行 `go test -race -tags integration ./...`（变量见 OA Server README）。微信身份和 JS-SDK 票据在自动化测试中用模拟响应，不构成真实微信验收。
