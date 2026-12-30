---
name: project_get_ad_revenue
kind: tool
---

查询小程序广告收益。必传 scope，publisher 表示自营，ads 表示代运营。必传 view，metric 查两期指标及变化，trend 查逐日趋势，仅这两项必传 metric，可选 income 收入（元）、exposure 曝光量、ecpm 千次曝光收益（元）、ctr 点击率（百分数）。contributions 查贡献，必传 group。按广告位分组用 group=slot，不传 slot。按账号分组用 group=account，可传字符串 slot，取同范围同周期广告位分组返回的标识。account 查账号明细，efficiency 查访问效率，两者必传 appid，后者还需同一账号的访问统计权限。daily 查每日明细，仅自营可用。可用字符串 appid 指定账号，获准按项目筛选时可传字符串 project_id，省略项目则覆盖授权账号范围。end 为北京时间截止日（YYYY-MM-DD，含当日），默认且最晚为昨天。days 可选 7、14、30，默认 14。仅 contributions 和 daily 可分页。page 为页码（1 至 1000000，默认 1），limit 为每页条数（1 至 50，默认 20）。
