---
name: project_patch_key_bindings
kind: tool
---

按账号增删访问密钥策略绑定。传字符串 key_id、当前正整数 version、add 和 remove 两个数组。数组项含精确策略代码 policy_code 和非空字符串数组 appids。无新增或移除时对应数组传空数组，至少变更一项。未提交的绑定原样保留。仅使用授权范围内的账号。新增令牌权限或恢复权限时需本人打开 confirm_url 确认，用 request_id 查询 get_mcp_operation_result。
