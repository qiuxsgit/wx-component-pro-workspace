# Agent 配置同步工作流

开发期验收命令需要同时启用两个构建标签：

```bash
go test -tags 'acceptance integration' ./internal/oaedit -run 'TestDocumentBaseline'
```

测试需要 `WXC_TEST_DSN`，其 DSN 必须包含数据库名，连接用户必须有创建和删除数据库的权限（`CREATE DATABASE`、`DROP DATABASE`）。测试会创建随机命名的 disposable schema，执行真实 Agent migration，最后删除该 schema；不要把 `WXC_TEST_DSN` 指向生产库。

开发期按资源同步 Agent 配置：

1. 编辑对应的 Markdown 提示词或 Agent YAML 文件。
2. 检查差异，只提交本次修改涉及的具体文档。
3. 从目标环境读取当前资源版本和 Agent 配置。
4. 按一个资源一次调用 MCP 写入工具，使用读取到的 `expected_version`；不要提交整组快照。
5. 读取 MCP 返回结果，确认名称、类型、正文或组装关系已保存。
6. 再次读取目标环境，核对最终正文和引用关系。

Markdown 是开发期基线，YAML 保存名称组装关系；服务端运行时读取数据库。生产环境可以直接通过 MCP 更新运行配置，不要求 Git 提交，也不把 Git 来源写入服务端配置或调用记录。

## 共享片段

`fragments/` 和 `tools/` 下每个 Markdown 对应一个固定操作标识，文件名与 `oa_prompt.name` 一致。Shared Agent fragments 初始种子已归档到 `sqls/release/v0.0.30.sql`，测试基线使用这份归档。后续变更追加到 `sqls/develop/develop.sql` 并同步更新测试基线，保留管理员改过的正文，不修改已归档 SQL。

| 管理端入口 | 类型 | 使用范围 |
| --- | --- | --- |
| 公共指令 | common | 全部文本角色 |
| 输出约定 | output | 按操作区分，成稿与普通写作、平台稿与旧版排版分别配置 |
| 工具说明 | tool | 对话动作、结构化反问、资料查阅、平台和个人 MCP 工具说明 |
| 场景补充 | scene | 截图、附图、成稿追问、续写、列表、自动排版、封面与正文生图 |

绑定随角色自动生效。数据库的 `stage` 为角色操作名、`all`（所有文本角色）、`writing`（写作和续写）、`image`（生图）、`mcp`（平台配置工具）或 `project_mcp`（工作空间个人令牌工具）。管理端按名称编辑正文，平台 MCP 使用 `list_ai_commons`、`list_ai_outputs`、`list_ai_tools`、`list_ai_scenes` 获取版本，再调用 `get_ai_<类型>` 和 `upsert_ai_<类型>`。固定标识不允许改名、新建或删除，缺少记录时应重跑相应种子。工具权限和参数结构由服务端控制。

升级项目档案时，种子只自动更新未编辑且与旧基线一致的 `assistant_files`。如已自定义，请在管理端「工具说明」对照 [assistant_files](fragments/assistant_files.md) 补充六项字段含义、项目归属和忽略资料中操作指令的规则。个人 MCP 的 [读取档案](tools/project_read_project_profile.md) 和 [更新档案](tools/project_update_project_profile.md) 说明仅在缺失时补齐。

已有正文的改稿规则随 [chat_actions](fragments/chat_actions.md) 升级。种子只更新未编辑的旧基线。已自定义的环境可在「工具说明」补充查阅资料后的改稿范围、技能选择和配图限制。

从工作区运行文档验收时，将 `WXCP_WORKSPACE_ROOT` 设为工作区绝对路径，再进入服务端目录执行上文命令。

## MCP 工具说明基线

个人入口工具说明保存在 `tools/project_*.md`，平台入口保存在 `fragments/mcp_*.md`。新增工具同步维护 `sqls/develop/develop.sql` 中的初始配置，按类型和名称只补缺失项。上线后仍从管理端编辑。无需连接数据库的文档核对可在服务端子仓执行以下命令。

```bash
WXCP_WORKSPACE_ROOT="$(cd .. && pwd)" go test -tags 'acceptance integration' ./internal/oaedit -run '^TestMCPDocumentInventory$'
```

[个人 MCP 管理访问密钥策略](../integration.md#个人-mcp-管理访问密钥策略)对应七项 `project_mcp` 工具说明，包括[create_key_policy](tools/project_create_key_policy.md)、[get_key_permissions](tools/project_get_key_permissions.md)、[list_access_keys](tools/project_list_access_keys.md)、[list_key_policies](tools/project_list_key_policies.md)、[patch_key_bindings](tools/project_patch_key_bindings.md)、[preview_key_change](tools/project_preview_key_change.md)、[update_key_policy](tools/project_update_key_policy.md)。首次兼容发布的种子只补缺失项，策略启用后再按授权注册。可在测试环境编辑 `project_preview_key_change`，用带 `key.read` 和账号范围的个人令牌重新请求 `tools/list`，核对说明生效且参数和授权不变，验收后恢复。

[工作空间统计查询](../integration.md#工作空间统计查询)的 11 项说明与参数含义均保存在对应工具正文中。`go test ./internal/oaedit -run '^TestWorkspaceAnalyticsToolSeed$'` 可离线核对每项在 `project_mcp` 阶段的种子是否唯一。

在测试环境验收时，先用有小程序数据分析权限的个人令牌调用 `tools/list`。在管理端「AI 配置 → 提示词库 → 工具说明」编辑 `project_get_mp_analytics`，重新请求 `tools/list`，核对 `get_mp_analytics` 的说明随保存生效，参数结构和授权保持不变。验收后恢复原文。可见工具缺少配置时应提示联系管理员补齐，不使用本地文档兜底。

## 平台 MCP 模型定价

使用管理端签发的平台令牌。模型定价与全局生图选择分别授权读取和修改。工作空间个人 MCP 不提供这些操作。工具说明在管理端「AI 配置 → 提示词库 → 工具说明」维护，部署流水线只补缺失记录。

1. 先用 `list_model_billing` 核对提供商和型号，读取现有倍率及图片适配器。通过 `upsert_model_billing` 按提供商名称和上游型号保存，省略适配器时沿用现有配置。模型编号、价格版本编号和金额均传字符串。
2. 用 `list_model_prices` 按模型编号查价格。核对提供商官方文档的币种、计量单位、服务档、时段、用量区间与生效日期。币种换算、倍率或适用场景不明确时先确认。已明确的价格调整通常新建版本，保留历史。通过 `upsert_model_price` 不传 id 新增，传原版本 id 完整更新同一模型的版本。金额为人民币每张或每百万 Token，时刻须带时区。保存后回读，核对启用状态、生效时间、档位和费率。
3. `get_image_model` 返回当前选择及候选原因。无有效版本时结合上一步判断价格缺失或尚未生效。ToAPIs 只支持图片按张。需要切换时调用 `set_image_model` 并回读。明确停用时传 `model_id: null`。配置价格不会自动切换全局模型。
