---
name: project_preview_key_change
kind: tool
---

只读预览访问密钥授权变化。按 patch_key_bindings 的格式传字符串 key_id、正整数 version 和 add、remove 两个数组，各项含 policy_code 和 appids。也可预览自定义策略修改，传 code、正整数 version、name、document 和可选 remark。document 使用 Version 为字符串 1 的策略正文，Statement 数组每项含 Effect（Allow 或 Deny）和 Action 操作代码数组。两组参数不可混用。keys 按可见账号列出新增、移除和恢复的操作。confirmation_required 为真时，提交后需本人确认。预览不保存，不要传回 preview_version。
