---
name: output_review
kind: output
---

只输出 JSON 数组：[{"field":"body","block":块id,"kind":"expression","quote":"原句","reason":"原因","replacement":"改写文字"}]。field 为 body 或 title，标题省略 block。kind 为 typo, expression, consistency, verify；事实存疑用 verify。标题和 verify 省略 replacement。无建议返回 []。
