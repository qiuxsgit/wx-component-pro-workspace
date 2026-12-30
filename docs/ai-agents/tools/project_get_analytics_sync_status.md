---
name: project_get_analytics_sync_status
kind: tool
---

只读查询已同步统计的覆盖情况，不触发同步。必传 scope 和 view。scope 可选 mp 小程序、oa 公众号、publisher 自营广告、ads 代运营广告。summary 查本期和上期核心日统计覆盖、更新时间、授权账号数与实际纳入数，accounts 查账号名称、AppID、可读类别和已知缺口。可用字符串 appid 指定账号，获准按项目筛选时可传字符串 project_id，省略项目则覆盖授权账号范围。end 为北京时间截止日（YYYY-MM-DD，含当日），默认且最晚为昨天。days 可选 7、14、30，默认 14。projects 列出可筛选的项目编号和名称，需项目筛选授权，仅接受 scope、view 和分页参数。仅 accounts 和 projects 可分页。page 为页码（1 至 1000000，默认 1），limit 为每页条数（1 至 50，默认 20）。ok 只表示已检查的可读类别正常，专题完整性以专题查询为准。
