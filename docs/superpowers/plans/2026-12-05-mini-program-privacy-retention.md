# 小程序隐私指引保存期限修复计划

> 依次实现与验证以下步骤。

**目标**　客户工作台能保存填写了实际期限或留空的隐私指引。

**设计**　[小程序隐私指引保存期限修复](../specs/2026-12-05-mini-program-privacy-retention-design.md)。工作台校验输入，现有 Go 微信客户端负责编码选填字段。沿用现有 API、权限与隐私条目保存逻辑。

## 微信请求

- [x] 在 `wx-component-pro-server/pkg/wxopen/wxadev_test.go` 捕获 `SetPrivacySetting` 的请求体，断言空期限省略字段，`30天` 原样发送。运行该测试确认空值断言失败。
- [x] 在 `wx-component-pro-server/pkg/wxopen/wxadev.go` 为期限字段添加 `omitempty`。重跑聚焦测试与服务端质量检查。

## 客户工作台

- [x] 在 `wx-component-pro-console/src/pages/MPSettings.tsx` 修正字段标签并提供示例。保存前去掉首尾空格，空白正常提交，裸数字、时间戳和其他格式在现有弹窗内显示错误，合法值按去掉空格后的内容提交。`MPForms.tsx` 的共享弹窗按校验结果保持打开。
- [x] 用浏览器和模拟 API 核对错误格式、空白正常提交、条目保留与覆盖，以及微信请求失败后保留草稿并允许重试。运行工作台的类型检查、Lint、测试和构建。
