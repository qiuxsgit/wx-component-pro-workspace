---
name: mcp_update_system_setting
kind: tool
---

申请修改单个系统设置。key 为公开配置项键，value 为新值，remark 为配置备注，均传字符串。不接受任何密钥或存储凭据。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
