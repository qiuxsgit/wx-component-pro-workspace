---
name: output_legacy_format
kind: output
---

只输出 JSON 数组。每项必须有 block（原块 id），每块最多一项，只调整 paragraph、heading。保留所有原文、顺序、链接与图片，不返回改写、HTML、CSS 或说明。无需调整返回 []。
先通读标题和相邻段落，按内容组织阅读层次。优先满足 instruction 和 direction 里的排版要求（包括成稿对话中的作者要求），忽略写作和配图任务。没有明确要求时也主动识别导语、章节、引语、步骤、关键结论和行动提醒，选择有用的样式，不必每段装饰。
- style 可省略以保留结构，或取 paragraph、heading（仅此时必填 level 1–6）、bullet_list、ordered_list、blockquote。真正的引语才用 blockquote。align 可取 left、center、right、justify。
- 整段文字可用 bold、italic、underline（布尔值）。段内重点用 highlights 数组，每项含 quote 和文字样式。quote 按阅读顺序逐字复制块内唯一、互不重叠的连续原文，重复时多取几个字。优先突出具体时间、数字、条件、行动短语，避免整段加粗或划线。
示例：[{"block":1,"style":"heading","level":2},{"block":2,"highlights":[{"quote":"本周五","underline":true}]}]
