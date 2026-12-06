# 微信工作台提交代码弹窗实施计划

截图中的入口位于微信工作台「版本与发布」。沿用已确认的 680 px 居中原型、常驻扩展配置、多行版本说明和固定页脚，采用工作台 Ant Design 主题及现有 `ActionModal`。

- [x] 在实际工作台版本页拦截 API 验证，先确认旧弹窗宽度为 520 px。覆盖工作空间可用模板、扩展配置、覆盖提示及上传接口。
- [x] 在 `src/pages/AccountTools.tsx` 改版提交表单。标题显示目标 AppID，模板摘要优先显示版本、ID 和类型，打开列表可查看说明。保留模板选择后的回填。使用 `form.validateFields()` 和 `Form.Item` 规则校验，失败按可视顺序调用 `focusFormError`。JSON 类型校验放入 `rules`。保留原 `POST /tenants/:tid/authorizers/:appid/commit` 参数和 `extAppid` 注入。
- [x] `src/pages/MPForms.tsx` 增加局部宽度、样式和页脚提示参数。只有提交代码传入 680 px、滚动主体及固定页脚配置。已有体验版时提示当前版本。待请求时禁用重复提交和关闭，失败保留草稿，成功刷新槽位和流水并把焦点还给入口。
- [x] 在 1120 和 1440 px 的工作台页面验证模板读取/空态、回填、校验和焦点、请求期间取消、风险提示、失败保留及成功刷新。Node 24.22.1 下的类型检查、Lint、29 个测试和构建通过。

Claude 联合评审要求明确 Ant Design 字段校验链路。提交按钮在模板列表加载失败或为空时禁用，可用模板载入后允许触发字段校验。

使用 `bash scripts/deploy.sh console` 部署工作台测试环境。Jenkins 检出工作台远端 `develop`，部署结果以实际提交 SHA 和 book K3s 滚动更新状态核对。
