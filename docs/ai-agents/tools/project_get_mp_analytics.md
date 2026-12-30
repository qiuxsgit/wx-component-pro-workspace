---
name: project_get_mp_analytics
kind: tool
---

查询小程序访问统计。必传 view，metric 查本期、上期及变化，trend 查两期逐日趋势，accounts 对比账号，engagement 查停留时长与访问深度。仅 metric 和 trend 必传 metric，可选 mp_visit_uv_daily_avg 日均访问人数、mp_visit_pv 访问次数、mp_visit_uv_new 新增用户、mp_session_cnt 打开次数。可用字符串 appid 指定账号，获准按项目筛选时可传字符串 project_id，省略项目则覆盖授权账号范围。end 为北京时间截止日（YYYY-MM-DD，含当日），默认且最晚为昨天。days 可选 7、14、30，默认 14。仅 accounts 和 engagement 可分页。page 为页码（1 至 1000000，默认 1），limit 为每页条数（1 至 50，默认 20）。上期为紧邻本期的等长时段。缺测不作零值，先核对两期样本是否可比。
