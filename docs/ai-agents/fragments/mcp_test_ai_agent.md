---
name: mcp_test_ai_agent
kind: tool
---

申请付费测试指定 Agent。id 为 Agent 编号字符串。由管理员在页面核实价格并自行填写测试文本，平台承担实际模型费用。不会返回模型正文。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
