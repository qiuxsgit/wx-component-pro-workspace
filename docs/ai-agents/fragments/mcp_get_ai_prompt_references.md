---
name: mcp_get_ai_prompt_references
kind: tool
---

按提示词字符串 id 查询引用它的 Agent，包括按角色绑定的固定片段。可传 limit（默认 30，最多 100）和 offset（从 0 开始），有后续时返回 next_offset。
