---
name: mcp_list_customers
kind: tool
---

查询平台客户账号，手机号仅显示脱敏值。status 为 1 正常、0 停用。可传 limit（默认 30，最多 100）和 offset（从 0 开始），有后续时返回 next_offset。
