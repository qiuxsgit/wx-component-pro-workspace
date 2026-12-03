# 服务端按 tag 发布实施计划

> 在当前分支和工作树顺序执行。各任务先验证失败路径，再验证实现。

**目标** 每次正式发布选定注解 tag，部署前由本版 `admin-cli` 自动执行对应的增量 SQL。

**设计** [服务端按 tag 发布与自动执行 SQL](../specs/2026-12-03-server-tag-release-design.md)

## 约束

Git 写入由工作区发版命令负责。Jenkins 内嵌脚本、真实部署参数和凭据留在 Jenkins。生产升级只取 `sqls/release/vX.Y.Z.sql`。安装继续使用 `sqls/full/`。

## 1. SQL 执行工具

- [x] 在 `cmd/admin-cli/execute_sql_test.go` 先加入命令输入、引号和注释、重复列与索引、执行失败停止及 MySQL 锁测试。
- [x] 在 `cmd/admin-cli/main.go` 提前分派 `execute-sql --file PATH`。将支付网关的 SQL 切分和重跑规则落到 `internal/sqlscript`，复用 `internal/config` 的数据库配置和 `internal/database.Open`。用同一 MySQL 连接持锁并逐条执行。
- [x] 通过 Go 测试、隔离 MySQL 重跑和失败测试。核对当前开发增量中的建表、种子数据和 ALTER 能否安全重跑。

## 2. 发版命令与部署入口

- [x] 写临时 Git 仓库和模拟 SSH 用例，覆盖首次发布、无 SQL、有 SQL、重复版本以及 SQL 失败后无部署调用。
- [x] 新建父仓 `scripts/server-release.sh`，生成发版计划，调用现有 SQL 归档脚本，创建并推送注解 tag，再同步父仓指针。
- [x] 在 `scripts/deploy.sh` 校验 `wxc_tag`，构建完成后从 tag 选出对应增量，调用 `scripts/deploy-lib.sh` 中的 SQL 发布步骤。只在首台机使用临时文件执行，`ONLY_ADMIN` 和无 SQL 时跳过。
- [x] 验证脚本与文档，更新仓库原有的发版约定。

## 3. Jenkins

- [x] 用 API 备份现有 Job。给内嵌脚本和 Job 参数增加 `RELEASE_TAG`，校验并用原凭据检出准确的注解 tag，保留 AEC 配置拉取和 `ONLY_ADMIN`。
- [x] 通过 Jenkins 声明式语法校验，再更新并读回核对 Job。验证 Job 可选版且脚本只读 Git。生产构建随正式发布触发。
