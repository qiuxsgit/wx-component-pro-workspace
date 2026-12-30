---
name: project_get_ad_units
kind: tool
---

查询小程序广告单元和广告位。必传 scope，publisher 表示自营，ads 表示代运营。必传 view，units 查单元明细，可用 slot 筛选本域有效广告位，days 可选 7、14、30，默认 14。inventory 只查自营截止日广告位清单，不传 days 和 slot。可用字符串 appid 指定账号，获准按项目筛选时可传字符串 project_id，省略项目则覆盖授权账号范围。end 为北京时间截止日（YYYY-MM-DD，含当日），默认且最晚为昨天。page 为页码（1 至 1000000，默认 1），limit 为每页条数（1 至 50，默认 20）。
