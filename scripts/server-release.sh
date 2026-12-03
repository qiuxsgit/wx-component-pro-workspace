#!/usr/bin/env bash
# Run without --execute to inspect the release plan.
set -euo pipefail

workspace=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
server_name=wx-component-pro-server
server="$workspace/$server_name"
archive="$workspace/.claude/skills/sql-archive/scripts/archive-sql.sh"
version_re='(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
version=''
execute=0

fail() { printf '%s\n' "$*" >&2; exit 1; }
latest_version() { sort -t. -k1,1n -k2,2n -k3,3n | tail -1; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) [[ $# -ge 2 && "$2" =~ ^$version_re$ ]] || fail '--version 必须是 X.Y.Z'; version="$2"; shift 2 ;;
    --execute) execute=1; shift ;;
    *) fail 'usage: bash scripts/server-release.sh [--version X.Y.Z] [--execute]' ;;
  esac
done

[[ "$(git -C "$server" branch --show-current)" == master ]] || fail '服务端必须在 master 分支'
[[ "$(git -C "$workspace" branch --show-current)" == master ]] || fail '父仓必须在 master 分支'
[[ -z "$(git -C "$server" status --porcelain --untracked-files=no)" ]] || fail '请先提交服务端已跟踪文件的改动'
git -C "$workspace" diff --cached --quiet -- "$server_name" || fail '父仓已有暂存的服务端指针，请先处理'
git -C "$server" cat-file -e 'HEAD:cmd/admin-cli/execute_sql.go' || fail '当前提交尚未包含自动 SQL 执行入口'

remote_refs=$(git -C "$server" ls-remote --refs origin refs/heads/master 'refs/tags/v*')
remote_master=$(awk '$2 == "refs/heads/master" {print $1}' <<<"$remote_refs")
[[ -n "$remote_master" ]] && git -C "$server" merge-base --is-ancestor "$remote_master" HEAD || fail '本地 master 落后于远端，请先同步'

tag_re="^v${version_re}-[0-9]{8}$"
remote_tags=$(sed -n 's/^[^[:space:]]*[[:space:]]refs\/tags\///p' <<<"$remote_refs" | grep -E "$tag_re" || true)
local_tags=$(git -C "$server" tag --list | grep -E "$tag_re" || true)
pending_tag=$(LC_ALL=C comm -23 <(LC_ALL=C sort <<<"$local_tags") <(LC_ALL=C sort <<<"$remote_tags"))
if [[ -n "$pending_tag" ]]; then
  tag="$pending_tag"
  [[ "$tag" =~ $tag_re ]] || fail '有多个本地发布 tag 未推送，请先核对'
  [[ -z "$version" || "${tag%-*}" == "v$version" ]] || fail "请先完成已生成的 $tag"
  ref="refs/tags/$tag"
  [[ "$(git -C "$server" cat-file -t "$ref")" == tag ]] || fail "待推送的 $tag 必须是注解 tag"
  [[ "$(git -C "$server" rev-parse "${ref}^{commit}")" == "$(git -C "$server" rev-parse HEAD)" ]] || fail "待推送的 $tag 没有指向当前 HEAD"
  printf '继续推送已生成的发布 tag %s\n' "$tag"
else
  last_version=$(sed -n 's/^v\(.*\)-[0-9][0-9]*$/\1/p' <<<"$remote_tags" | latest_version)
  if [[ -z "$version" ]]; then
    [[ -n "$last_version" ]] || fail '首次发布必须传 --version X.Y.Z'
    IFS=. read -r major minor patch <<<"$last_version"
    version="$major.$minor.$(( (patch / 10 + 1) * 10 ))"
  fi
  if [[ -n "$last_version" && ( "$version" == "$last_version" || "$(printf '%s\n' "$last_version" "$version" | latest_version)" != "$version" ) ]]; then
    fail "版本必须大于上次正式发布 v$last_version"
  fi
  tag="v$version-$(TZ=Asia/Shanghai date +%Y%m%d)"

  last_archive=$(git -C "$server" ls-tree --name-only HEAD:sqls/release 2>/dev/null \
    | sed -nE 's/^v([0-9]+\.[0-9]+\.[0-9]+)\.sql$/\1/p' | latest_version || true)
  if [[ -n "$last_archive" ]]; then
    [[ "$version" != "$last_archive" && "$(printf '%s\n' "$last_archive" "$version" | latest_version)" == "$version" ]] || fail "版本必须大于历史归档 v$last_archive"
    if [[ -n "$last_version" && "$(printf '%s\n' "$last_archive" "$last_version" | latest_version)" != "$last_version" ]]; then
      fail "存在未随发布 tag 部署的归档 v${last_archive}，请先核对并处理该增量"
    fi
  fi

  printf '发布 tag  : %s\n' "$tag"
  archive_args=(--repo-dir "$server" --version "$version" --no-push)
  if [[ "$execute" == 1 ]]; then
    bash "$archive" "${archive_args[@]}" --execute
    git -C "$server" tag -a "$tag" -m "Release $tag"
  else
    bash "$archive" "${archive_args[@]}"
  fi
fi

if [[ "$execute" != 1 ]]; then
  printf '\n确认计划后加 --execute 推送服务端 origin/master 与该 tag，并同步父仓指针。\n'
  exit 0
fi

if ! git -C "$server" push --atomic origin master "refs/tags/$tag"; then
  fail "推送失败，本地已保留 ${tag}。解决原因后重新运行本命令将继续推送该 tag。"
fi
printf 'Jenkins RELEASE_TAG=%s\n' "$tag"

if [[ "$(git -C "$workspace" rev-parse "HEAD:$server_name")" != "$(git -C "$server" rev-parse HEAD)" ]]; then
  git -C "$workspace" add -- "$server_name"
  git -C "$workspace" commit --only -m "chore: bump $server_name 指针至 $tag" -- "$server_name"
fi
git -C "$workspace" push origin master
