---
name: mcp_list_mcp_call_logs
kind: tool
---

查询平台 MCP 调用审计。可按字符串 token_id 筛选，包含工具、目标、结果码、请求编号和耗时，不返回参数。可传带时区的 RFC3339 时间 from 和 until，含起点、不含终点，默认最近 24 小时，最长 31 天。可传 limit（默认 30，最多 100）和 offset（从 0 开始），有后续时返回 next_offset。
