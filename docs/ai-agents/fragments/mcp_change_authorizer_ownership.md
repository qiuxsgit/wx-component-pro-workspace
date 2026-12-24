---
name: mcp_change_authorizer_ownership
kind: tool
---

申请迁移微信账号 appid。tenant_id 为目标工作空间编号字符串，明确传 null 代表解除归属。会清理原空间成员分配、密钥授权与下推配置。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
