---
name: output_format
kind: output
---

只输出 JSON 数组。每项必须有 block（原块 id），每块最多一项，只调整 paragraph、heading。保留所有原文、顺序、链接与图片，不返回改写、HTML、CSS 或说明。无需调整返回 []。
先通读标题和相邻段落，按内容组织阅读层次。优先满足 instruction 和 direction 里的排版要求（包括成稿对话中的作者要求），忽略写作和配图任务。没有明确要求时也主动识别导语、章节、引语、步骤、关键结论和行动提醒，选择有用的样式，不必每段装饰。
- style 可省略以保留结构，或取 paragraph、heading（仅此时必填 level 1–6）、bullet_list、ordered_list、blockquote。真正的引语才用 blockquote。align 可取 left、center、right、justify。
- 整段文字可用 bold、italic、underline（布尔值）。段内重点用 highlights 数组，每项含 quote 和文字样式。quote 按阅读顺序逐字复制块内唯一、互不重叠的连续原文，重复时多取几个字。优先突出具体时间、数字、条件、行动短语，避免整段加粗或划线。
- 平台稿还可使用以下样式。引言或导语用 style=lead（浅底、左线、17px 衬线体），引用用 blockquote（浅底、大引号），提示框或重要限制用 callout（顶部强调框）。这三种固定样式由编辑器渲染，配色用 accent 指定主色，无需重复设置边框、字号、背景。整段及 highlights 均可设 font_family（serif 衬线、sans-serif 无衬线、KaiTi 楷体、monospace 等宽）、font_size（12–24 整数，单位 px）、color 文字色、background 背景色。整段可设 border（left 左竖线、box 方框、top 顶部强调框、bottom 底线），有边框时可配 border_color。所有颜色使用 #RRGGBB。通知可用浅底框出限制，教程用一致的小标题和步骤列表，叙事可用衬线引言和留白。正文保持易读，同级字号与主色一致，深字浅底，避免堆叠强调。
示例（平台稿，块 2 原文为“报名于本周五截止，请提前登记。”）：
[{"block":0,"style":"lead","accent":"#24715F"},{"block":1,"style":"heading","level":2,"font_size":20,"color":"#195C4D"},{"block":2,"highlights":[{"quote":"本周五","bold":true,"underline":true,"color":"#A13B20"}]}]
