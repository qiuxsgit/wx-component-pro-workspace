# 微信扫码授权手机落地页实施计划

> 使用 `superpowers:executing-plans` 执行本计划，按步骤记录测试结果。

**目标**　让手机微信扫码回跳显示已确认的独立落地页。

**架构**　保留 `GET /api/v1/auth/wechat/scan/callback` 和原有 303 结果跳转。Go 在清理授权参数后的请求中渲染 HTML 与内置品牌，页面通过现有公开配置接口单独更新品牌。桌面轮询和微信授权处理沿用现有逻辑。

**技术**　Go、Gin、`html/template`、原生 CSS 和 JavaScript。

**设计**　[微信扫码授权手机落地页设计稿](../specs/2026-12-06-mobile-wechat-authorization-design.md)

## 约束与评审要点

- 在当前 `develop` 分支与工作树实现。保留回调域名、权限复核、幂等、日志脱敏和桌面轮询。响应继续带 `Referrer-Policy: no-referrer` 和 `Cache-Control: no-store`。
- 扫码记录只写入 `pending`、`failed`、`succeeded`、`expired` 四种结果。缺失或未知 `result` 时显示过期，公开页不回显原参数。故障时手机可能先收到 `failed`，失败页指引按原扫码弹窗提示继续。
- 页面通过同源 `GET /api/public/v1/site` 读取 `platform_name` 与 `icon_url`，用 `credentials: 'omit'`、`cache: 'no-store'`，品牌加载失败仍可读结果。没有图标或图标加载失败时保留工作台默认内置图标。标题和 favicon 随品牌更新。
- 独立页面以手机为主，320px 无横向滚动。双层水波纹只在 `pending` 状态运行，减少动态效果时显示静态圆环。

## 实现与验收

- [x] 在 `wx-component-pro-server/internal/userapi/scan_test.go` 添加 `TestScanPhoneResult`，经已注册路由验证四种状态、默认过期、媒体类型、标题、缓存及来源策略。在现有 `TestScanWithoutMobileSession` 中跟随 303，验证回跳渲染与桌面结果一致。运行 `go test ./internal/userapi -run 'TestScan(PhoneResult|WithoutMobileSession)$'`，确认旧页面失败。
- [x] 在 `internal/userapi/scanresult.go` 定义状态文案及 `renderScanResult(c *gin.Context, status string)`，使用 Gin 的 `render.HTML` 渲染独立模板 `scanresult.html`。在 `internal/userapi/scan.go` 中把纯结果分支接到渲染函数。将 `wx-component-pro-console/src/assets/brand.png` 的同版 PNG 拷入服务端 `internal/userapi/scanresult-brand.png`，随 HTML 内嵌。默认品牌资产更新时一并同步该副本。模板复用已确认原型的手机区域、四色结果和动画。将配置名称写入文本和标签标题，预加载成功后同时替换图标与 favicon。使用页面的 `no-referrer` 声明约束随后发出的资源请求。
- [x] 重跑两项回归并执行 `gofmt -l .`、`go vet ./...`、`golangci-lint run`、`go test ./...`。在浏览器打开真实 Go 路由，验证 320/393/430px、默认与自定义品牌、图标加载失败、长站名、波纹与减少动态效果，核对页面与确认稿。
- [x] 核对代码地图和工作树变更。保持已存在的并行改动独立。

## 评审与验证记录

- Claude 联合评审的实施前问题已处理。计划明确了四种既有状态、故障时的通用提示、内置图的存放位置及响应头验证。
- 独立代码复核无阻塞项。工作台 Nginx 继承 `strict-origin` 响应头，Go 结果页的 `meta` 声明对资源请求使用 `no-referrer`。真实跳转保留 303 清理参数的流程。本地浏览器验证了实际 Go 路由及匿名品牌请求，品牌配置和异常由测试数据模拟。
