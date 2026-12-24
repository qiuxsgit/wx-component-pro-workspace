---
name: mcp_list_unsettled_ai_jobs
kind: tool
---

按可选的工作空间字符串 tenant_id 查询尚在运行或待核对的点数流水。running 和 pending 应分别判断。截止时间为 Unix 毫秒。不执行结算。可传 limit（默认 30，最多 100）和 offset（从 0 开始），有后续时返回 next_offset。
