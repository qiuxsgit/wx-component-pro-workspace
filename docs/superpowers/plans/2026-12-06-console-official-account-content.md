# 微信工作台公众号内容管理实施计划

> **执行技能** 使用 `superpowers:subagent-driven-development` 或 `superpowers:executing-plans`，按复选步骤推进。

**目标** 让工作空间成员管理获授权的公众号或服务号永久素材、图文草稿与公开文章发布。

**架构** 工作台同源调用 `/api/v1`。服务端复用租户账号权限、授权方令牌和微信回调管线。素材与草稿由微信保存，工作台持久化发布任务及操作审计。编辑页在新标签页以四栏展示文章、设置、正文与实时预览。

**技术栈** Go 1.25.7、Gin、MySQL 8、Redis、React 19、Ant Design 6、Vite 7、Node 24。富文本用 Tiptap 3 的 StarterKit，增补图片与对齐扩展，预览复用一处经过 DOMPurify 清洗的 HTML 渲染。

**设计** [业务与界面确认稿](../specs/2026-12-06-console-official-account-content-design.md)。本地视觉基准为 `.superpowers/brainstorm/57665-1796540453/content/official-account-content-v14.html`。`state/` 中保留 1120px 和 1440px 的截图与浏览器验收脚本。

## 全局约束

- 在现有 `develop` 和工作树工作。避开服务端 `internal/userapi/scan*.go` 等并行修改。子模块及父仓暂存限定本任务文件。若提交子模块，同时推进父仓对应指针，推送策略随子模块。
- 账号能力只在工作台的公众号类入口。读权限沿用账号范围，写权限由工作空间管理角色授予。保留 `/inner`、管理端和小程序入口契约。
- `publish_id`、`msg_data_id`、`article_id`、`media_id`、本地 BIGINT ID 全程使用字符串，服务端数据库主键为有符号 `BIGINT`，按既有 Redis `idgen` 取号。
- 微信上游凭据留在服务端。列表及业务错误沿用工作台信封。媒体成功响应为内容字节，服务端须先识别微信可能夹在 HTTP 200 中的 JSON 错误。
- 1120px 最小桌面布局，使用 Ant Design 6 控件，风险操作居中确认，错误在操作位置保留。封面本地选图和拖入自动打开原图裁剪，保存只提交裁剪结果。

## 评审重点

- 微信返回 200 加错误 JSON、授权被收回、账号重新归属。权限失败须留在对应功能页，仓库查询与回调不得串租户。
- 提交发布请求有结果但写回本地前崩溃。无法确认的任务不重发，重复提交保留现有记录，记录 ID 可恢复时查询或重放。
- 草稿包含其他客户端生成的复杂内容、图片消息或当前编辑器无法往返的标记。可读可预览，写入前明确校验支持范围并保留原值。
- 封面上传成功而草稿写入失败。保留输入及已取得的素材 ID，重试仅重发失败的草稿写入。
- 微信返回多篇且仅部分 `article_url` 或 `fail_idx`。顺序和失败篇序按上游数据映射，组级 ID 和封面 ID 各自显示。

## 文件分工

| 仓库 | 位置 | 责任 |
|---|---|---|
| 服务端 | `pkg/wxopen/official_account.go`、`official_account_test.go` | 素材、草稿、发布微信客户端和线上契约测试样例 |
| 服务端 | `internal/officialcontent/{model,service,draft,publish,repository,events}.go` | 类型、微信授权与写入语义、任务持久化和回调处理 |
| 服务端 | `internal/userapi/content.go`、`internal/userapi/api.go`、`internal/tenantperm/perm.go` | 路由、会话范围、审计、能力提示 |
| 服务端 | `internal/bootstrap/{registry,assemble,providers}.go`、`cmd/server/{main,tenant_auth}.go`、`sqls/develop/develop.sql` | 运行时装配与增量表结构 |
| 工作台 | `src/lib/officialContent.ts`、`src/lib/api.ts`、`src/workspace.tsx`、`src/pages/Accounts.tsx` | 跨端契约、路由、账号页签与工作台顶栏 |
| 工作台 | `src/pages/officialContent/{ContentPage,Materials,Drafts,Publications,ArticleDetail}.tsx` | 三页和共用的分组详情弹窗 |
| 工作台 | `src/pages/officialContent/{DraftEditor,RichText,CoverPicker,CoverCrop}.tsx`、`content.css` | 四栏编辑、实时预览、图片上传和原图裁剪 |
| 工作台 | `docker/nginx.conf.template`、`package.json`、`package-lock.json` | 同源代理上传大小与编辑器依赖 |
| 父仓 | `docs/code-map/{console,server}.md`、`docs/capability-inventory.md` | 新入口、API、任务表与能力状态 |

## 路由与数据契约

下表路径相对于 `/api/v1/tenants/:tid/authorizers/:appid/content`。工作台 JSON 用蛇形字段。各分页取 `offset`、`limit`，默认 `0`、`20`，范围 `1…20`。响应 `{items,total}`，`total` 按素材、草稿组或任务计数。

| 方法和路径 | 权限 | 输入和输出 |
|---|---|---|
| `GET /capabilities` | 账号范围 | `{material,draft,publish}` 各含 `{available,reason?}`。缺微信授权与账号能力不可用分开 |
| `GET /materials` | 账号范围 | `type=image\|voice\|video\|news`。素材含 `media_id,name?,update_time,view_url?,articles?` |
| `GET /materials/detail` | 账号范围 | `type`、`media_id`。返回素材详情，`news` 带全组文章，`video` 含标题、说明和同源播放地址 |
| `GET /materials/file` | 账号范围 | `type`、`media_id`。受控的同源图片或音视频内容 |
| `POST /materials` | `oa.content.manage` | multipart `file,type,title?,description?`，返回 `{media_id,view_url?}` |
| `DELETE /materials` | `oa.content.manage` | `type=image\|voice\|video`、`media_id`。微信确认后成功 |
| `POST /article-images` | `oa.content.manage` | multipart `file`，正文图上传结果 `{url}` |
| `GET /drafts` | 账号范围 | 列表 `{media_id,update_time,articles}`，可省略正文 |
| `GET /drafts/detail` | 账号范围 | `media_id`。返回 `{media_id,revision,articles}`，文章带完整正文和 `article_revision` |
| `POST /drafts` | `oa.content.manage` | `{articles}` 或 `{articles,source_media_id,source_revision}`。返回新 `{media_id,revision}` |
| `PATCH /drafts` | `oa.content.manage` | `{media_id,article_revision,index,article}`。索引从 0 起且必须指向现有文章。成功后读回新的草稿详情。读回暂时失败时提示写入已成功并刷新 |
| `DELETE /drafts` | `oa.content.manage` | 查询参数 `media_id`、`revision`。删除整组，经确认后重新检查版本 |
| `POST /publish-jobs` | `oa.publish` | `{media_id,revision}`。返回任务。相同账号与草稿的活动任务返回可见的已有任务 |
| `GET /publish-jobs`、`GET /publish-jobs/:job_id` | 账号范围 | 本空间任务列表或详情，详情包含全部文章与最新状态 |
| `POST /publish-jobs/:job_id/refresh` | 账号范围 | 显式审计 `oa.publish.refresh`。查询已知 `publish_id`，返回任务 |
| `POST /publish-jobs/:job_id/resolve` | `oa.publish` | 显式核对后解除待核对，保留任务与审计。仅允许对待核对任务操作 |
| `POST /publish-block/resolve` | `oa.publish` | `{media_id}`。当前归属空间审核待核对状态并解除，返回操作结果并审计，不包含旧空间任务详情 |
| `GET /published`、`GET /published/detail` | 账号范围 | 调 `freepublish/batchget` 和 `getarticle`。详情显式查询 `article_id` |

`Article` 统一包含 `title,author?,digest?,content?,content_source_url?,thumb_media_id?,thumb_url?,url?,article_url?,article_type?,need_open_comment?,only_fans_can_comment?,show_cover_pic?,is_deleted?,idx?`。公开发布 `article_url` 与草稿临时 `url` 分开显示。单篇不提供 `media_id` 时明确显示「微信未返回」，整组 `media_id` 及封面 `thumb_media_id` 各自使用。内部往返字段按微信结构保留，由服务端以原稿与编辑改动合并，浏览器只提交支持编辑的字段。

`PublishJob` 包含 `id,media_id,publish_id?,msg_data_id?,article_id?,articles,status,wechat_status?,submit_code?,submit_message?,failure_reason?,fail_idx?,submitted_at,result_confirmed_at?`。`status` 取 `submitting,processing,succeeded,failed,unknown,deleted,blocked`。服务器持有提交时间，前端区分微信状态和工作台待核对。列表无需单篇正文，详情返回任务提交快照和微信最新链接。

发布结果的 `idx` 与 `fail_idx` 从 1 计数。草稿的 `index` 从 0 计数。微信状态码 0 为成功、1 为处理中、2 为原创失败、3 为常规失败、4 为审核未通过、5 为全部删除、6 为全部封禁。

## 联调预检

具备明确授权的测试号时，在写入任务前核对素材与草稿权限集、视频下载协议、草稿预览链接变化、发布 ID 类型、同组篇序起始值、发布回调和发布后草稿是否移除。脱敏后可用于本地 fixture。没有测试账号时依据接口文档与本地 fixture 完成可执行工作，公开发文与真实回调验收标为待联调。

## 任务 1 · 微信契约和授权范围

**文件** `pkg/wxopen/official_account.go`、`pkg/wxopen/official_account_test.go`、`internal/userapi/content.go`、`internal/userapi/content_test.go`、`internal/userapi/api.go`、`internal/tenantperm/perm.go`。

- [ ] 写失败测试 `TestOfficialContentTenantScope`。未分配普通成员、错误租户、授权失效和小程序账号访问时，微信 fake 调用为零。拥有 `oa.publish` 的成员能发布且不能上传。读权限可查详情和刷新。
- [ ] 运行 `go test ./internal/userapi ./internal/tenantperm -run 'TestOfficialContentTenantScope|TestDefaults'`，确认新增测试在缺少路径或权限定义时失败。
- [ ] `registerOfficialContent(*gin.RouterGroup)` 走 `a.reg`。在 `userapi.Deps` 注入官方内容服务，复用账号详情读取和 `checkOwnership`。确认为公众号类才进入域。从镜像已知的权限集 11 或 100 与 7 识别素材、草稿与发布，旧授权数据不完整时依据实际微信响应给出缺授权或不可用。`oa.content.manage` 和 `oa.publish` 可授予 admin、user，新空间默认授给 admin，存量角色由所有者在团队页授予。
- [ ] 客户端方法接收 `context.Context` 和 `authorizer_access_token`，复用 `wxopen.Client` 请求及 `APIError`。先使用 `httptest` 固定 JSON 错误、multipart、数字或字符串 `publish_id` 以及正确的 `access_token` 查询键。局部重试仅用于明确的令牌错误，微信提交结果未知时禁止重发。
- [ ] 使用已授权的测试号核对 11、100、7、历史图文支持，记录公众号与服务号返回差异。真实写入仅使用可操作的测试素材和测试草稿。测试号不可用时继续完成 fake 验证，并记录联调状态。

## 任务 2 · 永久素材与正文图片

**文件** `internal/officialcontent/{model,service}.go`、`internal/officialcontent/service_test.go`、`internal/userapi/content.go`、`pkg/wxopen/official_account.go`、`wx-component-pro-console/docker/nginx.conf.template`。

- [ ] 写失败测试 `TestMaterialReadSeparatesUpstreamErrorAndMedia`、`TestMaterialUploadLimitsAndOwnership`。覆盖微信成功媒体和 HTTP 200 错误、超限、视频标题或说明缺失、历史图文禁止删除及上传前归属丢失。
- [ ] 运行 `go test ./pkg/wxopen ./internal/officialcontent ./internal/userapi -run 'TestMaterial'`，确认新增测试失败。
- [ ] `Service.ListMaterials(ctx,appid,kind,offset,limit)`、`GetMaterial(ctx,appid,kind,mediaID)`、`UploadMaterial(ctx,appid,input)`、`DeleteMaterial(ctx,appid,kind,mediaID)`、`UploadArticleImage(ctx,appid,file)` 对接 `material/batchget_material`、`get_material`、`add_material`、`del_material`、`media/uploadimg`。限制上传大小和实际检测的媒体类型，向微信转发的文件段名为 `media`，视频 `description` 为包含 `title` 和 `introduction` 的上游 JSON。素材链接来自已验证微信响应。下载按类型提供受控同源地址，微信视频地址由服务端按受信 HTTPS 域校验，每次跳转重查，限额读取。响应避免曝光 token 与任意用户传入的 URL。Go 用 `http.MaxBytesReader` 在解析前限制路由级大小，解析 multipart 后按实际媒体类型校验。Docker Nginx 永久素材与正文图片路径分别放宽至 12m 和 2m，413 在弹窗里提示。核对工作台已有请求保护覆盖 multipart 写入。验证容器代理、本地直连和实际部署的外层代理。
- [ ] 重跑该组用例。列表 `news_item` 用两个条目验证分组、标题、链接、更新时间和历史图文只读。视频缩略图优先使用可用封面。无封面时只对当前视口按需读取首帧，并发上限 2，失败显示可播放占位。语音沿用微信允许的格式，浏览器无法解码时提供下载。

## 任务 3 · 草稿版本、单篇编辑与另存

**文件** `internal/officialcontent/{model,draft}.go`、`internal/officialcontent/draft_test.go`、`internal/userapi/content.go`。

- [ ] 写失败测试 `TestDraftWritesOnlyTargetArticle`、`TestDraftRejectsStaleRevision`、`TestAppendCreatesGroup`。验证只更新索引 1 时第一篇、未编辑的原字段及正文仍保留，新增篇后的另存只调用一次 `draft/add`，原 `media_id` 可查，并且错误版本无微信写入。补充存在无法往返的 HTML 和 `newspic` 的测试。
- [ ] 运行 `go test ./internal/officialcontent ./internal/userapi -run 'TestDraft|TestAppend'`，确认新增测试失败。
- [ ] `GetDraft(ctx,appid,mediaID)` 从微信完整草稿返回组 `revision` 与逐篇 `article_revision`，稳定序列化文稿字段，排除临时 `url`、`thumb_url` 等派生项。更新只核对当前篇版本并合并原值。换封面时清掉旧裁剪坐标。微信写入成功后再读回实际版本。`CreateDraft(ctx,appid,input)`、`UpdateDraft(ctx,appid,input)`、`DeleteDraft(ctx,appid,mediaID,revision)` 分别调 `draft/add`、`update`、`delete`。按 AppID 和草稿 ID 复用现有 Redis `SetNX` 与 `ReleaseLock`，使更新、删除和发布入口串行。锁有效期大于有界上游调用预算。重新读取并比对版本、确认活跃发布槽位与工作空间归属后才调用微信。保留不受此编辑器支持的现有内容，前端显示对应只读部分。
- [ ] 重跑草稿测试，核对 0 基索引、按组返回、切换或同一草稿不同标签页下的旧版本处理。

## 任务 4 · 发布结果、并发与回调

**文件** `internal/officialcontent/{model,publish,repository,events}.go` 及相邻测试、`internal/bootstrap/{registry,assemble,providers}.go`、`cmd/server/{main,tenant_auth}.go`、`sqls/develop/develop.sql`。

- [ ] 写失败测试 `TestPublishConcurrentSubmit`、`TestPublishTransportUnknown`、`TestPublishCallbackIdentityAndOrdering`。验证同一草稿两个请求只有一次微信提交，明确错误可重试，未知结果保留槽位；回调按已验签记录的 AppID 和 `publish_id` 匹配，旧包和重放不能覆盖新状态。覆盖两篇中仅第二篇审核失败、`publish_id` 落库前收到事件、账号换归属后当前空间可解除待核对阻塞但不能读取旧任务。
- [ ] 运行 `go test ./internal/officialcontent ./internal/bootstrap ./internal/userapi -run 'TestPublish'`，确认新增测试失败。
- [ ] 增加 `official_publish_job`，采用 `idgen`。保存 `tenant_id,appid,draft_media_id,publish_id,msg_data_id,article_id,status`、提交和结果时间、必要的文章提交快照与微信结果。索引按 `(tenant_id,appid,submitted_at,id)`，上游任务唯一 `(appid,publish_id)`；活跃槽位用 `(appid,active_draft_hash)` 唯一键，活动状态保存摘要，明确终态清空为 `NULL`。所有外部 ID 按不透明字符串处理。先提交创建任务的本地事务，再调用 `freepublish/submit`；明确失败释放槽位，传输错误或过期 `submitting` 成为待核对，后续请求查状态。微信完成前阻止对同草稿写入和删除。
- [ ] `SubmitPublish(ctx,tenantID,appid,mediaID,revision)`、`ListPublishJobs(ctx,tenantID,appid,offset,limit)`、`GetPublishJob(ctx,tenantID,appid,jobID)`、`RefreshPublishJob(ctx,tenantID,appid,jobID)` 接路由。相同版本已确认成功时复用已有任务。没有可核对的 `publish_id` 时提示到「微信已发布」核对。解除待核对操作需发布权限和用户确认，释放槽位后保留原任务与审计，禁止自动重发。`ListPublished` 及 `GetPublished` 使用 `freepublish/batchget`、`getarticle`，账号归属仍从权限链获取。
- [ ] 在 `bootstrap.build` 注册 `PUBLISHJOBFINISH` 本地处理并保留原有授权方事件转发。解析 `PublishEventInfo` 中 `publish_id,publish_status,article_id,article_detail,fail_idx`。已匹配与未知任务均沿用 `RegisterEventAndForward` 转发。现有管线先本地处理后尝试下推，两边的错误遵循原重推约定。关联 `publish_id` 后立即尝试一次状态查询，校准关联前到达的回调。终态仍允许微信确认的成功后删除或封禁。
- [ ] 重跑发布 tests。SQL 验证双并发插入仅产生一个活跃任务，发布视图按当前租户、AppID 查询。`gofmt`、`go vet` 和 `golangci-lint` 覆盖实际改动。

## 任务 5 · 工作台内容页与详情

**文件** `wx-component-pro-console/src/lib/{api,officialContent}.ts`、`src/workspace.tsx`、`src/pages/Accounts.tsx`、`src/pages/officialContent/{ContentPage,Materials,Drafts,Publications,ArticleDetail}.tsx` 及相邻测试。

- [ ] 写失败用例 `officialContent.test.ts` 覆盖按账号生成路径、`media_id` 编码、列表组内顺序、微信失败篇序和按 `idx` 对齐的发布链接。覆盖缺少单篇 ID、上游已删除及授权方重新授权时局部刷新。
- [ ] 运行 `npm run test -- officialContent`，确认新增用例失败。
- [ ] 让 `api` 支持 FormData 时保留浏览器生成的 multipart boundary。工作台入口增加 `/tenants/:tid/authorizers/:appid/content`，页内 `?view=materials|drafts|records`。在内容页把选中账号头像、名称、授权状态、类型和 AppID 放到顶栏品牌右侧。账号详情现有逻辑处理授权和旧深链。
- [ ] 实现紧凑图片、视频宫格，语音表格、历史图文与草稿组列表、任务与微信已发布两种记录。列表同位承载加载、空、错误和重试。预览、上传、删除、风险确认沿用居中 Modal。图文详情共用双栏，左侧选篇并显示标识，右侧手机宽度预览，任务详情顶部显示组级和状态字段。复制使用 `Typography.Text` 的 `copyable`。
- [ ] 重跑前端测试，并在 1120px、1440px 按确认稿验收选中账号、账号切换、宫格预览、组内切换和详情焦点。待核对、微信拒绝或已删除的数据必须能读出对应原因。

## 任务 6 · 独立编辑、实时预览和封面裁剪

**文件** `wx-component-pro-console/src/pages/officialContent/{DraftEditor,RichText,CoverPicker,CoverCrop}.tsx`、`content.css`、`src/lib/officialContent.ts`、`src/workspace.tsx`、`package.json`、`package-lock.json`。

- [ ] 写失败测试 `coverCrop.test.ts` 覆盖横版预设比例、方形选框、四角缩放、宽高边界与高分辨率原图坐标换算。写 `draftEditor.test.ts` 覆盖丢弃本篇改动、保留其他篇和草稿次序、已有草稿新增文章另存、新建与追加组支持显式暂存多篇、封面上传成功后保存失败再使用同一 ID。
- [ ] 运行 `npm run test -- coverCrop draftEditor`，确认新增用例失败。
- [ ] 加入独立路由 `/tenants/:tid/authorizers/:appid/content/editor`，已有稿使用 `?media_id=…`。新建和编辑使用 `target=_blank`、`rel=noopener`，原列表保留位置。编辑路由复用工作空间门禁。按同工作空间和 AppID 使用 `BroadcastChannel` 刷新草稿、已发布或素材列表。离开与切篇的未保存提示使用设计规定的「继续编辑」「放弃修改并切换」。创建或追加组仅在明确选择「暂存本篇并切换」时保留当前输入，一次保存整组。
- [ ] 编辑页四栏顺序为本组文章、发布设置、正文、实时预览。第一栏展示封面、标题、简介及新增按钮。第二栏使用多行原文链接输入、竖排留言单选和封面上传或选素材。正文栏无边框标题、180px 作者输入、分组富文本工具栏。Tiptap 绑定真实选区、历史记录和格式操作，以同一个经过清洗的 HTML 同步到手机预览及放大弹窗。微信图片用 `no-referrer` 加载，只为已核对的微信图片地址把 `data-src` 映射为 `src`。校验遇有不支持的上游标记时保留原值。插入正文图时使用 `media/uploadimg` 取得微信地址，失败留在插图操作内重试。正文图限制独立于永久图片，过滤微信无法保留的外部图片。
- [ ] `CoverCrop` 使用完整原图与固定比例选框，支持 2.35∶1、1∶1、重置、键盘和鼠标。拖拽与文件选择进入同一弹窗，Canvas 将选框映射到原图像素并输出单个 `Blob`。封面预览先用本地裁剪产物，保存时通过永久图片上传接口取得 `media_id`。草稿保存重试仅重用成功生成的 ID。丢弃和取消释放本地暂存。已有素材直接使用返回的 `thumb_media_id`。
- [ ] 重跑测试并在实际工作台验证编辑、两种上传入口、取消、只上传裁剪结果、富文本、暂存及跨标签页更新。发布后在发起标签页查看发布任务。

## 任务 7 · 验收与代码地图

- [ ] 在服务端运行 `gofmt -l .`、`go test ./...`、`go vet ./...`、`golangci-lint run`。格式命令必须无输出。并行修改造成的全仓问题定位到文件并报告，缩窄复查本任务改动。
- [ ] 在工作台运行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`，四项通过。使用示例微信 HTTP 响应启动真实工作台和服务端，以 1120px、1440px 对照确认稿。用已授权测试号检查上传、草稿、公开发布、回调和完整文章链接；环境若缺授权测试号，汇报尚未完成真实微信联调。
- [ ] 执行 `.claude/skills/code-map-update/SKILL.md`，补登工作台路由、服务端接口、权限、发布任务表和回调。能力清单记录已经验证的能力，避免把缺乏微信支持证据的账号类标成已开通。
- [ ] 逐项核对设计稿和计划验收。按本次 Git 策略处理计划、设计、代码地图与子模块指针。

## 参考

- [公众号草稿与发布接口镜像](https://github.com/iKeepLearn/wechat-minapp/tree/master/docs/mp/草稿与发布) · [永久素材接口镜像](https://github.com/iKeepLearn/wechat-minapp/tree/master/docs/mp/素材管理（material）) · [微信发布回调字段](https://www.xbcit.com/docs/3615906680a1.html)
- [Tiptap React 接入](https://tiptap.dev/docs/editor/getting-started/install/react) · [DOMPurify](https://github.com/cure53/DOMPurify)
