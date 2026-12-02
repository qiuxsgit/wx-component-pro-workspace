# 管理端计划 B：前端骨架与只读工作台 Implementation Plan

> 日期：2026-08-16 · 对应设计：`../specs/2026-08-15-admin-console-design.md` §4、§6、§7、§11、§12、§13
> 覆盖交付批次：设计 §14 的**第 3 批与第 4 批**
> 前置：计划 A（服务端初始化与 `/api/admin/v1` 只读接口）**已完成**

**Goal:** 在空白的 `wx-component-pro-admin` 子模块里建立 React SPA，让三个真实授权方的状态、
服务商健康信号、回调流水在浏览器里看得见，并让首次部署能在界面上走完初始化与登录。

**Architecture:** 单页应用，与 Go 服务**同源**部署（Nginx 分发 `/` 静态文件、`/api/admin/v1` 反代）。
会话是 `HttpOnly` Cookie，前端不持有任何令牌。`src/lib/api.ts` 是**唯一**碰 `fetch` 的模块：
解标准信封、把 `code != 200/201` 转成 `ApiError`、并把 401 / 403-未初始化两种全局状态
交给一个路由跳转回调处理。服务端状态一律走 TanStack Query，不引入客户端状态库。

**Tech Stack:** Node 20 · React 19 · TypeScript 5.9 · Vite 7 · Tailwind CSS 4 ·
shadcn/ui（源码内置，Radix + cva）· TanStack Query 5 · React Router 7 ·
react-hook-form + zod · Vitest 4 + Testing Library

## Global Constraints

下面每一条都隐含在**每一个**任务里。

- **质量门控**：`npm run typecheck`（`tsc --noEmit`）+ `npm run lint`（ESLint 零 error）+
  `npm run test`（Vitest 全绿）+ `npm run build` 四项通过，才算任务完成。
- **工作目录**：所有命令在 `wx-component-pro-admin/` 子模块内执行。跟踪分支 `master`。
  **Node 必须是 20**（`.nvmrc` 已钉死；本机默认是 18，需 `nvm use`）。
- **[重要] 业务代码禁止直接 `fetch`**。所有请求经 `src/lib/api.ts` 的 `apiGet` / `apiPost`。
  新增端点时在 `src/lib/queries.ts` 里加 hook，不在组件里拼 URL。
- **[重要] 不给不存在的能力画壳子**（设计 §2）。本轮服务端没有的端点
  （`platform/auth-url`、`platform/reconcile`、模板库、代小程序全部写接口），
  前端**不渲染对应的导航项与页面**，也不放"敬请期待"占位。
- **[重要] 失败信息不用会自动消失的 toast 承载**（设计 §12）。
  表单/操作级失败用行内提示；页面级失败用顶部条 + 保留重试入口。
- **状态语义色全站只有四种**（绿/橙/红/灰，设计 §7），不许扩充。`--accent` 只用于可交互元素，
  **不承载任何状态含义**。
- **等宽字体是功能不是审美**：appid、版本号、时间戳、错误码、审核单号一律 `font-mono`
  ——这些内容要用眼睛逐字符比对。
- **颜色只走 CSS 变量**，禁止在组件里写死 `#rrggbb` 或 Tailwind 调色板类（`bg-slate-900` 之类）。
- **`id` 一律当字符串处理**：服务端的 `BIGINT` 超出 JS 安全整数范围，接口已以字符串出参，
  前端**不得** `Number(id)`。
- **提交**：每个任务末尾提交一次，Conventional Commits 前缀。只 `git add` 本任务涉及的文件，
  禁止 `git add -A` / `git add .`。子模块指针在 Task 14 统一推进。

---

## 服务端既有接口（本轮的全部数据来源，不新增服务端代码）

| METHOD | 路径（前缀 `/api/admin/v1`） | 响应 `data` |
|--------|------------------------------|-------------|
| GET | `/setup/status` | `{initialized:boolean}` |
| POST | `/setup/unlock` | `{unlocked:true}`，下发 15 分钟 setup Cookie |
| POST | `/setup/complete` | `{initialized:true}` |
| POST | `/auth/login` | `{username}`，下发 7 天管理员 Cookie |
| POST | `/auth/logout` | `null` |
| GET | `/auth/me` | `{username}` |
| GET | `/authorizers` | `{items:[{appid,account_type,nick_name,head_img,auth_status}]}` |
| GET | `/authorizers/:appid` | 账号详情（**无 `raw_info`、无任何 token**） |
| GET | `/authorizers/:appid/funcinfo` | `{appid, func_ids:number[]}` |
| GET | `/platform/status` | `{initialized,component_appid,ticket_received_at,ticket_stale,component_token_expires_at,db_ok,cache_ok}` |
| GET | `/platform/callback-events` | `{items,total,limit,offset}`，滤 `info_type`/`authorizer_appid`/`status` |
| GET | `/platform/callback-events/:id` | 单条**含 `payload`** |
| POST | `/platform/callback-events/:id/replay` | `{replayed:true}` |

枚举对照：`account_type` 1=公众号 2=小程序 · `auth_status` 0=已失效 1=授权中 ·
`source` 1=服务商全局 2=授权方 · `process_status` 0=已接收 1=成功 2=失败。

---

## File Structure

```
wx-component-pro-admin/
├── CLAUDE.md · .claude/rules/frontend.md      Task 13
├── .nvmrc · package.json · tsconfig*.json · vite.config.ts · eslint.config.js · index.html
├── README.md                                   部署拓扑与本地开发     Task 13
└── src/
    ├── main.tsx · vitest.setup.ts
    ├── app/       Providers · router · AppShell · BootGate · AuthRedirect
    ├── components/ui/   shadcn 源码：button/input/label/card/badge/table/tabs/dialog/select/separator/skeleton/alert
    ├── components/      AccountRail · StatusPill · StatusDot · PageHeader · ErrorBanner
    │                    · EmptyState · CopyField · DescList · Pagination · Mono
    ├── features/
    │   ├── setup/       SetupWizard + 三步 + schema
    │   ├── auth/        LoginPage
    │   ├── platform/    PlatformStatusPage · CallbackEventsPage · CallbackEventDialog
    │   └── account/     AccountOverviewPage · AccountFuncInfoPage
    ├── lib/       api.ts · queries.ts · types.ts · enums.ts · funcids.ts · format.ts · utils.ts
    └── styles/    tokens.css · index.css
```

---

## Task 1: 工程脚手架与设计令牌

**Files:** `package.json`、`.nvmrc`、`tsconfig.json`、`tsconfig.app.json`、`tsconfig.node.json`、
`vite.config.ts`、`eslint.config.js`、`index.html`、`src/main.tsx`、`src/styles/tokens.css`、
`src/styles/index.css`、`src/lib/utils.ts`、`src/vite-env.d.ts`

**Produces:** 可 `npm run dev/build/lint/typecheck/test` 的空壳；`§7` 全部颜色变量。

- [ ] Vite 7 + React 19 + TS 5.9；路径别名 `@/` → `src/`；
      dev 代理 `/api` → `http://127.0.0.1:8080`（同源假象，本地不必配 CORS）
- [ ] Tailwind 4 走 `@tailwindcss/vite` 插件，`@theme inline` 把 `tokens.css` 的变量
      映射成 `bg-surface` / `text-muted` / `border-border` 之类的工具类
- [ ] `tokens.css` 深色为默认（`:root`），明色为 `:root[data-theme="light"]` 同名变量换值；
      四种状态色各含 `fg`/`bg`/`bd` 三个变量
- [ ] `base` 层给 `*` 设 `border-color: var(--border)`（Tailwind 4 的 `border` 只给宽度不给颜色）
- [ ] Vitest 4 + jsdom 30 + Testing Library，配置合入 `vite.config.ts`
- [ ] Verify: `npm run build` 成功；`npm run lint` 零 error

## Task 2: shadcn/ui 基础组件（源码内置）

**Files:** `src/components/ui/*.tsx`（button/input/label/card/badge/table/tabs/dialog/select/separator/skeleton/alert）

**为什么手写不跑 CLI**：shadcn 本就是"把源码抄进仓库"，CLI 只是抄写器且需要交互式提问；
本轮只用到十来个组件，手写可以直接对齐 §7 的变量命名，不必事后改一遍配色。

- [ ] 每个组件用 `cva` 定义变体，颜色**只引用 §7 变量**
- [ ] `Button` 变体：`default`(accent) / `outline` / `ghost` / `danger`；尺寸 `sm`/`md`/`icon`
- [ ] Verify: `npm run typecheck`

## Task 3: `lib/api.ts` —— 唯一的 fetch 出口

**Files:** `src/lib/api.ts`、`src/lib/types.ts`、`src/lib/enums.ts`、`src/lib/api.test.ts`

**Produces:** `ApiError`、`apiGet`、`apiPost`、`setSessionHandlers`、全部响应类型。

- [ ] 信封解包：`{code:200|201, data}` 取 `data`；否则抛 `ApiError(code, message, requestId)`
- [ ] **401 → 跳登录**、**403 → 跳 setup**（设计 §5.1：403 是前端唯一能据以跳向导的信号）。
      两者通过 `setSessionHandlers({onUnauthorized,onNotInitialized})` 注入，
      `api.ts` 不 import 路由
- [ ] `RequestOptions.silentSession` 让引导期与登录页的请求跳过全局跳转，避免自跳循环
- [ ] 网络层失败（`fetch` 抛错、非 JSON 响应）统一转成 `code:0` 的 `ApiError`，
      文案指向"网络或服务不可达"，**不吞异常**
- [ ] Test（Vitest）：成功解包 / 400 抛错带 message / 401 触发 onUnauthorized /
      403 触发 onNotInitialized / `silentSession` 时两者都不触发 / 非 JSON 响应
- [ ] Verify: `npm run test`

## Task 4: 查询层与 Providers

**Files:** `src/lib/queries.ts`、`src/app/Providers.tsx`

- [ ] `QueryClient`：`retry: false`（信封错误重试无意义）、`staleTime` 30s、
      `refetchOnWindowFocus` 关；`platform/status` 单独 30s 轮询（ticket 等待态要能自己变绿）
- [ ] 每个端点一个 hook；`queryKey` 集中在 `qk` 常量对象里，避免手写字符串漂移
- [ ] Verify: `npm run typecheck`

## Task 5: 路由与三态引导

**Files:** `src/app/router.tsx`、`src/app/BootGate.tsx`、`src/app/AuthRedirect.tsx`

引导顺序（设计 §5.1）：`GET /setup/status` → 未初始化跳 `/setup`；
已初始化则 `GET /auth/me`（`silentSession`）→ 401 跳 `/login`；成功进工作台。

- [ ] 路由表：`/setup`、`/login`、`/platform/status`、`/platform/callback-events`、
      `/accounts/:appid`、`/accounts/:appid/funcinfo`、`/` → 重定向 `/platform/status`
- [ ] 已初始化时访问 `/setup` 重定向到 `/login`（服务端此时整组 404，页面留着只会误导）
- [ ] Verify: `npm run build`

## Task 6: AppShell 与通用业务组件

**Files:** `src/app/AppShell.tsx`、`src/components/AccountRail.tsx`、`StatusPill.tsx`、
`StatusDot.tsx`、`PageHeader.tsx`、`ErrorBanner.tsx`、`EmptyState.tsx`、`CopyField.tsx`、
`DescList.tsx`、`Pagination.tsx`、`Mono.tsx`

- [ ] 左栏常驻账号列表（**不做搜索框、不做分页、不做虚拟滚动**——设计 §6：当前 3 个账号），
      每项带状态圆点构成全局健康视图；底部是平台区
- [ ] 账号区页签：**概览 / 权限集**两页。设计 §6 的另外三页属计划 C，本轮不渲染
- [ ] 平台区：**服务商状态 / 回调流水**两页。授权新账号、模板库、对账属后续计划，不渲染
- [ ] 顶部右侧：当前管理员用户名 + 登出 + 明暗主题切换（写 `localStorage`）
- [ ] Verify: `npm run build`

## Task 7: setup 三步向导

**Files:** `src/features/setup/*`（`SetupWizard.tsx`、`StepUnlock.tsx`、`StepAdmin.tsx`、
`StepCredentials.tsx`、`schema.ts`、`schema.test.ts`）

- [ ] 步 1 解锁：提交初始 token → `POST /setup/unlock`。页面写明 token 来自服务端日志的
      `INITIAL SETUP TOKEN:` 或 `SETUP_TOKEN_FILE`
- [ ] 步 2 管理员：用户名 + 密码 + 确认密码。**密码 12–72 字节**（服务端 `MinPasswordLen`/
      `MaxPasswordLen` 是**字节**数，一个汉字 3 字节），校验用 `TextEncoder` 数字节而非 `.length`。
      **本步只暂存在内存**，随第 3 步一起提交
- [ ] 步 3 凭据：四件套 + **只读展示两个回调地址供复制**（按 `window.location.origin` 拼
      `/wx/isv/callback` 与 `/wx/isv/app/$APPID$/callback`——同源部署下这就是微信要填的地址）。
      `encoding_aes_key` 校验 43 位 `[A-Za-z0-9]`
- [ ] 完成页**必须显式说明等待态**（设计 §5.2）：初始化完成 ≠ 服务可用，
      `component_access_token` 依赖 ticket，最长等 10 分钟。**不说清楚使用者会以为配错了**
- [ ] 失败处理：401 回退到步 1（setup 会话 15 分钟过期）；404 说明已被别的实例初始化，引导去登录
- [ ] Test：`schema.test.ts` 覆盖密码字节数上下界、四件套格式、两次密码不一致
- [ ] Verify: `npm run test`

## Task 8: 登录页

**Files:** `src/features/auth/LoginPage.tsx`

- [ ] 失败按 `ApiError.code` 分流：401 行内提示（服务端文案原样透出，**不猜是用户名还是密码错**）、
      429 提示限速、其余走通用失败条
- [ ] 登录成功后 `invalidateQueries` 并跳回来源页（`location.state.from`），默认 `/platform/status`
- [ ] Verify: `npm run build`

## Task 9: 平台 · 服务商状态页

**Files:** `src/features/platform/PlatformStatusPage.tsx`

- [ ] 五个信号卡：初始化状态、ticket（`ticket_stale` → 橙，含"每 10 分钟一推、首次最长等 10 分钟"
      的解释）、服务商令牌到期时刻、DB、缓存
- [ ] `component_appid` 等宽显示 + 复制按钮；**页面不展示任何密钥，连"已配置"以外的信息都不给**
- [ ] 30 秒自动刷新 + 手动刷新按钮
- [ ] Verify: `npm run build`

## Task 10: 平台 · 回调流水页

**Files:** `src/features/platform/CallbackEventsPage.tsx`、`CallbackEventDialog.tsx`

- [ ] 筛选：`info_type`（下拉，四个已注册类型 + 全部）、`authorizer_appid`、`status`；分页 50/页
- [ ] **失败记录默认高亮置顶**（设计 §12 的告警建议）：单独一条"存在处理失败的授权事件"提示条，
      点击即把筛选切到 `status=2`
- [ ] 详情弹窗展示 `payload` 原文（等宽、可滚动、可复制）。
      **弹窗里必须标注 payload 含凭据**——它是全量解密内容
- [ ] 重放按钮旁**必须写清楚**：`authorized`/`updateauthorized` 携带的授权码约 10 分钟过期，
      重放大概率失败；对 `unauthorized` 与 `component_verify_ticket` 才真正有用
- [ ] 重放结果用行内文案呈现（**不用 toast**），成功后 invalidate 列表与详情
- [ ] Verify: `npm run build`

## Task 11: 账号 · 概览页

**Files:** `src/features/account/AccountOverviewPage.tsx`

- [ ] 头像 + 昵称 + 类型徽章 + 授权状态徽章；appid / user_name / alias / 主体 / 服务类型 /
      认证类型 / 授权时间 / 取消授权时间 / 创建 / 更新
- [ ] `auth_status=0` 时用红色条明示"授权已失效，需商户重新授权"——这是要人动手的状态
- [ ] 404（授权方不存在）走空态而非报错条
- [ ] Verify: `npm run build`

## Task 12: 账号 · 权限集页

**Files:** `src/features/account/AccountFuncInfoPage.tsx`、`src/lib/funcids.ts`

- [ ] `func_ids` 以等宽 id 为主、中文名为辅（对照表以微信文档为准，未知 id 显示 `—`，
      **不猜名字**）
- [ ] 空数组给明确空态："未记录权限集"，并说明存量导入的账号可能没有这份数据
- [ ] Verify: `npm run test && npm run build`

## Task 13: 子仓文档

**Files:** `wx-component-pro-admin/CLAUDE.md`、`.claude/rules/frontend.md`、`README.md`

- [ ] `CLAUDE.md`：定位、Node 20、命令、目录约定、四条铁律（唯一 fetch 出口 / 四种状态色 /
      等宽字段 / id 当字符串）、质量门控
- [ ] `README.md`：Nginx 同源拓扑（`/` 静态、`/api/admin/v1` 反代、`/inner` 内网、`/wx` 公网）、
      构建与部署、**本地开发注意会话 Cookie 带 `Secure`**（Chrome/Firefox 对 `localhost` 放行，
      Safari 不放行）
- [ ] Verify: 无

## Task 14: 父仓文档与指针同步

**Files:** `docs/code-map/admin.md`（新建）、`docs/code-map/README.md`、`CLAUDE.md`

- [ ] 建 `docs/code-map/admin.md`：路由表、页面 → 数据来源、`lib/` 出口、组件清单
- [ ] `docs/code-map/README.md` 去掉"admin.md（尚未创建）"，工作区 `CLAUDE.md`
      的代码导航表补一行、Frontend 一节改写为"已开工"
- [ ] 子模块提交后回父仓 `git add wx-component-pro-admin docs CLAUDE.md` 一次性提交指针，
      **推送策略跟随子模块**
- [ ] Verify: `git -C .. status` 干净

---

## 不在本轮（记录在案）

- **服务端零改动**。`platform/auth-url`、`platform/reconcile` 尚未实现，
  故「授权新账号」「对账」两页不做。
- 代小程序发布全流程（版本与发布、审核记录、域名与隐私、代码模板库）属计划 C。
- E2E 测试（设计 §2 明确不做）。
