---
name: project_update_project_profile
kind: tool
---

先用 read_project_profile 读取档案，再提交字符串 project_id、刚读取的整数 version 和至少一个顶层字段。可改 positioning（产品定位）、target_users（目标用户）、core_features（核心功能）、selling_points（产品卖点）、brand_tone（品牌调性）和 precautions（注意事项）。每项为不超过 4000 个 Unicode 码点的纯文本，空字符串清空，省略保留，不能传 null。成功返回 project_id 和新 version。版本冲突时重新读取并核对差异，禁止自动覆盖。
