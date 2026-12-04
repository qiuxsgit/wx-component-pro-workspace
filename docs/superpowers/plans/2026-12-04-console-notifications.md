# 微信工作台通知中心实施计划

**目标** 实现已确认的通知中心、顶栏账号布局、页面标题精简和内部 ID 隐藏，并与现有品牌接入一起发布。

**设计** [微信工作台通知中心与顶栏设计](../specs/2026-12-04-console-notifications-design.md)

- [x] 调整 `src/ui.tsx`、`src/workspace.tsx`、`src/pages/Spaces.tsx` 和 `src/styles.css`。共用两行账号身份和通知按钮，用 Ant Design 图标替换文本箭头。通知中心复用账号级邀请列表与处理接口，工作空间内和选空间后的路由共用内容。完成后核对铃铛跳转、菜单内容、键盘焦点、在空间 A 接受空间 B 的邀请、拒绝、旧入口与无昵称布局。
- [x] 调整 `src/pages/Accounts.tsx`、`Team.tsx`、`Records.tsx`、`Profile.tsx` 和 `WorkspaceSettings.tsx`。移除重复大标题，移动主操作，保留必要的小标题。隐藏工作空间内部 ID，核对可复制标识和其他字段。
- [x] 同步 `docs/code-map/console.md`。在 Node 24 运行 `npm run typecheck`、`npm run lint`、`npm test` 和 `npm run build`，用 Chrome 工作台页面对照确认稿，并验证原有品牌配置请求。

Claude 联合评审确认两处通知布局、旧入口以及跨空间接受邀请的处理方式。实现复审提出的导入和构建检查均已通过，品牌接口代理随测试环境发布核验。

发布时提交并推送工作台 `develop`，同步并推送父仓指针及本文档。核对四个组件的远端 `develop`，运行 `bash scripts/deploy.sh all` 并等待 book K3s 测试环境部署结束。核对 Jenkins 检出版本和部署后的工作台品牌接口。
