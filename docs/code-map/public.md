# 公开站代码导航 — wx-component-pro-public

> **路径前缀 `wx-component-pro-public/`**（子模块；下表路径均省略该前缀）。
> 纯静态多页站（Astro 6 `output: 'static'`）。页头浏览器脚本读取当前站点品牌与工作台地址，并查询脱敏登录状态。路由即 `src/pages/` 下的文件。

> **当前阶段**（2026-12-23）—— 产品详情、自助注册、客户案例、网站备案、接口文档和在线测试。

## 路由

| 路径 | 页面 | 说明 |
|------|------|------|
| `/`、`/#cases` | `src/pages/index.astro` | 工作台示意、四项产品、AI 创作示例、客户案例、注册引导。内容以 `../capability-inventory.md` 中已实现的能力为准 |
| `/products/official-account/`、`/products/mini-program/`、`/products/team/`、`/products/open-platform/` | `src/pages/products/[slug].astro` | 由 `products` 生成公众号运营、小程序管理、团队协作和开放能力四页 |
| `/ai/`、`/developers/` | `src/pages/ai.astro`、`src/pages/developers.astro` | AI 创作详情、开发者中心。令牌文档 `#test` 直接显示在线测试表单 |
| `/services/`、`/about/`、`/contact/` | `src/pages/{services,about,contact}.astro` | 产品索引兼容 `#authorization`、`#release` 和 `#events`，另有关于与联系信息 |
| `/docs/`、`/docs/access-keys/`、`/docs/signature/`、`/docs/api/authorizer-access-token/`、`/docs/api/code2session/` | `src/pages/docs/[...slug].astro` | `getStaticPaths` 按 JSON 生成接入指南、访问密钥、签名与鉴权、令牌接口和小程序登录换码独立页面。各页顶部由 `src/scripts/site.ts` 填入可复制的服务商接口地址（`integration_origin`），`src/scripts/docs.ts` 复制 Markdown 时同步带上该地址 |
| 未知路径 | `src/pages/404.astro` | 构建为 `dist/404.html`，由 Nginx `error_page 404` 返回。**不是 SPA**，不回落 `index.html` |

`build.format: 'directory'`：`/about` → `dist/about/index.html`（`astro.config.mjs`）。

## 布局与组件

| 文件 | 职责 |
|------|------|
| `src/layouts/BaseLayout.astro` | 输出 HTML 文档、站点标题、内置开源 favicon 和触屏 PNG，以及页头、页脚和主内容 |
| `src/components/Header.astro`、`src/scripts/site.ts` | 产品菜单、键盘导航。`initSite` 读取同源 `/api/public/v1/site`，首页附加 `?include=cases`。更新品牌、公众号、备案、案例入口。工作台 `/api/v1/auth/site-session` 返回的脱敏状态决定注册或进入工作台，账号入口指向 `/settings/profile` |
| `src/components/{ProductIllustration,ProductDetail,GuideLinks,Mark}.astro` | 静态工作台示意、产品详情、导航列表与线性图标 |
| `src/components/{RegisterLink,StartSection}.astro` | 共用 `data-register` 操作及注册说明，工作台地址不可用时隐藏 |
| `src/components/CustomerCases.astro`、`src/scripts/{cases,gallery}.ts` | `renderCases` 过滤不可用图片，按上架顺序生成案例，处理入口与锚点。`caseImageResolver` 在签名接近过期时按需刷新图集地址。`openGallery` 支持总览、单张环形切换和独立扫码弹层 |
| `src/components/TokenExamples.astro` | 令牌与换码接口共用示例和响应。只有令牌接口提供在线测试表单。`src/scripts/site.ts` 更新 `integrationOrigin` 并通知示例和在线测试同步使用配置地址。交互由 `src/scripts/docs.ts` 的 `loadDocs` 和 `enableTester` 绑定 |
| `src/scripts/document.ts`、`src/scripts/token.ts` | `endpointFor` 按文档路径选择签名向量、请求和响应示例，`requestExample` 为代码区和 `markdown` 填入实际根地址，`signingInput` 展示测试向量，`tokenRequest` 返回直连服务商的 Request，使用 Web Crypto 对路径与参数签名。测试见 `src/scripts/{token,code2session}.test.ts` |
| `src/components/WechatFollow.astro` | `Footer.astro` 和 `pages/contact.astro` 共用的公众号二维码、名称与引导语。未配置时隐藏。 |
| `src/components/Footer.astro` | `#foot` 共用页脚。公众号关注区、版权、居中 ICP 及公安图标与编号。先用构建值，接口返回有效 ICP 后由 `setFilings` 整组替换 |

## 配置与样式

| 文件 | 职责 |
|------|------|
| `src/config/docs.json`、`src/styles/docs.css` | 文档数据和专属样式。访问密钥、获取令牌和小程序换码页说明策略及账号范围。构建时生成正文，页面加载同一份带内容哈希的 JSON 用于示例和复制 |
| `src/config/{site,site-url}.ts`、`src/config/{products,services}.ts` | `SITE` 提供构建时的品牌、备案及联系信息，`parseSiteURL` 由构建和运行时共用。产品路由、说明、示意数据和旧服务索引 |
| `src/styles/{navigation,products,cases}.css` | 页头与页脚、产品与引导、案例和图集样式 |
| `src/styles/global.css` | `@import 'tailwindcss'` + `@theme` 颜色变量（`bg` / `surface` / `border` / `fg` / `muted` / `faint` / `accent` / `accent-fg`）与字体。颜色只走这里 |
| `public/` | 原样拷进 `dist/`。开源品牌默认素材为 `favicon.svg` 和 `open-source-touch-icon.png`。`images/` 存放工作台和图文示例的通用配图 |
| `astro.config.mjs` | 静态输出 + `@tailwindcss/vite` 插件 |
| `tsconfig.json` | 继承 `astro/tsconfigs/strict`，`@/*` → `src/*` |
| `eslint.config.js` | `@eslint/js` + `typescript-eslint` + `eslint-plugin-astro`（ESLint 10，`eslint/config` 的 `defineConfig`） |

## 部署

| 文件 | 职责 |
|------|------|
| CI 部署流水线 | 纯手动、无参数。使用 `.nvmrc` 指定的 Node 24.22.1。目标机与静态目录由 `wxc_public_host` / `wxc_public_path` 指定。流水线本身不进这个仓库，由各自的部署环境维护 |
| `scripts/deploy.sh` | 自检 Node ≥ 24 → 校验目标路径 → `npm ci` + `npm run build`（含 `astro check`）→ `npm run test:dist` → 写 `dist/version.json` → 两趟 rsync（先传后删，`--delete`）→ 目标机校验 `index.html` 引用的 `/_astro/*` 齐全 |
| `Dockerfile` / `docker/nginx.conf` | `node:24` 构建后为 `dist/` 补齐文件读取和目录遍历权限，供 `nginx:alpine` 的非特权工作进程读取。未知路径回 `404.html`。`/api/public/v1/site` 和 `/api/v1/integration/authorizer-access-token` 精确代理到 `API_UPSTREAM`。 |
| `scripts/build.mjs`、`scripts/filing.mjs` | 素材清单 `src/config/site-assets.json`。严格构建必须设置 `SITE_PUBLIC_URL`，由 `loadFiling` 读取目标站点备案快照，检查编号和查询链接 |
| `scripts/check-dist.mjs`、`scripts/filing.test.mjs`、`src/scripts/{site,cases,gallery}.test.ts` | 构建后执行 `npm run test:dist` 检查 16 个页面、站内深链、策略入口及操作代码。`src/scripts/code2session.test.ts` 核对换码 Markdown 和签名示例。`npm run test` 覆盖备案预检、会话、图片失效和轮播 |

Nginx 片段（`try_files $uri $uri/ =404` + `error_page 404 /404.html`、`/_astro/` 长缓存）见 `README.md`。
