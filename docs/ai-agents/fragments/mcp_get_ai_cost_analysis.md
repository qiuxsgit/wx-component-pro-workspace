---
name: mcp_get_ai_cost_analysis
kind: tool
---

按可选的工作空间字符串 tenant_id、运行标识 run_key 统计模型成本与实扣点数。按结算编号去重，只计已结算项。unknown_count 记录未知成本的轮次，不能视为零成本。可传带时区的 RFC3339 时间 from 和 until，含起点、不含终点，默认最近 24 小时，最长 31 天。
