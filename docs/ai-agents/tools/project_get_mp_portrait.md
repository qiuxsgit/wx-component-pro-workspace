---
name: project_get_mp_portrait
kind: tool
---

查询小程序截止日的新增用户和活跃用户聚合画像，按地区、性别、设备等维度分别统计。可用字符串 appid 指定账号，获准按项目筛选时可传字符串 project_id，省略项目则覆盖授权账号范围。end 为北京时间截止日（YYYY-MM-DD，含当日），默认且最晚为昨天。只查当天快照，不传 days。page 为页码（1 至 1000000，默认 1），limit 为每页条数（1 至 50，默认 20）。
