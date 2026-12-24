---
name: mcp_upsert_model_billing
kind: tool
---

按 provider_name 与上游 model 新建或修改计费模型。先查询现有配置，确认提供商和型号。markup 为至少 1 的十进制字符串，更新时沿用原倍率，除非用户指定。省略 model_name 或 image_adapter 可保留原值。适配器可选 openai、seedream、toapis，空字符串停用生图能力。此操作不切换全局模型。
