---
name: project_get_oa_read_sources
kind: tool
---

查询公众号按阅读人次统计的阅读来源。必传 view，distribution 查本期分布，comparison 对比两期，trend 查单个来源趋势，accounts 查单个来源的账号贡献。仅 trend 和 accounts 必传 source，原样使用同一范围、同一周期下分布或对比行的 id（字符串，可能是来源名称）。可用字符串 appid 指定账号，获准按项目筛选时可传字符串 project_id，省略项目则覆盖授权账号范围。end 为北京时间截止日（YYYY-MM-DD，含当日），默认且最晚为昨天。days 可选 7、14、30，默认 14。趋势不分页，其他视图可分页。page 为页码（1 至 1000000，默认 1），limit 为每页条数（1 至 50，默认 20）。来源缺行不能推断为零，趋势与分布的可用样本可能不同。关注来源另查 get_oa_analytics 的 follow_sources。
