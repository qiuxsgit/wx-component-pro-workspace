---
name: mcp_get_image_model
kind: tool
---

查询全局生图模型编号和计费模型的生图候选状态。model_id 为 null 表示停用。reason 区分适配器未启用、缺少密钥、无生效价格、当前版本已停用、非图片计费、仅支持按张及规格无法匹配。结合 list_model_prices 核对具体版本。
