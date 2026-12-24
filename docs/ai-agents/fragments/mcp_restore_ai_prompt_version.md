---
name: mcp_restore_ai_prompt_version
kind: tool
---

申请将提示词历史正文另存为新版本。id 为提示词编号字符串，version 为待恢复的版本号，expected_version 为当前版本号。将影响引用该提示词的任务。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
