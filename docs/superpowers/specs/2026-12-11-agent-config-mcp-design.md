# Agent 配置 MCP 设计

## 背景

当前公众号 AI 编辑能力已经支持四个固定角色，并由服务端维护人设、工作内容、规则、技能、提供商、模型和 Agent 组装关系。管理端可以编辑这些配置，但 AI 助手无法直接读取和维护配置。

本次增加平台管理 MCP，让 AI 助手能够读取和编辑 Agent 相关配置，并能创建、修改和组装 Agent。开发期以项目内文档作为提示词基线，AI 助手先修改文档并提交 Git，再通过 MCP 按资源写入测试环境，保持种子文件、测试环境和代码评审内容一致。正式环境上线后，MCP 可以直接更新运行配置，Git 提交不再是系统运行条件。

工作空间 MCP 是未来独立建设的另一项能力。本设计不把工作空间字段、工作空间 Agent、工作空间工具或工作空间权限加入平台管理 MCP。

## 目标

- 提供平台管理 MCP HTTP 端点。
- 由管理端签发、查看和吊销平台 MCP Token。
- 通过二进制权限位控制 MCP 工具下发和执行。
- 读取人设、工作内容、规则、技能、Agent、提供商和模型目录。
- 分别写入人设、工作内容、规则和技能。
- 按 Agent 名称创建或局部更新 Agent 组装关系。
- 复用现有 `oaedit` 的引用校验、提示词长度校验、启用替换、计费校验和运行时快照。
- 使用名称和版本号跨环境同步，不让文档绑定数据库 ID。
- 保持已有管理端配置和公众号运行入口的行为。

## 非目标

- 不让 MCP 管理提供商、API 地址、API Key、模型价格或连接凭据。
- 不让 MCP 删除 Agent。
- 不让删除权限删除被引用的人设、工作内容、规则或技能。
- 不建立第二套 Agent 配置表或运行时真相。
- 不在服务端记录 Git commit、文件路径、文档来源或 Git 同步状态。
- 不把项目文档作为生产运行时读取来源。
- 不实现工作空间 MCP。
- 不提供整组 Agent 配置快照同步工具。

## 已确定的设计决策

### MCP 宿主

MCP 作为 Go 服务端内置的 Streamable HTTP 端点提供。MCP 层负责协议适配、Token 认证、权限判断、工具注册、参数转换、结果封装和调用记录。业务校验和数据库写入由现有 `oaedit` 业务域负责。

MCP 不通过内部 HTTP 调用管理端接口，也不直接复制管理端的数据库写入逻辑。管理端和 MCP 共同调用 `oaedit` 的业务方法。

### 配置真相

项目内文档是开发期和测试环境的提示词基线。数据库中的已同步配置是运行时真相。

开发期更新流程如下：

1. AI 助手读取项目内 Agent 配置文档。
2. AI 助手修改一个或多个文档资源。
3. AI 助手检查差异并提交 Git。
4. AI 助手按资源调用 MCP 写入工具。
5. 服务端校验并写入数据库。
6. 新任务读取更新后的配置。

MCP 请求只携带需要写入的配置字段。服务端不接收也不保存 Git SHA、文件路径、文档内容来源或提交状态。

正式环境可以直接通过 MCP 更新数据库，不要求 Git 提交。

### 同步粒度

采用按资源逐项同步，不提供整组快照工具。每次调用只处理一个提示词资源或一个 Agent，避免长提示词和多个 Agent 组装关系超过 MCP 传输上限。

提示词正文按一次完整正文替换。局部更新指请求字段层面的合并。没有传入的字段保持当前值，不能对长正文执行服务端片段补丁。

### 工具权限

权限采用可扩展的独立二进制位。当前定义如下：

| 位 | 十进制值 | 能力 |
| --- | ---: | --- |
| 无权限 | `0` | 不允许使用任何 Agent 配置工具 |
| 读取 | `1` | 读取 Agent 相关配置 |
| 写入 | `2` | 创建、更新和组装 Agent 配置 |
| 删除 | `4` | 删除未被引用的提示词资源 |

权限位完全独立。写入位不包含读取位，删除位不包含读取位或写入位。只有写入位的 Token 可以在调用方已知名称和版本的情况下写入配置。

后续增加能力时只分配新的位，不改变已有位的含义。

MCP 初始化时根据 Token 权限动态下发工具：

- 没有读取位，不下发读取工具。
- 没有写入位，不下发写入工具。
- 没有删除位，不下发删除工具。
- 权限为 `0` 时不下发 Agent 配置工具。

服务端执行工具调用时再次根据工具名检查所需权限。客户端手工调用未下发的工具时，服务端拒绝，不进入业务层。未知工具名同样拒绝。

### 管理员角色

owner 和 admin 都可以通过管理端创建、查看和吊销平台 MCP Token，沿用现有 AI 配置管理权限。

平台 MCP Token 只用于平台 Agent 配置工具。未来工作空间 MCP 使用独立端点、独立工具集和独立权限模型。

### 更新语义

提示词资源和 Agent 都按名称定位并支持 Upsert。

- 新名称不存在时创建，初始版本为 `1`。
- 已有名称更新时必须提供 `expected_version`。
- 版本匹配时只更新请求中出现的字段。
- 未出现的字段保留当前值。
- 允许清空的数组字段可以显式提交空数组。
- 版本不匹配返回冲突，保留系统当前内容。
- 删除资源必须提供当前 `expected_version`。
- 名称在同一资源类型内唯一，重命名不通过 Upsert 工具完成。

工具不会严格拒绝 JSON 中的未知字段。参数解码只保证当前工具的必要字段存在，服务端业务层负责校验已识别字段的值。工具名称本身必须属于当前 Token 的已知工具集合，未注册工具和未知工具名均拒绝。

## 系统架构

```text
AI 助手
  ├─ 读取项目 Markdown / YAML
  ├─ 修改文档
  ├─ 提交 Git
  └─ 调用平台 MCP
        ↓
平台 MCP HTTP 端点
  ├─ Bearer Token 认证
  ├─ 权限位判断与工具集合
  ├─ 必要字段解析
  ├─ MCP 结果封装
  └─ MCP 调用记录
        ↓
     oaedit 业务域
  ├─ 名称定位与版本校验
  ├─ 局部字段合并
  ├─ 引用和角色校验
  ├─ 模型和提供商解析
  ├─ 提示词长度校验
  ├─ 启用替换和计费校验
  └─ 运行时快照
        ↓
      MySQL
```

MCP 与管理端共享 `oaedit` 业务逻辑。正在运行的任务使用启动时读取的 `AgentRuntime` 快照，配置更新只影响后续新任务。

## MCP 工具设计

### 读取工具

读取权限位为 `1` 时下发以下工具：

- `list_ai_personas`
- `get_ai_persona`
- `list_ai_works`
- `get_ai_work`
- `list_ai_rules`
- `get_ai_rule`
- `list_ai_skills`
- `get_ai_skill`
- `list_ai_agents`
- `get_ai_agent`
- `list_ai_providers`
- `list_ai_models`

列表工具返回稳定名称、当前版本、更新时间、引用数量和摘要。详情工具返回完整提示词正文或完整 Agent 组装信息。

提供商和模型工具只返回可供 Agent 选择的提供商名称、模型 ID 和展示名称，不返回 API 地址、API Key、价格、密文或其他连接凭据。

### 提示词写入工具

写入权限位为 `2` 时下发以下工具：

- `upsert_ai_persona`
- `upsert_ai_work`
- `upsert_ai_rule`
- `upsert_ai_skill`
- `upsert_ai_agent`

四个提示词资源工具分别确定 `kind`，参数使用相应资源的名称和正文。基本请求形状如下：

```json
{
  "name": "接稿编辑人设",
  "expected_version": 3,
  "content": "新的完整提示词正文"
}
```

创建至少需要 `name` 和 `content`。更新至少需要 `name`、`expected_version` 和一个可更新字段。正文字段出现时完整替换正文。服务端在合并后执行既有资源校验和所有受影响启用 Agent 的系统提示长度校验。

### Agent 组装工具

`upsert_ai_agent` 用于创建、修改和组装 Agent。可编辑字段包括：

- `name`
- `expected_version`
- `role`
- `provider_name`
- `model`
- `model_name`
- `persona_name`
- `work_name`
- `rule_names`
- `skill_names`
- `enabled`

新 Agent 至少需要名称、角色、提供商、模型、人设、工作内容和满足角色要求的技能引用。已有 Agent 通过名称和 `expected_version` 局部更新，未传字段保持当前值。`enabled` 省略时保持当前状态。

模型通过 `provider_name + model` 定位，不使用数据库 ID。`model_name` 是可选的展示名称，省略时沿用当前值或使用模型 ID。提供商和模型必须已经存在于平台配置中。

当前角色值限制为：

- `write`
- `format`
- `continue`
- `review`

角色由运行时入口定义。数据结构保留未来新增角色的扩展空间，但 MCP 不能创建当前运行时不支持的角色。

启用 Agent 时复用现有规则：

- 同一角色最多一个启用 Agent。
- 启用新 Agent 会原子替换同角色当前启用 Agent。
- 启用前校验提供商、模型、提示词引用、组装长度和计费配置。
- 停用一个 Agent 不影响其他角色。
- 已在途任务继续使用旧快照。

### 删除工具

删除权限位为 `4` 时下发以下工具：

- `delete_ai_persona`
- `delete_ai_work`
- `delete_ai_rule`
- `delete_ai_skill`

删除请求包含资源名称和当前 `expected_version`。资源仍被任一 Agent 引用时返回业务错误。MCP 不提供 Agent 删除工具。

## 项目文档协议

项目文档放在工作区根目录 `docs/ai-agents/`，采用 Markdown 保存长提示词，采用 YAML 保存 Agent 组装关系。

```text
docs/ai-agents/
├── personas/*.md
├── works/*.md
├── rules/*.md
├── skills/*.md
└── agents/*.yaml
```

### Markdown 资源

每个提示词资源一个 Markdown 文件。文件名是开发期稳定标识，front matter 保存资源名称和类型，正文保存完整提示词。

```md
---
name: 撰稿编辑人设
kind: persona
---

你是微信公众号撰稿编辑。
根据材料、作者语气和读者要完成的事，决定怎样开篇、展开和收束。
```

`kind` 只允许 `persona`、`work`、`rule`、`skill`。MCP 写入工具通过工具名称确定类型，AI 助手将资源名称和正文传入对应工具。文档不保存数据库 ID，不要求保存环境生成的版本号。调用 MCP 前由 AI 助手从系统读取当前版本并填写 `expected_version`。

### Agent YAML

Agent 文件只保存组装关系和可编辑配置，不保存数据库 ID、API 地址、API Key、价格或 Git 来源。

```yaml
name: 默认公众号编辑
role: write
provider_name: OpenAI Gateway
model: gpt-4.1
model_name: GPT-4.1
persona_name: 撰稿编辑人设
work_name: 撰稿编辑职责
rule_names:
  - 材料与事实
  - 公众号中文表达
skill_names:
  - 写文案
enabled: true
```

YAML 中的 `provider_name + model` 和资源名称必须能在目标环境解析。`enabled` 省略表示更新时保留当前状态。文件可以在不同环境中使用，因为它不绑定数据库 ID。

## 数据库设计

### 现有配置表复用

继续使用：

- `oa_prompt`
- `oa_prompt_version`
- `oa_ai_provider`
- `oa_ai_role`
- `oa_ai_agent`

MCP 不建立独立的 Agent 配置存储。

### 配置表调整

为支持跨环境名称定位和版本校验，需要补齐以下能力：

- `oa_prompt` 在 `(kind, name)` 上建立唯一约束。
- `oa_ai_agent` 在名称上建立跨环境稳定的唯一约束。
- Agent 增加版本字段及必要的更新时间字段，用于 `expected_version` 并发控制。
- 提示词资源更新继续使用 `oa_prompt_version` 的追加版本和当前版本指针。
- 管理端与 MCP 共用同一版本序列，避免一方覆盖另一方的更新。
- 现有负数系统种子 ID 保留，MCP 新建资源和 Agent 使用 Redis idgen。

应用层继续维护引用完整性，不使用数据库外键。

### MCP Token 表

新增平台 Token 表，至少保存：

- `id`
- `token_hash`
- `label`
- `permissions`
- `ver`
- `expires_at`
- `created_by`
- `created_at`
- `last_used_at`
- `revoked_at`
- `updated_at`

明文 Token 只在创建成功响应中返回一次，数据库只保存摘要。Token 认证每次检查 Token 状态、到期时间、权限位和签发管理员状态。

### 调用记录

新增或复用 MCP 调用记录，保存工具名、Token、调用主体、结果码、对象名称或 ID、耗时和创建时间。调用记录不保存提示词正文、Agent 完整 YAML、Git 信息、API Key 或连接地址。

写入配置与成功调用记录在同一事务中提交。调用记录失败时回滚本次配置写入。读取、权限拒绝和业务失败按既有 MCP 审计规则记录。

## 管理端 Token 接口和页面

沿用现有管理端会话和标准接口信封，新增：

- `GET /platform/mcp-tokens`
- `POST /platform/mcp-tokens`
- `POST /platform/mcp-tokens/:id/revoke`

owner 和 admin 可访问。创建请求包含 Token 名称、权限位和可选到期时间。管理端列表只显示 Token 元数据、掩码和状态。创建成功后用一次性结果弹窗显示明文 Token。吊销需要居中确认弹窗。

页面明确标明该 Token 只用于平台 Agent 配置 MCP。工作空间 MCP 后续使用独立 Token。

## 错误与响应

MCP 业务结果沿用统一结果结构：

```json
{
  "code": "SUCCESS",
  "data": {}
}
```

业务错误可以带面向调用方的安全文案：

```json
{
  "code": "VERSION_CONFLICT",
  "message": "配置已被其他操作修改，请重新读取后再保存",
  "data": null
}
```

基础设施故障返回统一不可用错误，不暴露 SQL、数据库连接、模型供应商响应、文件路径或其他内部细节。

主要错误码包括：

- `UNAUTHENTICATED`
- `FORBIDDEN`
- `INVALID_ARGUMENT`
- `NOT_FOUND`
- `VERSION_CONFLICT`
- `AI_CONFIG_REFERENCED`
- `AI_AGENT_ROLE_INVALID`
- `AI_PROVIDER_MODEL_NOT_FOUND`
- `AI_AGENT_BILLING_REQUIRED`
- `AI_PROMPT_TOO_LONG`
- `TEMPORARILY_UNAVAILABLE`

## 并发与事务

### 提示词资源

1. 按 `(kind, name)` 查询资源。
2. 不存在时在事务中创建资源和初始版本。
3. 已存在时锁定当前资源指针并读取当前版本。
4. 比较 `expected_version`。
5. 合并本次出现的字段。
6. 校验正文和受影响的启用 Agent。
7. 追加版本并更新当前版本指针。
8. 写入 MCP 调用记录。
9. 提交事务。

### Agent

1. 按名称查询 Agent。
2. 新 Agent 解析必要字段。
3. 已有 Agent 锁定当前行并比较 `expected_version`。
4. 合并请求中出现的字段，保留未出现字段。
5. 按提供商名称和模型 ID解析实际连接。
6. 按资源名称解析提示词引用。
7. 校验角色、引用、长度、模型和计费配置。
8. 启用时锁定角色预置行并原子替换启用指针。
9. 写入 MCP 调用记录。
10. 提交事务。

局部更新需要保留字段是否出现的信息。对于允许清空的字段，空字符串或空数组必须按显式值处理，不能与字段缺失混淆。

## 测试与验收

### MCP 协议和权限

- 各权限位组合只下发对应工具。
- 权限为 `0` 时不下发 Agent 配置工具。
- 未下发工具的手工调用被服务端拒绝。
- 未知工具名被服务端拒绝。
- 未知 JSON 字段不会阻碍合法请求。
- 缺少必要字段返回参数错误。
- 可选字段省略时按当前值或业务默认处理。

### Token

- 创建后明文只返回一次。
- Token 摘要认证、到期、吊销和签发管理员停用均正确拒绝。
- 读写删权限独立生效。
- Token 列表、创建、吊销受 owner 和 admin 会话保护。

### 资源

- 四类资源按名称创建和更新。
- 同名不同类型可以独立存在。
- 新资源从版本 `1` 开始。
- 版本匹配时更新成功，版本不匹配时保留当前内容。
- 管理端和 MCP 并发更新不会互相覆盖。
- 局部字段更新保留未提交字段。
- 删除被引用资源失败。
- 删除成功后不能继续被 Agent 解析。

### Agent

- 四个固定角色均能读取和组装。
- 提供商名称和模型 ID能正确解析。
- 资源名称引用必须存在且类型正确。
- 同名 Agent 按版本安全更新。
- 启用同角色 Agent 时只保留一个启用项。
- 停用一个角色不影响其他角色。
- 缺少计费、模型或必要资源时，在模型请求前返回错误。
- 提示词超长时拒绝资源或 Agent 修改。
- 已在途任务继续使用旧快照。

### 数据库和部署

- `develop.sql` 可重复执行。
- 空库初始种子与 `docs/ai-agents/` 初始文档一致。
- 重跑种子不会覆盖 MCP 已修改内容。
- MCP 写入和调用记录同一事务提交。
- 审计失败时配置修改回滚。
- 新表和新增字段符合有符号 `BIGINT`、Redis idgen、无外键和可重跑 SQL 规范。

### 质量门控

服务端运行：

```bash
gofmt -l .
go vet ./...
golangci-lint run
go test ./...
go test -tags integration ./...
```

管理端运行：

```bash
npm run typecheck
npm run lint
npm run test
npm run build
```

## 实施顺序

1. 在 `docs/ai-agents/` 建立 Markdown 和 YAML 基线文档。
2. 调整 `oaedit` 的名称定位、版本和局部更新业务接口。
3. 增加 MCP Token 表、Token 管理服务和管理端 Token 接口。
4. 增加 MCP Streamable HTTP 端点、权限位工具注册和调用审计。
5. 增加四类资源工具、Agent Upsert 工具、目录读取工具和删除工具。
6. 将空库种子改为与项目文档基线一致，并验证 SQL 重跑行为。
7. 增加管理端 Token 页面。
8. 在测试环境按“修改文档 → 提交 Git → 按资源调用 MCP”的流程验收。
9. 执行服务端和管理端质量门控。
10. 按项目代码地图规则登记新增 MCP 域、路由、数据表和管理端页面。

本设计不包含生产部署、生产 SQL 执行、Token 实际创建或 MCP 对外发布。
