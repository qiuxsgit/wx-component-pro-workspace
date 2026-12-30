---
name: project_get_key_permissions
kind: tool
---

传入字符串 key_id 查询访问密钥在可见账号上的实际权限。bindings 按策略代码列出可见 AppID。accounts 中 allowed 为当前可用操作，denied_by 按操作列出显式拒绝来源，unavailable 为当前条件不满足的操作。显式拒绝优先。
