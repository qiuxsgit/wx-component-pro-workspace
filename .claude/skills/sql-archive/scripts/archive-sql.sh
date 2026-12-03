#!/usr/bin/env bash
# sql-archive — 把开发期累积的 DDL 冻结成一份带版本号的归档脚本。
#
# Usage:
#   archive-sql.sh                       # DRY RUN：只做检查并打印计划，不改任何东西
#   archive-sql.sh --version X.Y.Z       # 覆盖本次归档版本号（首次归档时必填）
#   archive-sql.sh --execute             # 真的执行（改文件、提交、推送）
#   archive-sql.sh --repo-dir <path>     # 显式指定服务端仓库根（默认自动定位）
#   archive-sql.sh --no-push             # 只提交不推送
#
# 约定（见 SKILL.md）：
#   - 本脚本只负责 SQL 归档。正式发版由 scripts/server-release.sh 带版本调用。
#   - 单独归档时从 sqls/release/ 下已有的 v<X.Y.Z>.sql 文件名推导。
#     patch 升到严格大于当前值的下一个 10 的倍数：
#     0.0.10 -> 0.0.20、0.0.23 -> 0.0.30。预留 X1..X9 给热修时的临时归档。
#   - 开发期 DDL 唯一累积文件：sqls/develop/develop.sql。归档后它被重置为占位，
#     继续承载下一轮。同时生成 sqls/full/v<版本>.sql = 上一版完整脚本 + 本版增量。
set -euo pipefail

REPO=""
EXECUTE=0
NO_PUSH=0
OVERRIDE_VER=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo-dir)   REPO="${2:-}"; shift 2;;
    --version)    OVERRIDE_VER="${2:-}"; shift 2;;
    --execute)    EXECUTE=1; shift;;
    --no-push)    NO_PUSH=1; shift;;
    *) echo "unknown arg: $1" >&2; exit 2;;
  esac
done

# 未显式指定则自动定位服务端子模块：
#   在父工作区里跑 → <toplevel>/wx-component-pro-server
#   已经在子模块里跑 → 当前 toplevel
WORKSPACE=""
if [ -z "$REPO" ]; then
  TOP=$(git rev-parse --show-toplevel 2>/dev/null || true)
  [ -n "$TOP" ] || { echo "ERROR: not inside a git repo; pass --repo-dir <path>" >&2; exit 2; }
  if [ -e "$TOP/wx-component-pro-server/.git" ]; then
    REPO="$TOP/wx-component-pro-server"
    WORKSPACE="$TOP"
  else
    REPO="$TOP"
  fi
fi
git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || { echo "ERROR: $REPO is not a git repo" >&2; exit 2; }

# 显式传 --repo-dir 时也尽量找出父工作区，好同步子模块指针。
if [ -z "$WORKSPACE" ]; then
  CAND=$(cd "$REPO/.." && git rev-parse --show-toplevel 2>/dev/null || true)
  if [ -n "$CAND" ] && [ -e "$CAND/$(basename "$REPO")/.git" ]; then
    WORKSPACE="$CAND"
  fi
fi

REPO_NAME=$(basename "$REPO")
DEV_SQL="sqls/develop/develop.sql"

# --- 解析本次归档版本号 ------------------------------------------------------
# 已有归档决定 full 脚本的基线，发布命令通过 --version 指定本次版本。
LAST_VER=""
if [ -d "$REPO/sqls/release" ]; then
  LAST_VER=$(ls -1 "$REPO/sqls/release" 2>/dev/null \
    | grep -oE '^v[0-9]+\.[0-9]+\.[0-9]+\.sql$' \
    | sed -e 's/^v//' -e 's/\.sql$//' \
    | sort -t. -k1,1n -k2,2n -k3,3n \
    | tail -1 || true)
fi

if [ -n "$OVERRIDE_VER" ]; then
  if ! printf '%s' "$OVERRIDE_VER" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "ERROR: --version 须为 X.Y.Z（收到: ${OVERRIDE_VER}）" >&2
    exit 2
  fi
  VER="$OVERRIDE_VER"
elif [ -n "$LAST_VER" ]; then
  IFS=. read -r MA MI PA <<<"$LAST_VER"
  NEXT_PA=$(( (PA / 10 + 1) * 10 ))
  VER="$MA.$MI.$NEXT_PA"
else
  echo "ERROR: sqls/release/ 下没有任何 v<X.Y.Z>.sql，且未传 --version。" >&2
  echo "       首次归档请加 --version X.Y.Z（如 --version 0.0.10）" >&2
  exit 1
fi

REL_SQL="sqls/release/v$VER.sql"
FULL_SQL="sqls/full/v$VER.sql"
PREV_FULL=""
if [ -n "$LAST_VER" ]; then PREV_FULL="sqls/full/v$LAST_VER.sql"; fi

# --- 前置检查 ---------------------------------------------------------------
BRANCH=$(git -C "$REPO" rev-parse --abbrev-ref HEAD)
errs=()
# 固定 master：本仓库自 2026-08-16 起就是单分支，develop 已停滞。
[ "$BRANCH" = "master" ] || errs+=("不在 master 分支（当前: '$BRANCH'）")
[ -f "$REPO/$DEV_SQL" ] || errs+=("找不到开发期脚本: $DEV_SQL")
[ ! -f "$REPO/$REL_SQL" ] || errs+=("目标已存在: $REL_SQL")
[ ! -f "$REPO/$FULL_SQL" ] || errs+=("目标已存在: $FULL_SQL")
if [ -n "$PREV_FULL" ] && [ ! -f "$REPO/$PREV_FULL" ]; then
  errs+=("找不到上一版完整脚本: ${PREV_FULL}（完整版是逐版拼接的，缺一版就接不上）")
fi

# 工作区必须干净 —— 但只看 sqls/，别的目录有并行改动不关本脚本的事。
# （CLAUDE.md「并行改动隔离」：本脚本只 add sqls/，绝不 add -A。）
DIRTY_SQL=$(git -C "$REPO" status --porcelain -- sqls | head -20 || true)
[ -z "$DIRTY_SQL" ] || errs+=("sqls/ 下有未提交改动，先提交或 stash：
$(printf '%s' "$DIRTY_SQL" | sed 's/^/      /')")

# 跳过空语句和普通注释，即使块注释与第一条 SQL 写在同一行。
HAS_DDL=0
if [ -f "$REPO/$DEV_SQL" ] && awk '
  {
    while (1) {
      if (block) {
        end = index($0, "*/")
        if (!end) break
        $0 = substr($0, end + 2)
        block = 0
      }
      sub(/^[[:space:];]+/, "")
      if ($0 == "" || $0 ~ /^(--([[:space:]]|$)|#)/) break
      if ($0 !~ /^\/\*/ || $0 ~ /^\/\*[!+]/) { found = 1; exit }
      $0 = substr($0, 3)
      block = 1
    }
  }
  END { exit !(found || block) }
' "$REPO/$DEV_SQL"; then
  HAS_DDL=1
fi

# 表级语句条数，只用于计划展示与提交信息，数不准也不影响正确性。
STMT_COUNT=0
if [ "$HAS_DDL" -eq 1 ]; then
  STMT_COUNT=$(grep -ciE '^[[:space:]]*(CREATE|ALTER|DROP|RENAME|TRUNCATE)[[:space:]]+TABLE' "$REPO/$DEV_SQL" || true)
fi

echo "=== SQL 归档计划: $REPO_NAME ==="
echo "仓库目录    : $REPO"
echo "分支        : $BRANCH"
if [ -n "$LAST_VER" ]; then
  echo "上次归档    : v$LAST_VER  (sqls/release/v$LAST_VER.sql)"
else
  echo "上次归档    : (无 —— 首次归档)"
fi
echo "本次版本    : $VER"
if [ "$HAS_DDL" -eq 1 ]; then
  echo "冻结        : $DEV_SQL  ->  $REL_SQL"
  echo "              （含 $STMT_COUNT 条表级语句；随后 develop.sql 重置为占位）"
else
  echo "冻结        : (无 —— develop.sql 里没有待归档的 DDL)"
fi
if [ "$HAS_DDL" -eq 1 ]; then
  FULL_BASE="$PREV_FULL"
  [ -n "$FULL_BASE" ] || FULL_BASE="首个基线"
  echo "完整版      : $FULL_SQL  （= $FULL_BASE + ${REL_SQL}）"
fi
if [ -n "$WORKSPACE" ]; then
  echo "父仓指针    : $WORKSPACE  (git add $REPO_NAME 后提交)"
else
  echo "父仓指针    : (未找到父工作区，跳过)"
fi
if [ "$NO_PUSH" -eq 1 ]; then
  echo "推送        : (--no-push，只提交)"
else
  echo "推送        : origin master（子模块），随后父仓 origin"
fi

if [ "${#errs[@]}" -gt 0 ]; then
  echo ""
  echo "BLOCKED —— 先解决这些:"
  for e in "${errs[@]}"; do echo "  - $e"; done
  exit 1
fi

# 没有 DDL 就真的没事可做 —— 本脚本不碰代码，也不打 tag。
if [ "$HAS_DDL" -eq 0 ]; then
  echo ""
  echo "无事可做：develop.sql 里没有待归档的 DDL。"
  exit 0
fi

if [ "$EXECUTE" -ne 1 ]; then
  echo ""
  echo "(dry run —— 确认无误后加 --execute 执行)"
  exit 0
fi

# 归档后写回 develop.sql 的占位内容（保留文件与约定头，清掉 DDL）
read -r -d '' DEV_PLACEHOLDER <<SQL || true
-- develop.sql — wx-component-pro 开发期累积 DDL 脚本
-- 数据库：MySQL 8.0 · 引擎：InnoDB · 字符集：utf8mb4_unicode_ci
-- 约定：所有表主键 BIGINT NOT NULL（有符号，禁止 UNSIGNED；无 AUTO_INCREMENT），由 Redis idgen 在 INSERT 前取号。
-- 约定：负数 id 区间预留给系统预置/特殊语义记录，idgen 只发正数。
-- 约定：禁止使用外键约束，参照完整性与级联删除一律由应用层保证（仅建索引）。
-- 说明：本文件只放**上次归档之后**新增的 DDL，对存量库整份跑即可。
--       攒够一轮后用 /sql-archive 冻结成 release/v<version>.sql，本文件重置为本占位。
-- 上次归档：v${VER}（已固化为 release/v${VER}.sql）。
SQL

echo ""
echo ">> [1/4] 冻结 $DEV_SQL -> ${REL_SQL}，生成 ${FULL_SQL}，并把 develop.sql 重置为占位"
mkdir -p "$REPO/sqls/release"
cp "$REPO/$DEV_SQL" "$REPO/$REL_SQL"

mkdir -p "$REPO/sqls/full"
{
  echo "-- full/v$VER.sql — wx-component-pro 服务端 v$VER 完整 schema（新装用；存量库升级用 release/ 下的增量）"
  if [ -n "$PREV_FULL" ]; then
    echo "-- 生成方式：full/v$LAST_VER.sql + release/v$VER.sql，由 /sql-archive 拼接。"
  else
    echo "-- 生成方式：首个基线，等同 release/v$VER.sql。"
  fi
  echo "-- [重要] 本文件由归档脚本生成，永不手改。"
  echo "--"
  if [ -n "$PREV_FULL" ]; then
    # 去掉上一版的 4 行生成头（到第一行单独的 "--" 为止），只留正文
    sed '1,/^--$/d' "$REPO/$PREV_FULL"
    echo ""
    echo "-- ===== v$VER 增量（release/v$VER.sql）====="
  fi
  cat "$REPO/$REL_SQL"
} > "$REPO/$FULL_SQL"

printf '%s\n' "$DEV_PLACEHOLDER" > "$REPO/$DEV_SQL"

echo ">> [2/4] 提交（只 add sqls/）"
git -C "$REPO" add "$REL_SQL" "$FULL_SQL" "$DEV_SQL"
git -C "$REPO" commit -m "chore(sqls): 冻结 develop.sql 为 release/v$VER.sql

$STMT_COUNT 条表级语句固化为已发布脚本，develop.sql 重置为占位承载下一轮。同时生成完整版 full/v$VER.sql。" --only -- "$REL_SQL" "$FULL_SQL" "$DEV_SQL"

if [ "$NO_PUSH" -eq 1 ]; then
  echo ">> [3/4] 跳过推送（--no-push）"
  echo ">> [4/4] 跳过父仓指针（子模块未推，指针推了会指向远端不存在的 commit）"
else
  echo ">> [3/4] 推送子模块 origin master"
  git -C "$REPO" push origin master

  if [ -n "$WORKSPACE" ]; then
    echo ">> [4/4] 同步父仓子模块指针并推送"
    git -C "$WORKSPACE" add "$REPO_NAME"
    git -C "$WORKSPACE" commit -m "chore: bump $REPO_NAME 指针至 SQL 归档 v$VER"
    git -C "$WORKSPACE" push
  else
    echo ">> [4/4] 未找到父工作区，跳过指针同步"
  fi
fi

echo ""
echo "DONE: 已归档 v${VER} -> ${REL_SQL}"
echo "完整版：${FULL_SQL}（新装用）"
echo "该文件是**已冻结**脚本，之后不要再改；新的 DDL 一律追加到 ${DEV_SQL}。"
echo "提醒：归档不等于已上线。确认目标库是否已执行过其中的语句。"
