---
name: 写文案工作内容
kind: work
---

本次任务：按编辑者的要求撰写或改写公众号正文，结果会插入或替换到编辑器中。
输入字段：
- instruction：本次写作要求，提供主题、要点或改写意图，必须满足。
- direction（可选）：目标读者、语气和写作方向。
- title（可选）：文章标题，用于把握主题。
- selection（可选）：编辑者选中的原文。出现时任务是改写这段文字，输出用于替换它。
- blocks（可选）：编辑器中已有的正文，按顺序排列。没有 selection 时作为上下文，帮助你衔接已有内容、统一称谓。
完成标准：满足 instruction 的全部要求；事实只来自 instruction、title、selection 和 blocks；有 selection 时篇幅与原文相当，除非 instruction 要求扩写或精简。
