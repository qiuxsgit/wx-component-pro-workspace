# 公众号图文 AI 编辑实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` or `superpowers:executing-plans` to implement this plan task by task. Steps use checkbox syntax for tracking.

**目标** 在现有公众号草稿编辑器交付写文案、局部续写、智能排版、AI 审稿和生成初稿。

**架构** Go 服务中的专用编辑 Agent 在一次请求内执行所选操作，通过 NDJSON 传回阶段、段落和结构化结果。工作台使用当前 Tiptap 实例应用改动和维护撤销历史，实时预览沿用当前文章渲染组件。

**技术栈** Go 1.25.7、Gin、标准库 HTTP 客户端、React 19、Ant Design 6、Tiptap 3、Node 24、Vitest。

**确认稿** [业务与界面设计](../specs/2026-12-08-console-official-account-ai-editing-design.md)。界面以 2026-12-08 确认的 `official-account-ai-editor-v7.html` 为准，路径见设计。原型中 `/` 菜单、续写浮层和右栏 AI 结果的交互均纳入验收。

## 全局约束

- 在父仓和两个子模块当前的 `develop` 分支、当前工作树执行。按任务核对 `git status` 并只暂存相关路径。提交子模块后立即在父仓同步对应指针和同一功能文档，父仓推送跟随子模块。
- 复用 `oa.content.manage`、会话、账号归属、成员分配与公众号草稿能力。AI 凭据配置在 Go 服务。保留现有保存、发布、微信凭据和只读正文规则。
- 文案方向为可选自由文本。图文组内操作绑定当前篇，每个编辑页同时运行一个任务。取消或失效后保留已插入内容，阻止旧结果回填。
- 现有四栏、桌面最小 1120px、Ant Design 6。文章级表单使用居中弹窗，`/` 续写使用段落旁非模态浮层。正文、日志和操作审计分别沿用现有数据边界。

## 评审重点

1. 账号同一空间但未分配给成员、缺草稿授权或伪造请求头。验证模型从未被调用。见任务 2。
2. 模型在长暂停后才返回下一段，或者切篇和手动编辑后旧流仍送到。验证整次写入可撤销，延迟结果无法进入当前篇。见任务 3、4。
3. 排版输入含重复段落、嵌套列表、图片和链接。验证按块执行，正文字符、图片与链接属性一致。见任务 5。
4. 审稿原句重复、有 emoji、分布在连续的不同 rich-text marks 中或被前一条采纳影响。验证定位与替换只作用于仍能唯一匹配的位置。见任务 5。
5. 代理拆分 UTF-8、上游晚报错或流在结束前断开。错误仍可追踪，自动写入保留已完成段落，重试对应步骤。见任务 1、2、3、5。

## 跨端契约

`POST /api/v1/tenants/:tid/authorizers/:appid/content/ai`。使用工作台同源 Cookie 与 `X-Workspace-Request: 1`。`GET .../content/capabilities` 附加 `ai: {available, reason?}`。未配置时返回 `available:false, reason:"not_configured"`，草稿、素材和发布能力继续按原契约返回。控制台兼容旧服务缺少 `ai` 字段。

| 字段 | 格式与用途 |
|---|---|
| `operation` | `write`、`continue`、`format`、`review`、`draft` |
| `title`, `direction`, `instruction` | 字符串。方向自由填写。`write`、`continue`、`draft` 要求非空 `instruction`。`format` 只需要 `blocks`。 |
| `blocks` | `[{id, kind, text}]`。`id` 是当前 Tiptap 顶层块的零基序号。序号仅对本次请求有效。提交段落文本和类型，图片/链接属性、HTML 和账号凭据不进入模型。`format` 只提交选区覆盖的块或全文块。`continue` 只提交插入位置上方的块。 |
| `selection` | `write` 在有选区时传所选文本。前端保留选区起止和插入点供应用。 |
| `context_heading` | `continue` 紧邻的上文为小标题时传该标题，首段仅有标题时用 `title`。 |

空白稿的每个 `paragraph` 事件只带一个非空纯文本段落。`continue` 成功前要收到完整流与唯一一个 `paragraph`，再一次性写入。`draft` 的输入不带原有正文块，Agent 按生成段落从 0 编号，后两步沿用这些 ID。空稿首段替换 Tiptap 初始空段。客户端保留生成序号到节点位置的映射，自动排版前核对节点文本与接收的纯文本一致。

| NDJSON 事件 | JSON 字段 |
|---|---|
| `stage` | `{type:"stage", stage:"write"\|"continue"\|"format"\|"review"}` |
| `paragraph` | `{type:"paragraph", text}` |
| `layout` | `{type:"layout", changes:[{block, style?, level?, bold?}]}`。每块最多一条。`style` 为 `paragraph`、`heading`、`bullet_list`、`ordered_list`、`blockquote`，标题 `level` 取 1–6。可以用空数组表示无需调整。 |
| `review` | `{type:"review", issues:[{block?, field:"body"\|"title", kind:"typo"\|"expression"\|"consistency"\|"verify", quote, reason, replacement?}]}`。标题和 `verify` 项只定位、忽略或确认，输出无自动替换。 |
| `heartbeat` | `{type:"heartbeat"}`。等待模型期间最多 15 秒发送一次保活事件，客户端接受该事件并保持当前步骤。 |
| `done` / `error` | 成功最后一行为 `{type:"done"}`。已开流失败最后一行为 `{type:"error", stage, code, message}`，错误码为 `timeout`、`provider`、`invalid_output`、`empty`。两者互斥。 |

开流前沿用工作台 JSON 信封，包括 HTTP 200 + 业务错误码。成功开流为 `application/x-ndjson; charset=utf-8`。客户端收到结束事件前的 EOF 或解码错误按中断处理。Go handler 设置 `X-Accel-Buffering: no`，逐事件 flush。每阶段超时 90 秒，全流程最多 270 秒。控制台 Nginx 相邻两次读取的空闲超时为 100 秒。沿用 2 MiB JSON 请求上限，再限制输入文本总量 32,768 个 Unicode 字符、每个模型步骤输出 16,384 个 Unicode 字符。超限保留可重试错误，禁止静默截断。

## 任务 1 · 模型连接和单篇编排

**文件** 创建服务端 `internal/oaedit/{model,client,agent}.go`、`client_test.go`、`agent_test.go`。修改 `internal/config/{config,config_test}.go`、服务端 `.env.example` 和 `README.md`。

**接口** `oaedit.NewClient(endpoint, key, model string, httpClient *http.Client) *Client` 提供 `Stream(ctx context.Context, system, user string, emit func(string) error) error`。`oaedit.NewAgent(model oaedit.Model) *Agent`；`(*Agent).Run(ctx context.Context, req Request, emit func(Event) error) error`。`Request` 与 `Event` 使用跨端契约，`Validate(Request) error` 在开流之前调用。`config.Config.OfficialAI` 存储 `Endpoint`、`Key`、`Model`，`Enabled() bool` 根据三值齐备计算。

- [ ] 写 `TestModelStream`，用 `httptest.Server` 返回跨读块的中文 SSE、`[DONE]`、非 2xx 和断流。累计文本须一致，异常不得包含上游响应体。上下文取消须取消上游请求。写 `TestAgentOperations`，断言方向原文进入模型，`draft` 严格执行三阶段，第二步失败不调用第三步，续写只发一个完整段落。
- [ ] 运行 `go test ./internal/oaedit ./internal/config`。新增测试先在缺少类型或行为时失败。
- [ ] 用直接配置的 OpenAI 兼容 Chat Completions URL、模型名和 Bearer 密钥发请求。三项环境变量为 `OFFICIAL_AI_ENDPOINT`、`OFFICIAL_AI_MODEL`、`OFFICIAL_AI_API_KEY`，未完整配置时关闭能力并记录不含配置值的提示。HTTP 客户端禁止重定向凭据和稿件。读取 SSE 的 `choices[0].delta.content`，识别 `[DONE]` 和 provider error，忽略事件中的非正文增量。按 UTF-8 字符校验预算并尊重取消。
- [ ] 分离模型系统指令与正文输入，正文只作为资料。写稿以空行拆成完整段落，尾段在正常结束后提交。续写完整收集后折叠换行成一个段落。排版和审稿完整收集后按对应结构解码，拒绝语义非法输出，引用核对留在前端做位置校验。编排用 `switch`，`draft` 复用写稿、排版、审稿三个函数，各阶段用独立的 90 秒子 context。阶段失败后上报失败阶段并停止后续步骤。模型不配置工具或微信凭据。
- [ ] 重跑 `go test ./internal/oaedit ./internal/config`。确认配置只在服务端读取，空配置允许部署，测试不依赖外网。按子模块指针策略记录本任务。

## 任务 2 · 工作台鉴权与流式入口

**文件** 修改服务端 `internal/userapi/{api,official_content}.go`、`cmd/server/{main,tenant_auth}.go` 和 `internal/httpx/envelope.go`。新增 `internal/userapi/official_ai.go`、`official_ai_test.go`。修改工作台 `docker/nginx.conf.template`。

**接口** `userapi.Deps.OfficialAI *oaedit.Agent` 由 `main` 依据有效配置创建，并经 `newUserAPI` 注入。`registerOfficialAI(protected)` 用 `a.reg` 注册路径和 `oa.ai.edit` 审计动作。`httpx.SetStreamResult(c, code, subCode)` 只更新 `Result` 的业务结果，不写响应体。

- [ ] 基于 `official_content_test.go` 的权限矩阵测试 `TestOfficialAIAccountScope`。断言跨租户、未分配、没有 `oa.content.manage`、缺 `X-Workspace-Request` 或草稿能力不可用均走信封、模型调用次数为零。`TestOfficialAIStream` 通过 `API.Register` 安装真实会话、范围与审计中间件，用 `httptest.NewServer` 和可控假模型验证未配置能力、`Flush`、等候模型时的心跳、阶段失败、断开取消、`done` 后无额外信封及成功/失败审计分类。
- [ ] 运行 `go test ./internal/userapi ./internal/httpx ./cmd/server`，确认新用例在现有入口缺失时失败。
- [ ] 路由沿用成员与账号范围中间件。开流前复用 `bindContent`，检查 `oaedit.Validate`、可用配置和 `OfficialContent.Capabilities(...).Draft.Available`。`capabilities` 在 userapi 包装现有响应，AI 状态随草稿能力与服务配置计算。以请求 context 为父级，最多运行 270 秒。Agent 向通道投递事件时同时监听取消，handler 循环是 `ResponseWriter` 的唯一写入方，从通道和心跳计时器收集事件并顺序 flush。写入失败或客户端断开时立即取消上游。总预算超时且连接仍在时发送 `timeout` 终止事件。审计码记录成功 200、超时 408、取消 499、上游及输出错误 502。详细字段只记录操作、阶段、耗时和状态。
- [ ] 为 `.../content/ai` 新增精确范围的 Nginx location，沿用上游与同源请求头，配置 `proxy_buffering off`、`proxy_read_timeout 100s` 和 `client_max_body_size 2m`。现有 `/api/v1/` 其余位置保留原设置。
- [ ] 重跑服务端目标包测试，用 `httptest.NewServer` 验证首段可在末段放行前从 `Body` 读取。保存/发布用例继续通过。按两侧子模块指针策略记录本任务。

## 任务 3 · 控制台流式请求和当前篇会话

**文件** 修改工作台 `src/lib/{api,officialContent}.ts`。新增 `src/lib/officialAi.ts`、`officialAi.test.ts` 与 `src/pages/officialContent/{useAiEditing.ts,aiEditor.ts,aiEditor.test.ts}`。

**接口** `api.ts` 提供 `postNDJSON<T>(path: ApiPath, body: object, signal: AbortSignal, onEvent: (value:T)=>void): Promise<void>`。`officialAi.ts` 提供 `runOfficialAI(path: ApiPath, request: AIRequest, signal: AbortSignal, onEvent: (event: AIEvent)=>void): Promise<void>` 和跨端类型。`useAiEditing({path, generation, editor, locked})` 向编辑器界面暴露 `start(request,target)`、`stop()`、`state`，其中 `target` 带当前篇代次与正文版本。`aiEditor.ts` 提供块快照、按操作范围取材、历史分组与插入。

- [ ] 写 `it('decodes split UTF-8 and rejects streams without a terminal event')`，将一个汉字在不同 `ReadableStream` 块拆开。测试 HTTP 200 业务错误信封、空稿首段替换占位空段、心跳后断开和 `it('ignores late output after cancel, article change or manual edit')`。写 `it('undoes several paragraphs arriving more than 500ms apart in one step without undoing manual edits')`，并测试写入途中用原生 History 的撤销命令中止请求。用受控流和 `@tiptap/pm` 的同一份 History 逻辑校验结果。
- [ ] 运行 `npm run test -- src/lib/officialAi.test.ts src/pages/officialContent/aiEditor.test.ts`，确认目标测试尚未通过。
- [ ] `postNDJSON` 复用 `api.ts` 的同源请求头，按 Content-Type 分流。识别 `application/x-ndjson` 后使用流式 `TextDecoder`，按换行解码并限制单行大小。其余响应才交 `readEnvelope`，保留会话过期和代理拒绝语义。`runOfficialAI` 校验事件形状及终止事件，接受 `heartbeat` 并在界面忽略它，`error` 映射到已有 `ApiError` 反馈语义，完成或终止时释放 reader。
- [ ] 编辑会话在发起时固定当前篇代次、请求 ID、正文位置与版本。`AbortController` 负责中断，回填前仍复核请求 ID、篇目代次和版本。监听 Tiptap `transaction` 的 `docChanged` 与本任务标记。切篇、卸载、锁定和手动修改结束会话；按钮应用候选时重复查验。停止保留已写入的段落，重试需要重新以当前正文确定是空白自动写入还是候选模式。
- [ ] 使用现有 Tiptap History。流式空稿首个写入事务 `closeHistory(tr)`，替换初始空段。后续在相邻位置追加段落并用本次写入时间 `setTime` 分组。结束时关闭该历史事件。在 ProseMirror `filterTransaction` 中给生成期间到达的无本任务标记、修改文档且 `!isHistoryTransaction(tr)` 的用户事务加 `closeHistory(tr)`，在 Tiptap `transaction` 事件中取消会话。History 自己的撤销/重做事务不改 meta，也会终止正在回填的任务。独立排版、审稿采纳和 `/` 指令各用一条可撤销事务。
- [ ] 重跑目标 Vitest，用例覆盖相邻位置、带中文 IME 的手动修改、写入取消前后的快捷键和断流后的失败状态。按子模块指针策略记录本任务。

## 任务 4 · 写文案与 `/` 续写界面

**文件** 修改工作台 `src/pages/officialContent/{DraftEditor,RichText}.tsx`、`content.css`，新增 `AiWriting.tsx`、`AiSlashMenu.tsx`，增补 `aiEditor.test.ts`。如任务 3 的范围计算需要变更，同任务更新 `aiEditor.ts`。

**接口** `RichText` 为 `DraftWorkspace` 提供当前 `Editor` 实例，原 `onChange`、`locked` 和只读检查保持有效。`AiWriting` 接收取自当前编辑器的选区快照与会话状态。`AiSlashMenu` 的 ProseMirror 插件拦截普通段落开头或空白后的 `/`，以 `coordsAtPos` 锚定菜单和浮层。布局仍由 `DraftEditor` 承担。

- [ ] 增加用例，断言续写快照只包含插入位置上方的块，有正文小标题时填 `context_heading`，只有文章标题时仍可生成首段。测试空段填充与非空段后插入的区别，捕获选择范围后按钮聚焦不改变目标。模拟小标题/引用后一次 Undo 和 Redo，确保指令文本没有写入原文。在浏览器用中文输入法输入「续」筛选，验证第一次 Enter 只完成选字，下一次 Enter 执行指令。
- [ ] 运行 `npm run test -- src/pages/officialContent/aiEditor.test.ts`，核对新增用例能失败。
- [ ] 写作入口先记录选区和原插入点，再打开居中对话框。空白正文逐段写进原编辑器；已有正文只展示候选，按确认的位置执行插入下方、插入正文或替换选区。更新沿用 `onUpdate`，未保存状态和手机预览即时同步。
- [ ] `/` 菜单展示「AI 续写」「设为小标题」「设为引用」，使用原型同款独立搜索输入框，打开时将焦点从正文移交给该输入框。IME 在普通输入框里组字，菜单忽略组合期间的方向键和 Enter。正文保留触发点和目标块快照，命令及筛选词留在菜单。Esc 关闭并在触发点写入普通斜杠。格式指令恢复正文焦点并在一条 Tiptap 事务内完成，没有待清理的指令文本。
- [ ] 续写浮层展示参考标题或上文、自由填写的要求与「续写一段」，靠近底边向上展开。Mac 按 Command+Enter，Windows 按 Ctrl+Enter，Esc 按取消处理并恢复正文焦点，普通 Enter 换行，忽略 `isComposing`。只在收到一个段落及 `done` 时自动应用，光标到新段末尾。未配置时隐藏 AI 入口，已有小标题/引用指令仍可用；正文只读或保存锁定时停止会话。
- [ ] 重跑目标 Vitest 和 `npm run typecheck`。在浏览器按参考稿验证键盘及写作路径，验证 1120px 底边浮层位置。按子模块指针策略记录本任务。

## 任务 5 · 排版、审稿与生成初稿

**文件** 新增工作台 `src/pages/officialContent/{AiResults.tsx,aiLayout.ts,aiReview.ts,aiResults.test.ts}`。修改 `DraftEditor.tsx`、`AiWriting.tsx`、`useAiEditing.ts` 和 `content.css`。

**接口** `previewLayout(doc, changes, allowedBlocks)` 依据同一请求快照返回预览 doc、可应用的同一批变更和 `blockRanges: Map<number, {from:number, to:number}>`。`resolveIssue(doc, issue, blockRanges)` 在所指原块映射到的现有范围内定位原句；找不到唯一匹配时返回过期。`AiResults` 接收会话阶段、候选、预览切换及逐条建议动作。

- [ ] 写用例，断言排版保持文字顺序、图片及链接属性，拒绝范围外块、未知 ID、现有嵌入结构的非法改写。验证连续三段合并为一个编号 1–3 的列表，第三段的审稿问题还能定位到第三项。输入重复句与 emoji，断言不同块的重复句能按原块定位，同块歧义需重新审稿，应用一条后映射剩余建议并验证原句。测试 `draft` 第三步失败时已有写稿与排版保留，重试只启动 `review`。
- [ ] 运行 `npm run test -- src/pages/officialContent/aiResults.test.ts`，观察新增用例失败。
- [ ] 从现有节点复制内容及 marks，仅按批准的 `layout` 操作变换。仅对可转换的顶层段落或标题执行对应结构变化。将连续且同类的列表候选合并，按新树的节点宽度记录每个源块的 `blockRanges`，列表内每项保留自己的原块映射。生成初稿自动排版前逐块核对原文，有不匹配则保留已写入正文并提示重新排版。右栏在原稿与新结构间切换，同一个变换在确认后以一次事务写入。保留图片、链接和不可转换节点。
- [ ] 审稿按正文位置排序，标题建议通过标题输入框定位。正文建议用 `blockRanges` 找到旧块或合并后的列表项，在其范围内找到唯一原句，使用 UTF-16 位置映射，采纳前再次检查。改变同一建议的原句或链接范围时要求重新审稿。采纳后经 `tr.mapping` 更新仍有效的范围，逐条支持定位、采纳、忽略和标为已核实。事实核实与标题建议使用人工处理。
- [ ] 「生成初稿」只在空白正文可用，共用写作表单。显示当前阶段，自动应用这一稿的排版，审稿结果进「AI 结果」页签。阶段失败保留当前稿件并在右栏提供对应步骤重试；排版重试遵循现有预览确认。空结果、停止、过期、不可用与错误都在原区域呈现。
- [ ] 重跑目标 Vitest 和 `npm run typecheck`，浏览器核对原稿对照、长文独立滚动、审稿定位和初稿三阶段。按子模块指针策略记录本任务。

## 任务 6 · 项目验收与代码地图

**文件** 父仓 `docs/code-map/{server,console}.md`、`docs/capability-inventory.md`。服务端操作说明和控制台部署说明随任务 1、2 检查。

- [ ] 按 `code-map-update` 更新 AI 路由、服务端配置和 Agent、控制台流式入口、编辑器组件与能力状态。模型接入开发环境使用授权的测试配置；自动化继续使用 fake 模型。
- [ ] 在服务端运行 `gofmt -l .`、`go vet ./...`、`golangci-lint run`、`go test ./...`。格式检查无输出，另三项成功。工作台用 Node 24 运行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`，四项成功。
- [ ] 启动实际工作台，使用本地 fake 模型服务按确认稿在 1120px 与 1440px 执行设计的十项验收。覆盖无 AI 配置、跨账号权限、保存冲突、切篇迟到结果、普通 `/`、续写快捷键、格式撤销、候选插入、初稿阶段故障复原、图文图片链接保留。通过实际 Nginx 路由核对首段早于请求结束、取消传播和代理超时。记录真实模型联调是否具备配置。
- [ ] 检查父仓状态、只同步本次子模块指针和文档。确认原型验收与实际实现验收分别记录。

## Claude 联合评审记录

- 2026-12-08 首轮发现六项。中文指令筛选与撤销、模型阶段超时与断流被列为实施前的阻塞项。其余涉及连续列表编号、初始空段的编号、流式响应识别和手动编辑的撤销边界。
- 修订采用原型已确认的独立搜索框和单事务指令。根据仓内 Tiptap 调用顺序，把历史标记放在 ProseMirror `filterTransaction`。已用当前 `@tiptap/pm` 验证 AI 流式段落合并撤销、后续手动输入单独撤销。
- 2026-12-08 复审检查上述六项，未发现剩余实施阻塞。结论覆盖设计与计划，实际接口和界面按任务 6 验收。
