---
name: mcp_replay_callback_event
kind: tool
---

申请重放回调。id 为回调流水编号字符串，可能重复处理事件或发送消息。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
