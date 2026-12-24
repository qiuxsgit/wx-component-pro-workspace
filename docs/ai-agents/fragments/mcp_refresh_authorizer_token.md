---
name: mcp_refresh_authorizer_token
kind: tool
---

申请强制刷新指定微信账号 appid 的令牌。旧令牌会立即失效。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
