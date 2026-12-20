# 公众号运营功能迁移计划

> **For agentic workers:** Use superpowers:executing-plans or superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**目标**　分批把微信工作台内的公众号和服务号运营功能迁入公众号工作台。首批只交付永久素材浏览和预览，验证跨站登录、权限及文件读取。现有运营入口保持可用。

**架构**　微信工作台继续管理登录、团队、工作空间和授权账号。服务商负责令牌、微信回调收发、通用权限和点数。OA Web 只访问同源 OA Server，服务间按[协作约定](../../oa-integration.md)直接签名调用。首批复用服务商现有微信素材读取，后续迁移写操作时将素材业务一起移到 OA Server。

**技术栈**　Node 24、React 19、Ant Design 6、Vitest、Go、Gin、MySQL、Redis。下文路径分别相对 `wx-component-pro-console`、`wx-component-pro-server`、`wx-component-pro-oa-web`、`wx-component-pro-oa-server`。

## 执行记录（2026-12-20）

六批操作页面合并接入公众号工作台，采用统一的[受限运营接口](../../oa-integration.md#运营请求)。素材库通过 `content?view=materials` 进入，编辑器、菜单、回复分别使用 `editor`、`menu`、`auto-reply`。总控制台主按钮和快捷入口新开标签页，旧深链继续交接。原计划中单独的 materials 栏目和三个临时服务接口不再实施。

首轮部署保留了服务商原有业务处理、数据表和任务。后续已在代码中将运营域、回调处理和 15 张表转入 OA，切换方法见[部署说明](../../oa-deployment.md#运营数据切换)。下文保留初版分批方案。两端前端、Go 质量检查通过。本地双服务联调使用测试会话和模拟授权方，已覆盖四个栏目的交接和读取。真实微信发布、扣点和回调需独立验收。

## 范围与约束

- 基线见[公众号地图](../../code-map/oa.md)、[现有接口](../../code-map/server.md)和[桌面设计](../specs/2026-12-18-console-design.md)。沿用 224 px 侧栏、54 px 顶栏、白色画布、居中弹窗和跨页序号。空、失败重试和无权限分开显示。
- 会话、工作空间、账号分配和归属版本逐请求核验。独立站只用 OA 引用，同源站保留原会话。按工作空间和 AppID 隔离请求与缓存，ID 用字符串。401 仅恢复页面，403 停止请求并说明原因。服务端校验每个写操作并记录操作人。
- 不迁移注册、团队、授权、项目资料库、模型配置和工作空间计费。终端用户网页仍在 OA H5。公众号开发域名仅接受直连微信生效。核对[授权方选项](https://developers.weixin.qq.com/doc/oplatform/openApi/authorization-management/api_setauthorizeroptioninfo.html)和[第三方平台业务域名](https://developers.weixin.qq.com/doc/oplatform/openApi/thirdparty-management/domain-mgnt/api_modifythirdpartyjumpdomain.html)后，未找到代公众号读写业务域名、JS 接口安全域名的公开接口。此项暂缓，不做本地替代。
- 原方案如下。当前分支和工作树内执行，开始前检查各仓状态。首批不改业务表、不迁历史数据、不自动切流。

## 首批实施清单

### 1. 让素材库深链能完成登录交接

- [ ] 在 OA Web 的 `src/routes.test.ts` 添加以下往返用例。工作台 `src/lib/oaEntry.test.ts` 增加 `page=materials` 的正常目标、重复参数和未知栏目。两个服务的 `internal/userapi/oa_handoff_test.go` 和 `internal/httpapi/handoff_test.go` 验证短码绑定栏目、修改栏目后拒绝兑换。

```ts
it.each([false, true])('素材库保留账号和栏目，独立站 %s', standalone => {
  const target = { tid: '9223372036854775807', appid: 'wx_test', page: 'materials' } as const
  const url = (standalone ? '' : '/oa') + '/tenants/9223372036854775807/authorizers/wx_test/materials'
  expect(parseRoute(url, standalone)).toEqual(target)
  expect(oaPath(target, standalone)).toBe(url)
})
```

- [ ] 分别在 OA Web 跑 `pnpm test src/routes.test.ts`、工作台跑 `npm test -- src/lib/oaEntry.test.ts`、服务商跑 `go test ./internal/userapi`、OA Server 跑 `go test ./internal/httpapi`，先确认新目标被拒绝。
- [ ] 同步 OA Web `src/routes.ts` 的 Target 和解析器、工作台 `src/lib/oaEntry.ts` 的 Page 和解析器、服务商 `internal/userapi/oa_handoff.go` 的签发校验、OA Server `internal/httpapi/handoff.go` 的 validTarget。仅加入固定值 `materials`，不接受任意路径。复跑四组测试，既有三个栏目也应通过。和第 3 步一起上线。

### 2. 接通只读素材接口

- [ ] 在服务商新增 `internal/userapi/oa_materials_test.go`，在 OA Server 新增 `internal/httpapi/materials_test.go`。以模拟微信覆盖权限、分页、文件和错误场景，先跑 `go test ./internal/userapi` 和 `go test ./internal/httpapi`，确认缺失路由。
- [ ] 服务商在 `internal/userapi/oa_integration.go` 注册签名 POST `/api/v1/internal/oa/materials/{list,detail,file}` 三个固定路径，在 `internal/userapi/oa_materials.go` 复用会话、成员分配和归属版本核验。参数放签名正文，服务端调用 `internal/officialcontent/service.go` 的 ListMaterials、GetMaterial、ReadMaterialFile。沿用 Capabilities 的素材权限判定和令牌刷新，不把网页服务权限集 4 或密钥管理权限当作素材权限。
- [ ] OA Server 在 `internal/provider/client.go` 增加对应调用，`internal/httpapi/router.go` 挂到 operatorRoutes，`internal/httpapi/materials.go` 返回下表结果。JSON 解开服务商信封，文件按字节传递。浏览器不接触内部地址、凭据或微信令牌。

以 `/api/oa/v1/tenants/:tid/authorizers/:appid/content` 为前缀，三项均为 GET。

| 路径与参数 | 预期 |
| --- | --- |
| `/materials?type=image&offset=20&limit=20` | `{items,total}`，分类为 image、voice、video、news。列表省略图文正文，预览地址使用 OA 同源路径 |
| `/materials/detail?type=news&media_id=…` | 保留多篇图文顺序，非图文返回同源预览地址 |
| `/materials/file?type=voice&media_id=…` | 保留安全的媒体类型和 nosniff，支持 Range 与 206，越权不返回文件 |

- [ ] 复跑两个包测试。跨空间、已撤权、归属变化均拒绝且不请求微信，过期会话返回 401，依赖不可用返回 503。验证无密钥权限但有素材权限的成员可读，只有网页服务权限的账号不能读取素材。

### 3. 在公众号工作台开放只读页面

- [ ] OA Web 在 `src/Workbench.test.tsx`、新增 `src/pages/Materials.test.tsx` 验证导航、空结果、切换账号后迟到响应、第二页从 21 开始以及无上传和删除按钮。运行 `pnpm test src/Workbench.test.tsx src/pages/Materials.test.tsx`，先确认页面缺失。
- [ ] 在 `src/Workbench.tsx` 增加「内容管理 → 素材库」。从工作台 `src/pages/officialContent/{Materials,ArticleDetail,ContentList}.tsx` 提取只读部分到 OA Web `src/pages/Materials.tsx`。沿用 `src/lib/api.ts` 的 oaAPI、取消请求与登录恢复。保留图片、音视频、历史图文预览及复制素材 ID。图文沿用原预览隔离规则。
- [ ] 测试环境对照同一公众号的四种分类、总数、次页 ID 和同一篇预览。试验跨账号、撤权、重新登录和同源/独立域两种路径。首批保留总控制台的读写入口，异常时撤回新入口与页面，旧服务无需数据回滚。

## 后续批次与切换条件

| 批次 | 原实现与目标 | 切换前必须验证 |
| --- | --- | --- |
| 2 素材写入与选择器 | 工作台 `src/pages/officialContent/Materials.tsx`、`src/pages/officialMenu/ActionFields.tsx`，服务商 `internal/userapi/official_content.go`。将素材读写迁入 OA，移除首批临时读取调用 | `oa.content.manage`、上传限制、删除确认、跨账号禁止引用。菜单和回复都可按当前账号选素材 |
| 3 自定义菜单 | `src/pages/officialMenu/`、`internal/officialmenu/` | 草稿版本、拖拽、未保存离开提醒、个性化匹配。分离 `oa.menu.manage` 和 `oa.menu.publish`，发布超时先核对线上结果 |
| 4 自动回复 | `src/pages/AutoReply.tsx`、`internal/officialreply/`、`internal/bootstrap/assemble.go` | `oa.reply.manage`、首条命中和版本冲突。服务商验签解密，OA 匹配。命中只回一次，未命中继续转发，处理失败按原约定空回包 |
| 5 图文编辑与发布 | `src/pages/officialContent/`、`internal/officialcontent/` | 平台稿、微信稿、素材引用、推送指纹、发布锁与快照一起核对。`oa.publish` 单独授权，重复 PUBLISHJOBFINISH 只更新一次，保持下游转发 |
| 6 写作助手与生图 | `src/lib/officialAi.ts`、`internal/userapi/{official_ai,official_images}.go`、`internal/oaedit/` | 项目资料授权、SSE 中止、提问恢复、生图回调及点数只结算一次。提示词仅从管理端配置读取，修改后新任务立即生效 |

每批涉及持久化写入时，先按空间和 AppID 核对记录数、版本、引用和未完成任务。暂停该账号旧写入口，排空在途请求，补齐增量后再切唯一写入方和回调处理方。旧深链经受控交接跳转。回退时先停新写入，核对并回补新增数据、任务和锁，再恢复旧入口。已经发给微信的操作禁止自动重放。

## 每批验收

- [ ] 两个前端分别用项目包管理器执行 typecheck、lint、test、build。两个 Go 仓分别执行 `gofmt -l .`、`go vet ./...`、`golangci-lint run`、`go test ./...`、`go build ./...`。
- [ ] 分开记录模拟测试、真实微信验证和回退演练。同步 `docs/code-map/{oa,console,server}.md` 和 `docs/capability-inventory.md`，只更新确已切换的能力。
