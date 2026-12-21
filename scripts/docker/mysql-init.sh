#!/bin/bash
# mysql 官方镜像在**首次建库**时执行（/docker-entrypoint-initdb.d）。数据卷已有数据时不会再跑。
# 顺序：sqls/full/ 下版本号最大的完整脚本 → sqls/develop/develop.sql（上次归档后的增量）。
# 本文件可能被 entrypoint source 而不是执行，所以不用 set -u，避免影响 entrypoint 自己的变量。
set -eo pipefail

latest="$(ls /schema/full/v*.sql 2>/dev/null | sort -V | tail -n 1)"
if [ -z "$latest" ]; then
  echo "mysql-init: /schema/full 下没有完整脚本" >&2
  exit 1
fi
echo "mysql-init: 执行 $latest"
mysql --protocol=socket -uroot -p"$MYSQL_ROOT_PASSWORD" "$MYSQL_DATABASE" < "$latest"
echo "mysql-init: 执行 develop.sql"
mysql --protocol=socket -uroot -p"$MYSQL_ROOT_PASSWORD" "$MYSQL_DATABASE" < /schema/develop/develop.sql

# Compose 新库的官网入口。之后从管理端修改。
mysql --protocol=socket -uroot -p"$MYSQL_ROOT_PASSWORD" "$MYSQL_DATABASE" \
  -e "UPDATE system_config SET config_value='http://localhost:8082' WHERE config_key='user_auth_public_origins' AND config_value=''"
