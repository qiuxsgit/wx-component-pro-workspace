#!/usr/bin/env bash
set +x
set -euo pipefail

case "${1:-}" in
  -h|--help)
    printf '用法：%s {server|admin|public|console|all}\n' "$0"
    exit 0
    ;;
  server|admin|public|console|all)
    if [[ $# -eq 1 ]]; then
      exec zsh -fc '
        unsetopt xtrace verbose
        source "$HOME/.zshenv" >/dev/null || exit
        unsetopt xtrace verbose
        export JENKINS_URL JENKINS_USER JENKINS_TOKEN
        export JENKINS_JOB_SERVER JENKINS_JOB_ADMIN JENKINS_JOB_PUBLIC JENKINS_JOB_CONSOLE
        exec python3 - "$@"
      ' deploy "$@" <<'PY'
import base64
import json
import os
import re
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.parse import quote, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


parts = ("server", "admin", "public", "console")
selected = parts if sys.argv[1] == "all" else (sys.argv[1],)
keys = {part: f"JENKINS_JOB_{part.upper()}" for part in selected}
required = ("JENKINS_URL", "JENKINS_USER", "JENKINS_TOKEN", *keys.values())
missing = [key for key in required if not os.environ.get(key)]
if missing:
    sys.exit("请在 ~/.zshenv 配置 " + "、".join(missing))

base = os.environ["JENKINS_URL"].rstrip("/")
url = urlsplit(base)
if url.scheme not in ("https", "http") or not url.hostname or url.username or url.password:
    sys.exit("JENKINS_URL 须为有效的 Jenkins 地址")
credential = os.environ["JENKINS_USER"] + ":" + os.environ["JENKINS_TOKEN"]
auth = "Basic " + base64.b64encode(credential.encode()).decode()
opener = build_opener(NoRedirect())


def request(path, data=None):
    headers = {"Authorization": auth}
    if data is not None:
        headers["Content-Type"] = "application/x-www-form-urlencoded"
    return opener.open(Request(base + path, data=data, headers=headers), timeout=15)


def read(path):
    with request(path) as response:
        return json.load(response)


def job_path(name):
    return "".join("/job/" + quote(segment, safe="") for segment in name.split("/"))


def start(path):
    with request(path + "/build?delay=0sec", b"") as response:
        location = response.headers.get("Location", "")
    item = re.search(r"/queue/item/(\d+)/?$", urlsplit(location).path)
    if item is None:
        raise ValueError("Jenkins 未返回构建队列编号")
    return int(item[1])


def build_number(path, queue_id):
    try:
        item = read(f"/queue/item/{queue_id}/api/json?tree=cancelled,executable%5Bnumber%5D")
    except HTTPError as error:
        if error.code != 404:
            raise
        runs = read(path + "/api/json?tree=builds%5Bnumber,queueId%5D%7B0,20%7D")
        for build in runs.get("builds", []):
            if build.get("queueId") == queue_id:
                return build["number"]
        raise ValueError(f"找不到队列 {queue_id} 对应的构建") from None
    if item.get("cancelled"):
        raise ValueError(f"队列 {queue_id} 已取消")
    return item.get("executable", {}).get("number")


pending = {}
failed = False
for part in selected:
    job = os.environ[keys[part]]
    path = job_path(job)
    try:
        queue_id = start(path)
        print(f"{job} 已入队 #{queue_id}", flush=True)
        pending[part] = [job, path, queue_id, None]
    except (URLError, TimeoutError, ValueError) as error:
        print(f"{job} 启动失败：{error}", file=sys.stderr, flush=True)
        failed = True

while pending:
    for part, entry in list(pending.items()):
        job, path, queue_id, number = entry
        try:
            if number is None:
                number = build_number(path, queue_id)
                if number is None:
                    continue
                entry[3] = number
                print(f"{job} 开始构建 #{number}", flush=True)
            result = read(f"{path}/{number}/api/json?tree=building,result")
            if result.get("building") or not result.get("result"):
                continue
            print(f"{job} #{number} {result['result']}  {base}{path}/{number}/", flush=True)
            failed |= result["result"] != "SUCCESS"
        except (URLError, TimeoutError, ValueError) as error:
            print(f"{job} 查询失败：{error}", file=sys.stderr, flush=True)
            failed = True
        del pending[part]
    if pending:
        time.sleep(5)
sys.exit(int(failed))
PY
    fi
    ;;
esac
printf '用法：%s {server|admin|public|console|all}\n' "$0" >&2
exit 2
