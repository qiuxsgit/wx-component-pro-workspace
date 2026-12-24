---
name: mcp_list_callback_events
kind: tool
---

查询回调摘要。可按授权方 appid 筛选。process_status 为 0 已接收、1 成功、2 失败、3 跳过。无回调原文及错误正文。可传带时区的 RFC3339 时间 from 和 until，含起点、不含终点，默认最近 24 小时，最长 31 天。可传 limit（默认 30，最多 100）和 offset（从 0 开始），有后续时返回 next_offset。
