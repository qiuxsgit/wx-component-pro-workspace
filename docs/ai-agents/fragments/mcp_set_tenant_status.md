---
name: mcp_set_tenant_status
kind: tool
---

申请启停工作空间。tenant_id 为工作空间编号字符串，status 为整数，0 停用，1 启用。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
