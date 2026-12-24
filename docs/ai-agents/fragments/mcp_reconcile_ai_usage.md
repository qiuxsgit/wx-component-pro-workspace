---
name: mcp_reconcile_ai_usage
kind: tool
---

申请核对异常结算。tenant_id 为工作空间编号字符串，id 为待核对点数流水编号字符串。已核实图片无费用时传 release=true 并省略 usage。否则传 release=false 与 usage 数组，每项包含阶段序号 index、文本用量 usage（input_hit、input_miss、output）或图片用量 image_usage，可附 service_tier。只使用已核实的用量。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
