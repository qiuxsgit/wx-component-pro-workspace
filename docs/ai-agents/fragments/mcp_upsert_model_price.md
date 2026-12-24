---
name: mcp_upsert_model_price
kind: tool
---

按官方定价配置一个完整版本。传入字符串 model_id、带时区的 RFC3339 生效时间 effective_at、enabled 和 meter。新价格省略 id，编辑同一模型的已有版本时传入该版本 id 并保留全部仍适用的字段。金额均为人民币十进制字符串，最多八位小数。text_token 按百万填写 input_miss_cost、input_hit_cost、output_cost。image_count 按张填写 output_image_cost，ToAPIs 生图仅用此模式。image_token 按百万填写 text_input_cost、image_output_cost 和 image_limits 的尺寸、质量及输入输出上限。分档可用 tiers，时间按北京时间，weekdays 周一为位 0，区间下限不含、上限包含，max 为 0 表示无上限。先核对型号、单位和生效时间，缺少币种换算依据或存在歧义时询问用户。保存后用 list_model_prices 回读。
