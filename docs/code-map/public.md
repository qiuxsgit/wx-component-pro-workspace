# 公开站代码导航 — wx-component-pro-public

> **路径前缀 `wx-component-pro-public/`**（子模块；下表路径均省略该前缀）。
> 纯静态多页站（Astro 6 `output: 'static'`）。页头浏览器脚本读取管理员保存的工作台地址并查询脱敏登录状态。路由即 `src/pages/` 下的文件。

> **当前阶段：骨架**（2026-12-02）—— 首页 + 404 页 + 部署流水线。

## 路由

| 路径 | 页面 | 说明 |
|------|------|------|
| `/` | `src/pages/index.astro` | 首页：平台能力（`capabilities` 数组）、接入流程（`steps` 数组）；「联系我们」区块仅在 `SITE.email` 非空时渲染。**能力条目只写服务端已实现的**，以 `../capability-inventory.md` 为准 |
| 未知路径 | `src/pages/404.astro` | 构建为 `dist/404.html`，由 Nginx `error_page 404` 返回。**不是 SPA**，不回落 `index.html` |

`build.format: 'directory'`：`/about` → `dist/about/index.html`（`astro.config.mjs`）。

## 布局与组件

| 文件 | 职责 |
|------|------|
| `src/layouts/BaseLayout.astro` | `<html>`/`<head>`（title = `页面标题 · SITE.name`、description、favicon）+ `Header` + `<main><slot/></main>` + `Footer`；引入 `styles/global.css` |
| `src/components/Header.astro` | 品牌名与主导航。从 `/api/public/v1/site` 获取工作台地址，按 `/api/v1/auth/site-session` 判断「工作台」直达控制台或跳转登录。访客的「注册」「登录」分别进入 `/register`、`/login`，已登录时显示昵称与脱敏手机号。 |
| `src/components/Footer.astro` | 版权行 + ICP 备案号（链 `https://beian.miit.gov.cn/`）+ 公安备案号，**各自为空即不渲染** |

## 配置与样式

| 文件 | 职责 |
|------|------|
| `src/config/site.ts` | `SITE` 集中提供品牌、备案、联系信息。 |
| `src/styles/global.css` | `@import 'tailwindcss'` + `@theme` 颜色变量（`bg` / `surface` / `border` / `fg` / `muted` / `faint` / `accent` / `accent-fg`）与字体。颜色只走这里 |
| `public/` | 原样拷进 `dist/`：`favicon.svg`、`robots.txt` |
| `astro.config.mjs` | 静态输出 + `@tailwindcss/vite` 插件 |
| `tsconfig.json` | 继承 `astro/tsconfigs/strict`，`@/*` → `src/*` |
| `eslint.config.js` | `@eslint/js` + `typescript-eslint` + `eslint-plugin-astro`（ESLint 10，`eslint/config` 的 `defineConfig`） |

## 部署

| 文件 | 职责 |
|------|------|
| CI 部署流水线 | 纯手动、无参数。Node ≥ 22.12（Astro 6 要求，用不了管理端的 Node 20）；目标机与静态目录由 `wxc_public_host` / `wxc_public_path` 指定。流水线本身不进这个仓库，由各自的部署环境维护 |
| `scripts/deploy.sh` | 自检 Node ≥ 24 → 校验目标路径 → `npm ci` + `npm run build`（含 `astro check`）→ 写 `dist/version.json` → 两趟 rsync（先传后删，`--delete`）→ 目标机校验 `index.html` 引用的 `/_astro/*` 齐全 |

| `Dockerfile` / `docker/nginx.conf` | `node:24` 构建 → `nginx:alpine` 托管 `dist/`，未知路径回 `404.html`（状态码 404）。站点资料用 `--build-arg SITE_*` 传入，`/api/public/v1/site` 由 Nginx 代理到 `API_UPSTREAM`。品牌素材放 `.site-assets/` 随构建上下文带入。 |
| `scripts/build.mjs` | 将允许发布的图片拷入 `dist/site-assets/`，并设为 `0644` 供 Nginx 读取。 |

Nginx 片段（`try_files $uri $uri/ =404` + `error_page 404 /404.html`、`/_astro/` 长缓存）见 `README.md`。
