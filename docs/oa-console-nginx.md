# 独立工作台边缘路由示例

下面是用于合并进现有 HTTPS 虚拟主机的片段，不是可直接覆盖配置目录的完整文件。使用部署侧的域名、证书、K3s 入口 upstream 和现有安全头；示例 `console.example.com`、`oa.example.com` 仅作说明。K3s Ingress 必须先按 [部署说明](oa-deployment.md) 配好两个 Host。若上游为 HTTPS，沿用原有 SNI、证书校验和可信来源 IP 配置。

## 新控制台

沿用当前控制台的反代、上传限制、流式配置与内部接口拦截，移除旧的 OA Web 和运营接口转发。以下 `location` 与原有规则合并，控制台的 `form-action` 如有限制需显式允许 OA 来源。不要用 `no-referrer` 让表单 POST 的 Origin 变为 null。

```nginx
location ^~ /api/v1/internal/oa/ { return 404; }
location ^~ /api/oa/ { return 404; }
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

通过 Host 路由到独立站和 OA Server。运营 API 前缀优先于页面兜底，禁止其他 API 和 H5 授权路径。Ingress 不得重写 Host 或路径。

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

OA Server 到服务商的内部 `POST /api/v1/internal/oa/operations` 需容纳 Base64 编码后的上传，内部反代建议允许 20 MiB，并保留流式响应。不要在公网开放该内部接口。

## 旧域过渡

仅替换旧站确认属于普通页面的路由，保留原授权回调、内部接口拦截和客户端 API 路径，不做全站 301。旧的 OA 资源和 API 不得被页面重定向命中。由控制台在新主机登录后重新检查权限；不复制、扩大 Cookie 域。若存在 `^~ /oa/`，需先调整其优先级。普通页丢弃查询串，带参数的回调必须单独保留。

```nginx
location = / { return 302 https://console.example.com/; }
location = /login { return 302 https://console.example.com/login; }
location = /oa/ { return 302 https://oa.example.com/; }
location ~ "^/oa(/tenants/[1-9][0-9]{0,18}/authorizers/[A-Za-z0-9_-]{1,32}(?:/docs|/access-keys)?)/?$" {
    return 302 https://oa.example.com$1;
}
location ~ "^/tenants(?:/[1-9][0-9]{0,18}(?:/authorizers/[A-Za-z0-9_-]{1,32})?)?/?$" {
    return 302 https://console.example.com$uri;
}
```

旧 `/oa-entry` 有结构化参数时应仅重建 `tid`、`appid`、`page`，不能原样转发任意 `$args`。可在旧控制台 `server` 增加：

```nginx
location = /oa-entry {
    access_log off;
    error_log /dev/null crit;
    if ($arg_tid !~ "^[1-9][0-9]{0,18}$") { return 400; }
    if ($arg_appid !~ "^[A-Za-z0-9_-]{1,32}$") { return 400; }
    if ($arg_page !~ "^(overview|docs|access-keys)$") { return 400; }
    return 302 https://console.example.com/oa-entry?tid=$arg_tid&appid=$arg_appid&page=$arg_page;
}
```

发布前校验实际合并后的配置而非仅校验上述片段。配置中心只发布包含本次差异的测试版本，部署后核对实际加载版本和新旧路由；不要以 HTML 200 代替 API 验收。
