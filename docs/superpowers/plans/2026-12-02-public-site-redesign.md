# 公开站重设计 Implementation Plan

> 开源版已移除客户案例区块（2026-12-03），案例改由管理后台维护。

> **For agentic workers:** Use the executing-plans and test-driven-development skills. Begin implementation after Claude approves this design and plan. Mark the checklist from verification evidence.

**目标** 将定稿实现为 Astro 静态公开站，并保持真实站点值和品牌素材由构建注入。

**架构** Astro 文件路由复用现有 `BaseLayout`、`Header` 和 `Footer`。构建脚本根据固定名单复制素材，Astro 前置脚本只渲染可用内容。QQ 图标由一段页面内客户端脚本按设备选择实际协议。

**技术栈** Node 24.22.1、Astro 6、TypeScript、Tailwind 4。先读[设计稿](../specs/2026-12-02-public-site-redesign-design.md)和[公开站导航](../../code-map/public.md)。代码路径以 `wx-component-pro-public/` 为根，文档路径以工作区为根。

## 全局约束

- 发布资料在进程环境或 Git 忽略的本地配置和素材目录。正式构建缺资料时在同步前失败。
- 只有静态页面和链接。保留现有 Nginx、部署目标及 404 行为。本轮本地完成编码和检查。
- 沿用 Astro 6、Vite 7、Node 24.22.1。页面颜色来自 `src/styles/global.css`，不引入依赖。
- 当前设计定稿为本地视觉伴侣版本 v10。父仓忽略的 `.superpowers/brainstorm/` 中的 `content/` 用作本机参照和素材来源。

## 1. 构建输入和产物

**文件** 修改 `package.json`、`src/config/site.ts`、`.gitignore`、`scripts/deploy.sh`。创建 `scripts/build.mjs`、`src/config/site-assets.json`、`.env.example`。

- [x] 先用 `SITE_REQUIRE_CONFIG=1 npm run build` 验证旧构建以零退出且未报告缺失键名。正式配置保护的测试据此应报失败。
- [x] 在 `.env.example` 留 `SITE_NAME`、`SITE_OPERATOR`、`SITE_EMAIL`、`SITE_WECHAT`、`SITE_QQ`、`SITE_ICP`、`SITE_ASSET_DIR` 的空值。忽略 `.site-assets/`，继续忽略 `.env.local`。素材名单使用 `brand-mark.png`、`favicon.png`、`apple-touch-icon.png`、`qq-icon.png`、`case-a-home.jpg`、`case-a-template.jpg`、`case-a-profile.jpg`、`other-service-details.jpg`、`other-service-profile.jpg`、`other-service-statistics.jpg`、`other-service-chat.jpg`。
- [x] 将构建命令改为 `node --env-file-if-exists=.env.local scripts/build.mjs`。已核对 Astro 6.4.8 的 `package.json` 中 `bin.astro` 为 `./bin/astro.mjs`。脚本用 `spawnSync(process.execPath, ['node_modules/astro/bin/astro.mjs', command], { env, stdio: 'inherit' })` 顺序执行 `check` 和 `build`。保留现有 `typecheck`（`astro check`）和 `lint`（`eslint .`）脚本。先按名单枚举真实输入文件。在严模式报告缺的配置键和文件名并退出。Astro 子进程通过 `SITE_AVAILABLE_ASSETS` 收到 JSON 文件名数组。两步成功后只复制数组中的文件到 `dist/site-assets/`。通用站默认 `.site-assets/`，相对配置以子仓根目录解析。Astro 继续负责清理输出目录。
- [x] `src/config/site.ts` 在 Astro 服务端模块读取 `process.env`，导出 `SITE`、`siteAsset(filename): string | undefined`。空名单返回 `undefined`。部署脚本把 `SITE_REQUIRE_CONFIG=1` 传给原有 `npm run build` 调用。
- [x] 验证通用构建通过，严模式空配置失败。配置构建用临时目录放名单内文件和一个名单外文件，验证名单外文件未进入产物。再构建通用站，确认旧产物的私有素材没有残留。

## 2. 页面、导航和联系

**文件** 修改 `src/pages/index.astro`、`src/layouts/BaseLayout.astro`、`src/components/Header.astro`、`src/components/Footer.astro`、`src/styles/global.css`。创建 `src/pages/services.astro`、`src/pages/about.astro`、`src/pages/contact.astro`、`src/components/ProductIllustration.astro` 和 `src/config/services.ts`。

- [x] 构建旧站并以 `test -f dist/contact/index.html` 验证独立联系页尚未生成。以 `test -f dist/services/index.html && test -f dist/about/index.html` 为其余页面验收。
- [x] 按设计表使用真实静态路由。`services.ts` 定义三项服务的 `id`、`title`、`summary`、`details`。首页服务卡链接 `/services/#${id}`，服务页用对应 `id` 定位。`BaseLayout` 通过 `Astro.url.pathname` 驱动导航，链接统一带尾斜杠。
- [x] 在首页实现响应式左右首屏及三级可见文案「平台名称」「公众号与小程序集中管理」「授权托管、小程序代码发布与微信消息转发」。管理台示意图使用 HTML/CSS，含授权账号、发布记录、回调事件的示意。桌面三列服务卡，手机单列。关于页展示非空运营主体，缺已配置原标时显示文字品牌。页脚复用当前工信部链接，品牌图缺失时使用已有 SVG favicon。
- [x] 联系页按 `SITE.email`、`SITE.wechat`、`SITE.qq` 各自渲染三项。QQ 号码后配图标，链接默认 `tencent://AddContact/?fromId=45&fromSubId=1&subcmd=all&uin=号码`。`/Android|iPhone|iPad|iPod/i.test(navigator.userAgent)` 或 `(/Macintosh/i.test(navigator.userAgent) && navigator.maxTouchPoints > 1)` 时，读取原链接参数并改为 `mqqapi://card/show_pslcard?src_type=internal&version=1&uin=号码&card_type=person&source=qrcode`。保留号码文字；若通用构建只配置了号码，使用可访问的 QQ 文本链接代替缺图标。样式保证鼠标、键盘和触屏可用。
- [x] 构建后验证三个新路由和 404，验证服务锚点及工信部链接。空配置的联系标题保留，三个空联系项省略；注入实例的 HTML 应含精确的邮件和 QQ 值。

## 3. 案例与发布前检查

**文件** 创建 `src/components/CustomerCases.astro`。修改 `src/pages/index.astro`、`src/components/Header.astro`、`src/components/Footer.astro`、`src/styles/global.css`、`README.md` 和 `CLAUDE.md`。

- [x] 使用携带案例图片的配置构建，先验证 `dist/index.html` 缺少 `id="cases"`，作为案例功能的失败检查。
- [x] 案例组件按 `siteAsset()` 返回值过滤缺图。案例A顺序为 `case-a-home.jpg`、`case-a-template.jpg`、`case-a-profile.jpg`，标签「首页、模板详情、我的」。案例B顺序为 `other-service-details.jpg`、`other-service-profile.jpg`、`other-service-statistics.jpg`、`other-service-chat.jpg`，标签「明细、我的、统计、记账」。每图链接同一原图并附可读名称。案例无图时隐藏对应卡片，全部无图隐藏区块和公共导航链接。
- [x] 两张卡在各端均上下排列。≥850px 时简介在左、图片在右；<850px 时简介在上、图片在下。图片约 112px，≤680px 时缩至约 72px。使用一条不换行的横向列表，缩窄时由列表自身负责滚动。保留全页宽度和键盘焦点样式。
- [x] 更新 `README.md` 的构建资料、生产校验、构建后本地预览命令。同步 `CLAUDE.md` 内公开站的路由和配置入口。保持公开站代码子仓与工作区历史独立。
- [x] 执行 `npm run typecheck`、`npm run lint`、`npm run build`。额外运行带完整资料的严模式构建。用本机浏览器在 1440px、768px、390px、320px 检查主页、案例、服务与联系。验证七张图、顺序、真实链接、窄屏滚动和无页面级横向溢出。桌面身份检查 `tencent:`，iPhone 与 Android 设备模拟检查 `mqqapi:`。检查 `git diff --check`、`git ls-files`、`git check-ignore`，用本地配置值扫描本任务待交付文件，确认品牌名、运营主体、邮箱、微信号、QQ 号和备案号仅存在于忽略的配置或构建输出。收尾提示 `/code-map-update`。
