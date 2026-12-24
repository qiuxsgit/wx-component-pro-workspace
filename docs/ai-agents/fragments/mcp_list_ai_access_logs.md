---
name: mcp_list_ai_access_logs
kind: tool
---

按可选的工作空间字符串 tenant_id、运行标识 run_key 查询模型访问状态、请求编号和延迟。时间字段为 Unix 毫秒。不包含请求或回复正文。可传带时区的 RFC3339 时间 from 和 until，含起点、不含终点，默认最近 24 小时，最长 31 天。可传 limit（默认 30，最多 100）和 offset（从 0 开始），有后续时返回 next_offset。
