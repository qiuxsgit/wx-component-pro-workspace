# 模板项目与租户可见范围实施计划

> **For agentic workers:** Use `superpowers:subagent-driven-development` or `superpowers:executing-plans` after the user selects an execution method. Steps use checkbox syntax for tracking.

从草稿入库时选择模板项目，一次提交后按项目范围向租户开放。平台模板列表只读展示项目范围，已有模板由管理员逐条归入。

Go 服务端在 MySQL 保存项目、租户分配、模板归属和入库记录。租户列表与上传校验共用归属和范围查询。React 管理端沿用模板库页面和租户选择器。

[模板项目设计和界面](../specs/2026-12-07-template-projects-design.md)

## 共同约束

- 使用父仓和子仓当前分支及工作树。提交时只暂存本任务文件，按工作区规则同步子模块指针。
- 业务主键由 Redis idgen 分配，MySQL 使用有符号 `BIGINT`。管理端 JSON 中项目、模板、草稿、租户和入库记录 ID 使用字符串。微信模板 ID 和草稿 ID 的 `0` 是有效值。
- 旧模板的逐条可见规则退出授权计算。未归入项目的模板对租户隐藏，按 ID 上传也要拒绝。平台管理员继续在模板库查阅和归入这些版本。
- 沿用管理端桌面外壳、居中 Dialog、现有令牌和就地错误。窄窗口延续桌面布局。平台角色、工作空间权限和微信类型走现有路径。
- 开发增量放在 `sqls/develop/develop.sql`。旧规则的数据表随代码切换退出读写，历史 SQL 保留发布时的原样。旧表保留供历史回溯，本次运行时只有一套权限规则。

## 接口契约

以下路径相对于 `/api/admin/v1`。`TemplateProject` 协议包含 `project_id`、`name`、`visibility` 和 `tenants`。`tenants` 项仅含 `tenant_id` 和 `name`，用于在平台端预览范围变化。写入仍传 `tenant_ids`。范围值沿用 `1` 通用、`2` 专用。

| 请求 | 输入和结果 |
| --- | --- |
| `GET /platform/template-projects` | `{items: TemplateProject[]}`，每项目另带 `template_count`，只统计已保存的模板归属。 |
| `POST /platform/template-projects` | `{name, visibility, tenant_ids}`，返回新 `TemplateProject`。默认专用、空租户。名称去首尾空格，1–40 字，同名返回冲突。 |
| `PUT /platform/template-projects/:id/visibility` | `{visibility, tenant_ids}`，返回更新后的 `TemplateProject`。 |
| `GET /platform/templates?template_type=0/1` | 保留微信字段。每条的 `project` 为 `TemplateProject` 或 `null`，页面从该字段只读展示范围。 |
| `PUT /platform/templates/:id/project` | `{project_id, template_type}`，检查目标项目与相应类型下的模板存在，保存归属。旧模板首次归入和后续移动共用。 |
| `POST /platform/templates` | `{draft_id, draft_created_at, template_type, project_id}`，返回 `{import_id, status, template_id}`。状态为 `bound` 或 `pending`，后者的 `template_id` 为 `null`。`draft_created_at` 使用所选草稿的 `create_time`。 |
| `GET /platform/template-imports` | `{items: [...]}`，待确认条目包含 `import_id`、`draft_id`、`user_version`、`template_type` 和原选项目。 |
| `POST /platform/template-imports/:id/resolve` | `{}` 查询并尝试确认。管理员从名单明确选择时提交 `{template_id}`。返回和入库同形，待确认时可另带当前候选版本。以记录中的项目和微信类型为准。 |
| `DELETE /platform/template-imports/:id` | 管理员核实微信未生成模板后结束结果未知的记录。发起期限结束后，服务端再查一次微信。确认已入库则返回已归属结果，有可能匹配的版本则返回候选，查不到候选时删除记录并返回空数据。 |

入库与恢复响应中，`bound` 带实际所属项目。`pending` 带 `wechat_confirmed`，用于区分「待确认归属」与「微信入库结果待核对」。明确微信失败走原有错误信封。`PUT /platform/templates/:id/visibility` 下线。工作空间 API 的响应契约保持原样，服务端查询与上传校验按项目判断。平台代上传的范围是平台模板库，包括尚未归项目的模板。

## 评审重点

- 微信字段缺失与 ID `0` 必须可区分，存在其他入库记录时只确认本次草稿。
- 写微信前持久化项目选择，写微信结果不确定时恢复路径避免二次入库。
- 同时确认两次时不覆盖已归项目的模板，租户注销与项目保存采用同样的锁顺序。
- 旧规则中原本通用的模板经过升级后也必须先归项目，租户列表与直接上传同步处理。
- 租户列表只返回公开给本租户的微信模板字段，项目租户名单仅由平台端读取。

## 任务一　项目持久化、管理端接口和租户校验

服务端文件包括 `sqls/develop/develop.sql`，`internal/mpdev/visibility.go` 与 `visibility_integration_test.go`，`internal/adminapi/{api,templates,template_projects}.go`，`internal/userapi/{api,authorizers,authorizers_test}.go`，`cmd/server/{main,tenant_auth}.go`，`internal/adminapi/platform_ownership_integration_test.go`，`internal/tenant/{members,members_integration_test,repository_integration_test}.go`，`internal/oplog/model.go`。

- [ ] 新增租户 API 用例，断言同一专用项目的模板 `0`、`51` 仅租户 A 可列出并上传，且响应没有 `project`、`tenant_ids`、`visibility`。B 直接提交 ID 被拒，项目改通用后 B 立即可见两条。补平台代上传测试，未归项目可按平台权限直接上传。执行 `go test ./internal/userapi ./internal/adminapi -run Template` 验证红灯。
- [ ] 在 `visibility_integration_test.go` 加 `TestTemplateProjectPolicyReplacement`，覆盖旧表原本通用但未归项目仍拒绝，迁入后按项目范围生效，移到空专用项目后租户都不可见，删除一个版本的归属后其他版本仍使用原范围。并发租户注销后，项目分配里必须没有该租户。使用 `WXC_TEST_DSN` 与 `-tags=integration` 验证红灯。
- [ ] 新增项目、项目租户、模板归属三表，分别给项目名称、`(project_id, tenant_id)`、`template_id` 加唯一约束。项目租户表另外按 `tenant_id` 建索引。更新 `internal/tenant` 的租户注销清理及相关测试。范围事务先按 ID 升序用 `FOR SHARE` 锁住并检查选中租户，再锁项目行替换分配，沿用租户注销先锁租户的顺序。通用写空分配，专用去重并拒绝不存在或已注销的租户。
- [ ] 将现有 `VisibilityRepository` 改为 `TemplateProjectRepository`。保留 `Policies(context.Context, []int64) (map[int64]TemplatePolicy, error)` 和 `TemplatePolicy.VisibleTo`，改从模板归属连项目及租户，缺失归属无权限。提供 `List`、`Create`、`SaveScope`、`Assign`、`DeleteAssignment`，前两条写路径分别维护项目范围和模板归属。管理端按项目查询返回项目名和范围，旧模板返回 `project: null`。删模板复用现有微信成功后清理本地的时序。
- [ ] 在现有平台路由挂项目列表、创建、设置范围和模板归入，移除旧范围写路由。写操作用现有 `a.write` 审计，记录模板/项目 ID 和范围类型。未找到模板或项目返回 404，输入格式错误返回 400。`project` 只在 `platformTemplates` 中附加，租户继续用 `templateJSON`。
- [ ] 执行 `go test ./internal/adminapi ./internal/userapi ./internal/mpdev ./internal/tenant`。用 `WXC_TEST_DSN` 指向专用测试库并应用增量，执行 `go test -tags=integration ./internal/mpdev ./internal/adminapi ./internal/tenant`，确保 SQL 用例实际运行并通过。

## 任务二　同一次提交入库与恢复归属

服务端文件包括 `pkg/wxopen/wxatemplate.go` 与 `wxadev_test.go`，`internal/mpdev/templates.go`、新 `template_imports.go` 与 `template_imports_integration_test.go`，`internal/adminapi/templates.go`、新 `template_imports.go` 及 `mp_test.go`、`helpers_test.go`，`sqls/develop/develop.sql`。

- [ ] 在已授权的测试环境只读检查普通和标准模板列表的 `draft_id` 实际返回情况。先查现有响应样本和已配置的测试环境。记录字段是否出现及形态，避免记录票据、令牌或完整真实业务数据。若环境不可用，按字段可缺失实现并把真实微信联调列为发布前验收。官方示例仍不足以断定该字段一定存在。
- [ ] 增加 `TestTemplateListDraftIDPresence` 与入库 handler 场景。覆盖 ID `0`、省略字段、同草稿两条候选、列表先空后可查、首次写归属失败、明确失败后可重提、没有回包且核实未入库后可重提、同类型并发的另一草稿不可误绑、已有归属按实际项目结束。断言查归属路径无再次微信入库调用。用 `go test ./pkg/wxopen ./internal/adminapi -run 'TemplateListDraftIDPresence|TemplateImport'` 验证红灯。
- [ ] 在 `wxopen.Template` 加 `DraftID *int64` 区分缺省与 `0`。为 `addToTemplate` 验证明示的 `errcode`，用现有 `APIError` 表示非零微信业务码。文档将 `-1` 列为系统繁忙并提示稍后再试，同样按明确失败处理。无有效响应时记为结果未知。取令牌失败发生在微信写请求之前，按明确失败处理。[微信错误码](https://developers.weixin.qq.com/doc/oplatform/openApi/thirdparty-management/template-management/api_addtotemplate.html)
- [ ] 加 `template_import`，以 `(draft_id, draft_created_at, template_type)` 唯一定位提交，记录项目、草稿版本与来源 AppID、所选类型的基线模板 ID 集合、微信确认标记和最终 `template_id`。查到重复请求时返回原记录，项目不一致报冲突。首次提交先校验项目和草稿并读取所选类型的基线。基线读取失败直接报错。成功保存待确认记录后才调用微信。用有界的 `context.WithoutCancel` 延续微信调用和本地写入，截止时间为记录创建后 30 秒。明确微信失败时移除入库记录释放唯一键，错误仍进审计。收到 `errcode=0` 后先写入微信确认标记，再查模板 ID。无回包或进程中断时记录继续可查。
- [ ] 查询同类型列表，在基线之外、草稿 ID 唯一匹配时自动确认。来源 AppID 同时存在时核对一致。人工候选须同类型、在基线之外、来源 AppID 和版本号相符，且草稿 ID 存在时须一致。只有实际微信响应证实 `create_time` 与草稿同义时才用它辅助核对。提交人工确认时服务端重新核对候选并审计模板 ID。归属写入与完成记录同一事务，锁入库记录并用模板唯一键处理同时归入。若同一已匹配模板已有归属，完成记录并返回实际项目，由界面说明当前归属。已经完成的记录返回原结果。
- [ ] 接入 `/platform/template-imports` 和恢复路径。列表读取失败或不能唯一匹配时保留记录。已确认微信成功的记录继续处理归属。结果未知且管理员核实微信未入库时，结束路径在调用期限结束后重查微信，发现已入库则完成归属，存在可能关联的候选或查询失败则继续待确认。通用「设置所属项目」在现有模板列表中确认了唯一待确认记录时，一并完成该记录并返回实际项目。删除微信模板后，本地同一事务清理对应归属和已完成入库记录，允许同一草稿重新入库。
- [ ] 在 `template_imports_integration_test.go` 覆盖相同草稿并发插入唯一记录、同模板并发归入时保留实际归属、明确失败和核实未入库后释放唯一键、重新查出候选时保留记录、手动归入再删除后可重新加入。运行 `go test ./pkg/wxopen ./internal/mpdev ./internal/adminapi ./internal/userapi` 和 `go test -tags=integration ./internal/mpdev ./internal/adminapi`。

## 任务三　管理端项目页签与入库交互

管理端文件包括 `src/lib/{types,queries}.ts`，`src/features/platform/{TemplatesPage,TemplatesPage.test,TemplateDraftDialog,TemplateVisibilityDialog,DeleteTemplateDialog}.tsx`，新增 `TemplateProjectsPanel.tsx`、`TemplateProjectDialog.tsx`、`TemplateProjectAssignmentDialog.tsx`、`TemplateImportDialog.tsx`。原范围弹窗代码转用项目，沿用租户搜索、分页、跨页选择与校验。

- [ ] 在 `TemplatesPage.test.tsx` 改接项目接口并写红灯用例。模板库中同项目两行只读范围一致，未归项目显示「租户不可见」，行操作只有归项目和删除。项目范围更新后，两行同步改变。草稿每次打开项目未选择，就地新建后已选微信类型保留。旧模板归入及移动有影响预览。待确认重试只打恢复接口，单次明确入库错误保留表单选择。执行 `npm run test -- src/features/platform/TemplatesPage.test.tsx` 验证红灯。
- [ ] 更新 `CodeTemplate.project`、`TemplateProject`、`TemplateImport` 合同和 hooks。沿用集中查询键与 `src/lib/api.ts`。保存范围、归入/移动、入库或确认成功时作废模板和项目键。入库另外刷新草稿和待确认列表。删除按现有逻辑确认微信列表的结果，项目版本数随之刷新。
- [ ] 模板库增加「所属项目」列及筛选，保留「租户可见范围」列和按生效范围筛选。范围直接读取 `template.project`，归属为空时显示「租户不可见」。原行级范围按钮替换为「设置所属项目」。专用项目按返回的租户名单比较变化，涉及通用时提示所有租户及未来新租户。项目页签展示名称、范围、版本数和操作，版本数可跳转过滤后的模板库。
- [ ] 新建和编辑共用项目范围表单，从项目页签和入库流程打开居中弹窗。入库时就地创建成功后选中新项目并保留微信类型。专用空名单显示「未分配，租户不可见」。入库结果为待确认时显示持久提示。确认弹窗支持重试查询和必要时明确选择模板，选择后显示实际生效的项目范围。只有入库结果未知的条目显示「确认微信未入库」。该操作在二次确认后结束记录，给出从草稿箱重新加入的提示。覆盖明确微信失败和结果待核对两类界面状态。
- [ ] 运行管理端 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`，全部通过。

## 任务四　交付验收和代码地图

- [ ] 运行服务端 `gofmt -l .`、`go vet ./...`、`golangci-lint run` 和 `go test ./...`。核实并行未提交改动产生的独立报错，按工作区约定只修本任务文件。
- [ ] 在本地运行的管理端用桌面 1024px 和 1440px 对照原型，走通项目范围编辑、同真实 AppID 的草稿分别进入不同项目、旧模板归入、正常入库和待确认恢复。用工作空间会话验证列表与直接提交的授权一致。验证真实微信请求只在已获授权的测试环境执行。
- [ ] 服务端、管理端和增量 SQL 同次发布，核对新后台与新接口配套。更新工作空间授权校验后，旧模板按上线指引逐条归入项目。
- [ ] 运行工作区 `code-map-update`，更新 `docs/code-map/{server,admin,console}.md` 的接口、表、页面、权限和文件映射。核对发布增量，记录上线后先归入旧模板再恢复租户可用的操作顺序。按执行约定处理本任务的子仓提交和父仓指针。

## 联合评审记录

Claude 初审指出入库失败或没有回包时，待确认记录可能占用唯一键并阻塞重新提交。计划已明确释放条件。复审确认原阻塞项已解决，本轮未发现新的阻塞项。根据复审补充了结束记录前的微信查询、基线读取失败的行为和候选校验。微信明示非零返回码按文档和已确认的业务规则处理。新建与编辑继续共用项目范围表单。
