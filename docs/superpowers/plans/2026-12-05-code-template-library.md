# 代码模板库管理端改版实施计划

> 执行时按用户选择使用 `superpowers:subagent-driven-development` 或 `superpowers:executing-plans`。按下列任务和复选项追踪进度。

**目标** 在管理端重做代码模板库，接通通用、专用和租户分配，并保留草稿加入与删除流程。

**实现方式** 在 `/platform/templates` 下用单列表和草稿箱页签，复用服务端模板和租户接口。设置范围使用右侧对话框，加入和删除使用居中对话框。页面按各自请求结果展示刷新、失败和成功反馈。

**技术栈** React 19、TypeScript、TanStack Query、Tailwind、Radix、Vitest。

**设计** [已确认的界面设计](../specs/2026-12-05-code-template-library-ui-design.md)。

## 全局约束

- 父仓与子仓继续使用当前 `develop` 和工作树。修改前再次核对状态，逐路径暂存。
- 管理端会话和 `/platform/templates` 路由沿用现状。所有请求经 `src/lib/api.ts` 和 query hooks。账号区 `CommitDialog` 继续走现有无参数模板列表请求。
- 模板、草稿、租户 ID 均保持字符串，包括 `"0"` 及超过 JavaScript 安全整数范围的值。界面颜色走令牌，版本号、时间和各类 ID 使用 `Mono`。
- 读取失败有重试，操作失败留在操作处。产品代码改动限定在管理端模板管理及该路由的窄屏导航。

## 重点验收

- 普通列表失败而标准列表成功，页面继续显示标准模板、错误来源和单独重试。两个列表均成功且为空才判定真实空库。
- 已分配的租户从其他页载入，搜索或租户查询失败时仍保留它的字符串 ID。切通用会清空提交的租户数组，临时切回专用则保留尚未保存的选择。
- 草稿 ID `"0"` 和模板 ID `"0"` 分别进入对应的加入与设置、删除请求。标准模板可作为新入库结果显示，成功反馈独立于重新读取的结果。
- 删除后本地可见性清理可能失败，界面重新读取模板列表、保留操作失败提示。读取确认该模板已消失时，不继续向微信提交同一条删除。
- 窄屏无需横向滚动即可看到可见范围与主要操作，操作结束后恢复可见焦点。

## 任务一：页面骨架、双列表和筛选

**文件** `wx-component-pro-admin/src/lib/types.ts`、`src/lib/queries.ts`、`src/features/platform/TemplatesPage.tsx`、`src/features/platform/TemplatesPage.test.tsx`。本节以下路径均相对管理端子仓。

**接口** `TemplateVisibility = 1 | 2`。`CodeTemplate` 增加 `visibility: TemplateVisibility` 和 `tenant_ids: string[]`。`useCodeTemplates(templateType?: 0 | 1)` 保持 `useCodeTemplates()` 原 URL、原基础缓存键。带类型的请求使用 `[..., templateType]` 和 `toQuery({ template_type: templateType })`，使 `0` 正常编码。页面分别持有两种类型的查询。

- [ ] 在 `TemplatesPage.test.tsx` 用 `Providers` 和 `AppRoutes` 测试 `/platform/templates`，通过 `vi.stubGlobal('fetch', …)` 模拟已有会话与模板、草稿请求。用 `"0"` 作为版本 `1.4.6` 的标准未分配模板。再加同版本的普通未分配 `"17"` 和标准已分配 `"12"`，以及另一版本的标准未分配 `"9"`。断言携带 `template_type=0` 和 `template_type=1` 的两个 GET，输入 `1.4.6` 并选择未分配、标准后仅剩 `"0"`。另外覆盖通用文案、清除筛选和失败时部分结果与对应重试。
- [ ] 在子仓运行 `npm run test -- src/features/platform/TemplatesPage.test.tsx`，观察现有页面缺少类型请求或范围筛选的失败。
- [ ] 在 `types.ts` 和 `queries.ts` 落实接口。查询共享 `qk.templates` 前缀，传入请求的 `signal`。保留 `qk.drafts`。
- [ ] 用现有 `PageHeader`、`Tabs`、`Table`、`Card`、`Skeleton`、`EmptyState`、`ErrorBanner` 重组页面。保留同一实例内筛选，按 `create_time` 倒序排列，以模板 ID 为行标识。两个类型都成功后才呈现空库或筛选无匹配。部分失败时显示「已读 N 条」和失败类型的重试，包括筛选当前只命中失败的类型时。刷新只重新读取当前页签的数据。带类型的查询关闭窗口聚焦自动刷新，保留手动刷新和缓存失效后的重新读取。
- [ ] 保留现有草稿加入和模板删除的可达性，直到任务三替换对应呈现。运行 `npm run test -- src/features/platform/TemplatesPage.test.tsx src/features/account/AccountVersionsPage.test.tsx`，通过后检查无参数模板列表请求仍可供账号区调用。

## 任务二：可见范围和租户选择

**文件** `src/lib/queries.ts`、`src/components/ui/dialog.tsx`、`src/features/platform/TemplatesPage.tsx`、`src/features/platform/TemplateVisibilityDialog.tsx`、`src/features/platform/TemplatesPage.test.tsx`。

**接口** `useUpdateTemplateVisibility()` 写入 `{ templateID: string; visibility: TemplateVisibility; tenant_ids: string[] }`，请求体为 `{ visibility, tenant_ids }`。`TemplateVisibilityDialog` 接收 `template: CodeTemplate`、`onClose: () => void`、`onSaved: () => void`。页内只持有当前操作的模板快照。面板的数据、筛选和勾选随关闭卸载。

- [ ] 在 `TemplatesPage.test.tsx` 增加模板 `"0"` 的分配用例。初始租户 ID `"9007199254740993"` 在当前页不可见。用不同租户页返回同名租户和停用租户，切换搜索或页码后确认已选项保留。搜索框回车只产生租户 GET。预期 `PUT /api/admin/v1/platform/templates/0/visibility` 写入 `{ visibility: 2, tenant_ids: ['9007199254740993', '106'] }`。延迟响应验证提交期间 Esc、遮罩和关闭按钮不关闭面板，再验证重试成功、临时切回专用保留选择、专用转通用的影响提示和 `{ visibility: 1, tenant_ids: [] }`。用延迟列表更新覆盖「未分配」筛选下分配成功后焦点停在模板库页签。
- [ ] 运行 `npm run test -- src/features/platform/TemplatesPage.test.tsx`，观察新用例因入口或接口尚不存在失败。
- [ ] 在 `queries.ts` 新增 mutation，通过 `apiPut` 写入，`onSettled` 返回 `qk.templates` 缓存失效的 Promise。`TemplateVisibilityDialog.tsx` 复用 `DialogContent` 的焦点和遮罩机制，通过 `top-0 right-0 left-auto translate-x-0 translate-y-0 h-dvh max-h-none w-full sm:w-[480px]` 定位为右侧全高面板。用 `usePlatformTenants({ q, limit: 20, offset })` 及 `Pagination` 分页，搜索用独立表单，提交事件只更新检索词和归零偏移。范围保存使用独立按钮。租户行展示名称、服务端脱敏的 `owner_phone` 和字符串 ID。以初始分配 ID 建立可移除的选中列表，将请求已读名称和 ID 补入当前选择。保存通用时向服务端提交空租户数组。
- [ ] 在页面用「设置可见范围」打开面板并记录入口。面板使用有标签的单选组，打开时聚焦当前范围。没有改动或正在提交时禁用保存。给 `DialogContent` 加可选 `closeDisabled` 以禁用 X，提交期间同时禁用取消和拦截 Esc 与遮罩关闭。提交失败保持输入。成功路径待列表重读结束后关闭，调用 `onCloseAutoFocus` 控制焦点，按最新筛选结果回到原操作或模板库页签。加载错误及路径切换时沿用既有会话处理。
- [ ] 运行 `npm run test -- src/features/platform/TemplatesPage.test.tsx`，断言上述用例通过。

## 任务三：加入、删除和响应式验收

**文件** `src/features/platform/TemplatesPage.tsx`、`src/features/platform/TemplateDraftDialog.tsx`、`src/features/platform/DeleteTemplateDialog.tsx`、`src/features/platform/TemplatesPage.test.tsx`、`src/lib/queries.ts`、`src/app/AppShell.tsx`、父仓 `docs/code-map/admin.md`。

**接口** `TemplateDraftDialog` 接收 `draft: TemplateDraft`、`onClose: () => void`、`onAdded: () => void`。`DeleteTemplateDialog` 接收 `template: CodeTemplate`、`onClose: () => void`、`onDeleted: () => void`、`refreshTemplate: () => Promise<'present' | 'absent' | 'unknown'>`。刷新函数以目标微信类型的最新请求结果判断模板状态。两者沿用 `useAddTemplate`、`useDeleteTemplate`。

- [ ] 在 `TemplatesPage.test.tsx` 增加草稿 `"0"` 初开未选微信类型、显式选择标准并 POST `{ draft_id: '0', template_type: 1 }`，成功切回模板库、清除筛选且焦点落在模板库页签的用例。模拟加入失败并确认原类型仍勾选。模拟已分配模板 `"0"` 删除，确认影响文案、焦点先落取消按钮、DELETE 路径正确。模拟删除返回清理错误后分别得到最新列表仍在、最新列表已消失、读取失败但缓存仍在的三种分支，仅第一种允许再次提交。最后一种可刷新，错误继续显示。
- [ ] 在加入和删除用例中对响应做延迟，按下 Esc 并断言对应对话框仍打开，响应完成后再验证成功路径。
- [ ] 运行 `npm run test -- src/features/platform/TemplatesPage.test.tsx`，观察新用例失败。
- [ ] 以两个对话框替换草稿和模板行的内联确认。加入成功后切换到模板库、清筛选、刷新数据并提示默认专用未分配。加入请求由 `onSettled` 失效草稿和模板缓存。删除由 `onSettled` 标记模板缓存失效，当前页面通过 `refreshTemplate` 等待新的目标类型请求，其他缓存下次读取时更新。判定仅使用本次删除请求结束后显式发起的 `refetch()` 成功结果，持续请求中及错误都为 `unknown`。`present` 允许重试，`absent` 仅能关闭，`unknown` 可关闭或刷新。成功后在 `onCloseAutoFocus` 把焦点交给模板库页签。复用任务二的提交期间关闭行为。删除、分配按钮和移除选项用条目身份区分可访问名称。
- [ ] 让列表窄时保留版本、可见范围及主要操作的可见性。变换表格布局时显式保留 `table`、`rowgroup`、`row`、`columnheader`、`cell` 语义。`AppShell` 目前只在系统设置、官网设置路由启用手机折叠菜单。将现有折叠条件扩到 `/platform/templates`，检查系统设置仍可折叠且普通路由导航布局保持原样。用本地 Chromium 对照视觉伴侣确认稿，在 `1440`、`1024`、`390` 像素留存关键截图，在明暗主题下执行实际路由、筛选、租户分配、加入和删除的操作路径。使用本地测试响应，不写真实微信模板数据。
- [ ] 按代码地图更新技能同步管理端路由说明、query hooks、模板类型及对话框。执行 `npm run typecheck`、`npm run lint`、`npm run test`、`npm run build`，四项均须通过。实施结束后，按工作区规范处理管理端提交和父仓指针，父仓只纳入本任务的设计、计划、地图和管理端指针路径。

## Claude 联合评审

初审结合设计、计划、接口代码与原型截图，要求明确删除失败后的新请求判定、租户搜索的独立提交，以及列表重读后焦点恢复。更新稿已覆盖上述路径，并补充部分列表失败时的计数和空态、存量模板默认范围与实际会话契约。Claude 复审结论为可以实施，无剩余阻塞项。加入和删除请求期间的 Esc 用例已纳入任务三。
