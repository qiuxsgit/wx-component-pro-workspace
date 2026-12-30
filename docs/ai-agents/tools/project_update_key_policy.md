---
name: project_update_key_policy
kind: tool
---

按精确代码 code 修改自定义访问密钥策略。传当前正整数 version、名称 name、完整策略正文 document 和可选备注 remark，省略备注会清空。document 的 Version 为字符串 1，Statement 数组每项含 Effect（Allow 或 Deny）和 Action 操作代码数组。必须有权管理所有关联账号。已绑定的策略需本人打开 confirm_url 确认，用 request_id 查询 get_mcp_operation_result。
