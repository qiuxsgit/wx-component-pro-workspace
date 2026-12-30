---
name: project_get_ad_settlements
kind: tool
---

查询与所选日期相交的完整半月账单。必传 scope，publisher 表示自营，ads 表示代运营。必传 view，list 查账期、更新日和付款状态，detail 查可用明细类型，须同时传入同一账单行的 appid 和字符串 id。结算金额单位未核实，不用日报收入代替。可用字符串 appid 指定账号，获准按项目筛选时可传字符串 project_id，省略项目则覆盖授权账号范围。end 为北京时间截止日（YYYY-MM-DD，含当日），默认且最晚为昨天。days 可选 7、14、30，默认 14。page 为页码（1 至 1000000，默认 1），limit 为每页条数（1 至 50，默认 20）。
