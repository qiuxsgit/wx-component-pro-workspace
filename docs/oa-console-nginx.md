# 独立工作台边缘路由示例

以下片段适用于两个工作台共用上游入口的部署。合并到现有 HTTPS 虚拟主机时，沿用部署侧的域名、证书和安全头。示例中的 `cluster_entry` 代表按 Host 分流的上游，需先按[部署说明](oa-deployment.md)配置两个工作台的路由。若上游为 HTTPS，沿用原有 SNI、证书校验和可信来源 IP 配置。

## 新控制台

沿用当前控制台的反代、上传限制、流式配置与内部接口拦截，移除旧的 OA Web 和运营接口转发。以下 `location` 与原有规则合并，控制台的 `form-action` 如有限制需显式允许 OA 来源。不要用 `no-referrer` 让表单 POST 的 Origin 变为 null。

```nginx
location ^~ /api/v1/internal/oa/ { return 404; }
location ^~ /api/oa/ { return 404; }
location ^~ /oa/ { return 404; }
location = /oa-entry {
    access_log off;
    error_log /dev/null crit;
    proxy_cache off;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Forwarded-Proto https;
    proxy_pass https://cluster_entry;
}
```

## 新公众号工作台

通过 Host 路由到独立站和 OA Server。运营 API 前缀优先于页面兜底，禁止其他 API 和 H5 授权路径。上游入口不得重写 Host 或路径。

```nginx
proxy_set_header Host $host;
proxy_set_header X-Real-IP $remote_addr;
proxy_set_header X-Forwarded-For $remote_addr;
proxy_set_header X-Forwarded-Proto https;
location ^~ /api/oa/v1/ {
    access_log off;
    error_log /dev/null crit;
    proxy_cache off;
    proxy_pass https://cluster_entry;
    location ~ ^/api/oa/v1/tenants/[0-9]+/authorizers/[A-Za-z0-9_-]+/operations/ {
        client_max_body_size 12m;
        proxy_read_timeout 100s;
        proxy_buffering off;
        proxy_pass https://cluster_entry;
    }
}
location ^~ /api/ { return 404; }
location ^~ /oauth/ { return 404; }
location ^~ /jssdk/ { return 404; }
location / { proxy_pass https://cluster_entry; }
```

素材文件直接交 OA Server 处理。OA Server 到服务商的内部文本模型调用需保留流式响应。不要在公网开放 `/api/v1/internal/oa/` 或 `/internal/oa/`。

## 切换验证

控制台只通过当前主机的 `/oa-entry` 发起登录交接。旧 OA 路径和旧主机的交接参数不转发。保留其他业务的授权回调和内部接口拦截。

发布前校验实际合并后的配置而非仅校验上述片段。确认配置中心的发布差异仅包含本次变更。部署后核对实际加载版本和新旧路由，分别验收页面和 API。
