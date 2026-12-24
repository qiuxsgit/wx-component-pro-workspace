---
name: mcp_adjust_tenant_credits
kind: tool
---

申请调整工作空间点数。tenant_id 为工作空间编号字符串，points 为非零整数字符串，正数发放，负数扣减。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
