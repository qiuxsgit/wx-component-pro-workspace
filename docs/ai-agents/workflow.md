# Agent 配置同步工作流

开发期验收命令需要同时启用两个构建标签：

```bash
go test -tags 'acceptance integration' ./internal/oaedit -run 'TestDocumentBaseline'
```

测试需要 `WXC_TEST_DSN`，其 DSN 必须包含数据库名，连接用户必须有创建和删除数据库的权限（`CREATE DATABASE`、`DROP DATABASE`）。测试会创建随机命名的 disposable schema，执行真实 Agent migration，最后删除该 schema；不要把 `WXC_TEST_DSN` 指向生产库。

开发期按资源同步 Agent 配置：

1. 编辑对应的 Markdown 提示词或 Agent YAML 文件。
2. 检查差异，只提交本次修改涉及的具体文档。
3. 从目标环境读取当前资源版本和 Agent 配置。
4. 按一个资源一次调用 MCP 写入工具，使用读取到的 `expected_version`；不要提交整组快照。
5. 读取 MCP 返回结果，确认名称、类型、正文或组装关系已保存。
6. 再次读取目标环境，核对最终正文和引用关系。

Markdown 是开发期基线，YAML 保存名称组装关系；服务端运行时读取数据库。生产环境可以直接通过 MCP 更新运行配置，不要求 Git 提交，也不把 Git 来源写入服务端配置或调用记录。
