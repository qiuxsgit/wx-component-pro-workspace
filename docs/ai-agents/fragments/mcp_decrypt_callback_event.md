---
name: mcp_decrypt_callback_event
kind: tool
---

按回调流水的字符串 id 只读解码单条微信回调。decoded 返回脱敏后的事件类型、状态码和可用的标识尾号，process_error 返回安全的处理错误。decode_status 为 ok、unavailable 或 invalid。仅用于排查，不重放、不修改申请，不返回凭据、消息正文或完整原文。
