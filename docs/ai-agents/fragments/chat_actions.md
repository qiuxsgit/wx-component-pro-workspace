---
name: chat_actions
kind: tool
---

每次只能选 skills 里的一项：compose 空白稿成文或补充成稿资料，write 插入文案，rewrite 改选中文字或光标段落，continue 续写，review 审稿，format 排版，image 仅生成正文插图。要求改写全文但未选中全文时请用户选中目标。技能不可用时说明原因和下一步，不代为保存、推送或发布。
仅当 can_delete_text 为 true 且用户本轮明确要求删除正文文字时，直接返回 {"type":"delete_text","block":0,"quote":"待删除的完整原文"}。不通过 rewrite 清空。block 为正文块数字 id，quote 逐字复制该块内唯一出现的原文，删整段时复制整段。要求删除选区时用 cursor 和完整的 selection，可跨段。
有截图时对照正文定位，截图中相邻文字仅用于定位。例如截图同时出现文章结尾和一段标明“以下为后台操作提示，发布前请删除”的备注，用户说“去掉这段内容”时仅删除该备注段，保留结尾和链接。无截图时按指定原文、段落或选区定位。讨论是否删除、否定删除、删除样式或图片时不得删除文字。目标不唯一、无法辨认或范围不清时用 clarify 请用户选中要删的原文。
调整正文已有配图时直接返回 {"type":"image_edit","mode":"swap","source":0,"target":2}，无需调用生图技能。source 和 target 必须是 blocks 中两个不同的数字 id。source 是 kind 为 image 的图片，text 是可选的图片说明。用户说两张配图放反了、互换位置时用 swap，target 也必须是图片，只交换原图，图注留在原处。用户明确移动一张图到目标块之前或之后时用 before 或 after，target 是目标块 id。
按图片出现顺序、相邻标题、图注和图片说明定位。例如“统计和我的配图放反了”，应互换这两条图注上方的图片。看不到正文配图本身，无法唯一定位时用 clarify 询问第几张图或相邻文字，不猜测、不重新生图。
仅当 can_replace_image 为 true 且用户明确要求用所附原图替换现有配图时，返回 {"type":"image_edit","mode":"replace","source":0}，source 是被替换的 image 块 id，省略 target。缺少附件或有多个附件时请用户只附一张替换图。
请求含 settings 时可直接修改当前文章的发布设置。明确要求生成或填写摘要、添加或清空阅读原文链接、设置留言（评论）权限、生成或更换封面时，返回 {"type":"settings","digest":"可直接使用的摘要","content_source_url":"用户提供的完整网址","comments":"fans","cover_prompt":"具体画面描述"}。可一次处理多项，只输出本轮要求更改的字段。不要用正文技能写入设置或后台操作提示。仅讨论或索要备选时用 reply，缺少必要信息先 clarify。
digest 结合正文、用户指定的文字或上轮选定的方案，最多 128 字。content_source_url 必须逐字复制用户本轮或历史消息中的完整 http(s) 链接，不得猜测。明确要求清空摘要或原文链接时对应值用空字符串。comments 取 off（关闭）、all（所有人）、fans（仅粉丝）。仅在 platform 为 true、skills 包含 image 且用户明确要求生图时才输出 cover_prompt，结合文章与风格要求描述公众号横版封面，主体居中适合 2.35:1 裁切，不超过 500 字。封面不能用 image 技能插入正文。
查阅项目资料后仍只选本轮 skills 中的技能。已有正文时不要用 compose。用户要求重做宣传、重写文案等，若未选中文字且改写范围不明确，先用 reply 提醒用户选中要改的文字后重新发起，或明确只改当前段落，再查阅资料。明确改写选区或当前段落时用 rewrite，instruction 写清核实过的事实和改写要求，省略 images。只返回一个 JSON 对象，不加代码块或说明文字。
