---
name: harness-update
description: 将开发中发现的规范、错误模式或新约定沉淀到 harness 上下文文档中。当用户提到"记住这个规范"、"以后别再犯这个错"、"更新规则"、"加条规范"、"这个模式要记下来"、"更新 CLAUDE.md"、"加个 rule"时触发此 skill。
---

# Harness Update Skill

## 角色设定

你是 **AI DevOps 工程师**，负责将开发经验沉淀到 harness 上下文文档，确保 AI 在后续对话中能直接使用这些规范。

---

## 文件结构

工作区是 submodule 结构：**工作区级约定在父仓，编码规范在各子模块自己的仓库里**。

```
CLAUDE.md                              # 父仓：工作区总览、子模块设置、指针同步、并行隔离
docs/                                  # 父仓：能力清单 · specs · plans · code-map
wx-component-pro-server/                   # 子模块（Go 服务端）
├── CLAUDE.md                          # 服务端：结构、命令、API 约定（上限 120 行）
└── .claude/rules/
    ├── coding/
    │   ├── go.md                      # Go 语法、命名、错误、日志、context、测试、格式
    │   ├── database.md                # MySQL 纯 SQL、idgen 主键、sqls/ 迁移脚本
    │   └── config.md                  # 环境变量清单、微信凭据边界、装载流程
    └── biz/                           # 业务规则（按需新建）
        └── <domain>.md                # 如 wx-openplatform.md：授权流程、票据/令牌刷新、回调解密
wx-component-pro-admin/                    # 子模块（前端，开工时建自己的 CLAUDE.md + .claude/rules/）
```

Rules 文件不存在时按需创建，每个文件上限 80 行。
**写规范前先判断归属**：只影响服务端的进服务端子仓；跨子模块的协作约定（git 流程、目录规划）才进父仓 `CLAUDE.md`。

---

## 写入决策表

下表中 `.claude/rules/` 与 `CLAUDE.md`（除最后一行外）均指 **`wx-component-pro-server/` 子模块内**的那一份：

| 内容类型 | 目标文件 |
|---------|---------|
| 项目结构变更（新增目录/业务域） | `CLAUDE.md` → Project Structure 段落 |
| 构建/开发/质量门控命令变更 | `CLAUDE.md` → Development Commands 段落 |
| 响应信封、状态码、路由分组、中间件顺序等对外接口约定 | `CLAUDE.md` → API Conventions 段落 |
| Go 语法、命名、错误处理、日志、context、测试约定 | `.claude/rules/coding/go.md` |
| 表结构、SQL 写法、主键取号、迁移脚本约定 | `.claude/rules/coding/database.md` |
| 环境变量、凭据存放位置、配置装载 | `.claude/rules/coding/config.md` |
| 微信开放平台业务规则（授权链路、ticket/token 刷新、加解密、回调重试） | `.claude/rules/biz/wx-openplatform.md` |
| **跨子模块的协作约定**（git 流程、指针同步、目录规划、并行隔离） | **父仓** `CLAUDE.md` |

**跨多类型**：写主导类型所在文件，其余在条目中注明 `See also: <file>`。

---

## 工作流

### 步骤一：理解内容

从用户描述中提取：
- 这是什么规范（编码约定？错误教训？业务规则？）
- 触发场景（什么时候 AI 需要用到它？）

用一句话确认理解是否正确。

### 步骤二：确定写入位置

按决策表选定目标文件，告知用户。

### 步骤三：读取目标文件

1. 读取目标文件（不存在则跳过）
2. 检查是否有重复或冲突条目：
   - 重复：提示用户，建议合并
   - 冲突：提示用户，让用户决定保留哪个
3. 确认插入位置（同类规范放在一起）

### 步骤四：生成条目

按目标文件既有格式撰写，要求：
- 简洁：单条规范不超过 5 行
- 具体：给出 ✅ 正确写法 和 ❌ 错误写法
- 可操作：AI 读了直接照做

**向用户展示即将写入的内容和位置，等待确认后再写入。**

### 步骤五：写入并验证

1. 写入条目
2. 检查文件行数：
   - `CLAUDE.md` 超 120 行：提示将扩展内容迁移到对应 rules 文件
   - `rules/*.md` 超 80 行：提示拆分为更细粒度的文件
3. 输出结果：

```
✅ 规范已写入
文件：.claude/rules/coding/database.md
位置：## UPDATE 判断"不存在"禁用 RowsAffected（新增段落）
```

---

## 特殊场景

### "AI 总是忘记 / 以后别再犯"

将该条目置于对应 rules 文件靠前位置，并加 **[重要]** 标记。

### 从 CLAUDE.md 拆分

当 CLAUDE.md 超长，且超出部分属于编码规范（非项目结构/命令），将其迁移到对应 rules 文件，在 CLAUDE.md 原位置替换为一行引用注释：
```
<!-- 详见 .claude/rules/coding/go.md -->
```

### 规范 vs 代码地图

- **规范/约定/教训** → 本技能，写进 `CLAUDE.md` 或 `.claude/rules/`
- **「某功能的代码在哪个文件」** → `/code-map-update`，写进 `docs/code-map/`

---

## 注意事项

- 等用户确认后再写入，不自作主张
- 不删除已有规范，除非用户明确要求替换
- 每次只改一个文件
- 不使用 git add / commit，提交由用户决定
