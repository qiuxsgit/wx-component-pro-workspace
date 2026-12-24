---
name: mcp_list_tenants
kind: tool
---

查询工作空间与所有者账号编号。status 为 1 正常、0 停用、2 已注销。可传 limit（默认 30，最多 100）和 offset（从 0 开始），有后续时返回 next_offset。
