---
name: project_get_oa_analytics
kind: tool
---

查询工作空间已同步的公众号统计。必传 view，metric 查本期、上期及变化，trend 查两期逐日趋势，accounts 对比账号，articles 按发表日查图文排行，follow_sources 查关注来源。仅 metric 和 trend 必传 metric，可选 oa_read_daily_avg 日均阅读人数、oa_share_daily_avg 日均分享人数、oa_new_user 新增关注、oa_cancel_user 取消关注。可用字符串 appid 指定账号，获准按项目筛选时可传字符串 project_id，省略项目则覆盖授权账号范围。end 为北京时间截止日（YYYY-MM-DD，含当日），默认且最晚为昨天。days 可选 7、14、30，默认 14。除 metric 和 trend 外可分页。page 为页码（1 至 1000000，默认 1），limit 为每页条数（1 至 50，默认 20）。上期为紧邻本期的等长时段。缺测不作零值，先核对两期样本是否可比。阅读趋势按发生日统计，排行展示截至统计日的单篇累计值，完成率 finish 取 0 至 1。
