# 公开站代码导航 — wx-component-pro-public

> **路径前缀 `wx-component-pro-public/`**（子模块；下表路径均省略该前缀）。
> 纯静态多页站（Astro 6 `output: 'static'`）。页头浏览器脚本读取当前站点品牌与工作台地址，并查询脱敏登录状态。路由即 `src/pages/` 下的文件。

> **当前阶段**（2026-12-17）—— 官网、接口文档和在线测试。

## 路由

| 路径 | 页面 | 说明 |
|------|------|------|
| `/` | `src/pages/index.astro` | 首页：平台能力（`capabilities` 数组）、接入流程（`steps` 数组）；「联系我们」区块仅在 `SITE.email` 非空时渲染。**能力条目只写服务端已实现的**，以 `../capability-inventory.md` 为准 |
| `/services/`、`/about/`、`/contact/` | `src/pages/{services,about,contact}.astro` | 服务介绍、关于页和联系信息 |
| `/docs/`、`/docs/access-keys/`、`/docs/signature/`、`/docs/api/authorizer-access-token/` | `src/pages/docs/[...slug].astro` | `getStaticPaths` 按 JSON 生成接入指南、访问密钥、签名与鉴权及令牌接口独立页面 |
| 未知路径 | `src/pages/404.astro` | 构建为 `dist/404.html`，由 Nginx `error_page 404` 返回。**不是 SPA**，不回落 `index.html` |

`build.format: 'directory'`：`/about` → `dist/about/index.html`（`astro.config.mjs`）。

## 布局与组件

| 文件 | 职责 |
|------|------|
| `src/layouts/BaseLayout.astro` | 输出 HTML 文档、站点标题、内置开源 favicon 和触屏 PNG，以及页头、页脚和主内容 |
| `src/components/Header.astro` | 从 `/api/public/v1/site` 获取名称、图标、工作台地址及公众号信息。`setWechat` 在二维码加载成功后展示关注区。更新品牌文字、图标和标签标题。使用 `/api/v1/auth/site-session` 决定工作台入口及登录状态。已登录账号按钮在当前标签页打开工作台的 `/settings/profile`。 |
| `src/components/TokenExamples.astro` | 令牌接口示例、响应与测试表单，交互由 `src/scripts/docs.ts` 的 `loadDocs` 和 `enableTester` 绑定 |
| `src/scripts/document.ts`、`src/scripts/token.ts` | `markdown` 生成所选语言的 AI 接入说明，`signingInput` 展示测试向量，`tokenRequest` 使用 Web Crypto 签名。测试见 `src/scripts/token.test.ts` |
| `src/components/WechatFollow.astro` | `Footer.astro` 和 `pages/contact.astro` 共用的公众号二维码、名称与引导语。未配置时隐藏。 |
| `src/components/Footer.astro` | 公众号关注区、版权行 + ICP 备案号（链 `https://beian.miit.gov.cn/`）+ 公安备案号，**各自为空即不渲染** |

## 配置与样式

| 文件 | 职责 |
|------|------|
| `src/config/docs.json`、`src/styles/docs.css` | 文档数据和专属样式。构建时生成正文，页面加载同一份带内容哈希的 JSON 用于示例和复制 |
| `src/config/site.ts` | `SITE` 集中提供品牌、备案、联系信息。 |
| `src/styles/global.css` | `@import 'tailwindcss'` + `@theme` 颜色变量（`bg` / `surface` / `border` / `fg` / `muted` / `faint` / `accent` / `accent-fg`）与字体。颜色只走这里 |
| `public/` | 原样拷进 `dist/`。开源品牌默认素材为 `favicon.svg` 和 `open-source-touch-icon.png` |
| `astro.config.mjs` | 静态输出 + `@tailwindcss/vite` 插件 |
| `tsconfig.json` | 继承 `astro/tsconfigs/strict`，`@/*` → `src/*` |
| `eslint.config.js` | `@eslint/js` + `typescript-eslint` + `eslint-plugin-astro`（ESLint 10，`eslint/config` 的 `defineConfig`） |

## 部署

| 文件 | 职责 |
|------|------|
| CI 部署流水线 | 纯手动、无参数。Node ≥ 22.12（Astro 6 要求，用不了管理端的 Node 20）；目标机与静态目录由 `wxc_public_host` / `wxc_public_path` 指定。流水线本身不进这个仓库，由各自的部署环境维护 |
| `scripts/deploy.sh` | 自检 Node ≥ 24 → 校验目标路径 → `npm ci` + `npm run build`（含 `astro check`）→ 写 `dist/version.json` → 两趟 rsync（先传后删，`--delete`）→ 目标机校验 `index.html` 引用的 `/_astro/*` 齐全 |

| `Dockerfile` / `docker/nginx.conf` | `node:24` 构建 → `nginx:alpine` 托管 `dist/`，未知路径回 `404.html`。`/api/public/v1/site` 和 `/api/v1/integration/authorizer-access-token` 精确代理到 `API_UPSTREAM`。 |
| `scripts/build.mjs` | 从 `src/config/site-assets.json` 读取允许复制的素材。站点自定义图标通过运行时配置更新。 |

Nginx 片段（`try_files $uri $uri/ =404` + `error_page 404 /404.html`、`/_astro/` 长缓存）见 `README.md`。
