---
name: project_get_mp_retention
kind: tool
---

按小程序查询新增用户和活跃用户各周期的留存基数、人数和留存率。可用字符串 appid 指定账号，获准按项目筛选时可传字符串 project_id，省略项目则覆盖授权账号范围。end 为北京时间截止日（YYYY-MM-DD，含当日），默认且最晚为昨天。days 可选 7、14、30，默认 14。请求中的 days 控制查询区间，结果行中的 days 表示留存周期。page 为页码（1 至 1000000，默认 1），limit 为每页条数（1 至 50，默认 20）。
