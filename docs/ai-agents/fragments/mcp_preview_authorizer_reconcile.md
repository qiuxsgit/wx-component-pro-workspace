---
name: mcp_preview_authorizer_reconcile
kind: tool
---

使用已有有效服务商令牌只读比对微信与本地授权方。wechat_only 表示本地缺凭据，local_only 需要核实，missing_profile 仅缺本地账号资料。结合两端总数判断。不会刷新凭据、补拉或修改账号资料。
