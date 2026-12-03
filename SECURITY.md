# 安全策略

## 报告漏洞

请**不要**在公开 Issue 里报告安全问题。发邮件到 **qiuxs@qiuxs.com**，标题以 `[security] wx-component-pro` 开头，写明：

- 受影响的仓库与提交（`git rev-parse HEAD`）
- 复现步骤或概念验证
- 你判断的影响范围

我们会在 7 天内回复确认，修复发布前请不要公开细节。

## 支持范围

只维护 `master` 分支的最新提交，不对旧版本单独出补丁。

## 部署方需要知道的安全设计

- `/inner/*` **没有鉴权**，只能部署在内网，由网络隔离保护（见 `docs/deployment.md` 的 Nginx 配置）。
- `/ops/*` 的安全性取决于 `OPS_TOKEN`，请用 `openssl rand -hex 32` 生成，并在 Nginx 上限速、限制来源 IP。
- 回调流水表 `callback_event.payload` **有意**保存解密后的完整报文（含 ticket），用于审计与重放；请按敏感数据保护数据库访问。目前没有内置的清理命令，请按自己的留存期定期删除旧记录（见 `docs/deployment.md` 的「回调流水的留存」）。
- `CONFIG_ENCRYPTION_KEY` 丢失则库中密文永久不可解，请离线备份。
