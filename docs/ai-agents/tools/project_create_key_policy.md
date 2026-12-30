---
name: project_create_key_policy
kind: tool
---

创建工作空间自定义访问密钥策略，传唯一代码 code、名称 name、策略正文 document 和可选备注 remark。代码创建后不可改。document 的 Version 为字符串 1，Statement 为非空数组，每项含 Effect（Allow 或 Deny）和非空的 Action 操作代码数组。可用操作见 list_key_policies。创建不会绑定密钥。
