# 下游业务服务接入

业务服务可使用工作空间访问密钥获取指定微信账号的令牌，或在单独授权后进行小程序登录换码、查询单个用户的 UnionID。受信任的内网服务还可以通过 `/inner/*` 获取授权链接和账号信息、代小程序登录等。事件下推的配置和验签见下文。

## 工作空间个人 MCP

1. 在微信工作台切换到目标工作空间，从左侧「管理」分组打开「MCP 令牌」，也可从公众号工作台的个人菜单进入。按需选择授权操作。仅运营公众号时无需创建项目。项目和微信账号分别选择指定范围或全部可访问范围。关联项目不会授予账号权限。
2. 签发明文仅展示一次，遗失时吊销并重新签发。将个人令牌保存在客户端的秘密存储，使用 Streamable HTTP 连接工作台展示的地址，例如 `https://console.example.com/api/v1/mcp`，认证头为 `Authorization: Bearer <个人令牌>`。平台令牌、访问密钥和登录 Cookie 均不能替代。
3. 用 `tools/list` 查看本次实际授权。每次请求只注册当前令牌和本人都有权使用的工具。涉及账号的工具在 `appid` 参数中列出可用目标。空授权返回空列表。更改授权后刷新客户端工具列表。
4. 需要使用项目资料时，用 `list_projects` 获取项目 ID，`list_files` 搜索文件名和正文，`read_file` 读取文本或 Base64 原图。ID 均用字符串，根目录为 `"0"`。编辑和删除分别授权，已有旧版读写令牌保留原项目删除权限。

### 项目和功能授权

一枚个人令牌可以选择多个项目与多个微信账号。所有选中的账号共用同一组功能权限。比如勾选 `oa.read`、`oa.edit` 并选择两个公众号，两者都可读写平台稿，仍需分别满足当前成员权限和账号归属。若要给两个账号配置不同权限，分别签发令牌。「全部可访问项目」仅影响项目。「全部可访问微信账号（含未来新增）」按当前工作空间和本人实时分配生效。新增或新分配的账号自动纳入，收回访问权限后即不再可用。指定账号的存量令牌保持原范围。

个人令牌接口使用 `grants`、`project_ids`、`appids` 字符串数组。`all` 控制全部项目，`all_appids` 控制全部微信账号。选全部微信账号时传 `all_appids: true` 和空 `appids`，选指定账号时传 `all_appids: false` 和具体 AppID。平台令牌接口使用 `permissions` 字符串数组，取值来自 `permission_options[].key`，前置权限见 `requires`。空数组表示无权限。授权编辑通过版本校验后，只增删发生变化的授权行。

### 个人 MCP 管理访问密钥策略

[密钥策略](#按账号绑定权限策略)启用后，工作空间所有者或拥有 `access_key.manage` 的管理员可为个人令牌显式选择以下操作和微信账号范围。旧令牌不自动扩权。每次读取、预览、写入和确认均取本人当前可管理账号与令牌范围的交集。

| 令牌授权 | 工具 | 可操作范围 |
| --- | --- | --- |
| `key.read` | `list_key_policies`、`list_access_keys`、`get_key_permissions`、`preview_key_change` | 查策略与操作目录、可见密钥、账号权限及变更预览 |
| 另加 `key.policy` | `create_key_policy`、`update_key_policy` | 创建或修改自定义策略。修改时须能管理全部受影响账号，改名或改备注也一样 |
| 另加 `key.bind` | `patch_key_bindings` | 按策略代码和 AppID 增删绑定，不能替换整把密钥 |

例如，用 `list_key_policies` 和 `list_access_keys` 分别查询可用代码、密钥 ID 和当前版本。向 `get_key_permissions` 传 `{"key_id":"8"}`，查看可见账号的可用操作 `allowed`、显式拒绝来源 `denied_by` 和当前条件不满足的操作 `unavailable`。只显示有可见绑定的密钥。不能经这些工具签发或获取凭据、修改密钥整体属性或给个人令牌扩权。

为小程序增加跳转权限，先向 `preview_key_change` 传以下参数，核对变化后向 `patch_key_bindings` 传相同参数。ID 为字符串，版本为正整数。增删数组都要传，至少有一项变更。

```json
{"key_id":"8","version":3,"add":[{"policy_code":"MessageTarget","appids":["wxMP"]}],"remove":[]}
```

未列出的绑定保持原样，包括同一策略下不可见的其他账号。混入越权账号、移除最后一条绑定或版本冲突会整批失败。冲突时重新读取、预览。更新策略可将 `update_key_policy` 的完整参数交给同一个预览工具。以下是创建策略的 `create_key_policy` 参数，更新时另加当前 `version`，省略备注会清空备注。

```json
{"code":"LoginOnly","name":"仅登录换码","document":{"Version":"1","Statement":[{"Effect":"Allow","Action":["mp:Code2Session"]}]}}
```

修改已绑定策略、新增取令牌权限或恢复被拒绝的操作，需按[工作台操作确认](#工作台操作确认)由本人确认。工具会重新计算影响，不能通过传入确认标记跳过。确认时若权限、归属、版本或影响已变化，需重新核对。

预览按账号区分当前可用的 `allowed`、被显式拒绝的 `denied_by` 和策略已授予但暂时不可用的 `unavailable`。例如账号暂时失去微信授权时，移除最后一条拒绝仍可能让操作在重授权后恢复，因此仍需本人确认。预览基于平台当前记录，实际调用还要经过微信校验。

### 工作空间统计查询

个人 MCP 只读工作台已同步的统计，不触发微信请求、补同步、模型调用或点数消耗。在签发页选择微信账号，按需勾选以下操作。旧令牌不自动扩权，原有 `mp.read`、`oa.analytics` 和 `project.read` 均不能代替这些授权。

| 令牌操作 | 成员权限 | 可查询内容 |
| --- | --- | --- |
| 小程序数据分析 `mp.analytics` | `mp.analytics.view` | 访问、来源、留存、页面、画像 |
| 公众号数据分析 `oa.workspace_analytics` | `oa.analytics.view` | 阅读、分享、图文、关注及来源 |
| 广告收益查询 `mp.ad_revenue` | `mp.ad_revenue.view` | 自营及已开启的代运营广告 |
| 按项目筛选统计数据 `analytics.project_filter` | 项目读取权限与分配 | 须搭配至少一项统计授权，提供项目目录和 `project_id` 筛选 |

**如需限制可查账号，签发时请选择指定微信账号。** 省略 `project_id` 时查询全部获准账号，选择项目不会缩小该范围。传入项目时只统计已关联且获准的账号，可用账号视图查看这些账号的名称和 AppID。合法项目没有匹配账号会返回空结果。显式指定无权目标或项目与账号不匹配会被拒绝。

筛选授权本身不开放项目档案、文件或成员列表。筛选与资料读取共用同一份项目选择，若同时授权，扩大范围也会扩大资料读取范围。「全部」包含以后新增且可访问的项目。管理员也要获分配，所有者仍受令牌范围限制。

#### 发现工具和视图

先看 `tools/list`，再用 `get_analytics_sync_status` 的 `accounts` 视图查询本域账号。只开统计时无需 `workspace.read`。状态工具在多个统计域间共用，每次只查一个域。工具、视图、指标和账号按当前授权展示，实际组合仍会重新校验。例如只有关注权限的公众号可查关注数据，不能查阅读。

下表括号内是该视图必须另传的参数。多视图工具每次传一个 `view`，单视图工具省略 `view`。仅使用当前视图适用的参数，所有编号均传字符串。

| 工具 | 视图与用途 |
| --- | --- |
| `get_analytics_sync_status` | 必传 `scope=mp\|oa\|publisher\|ads`。`summary` 核心覆盖与更新时间，`accounts` 逐账号缺口，`projects` 可筛选项目编号和名称。项目目录除 `scope`、`view` 外只接受分页参数 |
| `get_mp_analytics` | `metric(metric)` 本期、上期及变化，`trend(metric)` 两期逐日趋势，`accounts` 账号对比，`engagement` 停留与深度 |
| `get_mp_traffic_sources` | `distribution` 打开次数分布，`comparison` 两期对比，`trend(source)` 单来源趋势，`accounts(source)` 单来源账号贡献 |
| `get_mp_retention` | 新增用户和活跃用户留存 |
| `get_mp_pages` | 页面排行 |
| `get_mp_portrait` | 截止日聚合画像 |
| `get_oa_analytics` | `metric(metric)`、`trend(metric)`、`accounts` 同小程序。`articles` 按发表日筛选图文，显示截至统计日的累计值。`follow_sources` 查关注来源 |
| `get_oa_read_sources` | 按阅读人次统计，视图同小程序访问来源 |
| `get_ad_revenue` | `metric(metric)`、`trend(metric)`、`contributions(group)` 贡献、`account(appid)` 账号明细、`efficiency(appid)` 访问效率、`daily` 每日明细 |
| `get_ad_units` | `units` 广告单元，可按 `slot` 筛选。`inventory` 截止日广告位清单 |
| `get_ad_settlements` | `list` 相交的完整半月账期、更新日和付款状态，`detail(appid,id)` 该账号该账单可用的明细类型。结算金额单位未核实，不返回金额 |

除项目目录外，可按授权用 `appid`、`project_id` 缩小范围。`end` 按北京时间传 `YYYY-MM-DD`，包含当日，默认且最晚为昨天。`days` 可选 7、14、30，默认 14，上期为紧邻本期的等长时段。画像和广告位清单只查截止日，不传 `days`。列表按 `page`（1 至 100 万，默认 1）、`limit`（1 至 50，默认 20）分页。总数和份额在分页前计算，翻页期间快照可能更新。

广告工具必传 `scope=publisher`（自营）或 `scope=ads`（代运营）。`daily` 和 `inventory` 仅限自营。`efficiency` 要求同一个账号同时有访问和对应收益权限。查询广告位贡献时传 `group=slot`，不传 `slot`。查账号贡献时改用 `group=account`，可传同范围同周期广告位分组返回的标识作为 `slot`。

#### 按项目查询小程序来源示例

只开「小程序数据分析」和「按项目筛选统计数据」。以下依次给出三个调用的 `arguments`，请用实际返回的编号替换示例值。

1. 调用 `get_analytics_sync_status` 查项目目录。

   ```json
   {"scope":"mp","view":"projects"}
   ```

2. 调用 `get_mp_traffic_sources`，对比项目 `42` 连续两周的访问来源。

   ```json
   {"project_id":"42","days":7,"end":"2026-12-29","view":"comparison"}
   ```

3. 再次调用 `get_mp_traffic_sources`，保持范围和日期不变，将结果行的 `id` 原样传给 `source`。小程序用数字字符串，公众号阅读来源的编号可能是名称。

   ```json
   {"project_id":"42","days":7,"end":"2026-12-29","view":"trend","source":"2"}
   ```

#### 核对统计结果

- 结果为可解析的 JSON 文本。`units` 给出数值字段的单位，`samples` 按指标列出本期和上期实际参与的账号数、账号日数，连续日期用 `begin/end` 表示，有缺口时给出 `dates`。未提供样本时不要假设两期覆盖相同。同步概览的 `target_total` 是本域授权目标数，`total` 是实际纳入统计的账号数。
- 先核对两期样本、单位和状态。缺测或未返回的字段不能当作零。上期为零、缺测或样本不可比时，不计算变化率。变化率、来源占比、点击率的 5 表示 5%，图文完成率 `finish` 则用 0 至 1 的比值。日收入和千次曝光收益以元计。
- 来源份额按本范围全部可用来源计算，排除「全部」行。分布可能只覆盖部分日期，趋势优先使用本期完整的账号，两者合计可能不同。上期独有来源可能未列出。阅读趋势按发生日统计，不能直接与发表图文的累计值比较。
- `summary` 区分获授权目标数和实际纳入数，`accounts` 可能多列出无权或最近被拒的账号。`ok` 仅表示已检查的可读类别正常。核心覆盖检查小程序访问和来源、公众号可读的内容和关注、对应广告日报。留存、页面、画像、图文等专题以各自结果为准。状态工具不判断同步任务是否正在运行。

### 公众号写作与改稿

选择目标公众号和「读取平台草稿」。可按需加开新建、向已有稿增篇、修改单篇和确认后推送。写入还需要该账号的成员内容管理权限。查询微信草稿箱和推送至微信分别授权。以下为参数示例，实际使用时将编号、版本和 AppID 换成当前工具返回值。

用 `create_platform_draft` 新建首篇，支持 `markdown` 或富文本 `content`，可先保存未完成的稿件。

```json
{"appid":"wx_example","article":{"title":"使用教程","markdown":"## 第一步\n\n打开工作台。"}}
```

用 `list_platform_drafts` 按标题查询，`get_platform_draft` 读取最新内容和篇目 ID。用 `update_platform_article` 修改指定篇，省略的字段保持原样。局部替换需在一个文本节点内唯一命中，不改图片和卡片。若返回版本冲突，重新读取并核对后再提交。

```json
{"appid":"wx_example","draft_id":"12","article_id":"abc","article_revision":"刚读取的篇目版本","article":{"quote":"打开工作台。","replacement":"进入微信工作台。"}}
```

`add_platform_article` 新增一篇需提交组版本 `revision`。整组最多 8 篇。保存与推送相互独立。先用 `check_platform_draft` 检查整组，再向 `push_platform_draft` 传入 `appid`、`draft_id`、`revision`。收到 `confirmation_required` 表示等待用户打开 `confirm_url`，由本人在 10 分钟内登录 OA 核对全部篇目并确认。版本变化后需重新申请。通过 `get_draft_push_status` 核对结果，待核对时不要重复推送。此流程不会公开发布或群发。

### 项目档案

向 `read_project_profile` 传入 `{"project_id":"12"}`。返回值包含 `project_id`、整数 `version` 和六个文本字段，未填写项为空字符串。

| 字段 | 含义 |
| --- | --- |
| `positioning` | 产品定位 |
| `target_users` | 目标用户 |
| `core_features` | 核心功能 |
| `selling_points` | 产品卖点 |
| `brand_tone` | 品牌调性 |
| `precautions` | 注意事项 |

修改档案需要项目读取、编辑权限和覆盖该项目的读写令牌。例如读到版本 7 后，向 `update_project_profile` 提交以下参数，可修改品牌调性并清空注意事项，其余字段保持原值。

```json
{"project_id":"12","version":7,"brand_tone":"平实、具体","precautions":""}
```

成功返回 `{"project_id":"12","version":8}`。每次至少提交一项，每项最多 4000 个 Unicode 码点。空更新、未知字段、非字符串档案值或 `null` 会返回 `INVALID_ARGUMENTS`，所有字段保持原值。档案与工作台项目基本信息、成员分配共用版本。遇到 `VERSION_OR_NAME_CONFLICT` 时，重新读取并核对变更后再提交。

### 资料库文件

例如向 `create_file` 传入以下参数，项目 ID 取自当前用户的项目列表。

```json
{"project_id":"12","parent_id":"0","kind":"text","name":"产品介绍.md","text":"产品功能与使用说明"}
```

`kind` 支持 `dir`、`text` 和 `image`。文本限 Markdown 或 TXT，最大 1 MiB。图片用 `image` 传入无前缀 Base64，原图限 JPEG/PNG，最大 10 MiB 和 4000 万像素。`update_file` 需要项目 ID、节点 `id`、最新数字 `version`、名称、类型与目标父目录，省略正文及图片只改名或移动。`delete_file` 需要项目 ID、节点 ID 和版本，目录会连同子项删除。冲突时先重新读取并核对变更。

### 访问范围

令牌只归签发用户管理。每次调用按用户当前成员身份、权限、分配及令牌范围校验。操作日志记录本人及令牌标识，档案更新仅记录字段名，不记录正文。成员退出再加入，需要重新分配并签发新令牌。

在公众号写作助手输入 `@` 选择项目，用 `/` 进入目录或选择文件。一条消息可以引用多个项目的资料。选择整个项目会附带非空档案项，并允许查阅资料库。只选目录或文件时，助手只能查阅授权范围内的内容，无法读取项目档案。权限申请需明确选择，取消或拒绝不会扩权。授权在当前对话内有效，可逐项撤销。插入正文的图片由草稿独立保存。

### 小程序发版

在「管理 → MCP 令牌」选择目标微信账号。勾选「版本、审核与配置」可查询模板和版本。按需授予「上传体验版」「提交审核」「设置自动发布」。要由客户端直接执行，再单独勾选「小程序发版免确认」并核对授权范围。所有账号共用同一套功能权限，勾选全部时也包含未来新增的可访问账号。旧令牌不会自动开启。

| 令牌授权 | 工具 | 条件 |
| --- | --- | --- |
| `mp.read` | `list_templates`、`get_mp_version_status`、`list_mp_versions`、`list_mp_audits` | 仅查看可见模板和获授权的账号 |
| `mp.commit` | `commit_mp_code` | 成员有 `mp.code.commit`，使用本空间可见的模板 |
| `mp.draft` + `mp.commit` | `list_mp_drafts`、`import_and_commit_mp_code` | 开发者模式且有提交权限，模板项目关联草稿来源 AppID |
| `mp.audit` | `submit_mp_audit` | 成员有 `mp.audit`，开启自动发布还需下一行权限 |
| `mp.auto_release` | `set_mp_auto_release` | 成员有 `mp.release`，仅限当前在审单 |
| `mp.direct` | 不增加工具 | 上述四个写操作按已授予的范围直接执行，手动正式发布和回退仍需本人确认 |

1. 用 `list_templates` 选择模板，向 `commit_mp_code` 传 `{"appid":"wxTarget","template_id":"42","user_version":"1.2.0","user_desc":"修复同步问题"}`。扩展配置 `ext_json` 为可选 JSON 对象字符串，服务端写入目标 `extAppid`。
2. 也可向 `list_mp_drafts` 传 `{"appid":"wxTarget"}`，从所选草稿的 `projects` 确定模板项目，向 `import_and_commit_mp_code` 传 `{"appid":"wxTarget","draft_id":"0","draft_created_at":1798905600,"project_id":"3","user_version":"1.2.0"}`。上传时间取草稿的 `create_time`，项目与资料库项目无关。共享项目入库后即使提交失败，其他获授权工作空间仍可使用该模板。
3. 直接执行返回业务结果。收到 `confirmation_required` 时按下节确认并查询回执。连续发版仅在 `status=committed` 时取本次返回的 `version_id`。向 `submit_mp_audit` 传 `{"appid":"wxTarget","version_id":"123","auto_release":true}` 可在审核通过时自动上线。省略开关默认关闭，可选 `version_desc`、`feedback_info`、最多五项的 `item_list`。
4. 在审期间可调用 `set_mp_auto_release`，例如 `{"appid":"wxTarget","version_id":"123","audit_id":"456","auto_release":false}`。撤销免确认授权不会取消已设置的自动发布。提审成功后用版本或审核记录核实最终结果。

`pending` 表示入库结果或归属待核实。草稿已入库且 `commit_failed` 时可修正后用返回的 `template_id` 提交。出现 `unknown`、`unrecorded`、超时或回执丢失时先核实微信实际版本，禁止自动重试或改用本地旧记录续办。版本或单号冲突时重新核对目标。

### 工作台操作确认

个人令牌可单独授予创建项目权限，无需同时开放已有项目。令牌编辑页按模块预览工具。以实际 `tools/list` 和各工具 `appid` 可选值为准，既有令牌不会自动获得新动作。

| 管理任务 | 可用工具 | 确认方式 |
| --- | --- | --- |
| 项目维护 | `create_project`、`update_project`、`set_project_authorizers`、`assign_project_members` | 关联账号和分配成员由本人确认。仅替换授权范围内的关联，成员名单为完整替换 |
| 账号与团队 | `refresh_authorizer_profile`、`update_dispatch_config`、`invite_member` | 工作台确认。首次下推密钥只在登录者弹窗显示一次 |
| 小程序 | `get_mp_trial_qrcode`、`commit_mp_code`、`submit_mp_audit`、`set_mp_auto_release`、`release_mp_version`、`revert_mp_version` | 二维码可直接读取。提交代码、提审和自动发布设置支持[独立免确认授权](#小程序发版)，手动发布、回退分别确认 |
| 配图 | `prepare_draft_asset`、`confirm_draft_asset`、`set_draft_cover`、`insert_article_image` | 客户端向返回的存储表单直传，确认上传后按资产 ID 和单篇版本写入 |
| AI | `quote_image_generation`、`create_image_job`、`get_image_job`、`run_writing_assistant` | 生图按报价确认，写作按工作空间用量计费。写作结果需另行保存 |
| 粉丝与配置 | `get_fan_summary`、`list_fan_tags`、`get_fan_sync_status`、`save_menu_draft`、`publish_menu`、`update_auto_reply` | 本地菜单草稿可直接保存。发布菜单、修改生效的自动回复需确认 |
| 发布与群发 | `publish_article`、`estimate_mass_audience`、`mass_send`、`manage_publish_job`、`manage_mass_job` | 预估不触达用户。正式操作需确认，定时执行前再核验。指定名单或按筛选条件群发需额外粉丝权限 |

收到 `state=confirmation_required` 时，把原始 `confirm_url` 交给本人。本人登录工作台后核对请求，10 分钟内批准或取消。确认只消费一次。提交决定不能改写任何业务参数。对于带确认请求号的操作，向 `get_mcp_operation_result` 传入返回的 `request_id`，仅原令牌可查，执行后保留 10 分钟。请求号与 AI 业务去重 UUID 分开。确认通过仅代表已提交给对应业务，发布和群发的最终状态需用 `get_publish_job` 核实。遇到超时先查结果，避免重复发送或扣费。

## 平台管理 MCP

管理员在「平台设置 → MCP 令牌」选择平台状态、客户、授权方、回调、微信令牌、AI 配置、费用、系统配置或审计等权限。使用平台对外访问地址加 `/mcp` 连接。旧平台读取、写入和删除权限只覆盖原有配置工具。排障令牌可独立授权只读工具，例如 `diagnose_platform`、`get_authorizer_health`、`list_callback_events` 和 `list_token_audits`。平台管理连接不能用于编辑工作空间稿件。

排查微信回调时，可为指定令牌单独勾选「解码回调详情（脱敏）」(`callback.decrypt`)。使用 `decrypt_callback_event`，参数 `id` 是回调流水编号字符串。持有「查看回调摘要」权限时可先用 `list_callback_events` 查编号。解码工具只读单条已落库回调，返回事件类型、状态码、部分标识尾号及脱敏处理错误。原文缺失或无法解析时检查 `decode_status`。工具不返回完整报文，不会重放或修改申请。编辑令牌权限后重新获取工具列表。

以下平台维护动作按工具分别授权，每次须填写 `reason`。用返回的 `admin_path` 进入管理端或在 MCP 令牌页输入 `confirmation_id`。签发人在 5 分钟内核对目标状态和变更内容。目标或费用发生变化需重新核对，令牌撤权后不可执行。

| 领域 | 维护工具 |
| --- | --- |
| 授权与运维 | `refresh_component_token`、`refresh_authorizer_token`、`replay_callback_event`、`change_authorizer_ownership` |
| 客户 | `create_tenant`、`update_tenant`、`set_tenant_status`。代建使用已有客户账号 ID，编辑空间修改名称 |
| 官网与设置 | `update_public_site`、`update_system_setting`、`test_file_storage`。存储测试由管理员在浏览器选择测试图片直传 |
| AI 及费用 | `restore_ai_prompt_version`、`test_ai_agent`、`adjust_tenant_credits`、`reconcile_ai_usage`。测试由管理员输入原话，输出上限 256 Token，费用由平台承担 |

## 工作空间访问密钥

1. 在微信工作台进入目标工作空间，打开「访问密钥」。所有者默认有权管理，可在「团队 → 角色权限 → 管理员」勾选「管理访问密钥、策略与账号绑定」。授权对该空间的所有管理员生效。
2. 在「密钥管理」点击「创建密钥」，填写名称和有效期，为每条策略分别选择已授权微信账号，预览后提交。若仍显示用途开关，按下文兼容阶段的方式操作。新增微信账号不会自动加入已有密钥的范围。
3. 在列表上方或「保存访问密钥」弹窗复制「服务商接口地址」，将它设为业务服务的 `WXCP_API_BASE`。该地址不含路径，若暂时无法获取，请联系平台管理员核对「系统设置 → 服务商接口地址」。
4. 将 AccessKey 和 AccessSecret 保存在业务服务端。AccessSecret 由工作台在浏览器内计算，仅显示一次。丢失时请新建密钥，切换调用方后吊销旧密钥。

创建时请用支持 Web Crypto 的浏览器通过 HTTPS 打开工作台。浏览器与平台通过一次性 P-256 ECDH 公钥协商，分别用 HKDF-SHA256 派生相同的 AccessSecret。创建请求只包含配置和客户端公钥，响应只包含 ID、AccessKey 和服务端公钥。平台使用 `CONFIG_ENCRYPTION_KEY` 加密保存签名密钥。取令牌时业务服务只需进行 HMAC-SHA256 签名。

### 按账号绑定权限策略

在「访问密钥 → 权限策略」查看或复制只读系统策略，或创建工作空间自定义策略。每次调用按**密钥、AppID 和操作**分别判断。命中的任一语句显式拒绝即拒绝，同一策略内也一样，顺序无关。移除一条拒绝后仍有其他拒绝则继续拒绝。没有明确允许的操作不可用。授权后仍须通过签名、防重放、有效期、吊销状态、空间状态、账号归属与微信授权等校验。

| 操作代码 | 授权给谁、可做什么 | 所属系统策略 |
| --- | --- | --- |
| `mp:Code2Session` | 登录的小程序，换取会话 | `UserIdentity` |
| `user:GetUnionID` | 公众号或小程序，按 OpenID 单人查询 | `UserIdentity` |
| `mp:SendSubscribeMessage` | 发送订阅消息的小程序 | `MessageSend` |
| `oa:SendSubscribeNotification` | 发送订阅通知的服务号 | `MessageSend` |
| `oa:SendTemplateMessage` | 发送模板消息的服务号 | `MessageSend` |
| `mp:MessageTarget` | 服务号消息跳转到的目标小程序 | `MessageTarget` |
| `wechat:GetAccessToken` | 公众号或小程序，取微信令牌以便直调微信 | `TokenAccess` |

例如，为自定义策略填写代码 `DenyTemplate` 和名称「拒绝模板消息」，在策略脚本中输入以下正文。名称和代码各 1–64 字符，备注最多 255 字符。代码创建时忽略大小写查重，保存后不可改，引用时精确匹配。代码不能为 `.` 或 `..`，不能含空白、控制字符或 `/ ? # \`。

```json
{
  "Version": "1",
  "Statement": [
    {"Effect": "Deny", "Action": ["oa:SendTemplateMessage"]}
  ]
}
```

至少一条语句，每条用 `Allow` 或 `Deny`，列出至少一个操作。仅支持目录内的操作，不支持通配符、条件、额外字段、重复键或同一语句内重复操作。在「密钥管理」创建或编辑密钥，绑定脚本单独填写如下。

```json
{
  "bindings": [
    {"policy_code":"MessageSend","appids":["wxMP","wxOA"]},
    {"policy_code":"DenyTemplate","appids":["wxOA"]},
    {"policy_code":"MessageTarget","appids":["wxTarget"]}
  ]
}
```

此时 `wxMP` 可发小程序订阅消息，服务号 `wxOA` 可发订阅通知但不能发模板消息，`wxTarget` 只能作为跳转目标。三个账号均未授权取令牌。此处的 JSON 仅用于配置，业务请求、签名和凭据不变。

- 「绑定策略」展示全部策略并勾选已有绑定。取消勾选或在已选列表中移除策略，选中策略可调整对应账号。可视化和脚本都保存完整绑定列表，保留密钥名称和有效期。需要同时修改名称或有效期时使用「编辑」。
- 每把密钥至少保留一条绑定，策略代码唯一，每条至少选一个账号，同一条内 AppID 不重复。账号可跨策略重复。未绑定的迁移策略不可选，已绑定的迁移策略可移除或缩小范围。
- 修改共享策略会影响所有关联密钥。预览各账号的新增、移除、恢复和拒绝来源，确认时若版本变化需重新核对。
- 账号迁出会清除该账号的绑定。即使全部清空也保留密钥状态，账号回迁不恢复权限。

#### 兼容与切换

兼容阶段仍选择一组账号，所选账号可取令牌，小程序可作跳转目标。登录换码、单人查询和三种代发分别由 `allow_code2session`、`allow_unionid` 及[三个代发开关](#单条微信通知代发)控制。切换时保留旧凭据、有效期、吊销状态和原账号范围，按原开关组合等价迁移。旧版策略只读，不可新增绑定。启用后拒绝旧版配置写入，新密钥须显式授权取令牌和跳转，空绑定不回退到旧权限。

本次在无流量窗口一次发布。流水线的 `admin-cli execute-sql` 执行本版增量后，根据 `-- Activate access key policies.` 标记迁移并核对旧授权，成功后原子切换，输出 `access_key_policies=enabled`，再滚动部署服务端。无需单独发布兼容版本。核对失败停止切换。所有节点更新并通过健康检查前，暂停密钥配置与下游调用。启用后回退须保留新判定或停用受影响入口，避免旧节点绕过显式拒绝。

### 获取微信账号令牌

启用策略后，请先为目标账号授予 `wechat:GetAccessToken`。仅登录、查询或代发无需此权限。

向服务商接口地址发送 `POST /api/v1/integration/authorizer-access-token`，不带查询参数或登录 Cookie。正文为 UTF-8 JSON，例如 `{"appid":"wx1"}`。请求头如下。

| 请求头 | 值 |
| --- | --- |
| `Content-Type` | `application/json` |
| `X-Access-Key` | 工作台显示的 AccessKey |
| `X-Timestamp` | Unix 秒级时间戳，与平台时间相差不超过 300 秒 |
| `X-Nonce` | 每次生成 16 字节随机数，编码为 32 位小写十六进制 |
| `X-Signature` | HMAC-SHA256 的 64 位小写十六进制结果 |

以工作台显示的 **AccessSecret 字符串原文**作为 HMAC 密钥，直接按 UTF-8 编码，无需 Base64 解码。依次拼接大写请求方法、路径、AccessKey、时间戳、随机数和原始请求体，段间使用单字节换行符 `\n`，末尾不追加换行。发送签名时使用的同一份正文，避免再次序列化改变空格或字段顺序。

以下 Python 3 示例使用标准库。`WXCP_API_BASE` 使用上面复制的 HTTPS 根地址，例如 `https://api.example.com`。请从服务端安全配置中读取其余变量。

```python
import hmac
import json
import os
import secrets
import time
from urllib.request import Request, urlopen

def signed_post(path, payload):
    key = os.environ["ACCESS_KEY"]
    secret = os.environ["ACCESS_SECRET"].encode("utf-8")
    timestamp = str(int(time.time()))
    nonce = secrets.token_hex(16)
    body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
    prefix = "\n".join(["POST", path, key, timestamp, nonce, ""]).encode("utf-8")
    signature = hmac.digest(secret, prefix + body, "sha256").hex()
    request = Request(os.environ["WXCP_API_BASE"].rstrip("/") + path, data=body, headers={
        "Content-Type": "application/json",
        "X-Access-Key": key,
        "X-Timestamp": timestamp,
        "X-Nonce": nonce,
        "X-Signature": signature,
    })
    with urlopen(request, timeout=15) as response:
        result = json.load(response)
    if result["code"] != 200:
        raise RuntimeError(result["message"], result.get("requestId"))
    return result["data"]

def get_token(appid):
    return signed_post("/api/v1/integration/authorizer-access-token", {"appid": appid})["access_token"]

def code2session(appid, js_code):
    return signed_post("/api/v1/integration/code2session", {"appid": appid, "js_code": js_code})

def get_unionid(appid, openid):
    return signed_post("/api/v1/integration/unionid", {"appid": appid, "openid": openid})
```

**本地验算**。用示例密钥 `example-secret` 对以下六行签名，最后一个字节为 `}`。期望结果为 `0c402e794592faf8da8bb16283b8c547d33fe3a38df190973787988921e2f323`。这是固定时间戳的测试数据，实际调用请使用当前时间。

```text
POST
/api/v1/integration/authorizer-access-token
ak_example
1700000000
000102030405060708090a0b0c0d0e0f
{"appid":"wx1"}
```

每次重试必须生成新的随机数并重新签名。平台在验签成功后按 AccessKey 原子登记随机数 601 秒，覆盖双向时间窗口。多实例部署须共用 Redis。去重服务不可用时拒绝发放令牌。

HTTP 状态为 200，按响应体的 `code` 判断结果。成功时读取 `data.access_token`，用于调用该账号获授权的微信接口。响应示例如下。

```json
{"code":200,"data":{"access_token":"<微信账号令牌>"}}
```

| code | 处理方式 |
| --- | --- |
| 400 | 检查 JSON 和 AppID 格式。 |
| 401 | 核对签名、时间戳和四个签名请求头，使用新随机数重试。 |
| 403 | 检查密钥、有效期、吊销状态、账号范围、空间状态和微信授权。 |
| 500 / 502 | 稍后重试，持续失败时携带 requestId 排查。 |

平台复用现有微信令牌缓存，每次取用均校验密钥。请勿把 AccessSecret 或令牌写入日志、放在 URL 或下发到客户端。密钥按账号授权，持有微信令牌的服务可以直接调用该账号获授权的微信接口。

- 密钥属于工作空间。撤回成员管理权限不会自动吊销已发放的密钥。密钥过期后可以编辑有效期，吊销后无法恢复。
- 移除账号或迁往其他空间时清除对应密钥的授权。账号回到原空间后需重新勾选。空间停用或微信授权失效期间无法取令牌。
- 收窄账号范围、过期或吊销可阻止后续取用。已发出的微信令牌仍可能有效至到期。
- 工作空间操作日志记录密钥的创建、修改和吊销。启用令牌审计时，通过密钥校验后的取用记录在管理端「令牌流水」中显示为 `access_key.<密钥 ID>`。

### 小程序登录换码

为目标小程序授予 `mp:Code2Session`。只需换码时可按[个人 MCP 示例](#个人-mcp-管理访问密钥策略)创建单操作策略再绑定。仅在业务后台保存密钥。

小程序通过 `wx.login` 获取临时登录码并交给业务后台。后台调用上例的 `code2session(appid, js_code)`，向服务商接口地址发送 `POST /api/v1/integration/code2session`。沿用[签名规则](#获取微信账号令牌)，不带查询参数，JSON 正文只接受以下两个字段。

```json
{"appid":"wxExample","js_code":"<本次登录码>"}
```

成功响应示例

```json
{"code":200,"data":{"openid":"oExample","unionid":"","session_key":"<会话密钥>"}}
```

`unionid` 在微信未返回时为空字符串，不使用旧映射补齐。拒绝 `user:GetUnionID` 不影响换码响应。业务后台自行建立登录态，不得把 `session_key` 下发给客户端。请勿记录登录码、密钥、用户标识或完整响应。

按响应体 `code` 处理错误。400 检查参数或重新登录，401 检查签名、时间戳及重放，403 检查密钥、换码权限、账号范围和微信授权，409 重新核对归属，429 等待限频解除，502 检查微信换码状态。登录码只能使用一次，失败或结果不明时重新获取登录码并生成新的签名。

**用户列表**位于小程序详情。仅所有者默认可看，可在「团队 → 角色权限 → 小程序管理」授予「查看小程序用户」。普通成员还须分配该账号。新接口和内网换码共用统计，同一归属下按小程序和 OpenID 去重。可按完整 OpenID 查询，查看首次记录、最近换码和次数。UnionID 来自当前本地已核实绑定的无冲突映射，缺少有效映射时显示「—」。列表不触发微信同步，账号转移后不展示原归属记录。统计写入失败不阻断登录，次数可能低于实际成功次数。

### 查询单个用户的 UnionID

在工作台「开放平台账号」中核实目标微信账号的绑定。所有者可为管理员授予 `open_account.manage`，允许在授权范围内注册并绑定或接入已有账号。改名和解绑限所有者。换绑先输入微信 AppID 确认解绑，再绑定新目标。列表只统计本空间当前可见的微信账号。

为目标账号授权 `user:GetUnionID`，单人查询独立于取令牌和换码。OA 网页授权密钥不能用于此接口。

向服务商接口地址发送 `POST /api/v1/integration/unionid`，沿用[取令牌的签名规则](#获取微信账号令牌)和防重放检查。每次重试重新生成时间戳、nonce 和签名。只在 JSON 正文传入两个区分大小写的字符串，禁止查询参数、重复字段、附加字段或批量请求。上例可调用 `get_unionid("wxOA", "o2")`。

```json
{"appid":"wxOA","openid":"o2"}
```

```json
{"code":200,"data":{"appid":"wxOA","openid":"o2","open_appid":"wxA","unionid":"u1"}}
```

每次查询先向微信核实当前关系，返回前复核密钥、授权和绑定版本。下游按 `(open_appid, unionid)` 判断身份范围。例如同一用户在小程序 `wxMP` 的 OpenID 为 `o1`，也应核对两项都等于上例的 `wxA` 和 `u1`。业务账号关联及会话由下游处理。请勿记录用户标识、密钥和签名原文。

未取得 UnionID 时仍返回 `code: 200`，保留请求的 `appid`、`openid`，`unionid` 为 JSON `null`，并附带以下原因。

| data.reason | data.open_appid | 后续操作 |
| --- | --- | --- |
| `unbound` | `null` | 先核实并绑定开放平台账号 |
| `login_required` | 当前开放平台 AppID | 小程序用户重新通过本服务的签名换码或内网换码登录 |
| `authorization_required` | 当前开放平台 AppID | 公众号或服务号重新发起[网页授权](oa-web-authorization.md)。未关注和已关注但无值的结果一致 |

按响应体 `code` 判断失败。400 检查参数，401 检查签名、时间戳和重放，403 检查查询权限、账号范围、有效性及微信权限。409 表示关系变化、核实中或身份冲突，先核实关系，持续冲突需人工排查。502 表示上游核实失败，稍后重试。错误时不得沿用旧值。

### 绑定变更和发布顺序

- 注册、绑定本身不产生映射。普通核实失败保留上次确认关系，单人查询暂停返回结果。微信写入结果待核实时只做核实，避免重复写入。解绑再绑定，即使回到同一目标，也需在新版本重新采集。微信后台变更后请立即同步，两次核实之间改出又改回无法仅凭当前关系发现。
- 先发布兼容可选字段的 OA，再发布服务商，最后开放工作台。OA 的 `sqls/union-identity.sql` 和服务商的 `sqls/develop/develop.sql` 随各自部署流水线执行。滚动期间缺少绑定版本时拒绝新查询。回滚前停用新操作，保留版本校验、关系及映射历史，禁止自动反向修改微信绑定。
- 上线前核实公众号或服务号权限集 24、小程序 25、网页授权 4 和粉丝资料 2 或 100，以及实际授权状态和额度。只使用另获授权的测试主体进行真实操作。用同一用户完成两端登录和查询，核对两项标识及换绑后旧映射不可见。需要独立登录开放平台时，由绑定账号管理员按工作台指引在微信公众平台扫码完善邮箱。跳过不影响查询，工作台不收集凭据或判断完成状态。

### 单条微信通知代发

按发送账号授予对应的[代发操作](#按账号绑定权限策略)。三项互相独立。使用有效授权的小程序或认证服务号，按该账号当前授权核对下表。服务号还需在微信公众平台核对对应能力是否开通，开通状态未知时以微信实际响应为准。普通订阅号不在范围内。

| kind | 兼容阶段代发开关 | 微信权限集 | 收件人条件 |
| --- | --- | --- | --- |
| `mp_subscribe` | `allow_subscribe_send` | 18 | 已订阅该小程序的消息 |
| `oa_subscribe` | `allow_oa_subscribe_send` | 89 | 已主动订阅该服务号的通知 |
| `oa_template` | `allow_oa_template_send` | 7、100、101 任一 | 已关注该服务号，仅限重要服务通知，禁止营销 |

通过 HTTPS 请求 `POST /api/v1/integration/messages/send`，无查询参数，正文只接受 JSON（最多 2 MiB）。沿用[取令牌的请求头和签名](#获取微信账号令牌)，签名路径改为此接口，按最终发送的原始字节签名。使用服务商工作空间密钥，OA 网页授权密钥不能代发。

下游自行触发业务和收集订阅意愿。每次必填 `kind`、发送账号 `appid`、该账号下单个 OpenID `touser`、私有模板 ID `template_id` 和非空 `data`。从「我的模板」复制 ID，按实际占位符替换示例字段，不能用公共模板标题 ID 或模板编号。字段名以英文字母开头，后续仅允许英文字母、数字和下划线，每项只含非空字符串 `value`。不要传重复键、null、额外字段或其他通道的参数。业务代发不预拉模板，字段匹配与订阅次数由微信校验。

**小程序订阅消息**可选 `page`、`miniprogram_state`（默认 `formal`，另有 `trial`、`developer`）和 `lang`（默认 `zh_CN`，另有 `zh_HK`、`zh_TW`、`en_US`）。

```json
{
  "kind": "mp_subscribe", "appid": "wxExampleMP",
  "touser": "MP_OPENID", "template_id": "MP_PRIVATE_ID",
  "data": {"thing1": {"value": "会议室预约"}, "date2": {"value": "2026年12月30日"}},
  "page": "pages/detail/index?id=1", "miniprogram_state": "formal", "lang": "zh_CN"
}
```

**服务号订阅通知**示例跳转至网页或图文。传完整 HTTP 或 HTTPS 链接，OA 调微信时将 `url` 映射为 `page`。

```json
{
  "kind": "oa_subscribe", "appid": "wxExampleOA",
  "touser": "OA_OPENID", "template_id": "OA_SUBSCRIBE_PRIVATE_ID",
  "data": {"thing1": {"value": "预约确认"}, "phrase2": {"value": "已确认"}},
  "url": "https://example.com/reservations/1"
}
```

**服务号模板消息**示例跳转至小程序。传统模板的网页链接保持 `url`。两类服务号消息均可省略跳转，或在 `url` 和 `miniprogram` 中二选一。

```json
{
  "kind": "oa_template", "appid": "wxExampleOA",
  "touser": "OA_OPENID", "template_id": "OA_TEMPLATE_PRIVATE_ID",
  "data": {"character_string1": {"value": "A1001"}, "thing2": {"value": "预约成功"}},
  "miniprogram": {"appid": "wxExampleMP", "pagepath": "pages/detail/index?id=1"}
}
```

`page` 和 `pagepath` 只填小程序内路径，可带查询参数，不含域名、片段或相对目录段。跳转小程序时同一密钥必须覆盖发送服务号和同空间已授权目标小程序，服务端获取归属版本并在发送前复核。启用策略后，目标小程序还须获准 `mp:MessageTarget`。网页跳转、不跳转及小程序自身发送订阅消息无需这项权限。请另行核对微信关联，平台不代办关联。

#### 判断结果与避免重复发送

按响应正文的 `code` 和 `subCode` 判断。复用上文 Python 示例时，在抛出异常前保留 `subCode` 和 `requestId`，不要记录请求正文。

- `{"code":200,"data":{"accepted":true}}` 仅表示微信已受理。微信返回消息 ID 时，`data.msgid` 为字符串。一次性模板发送会消耗订阅机会，送达需另行核实。已有回调继续按[事件下推](#5-事件下推)规则处理。
- 400 检查请求参数，401 检查签名、时间戳和 nonce，403 检查密钥有效期、账号范围、发送和跳转权限，40910 提示需重新授权。子码 `40005` 表示微信明确拒绝，按提示核对微信错误码，如 43101 未订阅或次数用尽，45009、45011 限频。
- **子码 `50203` 表示结果未知**。写请求超时、断连或回包无法判断时，先核实操作记录和实际结果，禁止自动重发。调用方未收到完整响应时也按未知处理。仅微信明确拒绝无效令牌时，服务端刷新令牌后重试一次。
- nonce 只防重放，业务自行去重。同一条消息只选一种发送路径，不切换通道或改用直发补发。拒绝平台代发只限制该入口。持有有效微信令牌的下游仍可直调微信，服务商无法跟踪直发结果。

## 内网接口与事件下推

## 1. 部署要求

- **`/inner/*` 没有鉴权**，只靠网络隔离保护。它只能对下游所在的内网开放，公网必须访问不到。Nginx 写法见 [`deployment.md`](deployment.md) 第 6 节。下游也可以在内网直连服务端端口（默认 8080）。
- 服务端要先完成 `/setup` 初始化，并收到第一张 ticket。在此之前取令牌接口返回 `1005` 或 `1001`，属于正常状态。
- 建议每个请求带上 `X-Caller` 头，值是调用方的服务名，例如 `X-Caller: order-service`。它是可选的；带了之后，管理端「令牌流水」页能看出是谁在取令牌，不带则显示为未具名。只保留字母、数字、`.`、`_`、`-` 字符。
- 响应头 `X-Request-ID` 是本次请求的追踪号。请求里带了就原样透传，没带就由服务端生成。排查问题时把它和服务端日志对上。

## 2. 响应信封与错误码

所有 `/inner/*` 接口的 HTTP 状态码都是 200，结果看响应体：

```json
{ "code": 0, "msg": "", "data": { } }
```

`code` 为 `0` 表示成功，其余都是失败，`data` 为 `null`，`msg` 是给人看的原因。这个信封与管理端接口的 `code:200` 刻意不同，是对下游的固定契约。

| code | 含义 | 下游怎么处理 |
|------|------|--------------|
| `0` | 成功 | — |
| `1001` | `component_verify_ticket` 尚未就绪 | 初始化后的头 10 分钟内属于正常状态，稍后重试。持续出现说明微信停推 ticket，通知运维检查回调配置 |
| `1002` | 授权方不存在或需要重新授权 | 本服务没有该授权方可用的 `refresh_token`。重试没有用，引导商户重新授权 |
| `1003` | 微信接口失败，或服务端内部错误 | 微信返回错误时 `msg` 形如 `微信接口失败: errcode=40013 errmsg=invalid appid`，按 errcode 处理；网络错误等其它情况 `msg` 只有固定文案。可以带退避重试，持续失败时拿 `X-Request-ID` 找运维查服务端日志 |
| `1004` | 参数错误 | `msg` 写明哪个参数不对。修正请求，不要重试 |
| `1005` | 服务端尚未初始化 | 运维还没完成 `/setup`，或这台实例还没装配。稍后重试 |

服务端不会把内部错误原文回传给下游，只有微信返回的 errcode 与 errmsg 会放进 `msg`。

## 3. 接口

`appid` 参数都要符合 `^[A-Za-z0-9_-]{1,32}$`，否则返回 `1004`。

### 3.1 取服务商令牌

`GET /inner/component-access-token`，无参数。

```bash
curl -s -H 'X-Caller: order-service' http://wxcp-server.internal:8080/inner/component-access-token
```

```json
{ "code": 0, "msg": "", "data": { "token": "<component_access_token>" } }
```

可能的错误码：`1001`、`1003`、`1005`。

### 3.2 取授权方令牌

`GET /inner/authorizer-access-token?appid=<授权方 appid>`

```bash
curl -s -H 'X-Caller: order-service' \
  'http://wxcp-server.internal:8080/inner/authorizer-access-token?appid=wx1234567890abcdef'
```

```json
{ "code": 0, "msg": "", "data": { "token": "<authorizer_access_token>" } }
```

可能的错误码：`1001`、`1002`（授权方不存在或需重新授权）、`1003`、`1004`、`1005`。

### 3.3 生成授权页链接

`GET /inner/auth-url?redirect_uri=<回跳地址>&auth_type=<1|2|3>&kind=<pc|mobile>`

| 参数 | 说明 |
|------|------|
| `redirect_uri` | 必填。商户授权完成后微信跳回的地址，查询串里要做 URL 编码。域名必须与开发资料的授权发起页域名一致 |
| `auth_type` | 必填。`1` 只显示公众号，`2` 只显示小程序，`3` 两者都显示 |
| `kind` | 必填，只认小写。`pc` 是电脑端扫码授权页；`mobile` 是移动端链接，只能在微信客户端里打开 |

```json
{ "code": 0, "msg": "", "data": { "url": "https://mp.weixin.qq.com/cgi-bin/componentloginpage?..." } }
```

每次调用都会向微信申请新的预授权码，链接约 10 分钟后失效，不要缓存。授权入口页也必须在授权发起页域名下，并通过页面上的链接或按钮打开，详见 [`wechat-platform-setup.md`](wechat-platform-setup.md)。

可能的错误码：`1001`、`1003`、`1004`、`1005`。

### 3.4 用授权码完成授权

`POST /inner/auth-callback`，`Content-Type: application/json`

```json
{ "auth_code": "<微信跳回 redirect_uri 时附带的 auth_code>" }
```

```json
{ "code": 0, "msg": "", "data": { "appid": "wx1234567890abcdef" } }
```

本服务用授权码向微信换取授权信息，保存 `refresh_token`、令牌、权限集与账号信息，返回授权方 appid。微信同时会推送 `authorized` 事件，本服务收到后也会落库，所以即使下游没调这个接口，授权也不会丢；这个接口的作用是让下游当场拿到 appid。

可能的错误码：`1001`、`1003`、`1004`（缺 `auth_code`）、`1005`。

### 3.5 查询授权方账号信息

`GET /inner/authorizer?appid=<授权方 appid>`

```json
{
  "code": 0,
  "msg": "",
  "data": {
    "appid": "wx1234567890abcdef",
    "account_type": 2,
    "nick_name": "示例小程序",
    "head_img": "https://...",
    "user_name": "gh_0123456789ab",
    "alias": "",
    "principal_name": "示例科技有限公司",
    "service_type": 0,
    "verify_type": 0,
    "func_ids": [17, 18, 19],
    "auth_status": 1,
    "authorized_at": "2026-08-15T10:00:00.123456+08:00",
    "unauthorized_at": null,
    "created_at": "2026-08-15T10:00:00.123456+08:00",
    "updated_at": "2026-08-15T10:00:00.123456+08:00"
  }
}
```

| 字段 | 说明 |
|------|------|
| `account_type` | `1` 公众号，`2` 小程序 |
| `user_name` | 授权方原始 ID（`gh_` 开头） |
| `principal_name` | 主体名称 |
| `service_type` / `verify_type` | 微信 `api_get_authorizer_info` 返回的类型与认证类型，原值透传 |
| `func_ids` | 授权给本平台的权限集 ID 列表，可能为 `null` |
| `auth_status` | `1` 已授权，`0` 已取消授权。已取消授权的账号照常返回 `code: 0`，要看这个字段判断 |
| `authorized_at` / `unauthorized_at` | 最近一次授权成功、取消授权的时间，没有时为 `null` |

时间字段是 RFC 3339 格式。这个接口**不返回任何令牌**，取令牌请用 3.2。

可能的错误码：`1002`（本地没有这个授权方的账号信息）、`1003`、`1004`、`1005`。

### 3.6 小程序登录 code2session

`POST /inner/code2session`

```json
{ "appid": "<小程序 appid>", "js_code": "<小程序 wx.login 拿到的 code>" }
```

```json
{ "code": 0, "msg": "", "data": { "openid": "o...", "unionid": "", "session_key": "<session_key>" } }
```

返回本次微信给出的 `openid`、`unionid`、`session_key`，沿用[小程序登录换码](#小程序登录换码)的用户记录规则，不创建业务账号或业务会话。`unionid` 在微信没有返回时是空字符串。`session_key` 能解密用户数据，下游自己保管，不要写进日志。换码前尽力读取本地绑定快照，成功后仅在绑定仍有效时积累非空映射。读取、保存失败或同版本冲突均不改变登录结果，不用历史值补齐。直接向微信换码不会进入本服务的映射。微信拒绝非法 AppID 时返回 `1003`。

可能的错误码：`1001`、`1003`、`1004`、`1005`。

### 3.7 获取小程序用户手机号

`POST /inner/mp/user-phone`

```json
{ "appid": "<小程序 appid>", "code": "<手机号快速验证组件返回的 code>" }
```

```json
{
  "code": 0,
  "msg": "",
  "data": {
    "phone_number": "+86 13800000000",
    "pure_phone_number": "13800000000",
    "country_code": "86",
    "watermark": { "timestamp": 1755400000, "appid": "<小程序 appid>" }
  }
}
```

字段原样来自微信 `getuserphonenumber` 接口。本服务不落库手机号，也不写日志。

可能的错误码：`1001`、`1003`、`1004`、`1005`。

### 3.8 获取小程序用户加密密钥

`POST /inner/mp/user-encrypt-key`

```json
{ "appid": "<小程序 appid>", "openid": "<用户 openid>", "signature": "<签名>", "sig_method": "hmac_sha256" }
```

`signature` 由下游用该用户的 `session_key` 计算：`hex(HMAC_SHA256(session_key, ""))`，即以 `session_key` 为密钥对空字符串签名。`sig_method` 可省略，默认 `hmac_sha256`。

```json
{
  "code": 0,
  "msg": "",
  "data": {
    "key_info_list": [
      { "encrypt_key": "<密钥>", "version": 10, "expire_in": 3600, "iv": "<iv>" }
    ]
  }
}
```

可能的错误码：`1001`、`1003`、`1004`、`1005`。

## 4. 令牌的使用建议

- **每次调用微信接口前向本服务取令牌，不要自己长期缓存。** 本服务把令牌缓存在 Redis，命中缓存时不访问微信；剩余有效期不足 10 分钟时，先返回仍然有效的旧令牌，同时在后台续期。下游自己缓存的话，本服务续期或管理员人工作废之后，下游手里的旧令牌就失效了。
- **令牌只给调用微信用**，不要写进日志或返回给前端。
- 微信对本服务给的令牌返回 `40001`（令牌无效），通常是有别的系统用同一个 AppSecret 换发了令牌。这时重新取到的多半还是同一个值。请运维在管理端作废该令牌并立即重新取号：服务商令牌在「平台 → 服务商状态」，授权方令牌在该账号的概览页。

## 5. 事件下推

### 5.1 哪些消息会转发

微信推到「消息与事件接收 URL」（`/wx/isv/app/$APPID$/callback`）的授权方消息与事件，本服务验签、解密、去重、落流水之后：

- 代码审核结果 `weapp_audit_success`、`weapp_audit_fail`、`weapp_audit_delay`：本服务先更新自己的版本记录，再**同步转发**。本地处理和转发任一步失败，流水都记为「失败」并让微信重推，重推时两步都会再执行一次，下游可能收到重复报文。
- 公众号和服务号在工作台「自动回复」中从上到下匹配启用的规则。**首条命中即直接回复，不再下推**。无规则、关闭总开关、未命中或消息类型不支持时，原始明文 XML 继续同步转发。未配置或停用接收地址时跳过转发，不回复用户。
- 文字可选完全匹配、包含或前缀，忽略首尾空白和英文大小写。每条规则最多 20 个关键词，任一匹配即可。菜单点击 `CLICK` 和已关注用户扫码 `SCAN` 精确匹配 `EventKey`，区分大小写。扫码关注走关注规则。图片、语音、视频、位置和链接可按消息类型匹配。
- 每个账号最多 100 条规则，保存即生效。例：将「营业时间」完全匹配放在「时间」包含匹配前，发送「营业时间」只得到第一条回复。发送「人工客服」如无匹配，原样下推。工作台「测试匹配」仅预览已保存规则，不调用下游。
- 规则读取错误走微信重推。重推按当时配置重新匹配。手工回放直接下推，即使原消息曾命中本地规则。

服务商全局事件（ticket、授权、更新授权、取消授权）只由本服务消费，不转发。

另外，本服务在代小程序**提交审核**、**撤回审核**调用微信成功后各推一条自定义事件（微信在这两个动作上不发事件），见 5.8。

### 5.2 配置接收地址

接收地址按授权方逐个配置，没有全局默认值。在管理端打开该账号的「事件下推」页：

1. 填写接收地址。必须是 `http://` 或 `https://`，带主机名，不能带 `user:pass@` 和 `#` 片段，最长 512 字符。内网地址可以用；`http://` 会有明文传输提示，但不阻止保存。
2. 首次保存时页面会显示**签名密钥**，形如 `wxc_ep_` 加 64 位十六进制，共 71 个字符。**明文只显示这一次**，请立即复制到下游配置里。之后页面只显示掩码。
3. 需要换密钥时点「重置密钥」，新密钥同样只显示一次，旧密钥立即失效。
4. 下游维护期间可以关掉「启用下推」开关，配置与密钥保留；「删除配置」会连密钥一起删掉。

没有配置或已停用的授权方，消息照常落流水，状态记为「跳过」，并给微信回 `success`。之后配好地址，可以在「平台 → 回调流水」里筛出这些记录重放补投。

### 5.3 请求格式

```http
POST <接收地址>
Content-Type: application/xml; charset=utf-8
User-Agent: wx-component-pro/<版本>
X-Wxc-Appid: wx1234567890abcdef
X-Wxc-Event-Id: 10086
X-Wxc-Idempotency-Key: msg:24000000123456789
X-Wxc-Msg-Type: text
X-Wxc-Delivery: initial
X-Wxc-Timestamp: 1755400000
X-Wxc-Nonce: 7f3a91c2b4d5e6f0
X-Wxc-Signature: <64 位十六进制>

<xml><ToUserName><![CDATA[gh_0123456789ab]]></ToUserName><FromUserName><![CDATA[o...]]></FromUserName>...</xml>
```

请求体是微信报文解密后的**明文 XML 原文**，逐字节原样，格式与微信直接推给公众号或小程序的消息相同。

| 请求头 | 说明 |
|--------|------|
| `X-Wxc-Appid` | 授权方 appid |
| `X-Wxc-Event-Id` | 本服务回调流水的 ID（字符串）。重推与重放时不变 |
| `X-Wxc-Idempotency-Key` | 去重键，请当作不透明字符串使用，最长 128 字符。目前的形式：有 `MsgId` 的报文是 `msg:<MsgId>`，没有 `MsgId` 的事件是 `wevt:<Event>:<ToUserName>:<FromUserName>:<CreateTime>`，带 `AuditId` 的自定义事件在末尾再加 `:<AuditId>`，超长时是 `evth:<sha256>`。无 MsgId 且带 EventKey 的 CLICK、SCAN 使用包含事件值的散列键，历史回放沿用原键 |
| `X-Wxc-Msg-Type` | 报文的 `MsgType`，不解析 XML 也能路由 |
| `X-Wxc-Event` | 报文的 `Event`，只在 `MsgType` 为 `event` 时出现 |
| `X-Wxc-Delivery` | `initial` 首次投递；`retry` 微信重推后再次投递；`replay` 管理员在管理端重放 |
| `X-Wxc-Timestamp` / `X-Wxc-Nonce` | 签名用的 Unix 秒级时间戳与 16 位十六进制随机串 |
| `X-Wxc-Signature` | 签名，算法见 5.4 |

### 5.4 验签

```
signingString   = X-Wxc-Timestamp + "\n" + X-Wxc-Nonce + "\n" + hex(SHA256(请求体原始字节))
X-Wxc-Signature = hex(HMAC_SHA256(签名密钥, signingString))
```

签名覆盖的是请求体的 SHA-256 摘要。下游要用**原始字节**计算，不要先解析 XML 再重新序列化。校验时：

- 用常数时间比较签名；
- 拒绝与当前时间相差超过 300 秒的 `X-Wxc-Timestamp`；
- 防重放用 `X-Wxc-Idempotency-Key` 去重，本服务不保存 nonce。

Go 示例：

```go
import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"strconv"
	"time"
)

func verifyWxc(secret string, h http.Header, body []byte) bool {
	ts := h.Get("X-Wxc-Timestamp")
	t, err := strconv.ParseInt(ts, 10, 64)
	if err != nil {
		return false
	}
	if d := time.Now().Unix() - t; d > 300 || d < -300 {
		return false
	}
	sum := sha256.Sum256(body)
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(ts + "\n" + h.Get("X-Wxc-Nonce") + "\n" + hex.EncodeToString(sum[:])))
	want := hex.EncodeToString(mac.Sum(nil))
	return hmac.Equal([]byte(want), []byte(h.Get("X-Wxc-Signature")))
}
```

Python 示例：

```python
import hashlib, hmac, time

def verify_wxc(secret: str, headers, body: bytes) -> bool:
    ts = headers["X-Wxc-Timestamp"]
    if abs(time.time() - int(ts)) > 300:
        return False
    signing = ts + "\n" + headers["X-Wxc-Nonce"] + "\n" + hashlib.sha256(body).hexdigest()
    want = hmac.new(secret.encode(), signing.encode(), hashlib.sha256).hexdigest()
    return hmac.compare_digest(want, headers["X-Wxc-Signature"])
```

服务端的权威实现是 `internal/dispatch/forwarder.go` 的 `Sign` 函数。

### 5.5 下游怎么响应

本服务只认两种响应，前后空白会被忽略：

| 下游返回 | 本服务的处理 | 流水状态 |
|----------|--------------|----------|
| `2xx`，响应体为空或 `success`（不分大小写） | 不回复用户，给微信回 `success` | 成功 |
| `2xx`，响应体以 `<xml` 开头 | 当作被动回复明文，加密后回给微信 | 成功 |
| `2xx`，其它任何内容（HTML 错误页、JSON 等） | **按失败处理** | 失败，记录响应体前 512 字符 |
| 非 `2xx`，包括 `3xx` | 失败。本服务不跟随重定向 | 失败，记录状态码与响应体前 512 字符 |
| 超时、连接失败 | 失败 | 失败，记录错误 |

第三行是刻意的：下游挂掉时，反代经常返回 HTTP 200 的错误页。宽容处理会让消息悄悄消失，而流水显示成功。本服务最多读取 64KB 响应体。

被动回复的格式与微信公众号、小程序的被动回复相同，`ToUserName` 与 `FromUserName` 对调。下游返回明文，不需要自己加密：

```xml
<xml>
  <ToUserName><![CDATA[用户的 openid]]></ToUserName>
  <FromUserName><![CDATA[gh_0123456789ab]]></FromUserName>
  <CreateTime>1755400000</CreateTime>
  <MsgType><![CDATA[text]]></MsgType>
  <Content><![CDATA[你好]]></Content>
</xml>
```

### 5.6 超时

微信只等 5 秒。本服务给下游的单次请求整体超时是 `DISPATCH_TIMEOUT_MS`，默认 3500 毫秒，包括建立连接与读取响应体。剩下的时间留给解密、落库和加密回包。

下游应在超时内完成响应。耗时的业务先返回 `success`，再异步处理；需要稍后回复用户的，用客服消息接口自己发送。

### 5.7 失败、重推与重放

本服务**不做本地重试**，补偿完全依靠微信重推和管理端重放：

- 转发失败时，本服务给微信回空 body。微信约 5 秒后重推，最多 3 次。重推到达时本服务复用同一条流水再投递一次，`X-Wxc-Event-Id` 与 `X-Wxc-Idempotency-Key` 不变，`X-Wxc-Delivery` 为 `retry`。
- 3 次都失败后，微信不再推送，用户可能看到「该公众号提供的服务出现故障」。这条流水保持失败状态，管理员修好下游后可以在「平台 → 回调流水」里重放。
- 重放时 `X-Wxc-Delivery` 为 `replay`。重放时微信早已不再等待，所以**下游返回的被动回复会被丢弃**；需要回复用户的，下游据此改用客服消息接口。

所以**下游必须按 `X-Wxc-Idempotency-Key` 去重**。最典型的重复投递是：下游已经处理完，但响应超过了超时时间，本服务判为失败，微信随后重推。

### 5.8 提交审核与撤回审核事件

微信在提交审核、撤回审核时都不发事件。管理员在本服务管理端为小程序提审、撤回，调用微信成功后，向该授权方的接收地址推一条与微信事件同形状的报文：

```xml
<xml><ToUserName><![CDATA[gh_0123456789ab]]></ToUserName><CreateTime>1796519174</CreateTime><MsgType><![CDATA[event]]></MsgType><Event><![CDATA[wxc_audit_submit]]></Event><AuditId>123456789</AuditId></xml>
```

| 字段 | 说明 |
|------|------|
| `ToUserName` | 小程序原始 ID。本服务没有该账号信息时为空，可改用 `X-Wxc-Appid` 识别 |
| `CreateTime` | 调用微信成功时的 Unix 秒 |
| `MsgType` | 固定 `event` |
| `Event` | `wxc_audit_submit` 提交审核；`wxc_audit_withdraw` 撤回审核 |
| `AuditId` | 微信审核单号。撤回事件带被撤回的那一单 |

报文不带 `FromUserName`。请求头、签名和响应判定与 5.3 至 5.5 相同，`X-Wxc-Msg-Type` 为 `event`，`X-Wxc-Event` 为事件名。

这两条不是微信推送，**没有微信重推**：

- 投递失败不影响提审、撤回本身的结果。流水记为「失败」，修好下游后在「平台 → 回调流水」里重放。
- 下游返回的被动回复会被丢弃。
- 推送只覆盖经本服务发起的提审和撤回。在微信开发者工具或小程序后台直接操作时，本服务不知道，不会推送。

## 6. 授权一个新商户

由下游页面发起授权的完整流程：

1. 下游页面调用 `GET /inner/auth-url` 取链接，`redirect_uri` 指向下游自己的页面。放置链接的页面、`redirect_uri`、开发资料的授权发起页域名三者域名一致。
2. 商户在页面上点开链接（PC），或在微信里打开移动端链接，确认授权。
3. 微信跳回 `redirect_uri`，查询串带 `auth_code`。下游调用 `POST /inner/auth-callback` 拿到授权方 appid。
4. 之后用 `GET /inner/authorizer?appid=` 查账号信息，用 `GET /inner/authorizer-access-token?appid=` 取令牌。
5. 需要接收该账号的消息时，请运维在管理端为它配置事件下推地址（见 5.2）。

也可以由运维在管理端「平台 → 授权新账号」生成链接发给商户，授权结果由微信推送的 `authorized` 事件落库，下游不需要参与。
