# 工作台桌面改版 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 统一控制台设计语言，让常用项目和微信账号操作从首页直达。

**Architecture:** 用现有 ConfigProvider、样式变量和共享页面组件统一布局。工作空间层复用项目与账号查询，保留现有路由。

**Tech Stack:** Node 24、React 19、Ant Design 6、TypeScript、Vite、Vitest

**Spec:** [工作台桌面改版](../specs/2026-12-18-console-design.md)

## Global Constraints

- 在当前工作树和分支执行。开始前检查父仓和目标子仓状态。独立验收每项，按任务明确路径提交时同步父仓指针，未经要求不推送。
- 以下路径相对 wx-component-pro-console。桌面最小 1120 px、侧栏 224 px、顶栏 54 px、内容左右各 24 px。ID 始终为字符串。权限、品牌配置、真实业务与错误反馈保持有效，不引入新 UI 依赖。

## Review Focus

- 1120 px 下多级导航、长名称与账号行操作可读。
- 仅有创建权限时不查询列表。
- 深链选中第 4 个项目，切换空间后旧结果不可见。
- 同名账号能区分，授权失效时只展示允许的动作。
- 日志或邀请请求失败时仍能使用其他区域。

---

### Task 1: 主题与全局框架

**Files:** `src/{main.tsx,styles.css,ui.tsx,workspace.tsx,workspaceCredits.css,ui.test.tsx,workspace.test.ts}`、`CLAUDE.md`、`docs/design/console-design-language.html`。

**Interfaces:** 保留 `PageHeading({title,action,subtitle})`、`PanelHeading({title,action})`。顶栏侧栏共用现有工作空间与角色数据。

- [x] 补充标题、开关可访问名、品牌回退和当前路径断言。跑 `npm test -- src/ui.test.tsx src/workspace.test.ts`，确认新增断言失败。
- [x] 按设计同步主题、字号、边距与控件高度，移除页面最大宽度。实现独立滚动侧栏与顶栏折叠入口。保留切换工作空间、AI 点数、通知和账号操作。
- [ ] 复跑上述测试。核对 1120 px 下长名称不遮挡操作且折叠后仍可恢复。同步规范并标明旧交互稿的视觉参数已替换。

### Task 2: 项目与账号导航

**Files:** `src/{workspace.tsx,AccountNavigation.tsx,AccountNavigation.test.tsx,styles.css}`、`src/pages/projects/{Projects.tsx,ProjectIcon.tsx,projects.test.tsx}`。新增 `src/pages/projects/ProjectNavigation.tsx`。

**Interfaces:** 工作空间用 `useRequest<{items:Project[]}>(canRead ? projectsPath(tid) : null)` 作为唯一项目列表来源，给导航、项目页和首页传查询状态及刷新函数。沿用 `/tenants/:tid/projects/:pid?`。

- [x] 先测 0、3、4 个项目、仅创建、深链第 4 项、同名账号以及切换空间。`npm test -- src/AccountNavigation.test.tsx src/pages/projects/projects.test.tsx` 应先失败。
- [x] 复用项目图标和服务端顺序，默认三个，增加「全部」、展开和新建。创建入口复用现有表单并在成功后刷新共享列表。保留文件树、成员分配和仅创建入口。
- [x] 按类型收起和展开账号，同名行显示可区分的 AppID。复测上述文件和 `src/pages/projects/ProjectIcon.test.tsx`，确认切换时无旧状态。

### Task 3: 角色首页和快捷操作

**Files:** `src/pages/{Accounts.tsx,Accounts.test.tsx,Team.tsx,Team.test.tsx,Records.tsx}`、`src/{workspace.tsx,styles.css}`、`src/pages/projects/Projects.tsx`。

**Interfaces:** `Workbench` 复用 Task 2 项目数据和已有账号请求。复用 `OperationLogs` 的日志接口与详情弹窗，首页 `limit=4&offset=0`。复用现有邀请、授权、项目表单和 `platformDraftEditorPath`。

- [x] 在 `npm test -- src/pages/Accounts.test.tsx src/pages/Team.test.tsx` 增加角色、失效授权、日志失败、邀请失败、无可写公众号以及超五个账号的失败用例。
- [x] 实现欢迎区、快捷操作和账号筛选。按权限展示并路由至现有流程，首页和列表的表单提交后刷新对应记录。
- [x] 独立渲染待办、项目、日志，复测角色和失败用例。核对无权请求次数为零，入口不绕过原有能力检查。

### Task 4: 资料库目录和长文件名

**Files:** `src/pages/projects/{Files.tsx,projects.css,projects.test.tsx}`。

**Interfaces:** 复用 treeData、Tree 和 ProjectNode，用 Ant Design Splitter 或等效分隔条控制左右分栏。左侧树和搜索结果使用同一独立滚动区，工具栏放在滚动区外。

- [x] 用设计中的二级目录样例补测试，断言节点保留全名、滚动区可聚焦、搜索上传工具在区外，搜索命中保留父路径。跑 `npm test -- src/pages/projects/projects.test.tsx` 确认新增断言失败。
- [x] 替换固定 308 px 轨道和目录任意断行。按设计约束宽度、缩进和键盘调节。左栏与滚动区设置 min-width: 0，滚动区 overflow: auto，内容层 width: max-content 且 min-width: 100%，文件名和目录名 nowrap 不截断。保留文件拖移与上传。
- [ ] 复跑测试，在三种桌面宽度检查行高和溢出。最小栏宽时横向滚到最右可见完整后缀，工具栏、分隔条和右栏不移动。搜索和切换项目回到起点。内容放得下时滚动条消失。确认分隔条拖动不移动文件，深层节点与搜索结果可见完整名称提示，正文仍能换行。

### Task 5: 迁移其余页面与验收

**Files:** `src/pages/{AccessKeys,Records,Team,Profile,WorkspaceSettings,Spaces,Auth,MiniProgramRegistration,AccountTools,AutoReply,Dispatch,MPCategories,MPSettings,MPForms,ScanCode}.tsx`、`src/pages/projects/{Files,Tokens}.tsx`、`src/pages/officialContent/{ContentPage,PlatformDrafts,Drafts,Materials,Publications,DraftEditor}.tsx` 和 `content.css`、`src/pages/officialMenu/MenuPage.tsx` 和 `page.css`。仅修改样式和需要对齐的布局结构。

**Interfaces:** 沿用公共页头和面板，分页序号为 `(page - 1) * pageSize + index + 1`，无分页用 `index + 1`。保留编辑器专用工作区。

- [x] 在 `src/pages/{Profile,Team,AccessKeys}.test.tsx` 和 `src/ui.test.tsx` 增加设置行、列表页头、跨页编号断言。跑 `npm test -- Profile Team AccessKeys ui.test`，确认新增用例先失败。首页日志首列同样为序号，普通记录按 42 px 行高验收，表头 40 px。
- [x] 按标准列表、分组设置、详情、流程、专用编辑区逐类迁移。核对所有表格型列表、无权状态、表单首错、拖拽与未保存离开提醒。复跑用例。
- [ ] 执行 `npm run typecheck && npm run lint && npm test && npm run build`。对照设计核对三种桌面宽度和首屏信息量，记录未执行的人工或浏览器检查。按 code-map-update 核对父仓 `docs/code-map/console.md`。

## 执行记录

已实现五项任务的代码。工作台类型检查、ESLint、300 项 Vitest 和构建通过。目录分隔条以 1120、1440 和 1920 px 的组件测试覆盖，已检查目录独立滚动区、文件全名、搜索和键盘调整。未在真实登录会话逐视口走查正式页面，涉及实际窗口和键盘路径的验收项保留待核对。
