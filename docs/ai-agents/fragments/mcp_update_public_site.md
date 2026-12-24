---
name: mcp_update_public_site
kind: tool
---

申请按字段更新官网信息。platform_name 为品牌，wechat_name 和 wechat_guide 为公众号名称与引导语，icp_number、icp_url、police_number、police_url 为备案编号与查询网址。省略的字段保持原值。须提供 reason 说明原因。仅创建五分钟有效的请求，请将 admin_path 和 confirmation_id 交给签发人在管理端确认。未经确认不会执行，不要报告为已完成。
