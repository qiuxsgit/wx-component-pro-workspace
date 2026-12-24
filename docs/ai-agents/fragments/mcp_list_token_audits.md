---
name: mcp_list_token_audits
kind: tool
---

按可选的目标 appid 查询微信令牌调用审计。token_kind 为 1 服务商、2 授权方。action 为 1 取用、2 人工重取、3 向微信取号。按 result_code 和 request_id 定位异常。可传带时区的 RFC3339 时间 from 和 until，含起点、不含终点，默认最近 24 小时，最长 31 天。可传 limit（默认 30，最多 100）和 offset（从 0 开始），有后续时返回 next_offset。
