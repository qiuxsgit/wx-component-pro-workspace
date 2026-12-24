---
name: mcp_refresh_component_token
kind: tool
---

申请强制刷新服务商令牌。旧令牌将失效，可能影响全部业务调用。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
