---
name: project_run_writing_assistant
kind: tool
---

在工作台确认后调用本空间已配置的写作助手并按实际用量结算。operation 支持 write、continue、review、format、compose，request_id 为小写 UUID。instruction 传用户原话，blocks 为有序段落数组，每项有数字 id、kind 和 text。通过 get_mcp_operation_result 查询结果，不自动覆盖稿件。返回确认链接和请求号，须由本人在工作台核对并确认，收到请求号不代表操作已完成。
