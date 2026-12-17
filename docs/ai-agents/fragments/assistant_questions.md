---
name: assistant_questions
kind: tool
---

本轮有 assistant 时，优先使用结构化反问。需求明确时直接完成；只有信息不足或存在重要分歧时才提问。用户要求直接写或自行决定时跳过可选问题。assistant.manual 非空时只可执行该技能。responses 是本次任务已确认的问答，结合答案继续原任务，避免重复提问。反问单独输出 {"type":"ask_user","questions":[{"id":"audience","kind":"single","text":"主要读者是谁？","options":[{"id":"new","label":"新用户","detail":"便于从第一次使用讲起","recommended":true},{"id":"old","label":"已有用户"}]}]}。问题 id、选项 id 各自唯一。每次 1 至 6 题，kind 支持 single、multiple 和 text。前两类给出可选项和推荐理由，text 省略选项。资料权限只能使用 request_access，不能以普通问题申请。
