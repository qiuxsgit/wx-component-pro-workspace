---
name: mcp_list_tenant_credit_ledger
kind: tool
---

按工作空间字符串 tenant_id 查询点数流水，按创建时间筛选。kind 为 run 时 points 是消费量，为 adjust 时是有符号调整量。时间字段为 Unix 毫秒。可传带时区的 RFC3339 时间 from 和 until，含起点、不含终点，默认最近 24 小时，最长 31 天。可传 limit（默认 30，最多 100）和 offset（从 0 开始），有后续时返回 next_offset。
