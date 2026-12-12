# 小程序版本与自动发布 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** 两端共用一次提审的发布选择，自动或手动发布正确的待发布版本。

**Architecture:** 在现有 mp_version 保存本次选择与执行结果。mpdev 合并微信回调和同步的终态处理，复用发布服务。两端按接口约定各自复用原组件。

**Tech Stack:** Go 1.25.7、Gin、MySQL 8、现有 cache、React 19、TS、Vitest。管理端 Node 20.19.4，控制台 Node 24.22.1。

## Global Constraints

- 对照 [已确认设计](../specs/2026-12-12-miniprogram-auto-release-design.md)。直接执行，不轮询微信、不自动重试、不引入新队列。
- 使用现有 develop 工作树。保留并行改动。暂存时只选本功能文件及相关片段，子模块提交后立即在父仓提交指针，不推送。
- 四栏、居中弹窗、序号跨页连续。前端主键及审核单号始终是字符串。权限与租户校验在服务端执行。
- 在各项目目录执行命令。每项先跑新测试确认目标断言失败，完成后重跑，最后统一检查。

---

### Task 1: 审核单与发布服务

**Files** · wx-component-pro-server 下的 sqls/develop/develop.sql、internal/mpversion/{model,repository}.go、internal/mpdev/{model,service,handlers,auto_release,helpers_test,auto_release_test}.go、internal/bootstrap/assemble.go、internal/mpdev/auto_release_integration_test.go、internal/callback/tenant_integration_test.go、pkg/wxopen/{wxadev,wxadev_test}.go。

**Interfaces** · `AuditInput.AutoRelease bool`，`SetAutoRelease(ctx context.Context, appID string, id, auditID int64, enabled bool) (*mpversion.Version, error)`。手动发布改为 `Release(ctx context.Context, appID string, versionID, auditID int64) (*mpversion.Version, error)`，沿用 `SyncFromWeixin(ctx, appID)`。

- [x] 在 mpdev_test 写入测试，执行 `go test ./internal/mpdev -run AutoRelease`，先确认缺少字段。扩展测试覆盖回调与同步交叉、开关过期、重提、旧单、失败不重试和手动发布。

```go
func TestAutoReleaseOnce(t *testing.T) {
    ctx := context.Background()
    vs := &fakeVersions{}
    wx := &fakeWx{latestAudit: &wxopen.AuditStatus{AuditID: 11, Status: wxopen.AuditStatusSuccess}}
    svc := newService(t, wx, vs)
    if err := vs.Insert(ctx, &mpversion.Version{AuthorizerAppID:testAppID, Stage:mpversion.StageAuditing, AuditID:11, AutoRelease:true}); err != nil { t.Fatal(err) }
    for range 2 {
        if _, err := svc.SyncFromWeixin(ctx, testAppID); err != nil { t.Fatal(err) }
    }
    if wx.releaseCalls != 1 || vs.rows[0].Stage != mpversion.StageReleased { t.Fatal(wx.releaseCalls, vs.rows[0]) }
}
```

- [x] 在开发 SQL 末尾追加，读写与扫描顺序同步。提交审核时写入选择，重提清空结果和旧反馈时间。按 appid、id、audit_id、auditing 校验开关，过期拒绝。

```sql
ALTER TABLE mp_version ADD COLUMN auto_release TINYINT(1) NOT NULL DEFAULT 0;
ALTER TABLE mp_version ADD COLUMN auto_release_status VARCHAR(16) NOT NULL DEFAULT 'none';
ALTER TABLE mp_version ADD COLUMN auto_release_error VARCHAR(512) NOT NULL DEFAULT '';
```

- [x] 在 mpdev 收口审核终态。按小程序用已有 cache.SetNX、ReleaseLock 互斥写操作，使用唯一持有者和有界调用时间。核验最新微信单号和通过状态，利用查询结果避免同步重复请求。补建记录不开启。已处理单按 appid、audit_id 去重，不能重新生成待发布记录。落库条件以如下更新为准，只有命中一行才执行发布。

```sql
UPDATE mp_version SET stage='audit_ok', audited_at=?, auto_release_status='running'
WHERE id=? AND authorizer_appid=? AND audit_id=? AND stage='auditing' AND auto_release=1;
```

- [x] 将手动及自动路径共用的微信发布与线上版替换提取到同一方法。自动路径绑定已核验记录，成功写 success，明确失败或超时写 failed 和安全提示，保持 audit_ok，失败不返回可触发重推的发布错误。下游转发不变。发布中挡住手动操作。超时或本地记账失败提示核对。验证 `go test -race ./internal/mpdev ./internal/mpversion` 全绿。

- [x] 评审修订。用同一条件更新处理开和关，关闭时改写状态为 none，WHERE 使用读出的 auto_release。开关写入、提审、撤回、回调、校准和发布共用账号锁，未获取锁返回冲突，真实回调按既有机制重推。锁 60 秒，操作超时 30 秒，发布使用独立的有界上下文，使用事务将上一待发布改为 audit_expired。手动发布在锁内核对 version_id 和 audit_id，自动发布的 running 持久化后才能出站。超时的 running 在同步时仅转 failed 并提示核对，禁止自动补发。增加真实并发、旧待发布失效、手动旧页面、核验失败、running 超时恢复测试。

- [x] 定义 StageAuditExpired = "audit_expired"，在迁移时将存在更新审核通过记录（含已上线和已替换）的旧待发布置为该阶段，测试旧记录不会再次出现。running 的 updated_at 作为启动时间，启动后不更新无关列。回调落库后立即在后台直接调用发布，移交账号锁，发布完解锁；同步路径原地等待结果。独立发布时限 15 秒，账号锁覆盖查询与发布。测试中用通道确认回调不等待微信发布响应。

```sql
UPDATE mp_version a JOIN mp_version b ON b.authorizer_appid=a.authorizer_appid
 AND b.stage IN ('audit_ok','released','superseded') AND b.audited_at>a.audited_at
SET a.stage='audit_expired' WHERE a.stage='audit_ok';
```

### Task 2: 共享 API 和权限

**Files** · 服务端 internal/adminapi/{mp,registry,tenant_authorizers,mp_test,helpers_test}.go、internal/userapi/{authorizers,authorizers_test}.go、internal/upstreamerr/errors.go、internal/adminapi/subcode_test.go。

**Interfaces** · 复用 Task 1 的 SetAutoRelease。两端 authorizers/:appid 下新增 PUT /versions/:id/auto-release，返回 versionJSON。提审 POST /audit 携带体验版 version_id，auto_release 省略等于 false。

- [x] 先测假服务的提审输入、开关 PUT、字段序列化、错单冲突以及控制台仅 mp.audit 的成员不能开启。运行 `go test ./internal/adminapi ./internal/userapi -run AutoRelease`。字段测试如下。

```go
func TestAutoReleaseJSON(t *testing.T) {
    fake := &fakeMPDev{}
    e := decode(t, doAuthed(mpRouterWith(t, fake), http.MethodPost, "/api/admin/v1/authorizers/"+mpAppID+"/audit", `{"auto_release":true}`))
    if e.Code != 200 || !fake.lastAudit.AutoRelease { t.Fatal(e, fake.lastAudit) }
}
```

- [x] 新接口解析正整数主键和审核单号，必须显式提供布尔值，写入前复核账号归属。控制台 PUT 走 MPRelease，勾选提审在 MPAudit 基础上调用现有 authorize 校验 MPRelease。记录操作人、账号、版本 ID、审核单号、选择。手动 POST /release 两端传入字符串 version_id、audit_id 并在服务端校验。两端统一将阶段冲突返回可读错误并刷新。

```go
var req struct {
    AuditID string `json:"audit_id"`
    AutoRelease *bool `json:"auto_release"`
}
```

- [x] 跑 `go test ./internal/adminapi ./internal/userapi ./internal/mpdev ./internal/bootstrap`。检查格式、vet、lint 及变更范围后提交服务端和父仓指针。

### Task 3: 管理端

- [x] 手动发布传入 { version_id: approved.id, audit_id: approved.audit_id }，测试 audit_expired 在版本记录显示「已被替代」，审核结果显示「审核通过」，发布中超过 60 秒提示同步核对。

**Files** · wx-component-pro-admin 下 src/lib/{types,queries,mpslots,mpslots.test}.ts、src/features/account/{AccountVersionsPage,AccountVersionsPage.test,AccountAuditsPage,VersionTable,QRCodeCard,AuditDialog,CommitDialog,AutoRelease}.tsx。

**Interfaces** · MPVersion 加 auto_release、auto_release_status、auto_release_error。useMPSetAutoRelease(appid) 调用 Task 2 的 PUT。复用 useMPQRCode、useMPSubmitAudit。

- [x] 用现有 stubApi 验证按需加载、四栏按钮、提审选项、开关保存、失败提示。运行 `npm run test -- src/features/account/AccountVersionsPage.test.tsx src/lib/mpslots.test.ts`，先看到旧行为失败。

```tsx
it('点击后才请求体验二维码', async () => {
  stubApi({ trial: version() })
  renderPage()
  const trigger = await screen.findByRole('button', { name: '体验二维码' })
  expect(vi.mocked(fetch).mock.calls.some(([url]) => String(url).includes('/qrcode'))).toBe(false)
  await userEvent.setup().click(trigger)
  expect(await screen.findByRole('dialog')).toBeTruthy()
})
```

- [x] 四栏分别绑定 trial、auditing、approved、released；移走线上版发布，保留回退。体验版统一「提交代码」「提交审核」，二维码弹窗关闭时卸载，重新提交后清掉旧图。提审复选框默认 false。两表和卡片共用开关和只读状态，保存后作废账号下 slots 和两份列表，失败保留错误。序号使用 offset + index + 1。

```ts
type AutoReleaseStatus = 'none' | 'running' | 'success' | 'failed'
const canRelease = slots.approved !== null && slots.approved.auto_release_status !== 'running'
```

- [x] 复跑上述用例及四项门控，确认通过后提交管理端和父仓指针。

### Task 4: 控制台

- [x] 手动发布传入 { version_id: approved.id, audit_id: approved.audit_id }，测试 audit_expired 在版本记录显示「已被替代」，审核结果显示「审核通过」，发布中超过 60 秒提示同步核对。

**Files** · wx-component-pro-console 下 src/pages/AccountTools.tsx、src/pages/Accounts.tsx、src/pages/Accounts.test.tsx、src/lib/api.ts、src/lib/useRequest.ts、src/styles.css。

**Interfaces** · 复用 api、useRequest、VersionAction、VersionSlot。与管理端共享字段契约和错误文案。

- [x] 先运行 `npm run test -- src/pages/Accounts.test.tsx`，增加只读、可写、审核中及发布失败的渲染用例。

```tsx
it('审核列表展示自动发布设置', () => {
  expect(renderDetail('wx-mini', 'audits')).toContain('自动发布')
})
```

- [x] 提交代码移到体验版的提交审核左侧，保留 mp.code.commit。二维码增加刷新。用 can('mp.release') 控制提审复选框和审核中开关。列表和卡片共用提交方法，成功重载当前区域，失败保持可见提示。历史只读，展示失败原因和执行中状态，执行中禁用手动发布。

```ts
const payload = (v: Version, enabled: boolean) => ({ audit_id: v.audit_id, auto_release: enabled })
```

- [x] 重跑测试和四项门控，提交控制台和父仓指针。

### Task 5: 联合验证和文档

- [x] 服务端运行 `gofmt -l .`、`go vet ./...`、`golangci-lint run`、`go test ./...`。两端分别运行 `npm run typecheck && npm run lint && npm run test && npm run build`。预期成功，隔离报告并行代码带来的既有问题。
- [x] 用模拟微信验证 A 在审核、B 新上传、通过后只发布 A，重放和同步不重复，关闭开关仅进待发布；验证失败再手动发布保留首次失败记录。禁止操作真实小程序。
- [x] 更新 docs/code-map/{admin,console,server}.md 及 docs/capability-inventory.md。核对文档、`git diff --check`、子仓及父仓提交范围。

## 评审与验证记录

- Claude 两轮评审后补齐旧待发布版本失效、审核单绑定、按账号互斥和运行超时恢复。通过回调先保存执行状态，再直接启动有时限的后台调用。手动同步等待发布结果。版本号可重复，超时后提示人工核对，不按同名版本推断成功。
- 代码评审后增加迟到回调、错单保护、线上版本切换事务、跨页签保存，以及提审弹窗绑定原体验版。微信返回的发布结果必须显式包含成功码。缺少有效审核状态不触发发布，旧待发布版被替代时，残留的 running 转为失败并提示核对。每个新列单独执行 ALTER，兼容已有 SQL 执行器重跑。
- 在独立 MySQL 8.4 测试库执行两次本次迁移，第二次按预期跳过三个已有列，旧待发布记录已失效。回调、mpdev、userapi 和 sqlscript 集成测试通过。adminapi 的额外集成套件在原账号密码测试处编译失败，普通测试已通过。
- Go 全量单测、竞态专项、格式和 vet 通过。改动包 lint 通过。全仓 lint 在并行图片任务报错，单独校验本次提交的源码时另有既有 oaedit 未使用函数告警。
- Chrome 使用模拟接口检查两端桌面布局、二维码按需加载和刷新、两个位置的开关同步、提审选择重置及手动发布参数。未调用真实微信发布。
