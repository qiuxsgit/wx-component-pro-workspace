# 开源发布准备 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让工作区与三个子仓库可以作为开源项目公开：完整的使用文档与社区文件、容器化体验环境、每版完整 SQL，并从当前文件与全部 git 历史中去掉个人与生产环境信息。

**Architecture:** 先把 Jenkins job 切成内联流水线（不再依赖仓库里的 Jenkinsfile），再在各仓库用普通提交完成脱敏、文档、容器文件，使四个 HEAD 都干净；最后用 `git filter-repo` 以同一份替换表清洗全部历史，验证零命中且 HEAD 树不变后强推。

**Tech Stack:** git-filter-repo · Docker / Compose · nginx:alpine · Jenkins REST API · Bash · Python 3（仅一次性工具脚本，放仓库外）

**Spec:** `docs/superpowers/specs/2026-12-02-open-source-release-design.md`

## Global Constraints

- 本计划与 spec 一样**不出现任何真实值**：具体敏感字符串只在仓库外的 `$B/replacements.txt` 与 `$B/sensitive-patterns.txt`。写任何入库文件（含本计划的补充）时都不要写进真实域名、主机名、内网 IP、配置中心名、其他项目名、本机路径。
- `$WS` = `~/codes/wx-component-pro-workspace`；`$B` = `~/codes/wx-component-pro-backup-2026-12-02`（已存在，含两份清单）。
- 托管：Gitee 主仓 `https://gitee.com/qiuxsgit/<repo>.git`；Go module 路径 `gitee.com/qiuxsgit/wx-component-pro-server` 不变。
- 提交作者信息不改；安全报告邮箱为 `qiuxs@qiuxs.com`（这是公开信息，不在敏感清单里）。
- 默认库名改为 `wxcp`；Redis key 前缀 `wxcp:`、Cookie 名不变。
- 语言：中文为主；每个仓库只额外加一份 `README.en.md`。
- 并行改动隔离：admin 与 public 工作树里有不属于本任务的未跟踪 `.agents/`，**不要** add、不要删。一律按文件 `git add`，禁止 `git add -A` / `git add .`。
- 推送：Task 1–11 只提交不推送（父仓指针同样只提交不推送）。只有 Task 13 在用户确认后推送。
- 各仓质量门控：server `gofmt -l .`（无输出）+ `go vet ./...` + `golangci-lint run`（另跑 `go test ./...`）；admin `npm run typecheck && npm run lint && npm run test && npm run build`；public `npm run typecheck && npm run lint && npm run build`。
- 删除任何文件前先确认它属于本任务的目标（Jenkinsfile ×3、父仓对 `.mcp.json` 的跟踪）。

## 文件结构

| 位置 | 新增 / 修改 |
|------|------------|
| `$B/`（仓库外） | 镜像备份、`apply-replacements.py`、`jenkins-inline.py`、`jenkins/*.groovy`、job 的 `config.xml` 备份、filter-repo 的 commit-map |
| 工作区根 | 新增 `README.md` `README.en.md` `CONTRIBUTING.md` `SECURITY.md` `CODE_OF_CONDUCT.md` `docker-compose.yml` `.env.example` `scripts/docker/mysql-init.sh` `.github/` `.gitee/ISSUE_TEMPLATE/`；`docs/` 新增 `deployment.md` `wechat-platform-setup.md` `integration.md`；修改 `CLAUDE.md` `.gitignore` 与所有含敏感词的文档 |
| server | 新增 `README.md` `README.en.md` `CONTRIBUTING.md` `Dockerfile` `.dockerignore` `sqls/full/v0.0.10.sql` `.github/` `.gitee/ISSUE_TEMPLATE/`；修改 `scripts/server.sh` `scripts/deploy*.sh` `.env.example` `internal/config/*` `.claude/rules/coding/{config,database}.md` `CLAUDE.md`；删除 `Jenkinsfile` |
| admin | 新增 `README.en.md` `CONTRIBUTING.md` `Dockerfile` `.dockerignore` `docker/nginx.conf.template` `.github/` `.gitee/ISSUE_TEMPLATE/`；改写 `README.md`；修改 `CLAUDE.md` `scripts/deploy.sh`；删除 `Jenkinsfile` |
| public | 同 admin，nginx 配置为 `docker/nginx.conf`（无模板变量） |
| 工作区 `.claude/skills/sql-archive/` | `archive-sql.sh` 生成完整版；`SKILL.md` 同步 |

- 遵守父仓 CLAUDE.md 的 P0：**不新建分支、不建 worktree**。所有改动在 `$WS` 当前工作树的 master 上做；历史重写用裸仓库（`git clone --bare`，无工作树、不建分支）。subagent 执行时同样不得开 worktree。

---

### Task 1: 备份与仓库外工具脚本

**Files:**
- Create: `$B/mirrors/<repo>.git`（×4）、`$B/apply-replacements.py`、`$B/mcp.json.bak`

**Interfaces:**
- Produces: `python3 $B/apply-replacements.py <replacements.txt> <repo-dir>` —— 把替换表套到该仓库 HEAD 的已跟踪文本文件上，打印改动的文件列表；规则语义与 `git filter-repo --replace-text` 一致（`literal==>repl`、`regex:<py-re>==>repl`）。

- [ ] **Step 1: 镜像备份四个仓库**

```bash
B=~/codes/wx-component-pro-backup-2026-12-02; WS=~/codes/wx-component-pro-workspace
mkdir -p $B/mirrors
git clone --mirror $WS $B/mirrors/wx-component-pro-workspace.git
for r in public server admin; do git clone --mirror $WS/wx-component-pro-$r $B/mirrors/wx-component-pro-$r.git; done
cp $WS/.mcp.json $B/mcp.json.bak
for m in $B/mirrors/*.git; do echo "$m $(git -C $m rev-parse master)"; done
```

Expected: 四行，每行一个 40 位 SHA，与 `git -C <repo> rev-parse master` 一致。

- [ ] **Step 2: 写 `$B/apply-replacements.py`**

```python
#!/usr/bin/env python3
"""把 replacements.txt（git filter-repo --replace-text 格式）套到仓库 HEAD 的已跟踪文本文件上。

用法：apply-replacements.py <replacements.txt> <repo-dir>
只改工作树文件，不 add、不提交。跳过二进制、非 UTF-8、符号链接与子模块目录。
"""
import pathlib
import re
import subprocess
import sys

rules_path, repo = sys.argv[1], pathlib.Path(sys.argv[2])
rules = []
for raw in open(rules_path, encoding="utf-8"):
    line = raw.rstrip("\n")
    if not line or line.startswith("#"):
        continue
    pat, _, rep = line.partition("==>")
    if pat.startswith("regex:"):
        rules.append((re.compile(pat[len("regex:"):]), rep))
    else:
        rules.append((re.compile(re.escape(pat)), rep.replace("\\", "\\\\")))

out = subprocess.run(["git", "-C", str(repo), "ls-files", "-z"], capture_output=True, check=True).stdout
changed = []
for name in filter(None, out.split(b"\0")):
    p = repo / name.decode()
    if p.is_symlink() or not p.is_file():
        continue
    data = p.read_bytes()
    if b"\0" in data:
        continue
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        continue
    new = text
    for rx, rep in rules:
        new = rx.sub(rep, new)
    if new != text:
        p.write_text(new, encoding="utf-8")
        changed.append(name.decode())
print("\n".join(changed) if changed else "(无改动)")
```

- [ ] **Step 3: 冒烟测试脚本**

```bash
T=$(mktemp -d); git -C $T init -q
printf 'foo.old==>foo.new\nregex:\\bbar[0-9]\\b==>baz\n' > $T/rules.txt
printf 'a foo.old b\nbar1 bar12\n' > $T/f.txt; git -C $T add f.txt
python3 $B/apply-replacements.py $T/rules.txt $T; cat $T/f.txt; rm -rf $T
```

Expected: 打印 `f.txt`；内容为 `a foo.new b` 与 `baz bar12`（`.` 按字面匹配，正则有词边界）。

无提交（全部在仓库外）。

### Task 2: Jenkins job 改为内联 Pipeline script

必须在任何仓库删除 Jenkinsfile 之前完成。**不触发构建**（构建即发布生产）。

**Files:**
- Create: `$B/jenkins/wx-component-pro-{server,admin,public}.groovy`、`$B/jenkins/<job>.config.xml`（原配置备份）、`$B/jenkins-inline.py`

**Interfaces:**
- Consumes: 环境变量 `JENKINS_URL` / `JENKINS_USER` / `JENKINS_TOKEN`（已在本机 shell 中）
- Produces: `python3 $B/jenkins-inline.py <job> <groovy>` —— 首次运行备份原 `config.xml`，从备份里取仓库 URL 与 credentialsId 填进脚本的 `__REPO_URL__` / `__CREDENTIALS_ID__`，把 `<definition>` 换成 `CpsFlowDefinition`（sandbox=true）并提交。可重复运行。

- [ ] **Step 1: 由 Jenkinsfile 生成三份 groovy**

现在的 job 是「Pipeline script from SCM」，Jenkins 会自动 checkout；改成内联后没有隐式 checkout，所以要加一个「检出」阶段。server 的流水线把配置版本号交给 `deploy.sh` 的那行变量名在开源版里改成了 `wxc_config_version`，过渡期两个名字都设。

```bash
python3 - <<'PY'
import os, re, pathlib
WS = pathlib.Path("~/codes/wx-component-pro-workspace").expanduser()
B = pathlib.Path(os.path.expanduser("~/codes/wx-component-pro-backup-2026-12-02"))
CHECKOUT = """    stage('检出') {
      steps {
        checkout([$class: 'GitSCM',
          branches: [[name: '*/master']],
          userRemoteConfigs: [[url: '__REPO_URL__', credentialsId: '__CREDENTIALS_ID__']]])
      }
    }

"""
for r in ("server", "admin", "public"):
    src = (WS / f"wx-component-pro-{r}" / "Jenkinsfile").read_text(encoding="utf-8")
    src = src.replace("// Jenkinsfile — ", "// 内联 Pipeline script（直接写在 Jenkins job 里，不入库）— ", 1)
    src, n = re.subn(r"^  stages \{\n", "  stages {\n" + CHECKOUT, src, count=1, flags=re.M)
    assert n == 1, r
    if r == "server":
        src, n = re.subn(r"^(\s*)(env\.wxc_\w+_version = result\.version)$",
                         r"\1\2\n\1env.wxc_config_version = result.version  // 开源版 deploy-lib.sh 读这个名字；强推后删掉上一行",
                         src, count=1, flags=re.M)
        assert n == 1
    (B / "jenkins" / f"wx-component-pro-{r}.groovy").write_text(src, encoding="utf-8")
    print(r, "ok")
PY
```

Expected: 打印 `server ok` `admin ok` `public ok`。

- [ ] **Step 2: 写 `$B/jenkins-inline.py`**

```python
#!/usr/bin/env python3
"""把 Jenkins job 的流水线定义切成内联 Pipeline script。用法：jenkins-inline.py <job> <groovy-file>"""
import base64, os, pathlib, re, sys, urllib.request
import xml.etree.ElementTree as ET

job, groovy = sys.argv[1], pathlib.Path(sys.argv[2])
base = os.environ["JENKINS_URL"].rstrip("/")
auth = "Basic " + base64.b64encode(f"{os.environ['JENKINS_USER']}:{os.environ['JENKINS_TOKEN']}".encode()).decode()
bak = pathlib.Path(os.path.expanduser("~/codes/wx-component-pro-backup-2026-12-02/jenkins")) / f"{job}.config.xml"

def call(method, path, data=None):
    headers = {"Authorization": auth}
    if data is not None:
        headers["Content-Type"] = "application/xml; charset=utf-8"
    with urllib.request.urlopen(urllib.request.Request(base + path, data=data, method=method, headers=headers)) as r:
        return r.read().decode("utf-8")

def parse(text):  # expat 不认 XML 1.1 声明，去掉后再解析
    return ET.fromstring(re.sub(r"^<\?xml[^>]*\?>", "", text.lstrip()))

current = call("GET", f"/job/{job}/config.xml")
if not bak.exists():
    bak.write_text(current, encoding="utf-8")
orig = parse(bak.read_text(encoding="utf-8")).find("definition")
remote = orig.find("scm/userRemoteConfigs/hudson.plugins.git.UserRemoteConfig")
url, cred = remote.findtext("url"), remote.findtext("credentialsId")
assert url and cred, "原配置里找不到仓库 URL 或 credentialsId"

script = groovy.read_text(encoding="utf-8").replace("__REPO_URL__", url).replace("__CREDENTIALS_ID__", cred)
root = parse(current)
old = root.find("definition")
idx = list(root).index(old)
root.remove(old)
new = ET.Element("definition", {"class": "org.jenkinsci.plugins.workflow.cps.CpsFlowDefinition", "plugin": "workflow-cps"})
ET.SubElement(new, "script").text = script
ET.SubElement(new, "sandbox").text = "true"
root.insert(idx, new)
body = "<?xml version='1.1' encoding='UTF-8'?>\n" + ET.tostring(root, encoding="unicode")
call("POST", f"/job/{job}/config.xml", body.encode("utf-8"))

check = parse(call("GET", f"/job/{job}/config.xml")).find("definition")
assert check.get("class").endswith("CpsFlowDefinition") and check.findtext("script") == script
print(job, "已切为内联脚本")
```

- [ ] **Step 3: 先用声明式校验接口检查三份脚本语法**

`__REPO_URL__` 这种占位不影响语法校验。必须用 urlencoded 表单：该 Jenkins 前面的反代对 multipart（`-F`）返回 500。

```bash
for r in server admin public; do
  curl -s -u "$JENKINS_USER:$JENKINS_TOKEN" -X POST \
    --data-urlencode "jenkinsfile@$B/jenkins/wx-component-pro-$r.groovy" \
    "${JENKINS_URL%/}/pipeline-model-converter/validate"; echo
done
```

Expected: 三行都是 `Jenkinsfile successfully validated.`

- [ ] **Step 4: 逐个切换 job 并回读**

```bash
for r in server admin public; do python3 $B/jenkins-inline.py wx-component-pro-$r $B/jenkins/wx-component-pro-$r.groovy; done
ls $B/jenkins/
```

Expected: 三行 `wx-component-pro-<r> 已切为内联脚本`；目录里有三份 `.groovy` 与三份 `.config.xml`。脚本里的 assert 已回读校验。

- [ ] **Step 5: 告知用户**

告诉用户三个 job 已切换、未触发构建，下一次手动构建时留意「检出」阶段是否通过。无提交。

### Task 3: server 脱敏与部署脚本通用化

**Files:**
- Modify: 由 `apply-replacements.py` 改动的全部文件（预计 `internal/config/config.go` `internal/config/config_test.go` `internal/config/dotenv_test.go` 两个 `*_integration_test.go` `.env.example` `scripts/*.sh` `.claude/rules/coding/config.md`）
- Modify: `scripts/server.sh`（摘流量改为可选）、`scripts/deploy.sh` `scripts/deploy-lib.sh`（注释）、`.env.example`（文件头）、`.claude/rules/coding/config.md`（「生产配置下发」一节）、`CLAUDE.md`
- Delete: `Jenkinsfile`

**Interfaces:**
- Produces: 默认库名 `wxcp`；`deploy.sh` 读 `wxc_config_version`，目标机标记文件 `.deployed-config-version`；`server.sh` 从 `$APP_DIR/.lb.conf`（可用 `LB_CONF_FILE` 覆盖）读取 `LB_NAT` `FIREWALL_SCRIPT` `LB_BACKUP_HOST` `LB_BACKUP_PORT`，文件不存在即不摘流量。

- [ ] **Step 1: 套用替换表**

```bash
cd $WS/wx-component-pro-server && git status --short
python3 $B/apply-replacements.py $B/replacements.txt .
git diff --stat
```

Expected: `git status` 开始时干净；替换后 diff 只涉及上面列出的那类文件。

- [ ] **Step 2: 跑测试确认默认库名改动一致**

```bash
go test ./internal/config/...
```

Expected: PASS（`config.go` 默认值与两个测试里的期望值被同一条规则改成 `wxcp`）。

- [ ] **Step 3: 把 `server.sh` 的摘流量配置改成本机文件**

把文件头注释表下方的「[注意] 摘流量的四个值……」段落与「与其他服务同名脚本相比有三处刻意不同」段落替换为：

```bash
#   LB_CONF_FILE   摘流量配置（本机专属，部署从不碰它）   缺省：$APP_DIR/.lb.conf
#
# 摘流量（发布时先把本机端口 NAT 到一个固定返回 502 的地址，让上游 Nginx 的被动健康检查
# 尽快把本机摘掉）是**可选**的：没有 $LB_CONF_FILE 就不摘。需要时在该文件里写：
#   LB_NAT=on
#   FIREWALL_SCRIPT=/path/to/firewall.sh   # 接受 nat|unat <port> <host> <port>
#   LB_BACKUP_HOST=10.0.0.90
#   LB_BACKUP_PORT=8090
#
# [注意] start 成功后会额外探一次初始化状态并提示（见 report_init_hint）。
```

把「发布摘流量：写死在这里」那段注释与 `lb_config()` 函数整体替换为：

```bash
LB_CONF_FILE="${LB_CONF_FILE:-$APP_DIR/.lb.conf}"

# --- 发布摘流量：只认 $LB_CONF_FILE ------------------------------------------
# 每次调用先回到「不摘」的缺省，再读本机文件。load_env 之后会再调一次，
# 这样 .env 里残留的 LB_* 盖不掉它 ——「摘流量配置只有一个来源」才成立。
lb_config() {
  LB_NAT="off"
  FIREWALL_SCRIPT=""
  LB_BACKUP_HOST=""
  LB_BACKUP_PORT=""
  if [[ -f "$LB_CONF_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$LB_CONF_FILE"
  fi
}
lb_config
```

再把 `lb_require_backup` 的报错文案里的「lb_config() 里的」改成「$LB_CONF_FILE 里的」，`load_env` 末尾那段注释里「上面写死的值」改成「$LB_CONF_FILE 的值」。

- [ ] **Step 4: 验证 `lb_config` 行为**

```bash
bash -n scripts/server.sh && (command -v shellcheck >/dev/null && shellcheck scripts/server.sh || true)
T=$(mktemp -d)
LB_CONF_FILE=$T/none bash -c 'source <(sed -n "/^LB_CONF_FILE=/,/^lb_config$/p" scripts/server.sh); echo "nat=$LB_NAT"'
printf 'LB_NAT=on\nLB_BACKUP_HOST=10.0.0.90\nLB_BACKUP_PORT=8090\n' > $T/lb.conf
LB_CONF_FILE=$T/lb.conf bash -c 'source <(sed -n "/^LB_CONF_FILE=/,/^lb_config$/p" scripts/server.sh); echo "nat=$LB_NAT host=$LB_BACKUP_HOST"'
rm -rf $T
```

Expected: `bash -n` 无输出；第一条打印 `nat=off`，第二条打印 `nat=on host=10.0.0.90`。

- [ ] **Step 5: 改写与配置下发相关的说明文字**

替换表只换了名字，这几处的**意思**还是「从某个私有配置中心拉」，要改成通用说法：

- `.env.example` 文件头第 3–6 行改为：
  ```
  # [重要] 生产环境的 .env 由你的发布流程放到部署目录（如 /web/deploy/wx-component-pro-server/.env）。
  # scripts/deploy.sh 支持用 wxc_env_file 指定一份文件，在重启前同步到每台机；不给则沿用目标机现有 .env。
  # 每台机专属的值（GOMEMLIMIT）写在同目录的 .env.host，部署从不碰它；可选的摘流量配置写在 .lb.conf。
  ```
- `scripts/deploy.sh` 与 `scripts/deploy-lib.sh`：凡是「流水线从配置中心拉取」「见 Jenkinsfile」的注释，改成「由调用方（CI 或人工）准备」；`wxc_config_version` 的说明改为「该配置的版本标识（任意字符串，如 v3），写进目标机 `.deployed-config-version`，仅用于记录」。日志文案 `config: ...（配置中心 ...）` 改成 `config: ...（版本 ${wxc_config_version:-未知}）`，`syncing .env from 配置中心 ...` 改成 `syncing .env (${wxc_config_version:-未标版本})`，主密钥守卫报错里的「配置中心配置里的」改成「新配置里的」。
- `.claude/rules/coding/config.md`：`DB_NAME` 行的说明只留「MySQL 数据库（必填）」；把「生产配置下发」整节改写为「生产配置下发（可选）」：说明 `wxc_env_file` / `wxc_config_version` / 主密钥守卫 / `wxc_allow_key_change=1` / `ONLY_ADMIN=1` 不替换配置 这几条机制，不提任何具体配置中心、应用名或凭据。`GOMEMLIMIT` 段落里「`.env` 是配置中心下发、两台共用的」改成「`.env` 由发布流程下发、多台共用」。
- `CLAUDE.md`（server）：若提到 Jenkinsfile，改成「部署由 CI 调用 `scripts/deploy.sh`」。

- [ ] **Step 6: 删除 Jenkinsfile，清理对它的引用**

```bash
git rm -q Jenkinsfile
git grep -n 'Jenkinsfile' -- . ':!sqls/release'
```

Expected: 剩余命中逐个改写成「CI 流水线」或删掉；`sqls/release/` 是冻结文件，不改。

- [ ] **Step 7: HEAD 敏感词扫描**

```bash
git grep -n -i -E -f $B/sensitive-patterns.txt -- . ; echo "exit=$?"
```

Expected: 无命中，`exit=1`。

- [ ] **Step 8: 质量门控**

```bash
test -z "$(gofmt -l .)" && go vet ./... && golangci-lint run && go test ./...
```

Expected: 全部通过。

- [ ] **Step 9: 提交（不推送）**

```bash
git add -u && git status --short   # 只应有本任务改动与删除；-u 不会带上未跟踪文件
git commit -m "chore: 开源前脱敏，部署脚本与配置说明改为通用写法

- 默认库名改为 wxcp
- server.sh 摘流量改为读本机 .lb.conf，缺省不摘
- 部署版本变量改名 wxc_config_version
- 删除 Jenkinsfile（流水线改为直接写在 Jenkins job 里）

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 4: server 镜像与每版完整 SQL

**Files:**
- Create: `wx-component-pro-server/Dockerfile`、`wx-component-pro-server/.dockerignore`、`wx-component-pro-server/sqls/full/v0.0.10.sql`
- Modify: `$WS/.claude/skills/sql-archive/scripts/archive-sql.sh`、`$WS/.claude/skills/sql-archive/SKILL.md`、`wx-component-pro-server/.claude/rules/coding/database.md`

**Interfaces:**
- Produces: 镜像内 `/app/bin/server`（ENTRYPOINT）与 `/app/bin/admin-cli`；数据卷 `/app/data`；初始 token 在 `/app/data/initial-setup-token`；日志走 stdout。
- Produces: `sqls/full/v<版本>.sql` —— 文件头 4 行（第 4 行恰为 `--`），之后是正文；compose 初始化脚本取版本号最大的一份。

- [ ] **Step 1: 写 `Dockerfile`**

```dockerfile
# syntax=docker/dockerfile:1
# wx-component-pro-server 镜像：多阶段构建，运行阶段只有两个静态二进制。
FROM golang:1.25.7-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
ARG VERSION=docker
RUN CGO_ENABLED=0 go build -trimpath \
      -ldflags="-s -w -X gitee.com/qiuxsgit/wx-component-pro-server/internal/version.Version=${VERSION}" \
      -o /out/server ./cmd/server \
 && CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/admin-cli ./cmd/admin-cli

FROM alpine:3.22
RUN apk add --no-cache ca-certificates tzdata \
 && addgroup -S app && adduser -S -G app app \
 && mkdir -p /app/bin /app/data && chown -R app:app /app
COPY --from=build /out/ /app/bin/
USER app
WORKDIR /app
# LOG_FILE 留空 = 日志写 stdout，交给 docker logs。
ENV PORT=8080 \
    LOG_FILE= \
    MC_TYPE=redis \
    SETUP_TOKEN_FILE=/app/data/initial-setup-token
VOLUME ["/app/data"]
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=3s --start-period=20s --retries=3 \
  CMD wget -q -O /dev/null "http://127.0.0.1:${PORT}/health" || exit 1
ENTRYPOINT ["/app/bin/server"]
```

- [ ] **Step 2: 写 `.dockerignore`**

```
.git
.claude
.superpowers
bin
logs
run
data
.env
.env.host
.lb.conf
*.test
*.out
```

- [ ] **Step 3: 构建并确认镜像能起**

```bash
cd $WS/wx-component-pro-server
docker build -t wxcp-server:test .
docker run --rm --entrypoint /app/bin/admin-cli wxcp-server:test 2>&1 | head -5
```

Expected: 构建成功；`admin-cli` 不带参数时打印用法或「缺少 CONFIG_ENCRYPTION_KEY」一类的启动错误（证明二进制可执行），不是 `exec format error` / `not found`。

- [ ] **Step 4: 生成基线完整脚本 `sqls/full/v0.0.10.sql`**

```bash
mkdir -p sqls/full
{
  echo "-- full/v0.0.10.sql — wx-component-pro 服务端 v0.0.10 完整 schema（新装用；存量库升级用 release/ 下的增量）"
  echo "-- 生成方式：首个基线，等同 release/v0.0.10.sql。之后每个版本 = 上一版完整脚本 + 本版增量，由 /sql-archive 拼接。"
  echo "-- [重要] 本文件由归档脚本生成，永不手改。"
  echo "--"
  cat sqls/release/v0.0.10.sql
} > sqls/full/v0.0.10.sql
grep -c '^CREATE TABLE' sqls/full/v0.0.10.sql
```

Expected: `8`。

- [ ] **Step 5: `archive-sql.sh` 归档时一并生成完整版**

文件：`$WS/.claude/skills/sql-archive/scripts/archive-sql.sh`。改动点：

1. 在 `REL_SQL="sqls/release/v$VER.sql"` 之后加：
   ```bash
   FULL_SQL="sqls/full/v$VER.sql"
   PREV_FULL=""
   if [ -n "$LAST_VER" ]; then PREV_FULL="sqls/full/v$LAST_VER.sql"; fi
   ```
2. 前置检查里 `[ ! -f "$REPO/$REL_SQL" ] || errs+=(...)` 之后加：
   ```bash
   [ ! -f "$REPO/$FULL_SQL" ] || errs+=("目标已存在: $FULL_SQL")
   if [ -n "$PREV_FULL" ] && [ ! -f "$REPO/$PREV_FULL" ]; then
     errs+=("找不到上一版完整脚本: $PREV_FULL（完整版是逐版拼接的，缺一版就接不上）")
   fi
   ```
3. 计划输出里 `冻结` 那段之后加：
   ```bash
   if [ "$HAS_DDL" -eq 1 ]; then
     echo "完整版      : $FULL_SQL  （= ${PREV_FULL:-首个基线} + $REL_SQL）"
   fi
   ```
4. 执行段 `cp "$REPO/$DEV_SQL" "$REPO/$REL_SQL"` 之后、重置 develop.sql 之前加：
   ```bash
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
   ```
   并把该步的提示文案改为 `>> [1/4] 冻结 $DEV_SQL -> ${REL_SQL}，生成 ${FULL_SQL}，并把 develop.sql 重置为占位`。
5. `git -C "$REPO" add "$REL_SQL" "$DEV_SQL"` 改为 `git -C "$REPO" add "$REL_SQL" "$FULL_SQL" "$DEV_SQL"`；提交信息第二段末尾加「同时生成完整版 full/v$VER.sql。」；结尾 DONE 提示加一行 `echo "完整版：${FULL_SQL}（新装用）"`。
6. 文件头注释里描述流程的地方补一句「同时生成 sqls/full/v<版本>.sql = 上一版完整脚本 + 本版增量」。

- [ ] **Step 6: 在临时克隆里实测归档脚本**

临时克隆拿的是已提交内容，Step 4 的完整脚本还没提交，所以手动拷进去：

```bash
T=$(mktemp -d); git clone -q $WS/wx-component-pro-server $T/s
cp -R $WS/wx-component-pro-server/sqls/full $T/s/sqls/
printf '\nALTER TABLE admin_user ADD COLUMN demo_col INT NOT NULL DEFAULT 0;\n' >> $T/s/sqls/develop/develop.sql
git -C $T/s add sqls && git -C $T/s -c user.email=t@t -c user.name=t commit -qm test
bash $WS/.claude/skills/sql-archive/scripts/archive-sql.sh --repo-dir $T/s --no-push --execute
head -5 $T/s/sqls/full/v0.0.20.sql; grep -c '^CREATE TABLE' $T/s/sqls/full/v0.0.20.sql
grep -n 'demo_col\|===== v0.0.20' $T/s/sqls/full/v0.0.20.sql
git -C $T/s show --stat HEAD | tail -4
rm -rf $T
```

Expected: 头 4 行是新的生成头（第 2 行写 `full/v0.0.10.sql + release/v0.0.20.sql`）；`CREATE TABLE` 计数等于 `v0.0.10` 的 8 加上 develop.sql 原有的 1（共 9）；能看到分隔行与 `demo_col`；提交包含 `full/v0.0.20.sql`、`release/v0.0.20.sql`、`develop.sql` 三个文件。临时克隆位于 `/tmp`，用完即删，不是 worktree、不建分支。

- [ ] **Step 7: 在 MySQL 里验证完整版可执行**

```bash
docker run -d --name wxcp-sqltest -e MYSQL_ROOT_PASSWORD=t -e MYSQL_DATABASE=wxcp mysql:8.0
# 走 TCP 探活：镜像初始化期间的临时实例只开 socket，TCP 通了才是正式实例
until docker exec wxcp-sqltest mysqladmin ping -h127.0.0.1 -uroot -pt --silent >/dev/null 2>&1; do sleep 2; done
docker exec -i wxcp-sqltest mysql -uroot -pt wxcp < sqls/full/v0.0.10.sql
docker exec -i wxcp-sqltest mysql -uroot -pt wxcp < sqls/develop/develop.sql
docker exec wxcp-sqltest mysql -uroot -pt -N -e 'select count(*) from information_schema.tables where table_schema="wxcp"'
docker rm -f wxcp-sqltest
```

Expected: 最后计数为 `9`。

- [ ] **Step 8: 同步规则与技能文档**

- `wx-component-pro-server/.claude/rules/coding/database.md` 的「迁移脚本（`sqls/`）」一节加一条：
  `sqls/full/v<version>.sql`——该版本的完整 schema，**新装**在空库上执行一次即可；由归档脚本按「上一版完整脚本 + 本版增量」拼接生成，永不手改。存量库升级仍用 `release/` 增量。
- `$WS/.claude/skills/sql-archive/SKILL.md`：frontmatter 的 description 与「约定」表加上 `sqls/full/v<版本>.sql` 产物；步骤 4 汇报里加「完整版路径与行数」；提交范围仍是「只 `git add sqls/`」。

- [ ] **Step 9: 提交（不推送）**

```bash
cd $WS/wx-component-pro-server
git add Dockerfile .dockerignore sqls/full/v0.0.10.sql .claude/rules/coding/database.md
git commit -m "feat: 新增服务端 Dockerfile 与 sqls/full 每版完整 schema

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
cd $WS && git add .claude/skills/sql-archive/scripts/archive-sql.sh .claude/skills/sql-archive/SKILL.md
git commit -m "chore(sql-archive): 归档时同时生成 sqls/full 完整版

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

（父仓这次提交不含子模块指针，指针在 Task 12 统一前移。）

### Task 5: admin 脱敏与镜像

**Files:**
- Create: `wx-component-pro-admin/Dockerfile`、`.dockerignore`、`docker/nginx.conf.template`
- Modify: `apply-replacements.py` 改到的文件（`README.md` `CLAUDE.md` `scripts/deploy.sh`）
- Delete: `wx-component-pro-admin/Jenkinsfile`

**Interfaces:**
- Produces: 镜像监听 80；环境变量 `API_UPSTREAM`（缺省 `http://server:8080`）为 `/api/admin/v1/` 与 `/wx/` 的反代目标；不反代 `/inner/`、`/ops/`。

- [ ] **Step 1: 套用替换表、删除 Jenkinsfile**

```bash
cd $WS/wx-component-pro-admin && git status --short   # 只应看到未跟踪的 .agents/，不碰它
python3 $B/apply-replacements.py $B/replacements.txt .
git rm -q Jenkinsfile
git grep -n 'Jenkinsfile\|Jenkins' -- .
```

对 `git grep` 的每处命中：README 与 CLAUDE.md 的「构建与部署」改成通用写法（「任意 CI 调用 `scripts/deploy.sh`，用 `wxc_admin_host` / `wxc_admin_path` 指定目标机与静态目录」，示例值用 `root@nginx1` 与 `/web/deploy/wx-component-pro-admin`）；`scripts/deploy.sh` 注释里的 Jenkins 字样改成「CI」。README 会在 Task 9 整体重写，这里只需让它不再含敏感信息。

- [ ] **Step 2: 写 `docker/nginx.conf.template`**

nginx 官方镜像会把 `/etc/nginx/templates/*.template` 用**已定义的**环境变量 envsubst 到 `conf.d/`，所以 `$uri` `$host` 这类 nginx 变量原样保留。

```nginx
# 管理端 SPA + 同源反代。${API_UPSTREAM} 由容器环境变量注入。
server {
    listen 80;
    server_name _;
    root /usr/share/nginx/html;

    proxy_set_header Host              $host;
    proxy_set_header X-Real-IP         $remote_addr;
    proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;

    # SPA：未知路径回落 index.html，否则刷新 /platform/status 会 404
    location / {
        try_files $uri $uri/ /index.html;
    }
    # index.html 引用带 hash 的资源名，绝不能缓存
    location = /index.html {
        add_header Cache-Control "no-store";
    }
    location /assets/ {
        add_header Cache-Control "public, max-age=31536000, immutable";
    }

    location /api/admin/v1/ { proxy_pass ${API_UPSTREAM}; }
    location /wx/           { proxy_pass ${API_UPSTREAM}; }
    # /inner 与 /ops 刻意不反代：下游服务在内网直连服务端，不经过公网入口
}
```

- [ ] **Step 3: 写 `Dockerfile` 与 `.dockerignore`**

```dockerfile
# syntax=docker/dockerfile:1
# wx-component-pro-admin 镜像：构建静态产物，交给 nginx 托管并同源反代到服务端。
FROM node:20.19-alpine AS build
WORKDIR /src
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM nginx:1.27-alpine
ENV API_UPSTREAM=http://server:8080
COPY docker/nginx.conf.template /etc/nginx/templates/default.conf.template
COPY --from=build /src/dist /usr/share/nginx/html
EXPOSE 80
```

`.dockerignore`：

```
.git
.claude
.agents
node_modules
dist
coverage
.env*
```

- [ ] **Step 4: 构建并验证回落与反代配置**

```bash
docker build -t wxcp-admin:test .
docker run -d --name wxcp-admin-test -p 127.0.0.1:18081:80 -e API_UPSTREAM=http://127.0.0.1:9 wxcp-admin:test
sleep 2
curl -s -o /dev/null -w '%{http_code} ' http://127.0.0.1:18081/platform/status
curl -s -o /dev/null -w '%{http_code} ' http://127.0.0.1:18081/api/admin/v1/me
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:18081/inner/x
docker exec wxcp-admin-test grep proxy_pass /etc/nginx/conf.d/default.conf
docker rm -f wxcp-admin-test
```

Expected: `200 502 404`（SPA 回落成功；`/api` 确实在反代，只是上游不存在；`/inner` 不反代）；`proxy_pass` 两行都已替换成 `http://127.0.0.1:9`。

- [ ] **Step 5: 敏感词扫描与质量门控**

```bash
git grep -n -i -E -f $B/sensitive-patterns.txt -- . ; echo "exit=$?"
npm run typecheck && npm run lint && npm run test && npm run build
```

Expected: `exit=1`；四项通过。

- [ ] **Step 6: 提交（不推送）**

```bash
git add -u
git add Dockerfile .dockerignore docker/nginx.conf.template
git status --short   # 除未跟踪的 .agents/ 外没有遗漏
git commit -m "chore: 开源前脱敏，新增 Dockerfile，删除 Jenkinsfile

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 6: public 脱敏与镜像

**Files:**
- Create: `wx-component-pro-public/Dockerfile`、`.dockerignore`、`docker/nginx.conf`
- Modify: `apply-replacements.py` 改到的文件（`README.md` `CLAUDE.md` `scripts/deploy.sh`）
- Delete: `wx-component-pro-public/Jenkinsfile`

**Interfaces:**
- Produces: 镜像监听 80，纯静态，未知路径返回 `404.html` 且状态码 404。

- [ ] **Step 1: 套用替换表、删除 Jenkinsfile、改写部署说明**

与 Task 5 Step 1 相同的操作，在 `$WS/wx-component-pro-public` 下执行；变量名是 `wxc_public_host` / `wxc_public_path`，示例值 `root@nginx1` 与 `/web/deploy/wx-component-pro-public`。

```bash
cd $WS/wx-component-pro-public && git status --short   # 只应看到未跟踪的 .agents/
python3 $B/apply-replacements.py $B/replacements.txt .
git rm -q Jenkinsfile
git grep -n 'Jenkinsfile\|Jenkins' -- .
```

- [ ] **Step 2: 写 `docker/nginx.conf`**

```nginx
# 公开站：多页静态站，不是 SPA —— 未知路径给 404.html，不回落 index.html。
server {
    listen 80;
    server_name _;
    root /usr/share/nginx/html;

    location / {
        try_files $uri $uri/ =404;
    }
    error_page 404 /404.html;

    location /_astro/ {
        add_header Cache-Control "public, max-age=31536000, immutable";
    }
}
```

- [ ] **Step 3: 写 `Dockerfile` 与 `.dockerignore`**

```dockerfile
# syntax=docker/dockerfile:1
# wx-component-pro-public 镜像：Astro 静态构建 + nginx。Astro 6 需要 Node 22.12+。
FROM node:24-alpine AS build
WORKDIR /src
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM nginx:1.27-alpine
COPY docker/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /src/dist /usr/share/nginx/html
EXPOSE 80
```

`.dockerignore` 内容与 admin 的相同，另加一行 `.astro`。

- [ ] **Step 4: 构建并验证**

```bash
docker build -t wxcp-public:test .
docker run -d --name wxcp-public-test -p 127.0.0.1:18082:80 wxcp-public:test; sleep 2
curl -s -o /dev/null -w '%{http_code} ' http://127.0.0.1:18082/
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:18082/no-such-page
docker rm -f wxcp-public-test
```

Expected: `200 404`。

- [ ] **Step 5: 敏感词扫描与质量门控**

```bash
git grep -n -i -E -f $B/sensitive-patterns.txt -- . ; echo "exit=$?"
npm run typecheck && npm run lint && npm run build
```

Expected: `exit=1`；三项通过。

- [ ] **Step 6: 提交（不推送）**

```bash
git add -u
git add Dockerfile .dockerignore docker/nginx.conf
git status --short
git commit -m "chore: 开源前脱敏，新增 Dockerfile，删除 Jenkinsfile

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 7: 工作区 compose 一键体验环境

**Files:**
- Create: `$WS/docker-compose.yml`、`$WS/.env.example`、`$WS/scripts/docker/mysql-init.sh`（可执行位）
- Modify: `$WS/.gitignore`（加 `.env`）

**Interfaces:**
- Consumes: Task 4/5/6 的三个 Dockerfile；`wx-component-pro-server/sqls/full/` 与 `sqls/develop/develop.sql`
- Produces: `docker compose up -d --build` 后 admin 在 `http://localhost:8081`、public 在 `http://localhost:8082`、服务端仅在 `127.0.0.1:8080` 暴露（供本机下游调试 `/inner`）。

- [ ] **Step 1: 写 `scripts/docker/mysql-init.sh`**

```bash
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
```

```bash
chmod +x $WS/scripts/docker/mysql-init.sh
```

- [ ] **Step 2: 写 `.env.example`**

```bash
# docker compose 读取的变量。复制为 .env 后修改；.env 不要提交。

# [必填] 凭据加密主密钥，生成：openssl rand -hex 32
# 丢了它，库里加密存放的 AppSecret / Token / EncodingAESKey 就永久解不开。
CONFIG_ENCRYPTION_KEY=

# MySQL root 密码（只在容器网络内使用）
MYSQL_ROOT_PASSWORD=wxcp-dev

# 库名
DB_NAME=wxcp

# /ops 运维接口密钥，留空则 /ops 整组不注册
OPS_TOKEN=
```

- [ ] **Step 3: 写 `docker-compose.yml`**

```yaml
# wx-component-pro 一键体验环境：MySQL + Redis + 服务端 + 管理端 + 公开站。
# 用法见 README「快速上手」。生产部署见 docs/deployment.md。
name: wx-component-pro

services:
  mysql:
    image: mysql:8.0
    environment:
      MYSQL_ROOT_PASSWORD: ${MYSQL_ROOT_PASSWORD:-wxcp-dev}
      MYSQL_DATABASE: ${DB_NAME:-wxcp}
    command: ["--character-set-server=utf8mb4", "--collation-server=utf8mb4_unicode_ci"]
    volumes:
      - mysql-data:/var/lib/mysql
      - ./scripts/docker/mysql-init.sh:/docker-entrypoint-initdb.d/10-schema.sh:ro
      - ./wx-component-pro-server/sqls:/schema:ro
    healthcheck:
      # 走 TCP：初始化期间的临时实例只开 socket，TCP 通了才算建库完成
      test: ["CMD-SHELL", "mysqladmin ping -h 127.0.0.1 -uroot -p\"$$MYSQL_ROOT_PASSWORD\" --silent"]
      interval: 5s
      timeout: 3s
      retries: 60

  redis:
    image: redis:7-alpine
    # 主键计数器在 Redis 里，必须持久化：计数器归零会让新 INSERT 撞上已有主键
    command: ["redis-server", "--appendonly", "yes"]
    volumes:
      - redis-data:/data
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 5s
      timeout: 3s
      retries: 30

  server:
    build: ./wx-component-pro-server
    environment:
      DB_HOST: mysql
      DB_PORT: "3306"
      DB_USER: root
      DB_PASSWORD: ${MYSQL_ROOT_PASSWORD:-wxcp-dev}
      DB_NAME: ${DB_NAME:-wxcp}
      MC_TYPE: redis
      REDIS_ADDR: redis:6379
      CONFIG_ENCRYPTION_KEY: ${CONFIG_ENCRYPTION_KEY:?请先在 .env 里设置 CONFIG_ENCRYPTION_KEY（openssl rand -hex 32）}
      OPS_TOKEN: ${OPS_TOKEN:-}
    volumes:
      - server-data:/app/data
    ports:
      - "127.0.0.1:8080:8080"
    depends_on:
      mysql:
        condition: service_healthy
      redis:
        condition: service_healthy

  admin:
    build: ./wx-component-pro-admin
    environment:
      API_UPSTREAM: http://server:8080
    ports:
      - "127.0.0.1:8081:80"
    depends_on:
      - server

  public:
    build: ./wx-component-pro-public
    ports:
      - "127.0.0.1:8082:80"

volumes:
  mysql-data:
  redis-data:
  server-data:
```

- [ ] **Step 4: `.gitignore` 加 `.env`**

在 `$WS/.gitignore` 末尾追加一行 `.env`（`.env.example` 不受影响）。

- [ ] **Step 5: 实跑整套环境**

```bash
cd $WS
docker compose config -q 2>&1 | head -2   # 没有 .env 时应报 CONFIG_ENCRYPTION_KEY 的提示
cp .env.example .env && sed -i '' "s/^CONFIG_ENCRYPTION_KEY=.*/CONFIG_ENCRYPTION_KEY=$(openssl rand -hex 32)/" .env
docker compose up -d --build
until [ "$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q server)")" = healthy ]; do sleep 3; done
curl -s http://127.0.0.1:8080/health; echo
docker compose exec mysql sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -N -e "select count(*) from information_schema.tables where table_schema=\"$MYSQL_DATABASE\""'
docker compose exec server cat /app/data/initial-setup-token; echo
docker compose logs server | grep -c 'INITIAL SETUP TOKEN'
curl -s -o /dev/null -w '%{http_code} ' http://127.0.0.1:8081/setup
curl -s -o /dev/null -w '%{http_code} ' http://127.0.0.1:8082/
curl -s http://127.0.0.1:8081/api/admin/v1/setup/status | head -c 200; echo
```

Expected:
- `docker compose config` 在复制 `.env` 前报出那句中文提示。
- `/health` 返回 `{"status":"ok"}`；表计数 `9`；token 文件有内容；日志里能 grep 到 1 次 `INITIAL SETUP TOKEN`。
- `/setup` 与公开站首页 `200`。
- 最后一条返回标准信封 JSON（`"code":200` 且表明未初始化）。若该路径不对，按 `wx-component-pro-server/internal/adminapi/setup.go` 的实际路由换一个只读的 setup 状态接口；目的只是证明反代通到了服务端。

再用浏览器（Chrome）打开 `http://localhost:8081/setup`，用 token 解锁到第二步即可，确认 Cookie 在 localhost 上可用；不必填真实服务商凭据。

- [ ] **Step 6: 清理**

```bash
docker compose down -v && rm .env
docker image rm wxcp-server:test wxcp-admin:test wxcp-public:test 2>/dev/null || true
```

`.env` 是本步生成的测试文件，删除它在本任务范围内。

- [ ] **Step 7: 提交（不推送）**

```bash
git add docker-compose.yml .env.example scripts/docker/mysql-init.sh .gitignore
git commit -m "feat: 新增 docker compose 一键体验环境

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 8: 工作区脱敏与私有信息转入记忆

**Files:**
- Modify: `apply-replacements.py` 改到的父仓文件（`CLAUDE.md` `docs/ACCEPTANCE.md` `docs/code-map/*.md` `docs/superpowers/{specs,plans}/*.md` `.claude/skills/commit-code/SKILL.md` 等）
- Modify: `$WS/CLAUDE.md`（部署与来源相关段落改写）、`$WS/.gitignore`（加 `.mcp.json`）
- Untrack: `$WS/.mcp.json`（`git rm --cached`，本地文件保留）
- Create: `<Claude 项目记忆目录>/pro-private-infra.md`，并在同目录 `MEMORY.md` 加一行索引

- [ ] **Step 1: 先把私有信息写进记忆（改写 CLAUDE.md 之前）**

从**当前未改动的** `$WS/CLAUDE.md`「静态部署」「Workspace Overview」两节、server 的 `.claude/rules/coding/config.md`「生产配置下发」一节（可从 `$B/mirrors/wx-component-pro-server.git` 用 `git show master:.claude/rules/coding/config.md` 读）以及 `$B/jenkins/*.groovy` 里，提取：管理端与公开站的临时域名和正式域名、备案状态与 `return 444` 的处置、服务端两台部署机名与 upstream 端口、Nginx 机名、`/inner` 放行网段、配置中心的应用名/环境/凭据 ID、三个 Jenkins job 已改为内联脚本且原 `config.xml` 备份在 `$B/jenkins/`、server.sh 摘流量四个值（开源版改为读 `$APP_DIR/.lb.conf`）。写成一条 `type: project` 记忆：

```markdown
---
name: pro-private-infra
description: pro 生产环境私有信息（域名、部署机、配置中心、Jenkins 内联脚本、摘流量配置）——开源后仓库里不再记录这些
metadata:
  type: project
---

<上面提取的事实，逐条列出>

**Why:** 2026-12 开源发布时这些信息从仓库与 git 历史里清除了，只有这里还留着。
**How to apply:** 涉及部署、域名、Nginx、Jenkins 时以这里为准；不要把其中任何值写回仓库。相关：[[pro-launch-status]] [[no-prod-access-via-jenkins]]
```

`MEMORY.md` 追加：`- [pro 私有基础设施](pro-private-infra.md) — 域名/部署机/配置中心/Jenkins 内联脚本，开源后只存这里`

- [ ] **Step 2: 套用替换表**

```bash
cd $WS && git status --short
python3 $B/apply-replacements.py $B/replacements.txt .
git diff --stat
```

Expected: 本计划文件与 `2026-12-02-open-source-release-design.md` **不在**改动列表里（它们本来就不含敏感词；若出现说明写入了敏感词，先修正文件本身）。

- [ ] **Step 3: 改写 `CLAUDE.md` 中与私有部署相关的段落**

- 「来源」段：删去部署机名那半句，只保留「Redis key 前缀、会话 Cookie 与简版刻意分开」；库名写 `wxcp`。
- 「Submodule Setup」里「`wx-component-pro-server/Jenkinsfile` 已去掉 `RELEASE_TAG` 参数」改为「部署流水线已去掉 `RELEASE_TAG` 参数」。
- 「静态部署（admin 与 public）」整节改写为通用说明：两者都由 CI 调用各自 `scripts/deploy.sh` rsync 到 Nginx 的静态目录；用变量 `wxc_admin_host`/`wxc_admin_path`、`wxc_public_host`/`wxc_public_path` 指定；同步带 `--delete`；SPA 与多页站的 Nginx 写法不同（片段见各自 README）；也可以用各仓的 Dockerfile 部署。表格的示例值用 `root@nginx1` 与 `/web/deploy/...`，Node 版本列保留（20 与 24）。删掉域名、备案、upstream 那一段。
- 新增一行提示：「生产环境的真实域名、主机与流水线配置不在仓库里，见维护者本地记录。」

- [ ] **Step 4: 停止跟踪 `.mcp.json`**

```bash
echo '.mcp.json' >> .gitignore
git rm --cached -q .mcp.json
ls -la .mcp.json   # 本地文件仍在
```

- [ ] **Step 5: 扫描**

```bash
git grep -n -i -E -f $B/sensitive-patterns.txt -- . ':!wx-component-pro-*' ; echo "exit=$?"
```

Expected: `exit=1`。

- [ ] **Step 6: 提交（不推送）**

```bash
# 排除子模块路径：-u 会把已前移的子模块指针一并暂存，指针留到 Task 12 统一提交
git add -u -- . ':!wx-component-pro-public' ':!wx-component-pro-server' ':!wx-component-pro-admin'
git add .gitignore && git status --short
git commit -m "chore: 开源前脱敏工作区文档，停止跟踪 .mcp.json

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 9: 工作区使用文档与社区文件

文档是本任务的产物，下面给出每份文件的**必备章节与事实来源**。写作要求：中文、短句、命令可直接复制；只写已实现的能力（以 `docs/capability-inventory.md` 中标 ✅ 的为准）；示例域名一律 `wxcp.example.com`；不写任何私有信息。

**Files:**
- Create: `$WS/README.md` `$WS/README.en.md` `$WS/CONTRIBUTING.md` `$WS/SECURITY.md` `$WS/CODE_OF_CONDUCT.md` `$WS/docs/deployment.md` `$WS/docs/wechat-platform-setup.md` `$WS/docs/integration.md`

- [ ] **Step 1: `README.md`**

必备章节（按顺序）：

1. 标题 `wx-component-pro` + 一句话：微信开放平台第三方平台（服务商）的开源实现，单服务商模式，Go + React。下方放许可证徽章（GPL-3.0）与「中文 | [English](README.en.md)」切换。
2. **它做什么 / 不做什么**：只做服务商通道（票据与令牌、授权链路、回调收验签解密、代小程序开发）；用户体系、会话签发等归下游业务服务。来源：`docs/capability-inventory.md` §0、§5。
3. **能力清单**：按 capability-inventory §1.1–1.4 列出已完成项，每项一行；§1.5/1.6 标注为未实现。
4. **架构**：ASCII 图——微信服务器 → `/wx/*`（回调）；下游业务服务 → `/inner/*`（内网，`code:0` 契约）；浏览器 → Nginx → 管理端静态文件 + `/api/admin/v1/*`；定时任务 → `/ops/*`（需 `OPS_TOKEN`）；服务端依赖 MySQL 8 + Redis。说明三类端点信封不同（来源：server `CLAUDE.md` 的 API Conventions 表）。
5. **仓库结构**：三个子模块各一行（角色 + 技术栈 + 链接到各自 README）；`git clone --recursive https://gitee.com/qiuxsgit/wx-component-pro-workspace.git`；已克隆时 `git submodule update --init`。
6. **快速上手（5 分钟）**：与 Task 7 Step 5 完全一致的四步（复制 `.env.example` 并生成密钥 → `docker compose up -d --build` → `docker compose exec server cat /app/data/initial-setup-token` → 打开 `http://localhost:8081/setup`）。注明：本地用 Chrome / Firefox（会话 Cookie 带 `Secure`，Safari 不对 localhost 放行）；本地环境收不到微信推送，接真实微信需要公网 HTTPS 域名，见 `docs/deployment.md`。
7. **文档索引**：`docs/deployment.md`、`docs/wechat-platform-setup.md`、`docs/integration.md`、`docs/capability-inventory.md`、`docs/superpowers/specs/`（设计文档）、`docs/code-map/`（代码地图）。
8. **参与贡献**：链到 `CONTRIBUTING.md`、`CODE_OF_CONDUCT.md`；安全问题见 `SECURITY.md`，不要发公开 Issue。
9. **许可证**：GPL-3.0，见 `LICENSE`。

- [ ] **Step 2: `README.en.md`**

`README.md` 的英文版，章节一一对应；顶部「[中文](README.md) | English」。docs 链接保持指向中文文档，并注明 "Detailed docs are in Chinese"。

- [ ] **Step 3: `docs/deployment.md`**

必备章节：

1. 前置条件：MySQL 8.0、Redis（多实例必须，单实例生产也必须——主键计数器在 Redis，来源 `.env.example` 的「缓存」段）、公网 HTTPS 域名（微信回调与 `Secure` Cookie 都需要）。
2. 建库：新装执行 `sqls/full/` 下最新版本 + `sqls/develop/develop.sql`；升级按版本顺序执行 `sqls/release/` 中比当前库新的增量 + `develop.sql`；说明「归档不等于已上线」，每次升级前自行确认目标库状态。给出 `mysql ... < file` 命令。
3. 配置：`.env.example` 逐段说明（只讲必填与生产相关项：`CONFIG_ENCRYPTION_KEY`、DB、Redis、`LOG_FILE` 与 `SETUP_TOKEN_FILE` 必须绝对路径、`OPS_TOKEN`、`GOMEMLIMIT`）。主密钥保管与丢失后的恢复流程，来源 server `.claude/rules/coding/config.md`「凭据填错或主密钥丢失的恢复」。
4. 路线一·二进制部署：构建命令（`CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build ...`，来源 `scripts/deploy-lib.sh`）、目录布局（`$APP_DIR/bin` `.env` `.env.host` `.lb.conf` `logs` `run` `data`）、`scripts/server.sh start|stop|restart|status`、`scripts/deploy.sh` 的变量（`wxc_server_host` `wxc_deploy_path` `wxc_env_file` `wxc_config_version` `ONLY_ADMIN`）、可选摘流量 `.lb.conf` 四个键。
5. 路线二·容器部署：直接使用三个 Dockerfile；参考根目录 `docker-compose.yml`；生产需外接 MySQL/Redis 并在前面加 HTTPS 终结。
6. Nginx：完整的同源配置片段（静态、`/api/admin/v1`、`/wx` 公网，`/inner` 仅内网 `allow`/`deny`，`/ops` 限速 + 来源限制，透传 Host/X-Forwarded-*），来源 admin 现有 README 的 Nginx 片段；公开站多页站片段。
7. 首次初始化：取初始 token（日志 `grep 'INITIAL SETUP TOKEN'` 或 `SETUP_TOKEN_FILE`）→ `/setup` 三步 → 等 ticket（最长约 10 分钟）。
8. 运维：`admin-cli` 子命令（读 `cmd/admin-cli/main.go` 的 `case` 列表与用法文本逐个列出）、`/ops/token-audit/prune` 定时调用示例、日志位置。

- [ ] **Step 4: `docs/wechat-platform-setup.md`**

必备章节：在微信开放平台创建第三方平台的步骤概要；开发配置里每个字段填什么——授权事件接收 URL `https://wxcp.example.com/wx/isv/callback`、消息与事件接收 URL `https://wxcp.example.com/wx/isv/app/$APPID$/callback`（路由来源 `internal/router/router.go` 的 `/wx` 组）、授权发起页域名、授权测试账号、白名单 IP（填服务端出口 IP）；消息校验 Token 与 EncodingAESKey 要与 `/setup` 第三步填写的一致；`/setup` 页面会显示这两个回调地址，以页面显示为准。最后附「常见问题」：ticket 迟迟不到、回调验签失败、AppId 不符被忽略。

- [ ] **Step 5: `docs/integration.md`**

把 `docs/capability-inventory.md` §3（对外接口契约）整理成对外文档：`/inner` 各接口的方法、路径、参数、返回示例；`code:0` 信封与错误码 1001–1005 的含义与下游应对；`/inner` 无鉴权、靠网络隔离的部署要求；授权方事件下推（请求格式、超时 `DISPATCH_TIMEOUT_MS`、被动回复格式、空 body 触发微信重推的规则，来源 `docs/superpowers/specs/2026-08-17-authorizer-event-dispatch-design.md`）。接口细节以 `internal/innerapi/` 与 `internal/dispatch/` 的代码为准，文档与代码不一致时按代码写。

- [ ] **Step 6: `CONTRIBUTING.md`**

必备章节：开发环境（Go 1.25.7、Node 20（admin）/ Node 24（public）、Docker；各仓 `.nvmrc`）；克隆与子模块；分支模型（单分支 master，PR 直接提到 master，不打 tag）；提交信息规范（`feat:` `fix:` `docs:` `chore:` 等前缀，中英文均可）；各仓质量门控命令（复制 Global Constraints 那一行）；DDL 规则（新 DDL 只追加到 `sqls/develop/develop.sql`，主键由 Redis 取号、禁 `AUTO_INCREMENT` 与外键，来源 server `.claude/rules/coding/database.md`）；`/inner` 契约向后兼容要求（来源 server `CLAUDE.md`「对外接口兼容」）；子模块指针：改了子仓后父仓要提交指针（来源父仓 `CLAUDE.md`「子模块指针同步」）；AI 协作说明（仓库里的 `CLAUDE.md` 与 `.claude/` 是给 AI 编码助手的规则，人类贡献者也可以当作编码规范读）。

- [ ] **Step 7: `SECURITY.md`**

```markdown
# 安全策略

## 报告漏洞

请**不要**在公开 Issue 里报告安全问题。发邮件到 **qiuxs@qiuxs.com**，标题以 `[security] wx-component-pro` 开头，写明：

- 受影响的仓库与提交（`git rev-parse HEAD`）
- 复现步骤或概念验证
- 你判断的影响范围

我们会在 7 天内回复确认，修复发布前请不要公开细节。

## 支持范围

只维护 `master` 分支的最新提交，不对旧版本单独出补丁。

## 部署方需要知道的安全设计

- `/inner/*` **没有鉴权**，只能部署在内网，由网络隔离保护（见 `docs/deployment.md` 的 Nginx 配置）。
- `/ops/*` 的安全性取决于 `OPS_TOKEN`，请用 `openssl rand -hex 32` 生成，并在 Nginx 上限速、限制来源 IP。
- 回调流水表 `callback_event.payload` **有意**保存解密后的完整报文（含 ticket），用于审计与重放；请按敏感数据保护数据库访问，并用 `admin-cli prune-callback-events` 控制留存期。
- `CONFIG_ENCRYPTION_KEY` 丢失则库中密文永久不可解，请离线备份。
```

（若 `admin-cli` 实际子命令名与 `prune-callback-events` 不同，按 `cmd/admin-cli/main.go` 改正。）

- [ ] **Step 8: `CODE_OF_CONDUCT.md`**

使用 Contributor Covenant 2.1 的官方中文译本全文（https://www.contributor-covenant.org/zh-cn/version/2/1/code_of_conduct/），执行联系方式填 `qiuxs@qiuxs.com`。若无法联网获取原文，停下来告诉用户，不要凭记忆改写条款。

- [ ] **Step 9: 链接检查与敏感词扫描**

```bash
cd $WS
python3 - <<'PY'
import re, pathlib
bad = []
for md in ["README.md", "README.en.md", "CONTRIBUTING.md", "SECURITY.md", "docs/deployment.md",
           "docs/wechat-platform-setup.md", "docs/integration.md"]:
    p = pathlib.Path(md)
    for link in re.findall(r"\]\(([^)#\s]+)", p.read_text(encoding="utf-8")):
        if link.startswith(("http://", "https://", "mailto:")):
            continue
        if not (p.parent / link).exists():
            bad.append(f"{md}: {link}")
print("\n".join(bad) or "links ok")
PY
git grep -n -i -E -f $B/sensitive-patterns.txt -- . ':!wx-component-pro-*' ; echo "exit=$?"
# 新文件尚未跟踪，git grep 看不到，单独扫
grep -n -i -E -f $B/sensitive-patterns.txt README.md README.en.md CONTRIBUTING.md SECURITY.md CODE_OF_CONDUCT.md docs/deployment.md docs/wechat-platform-setup.md docs/integration.md; echo "exit=$?"
```

Expected: `links ok`；两次扫描都是 `exit=1`。

- [ ] **Step 10: 提交（不推送）**

```bash
git add README.md README.en.md CONTRIBUTING.md SECURITY.md CODE_OF_CONDUCT.md docs/deployment.md docs/wechat-platform-setup.md docs/integration.md
git commit -m "docs: 新增开源 README、部署/微信配置/下游接入文档与社区文件

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 10: 三个子仓库的 README 与贡献指引

写作要求同 Task 9。每个子仓 README 顶部都有「中文 | [English](README.en.md)」和一行「本仓库是 [wx-component-pro](https://gitee.com/qiuxsgit/wx-component-pro-workspace) 的子模块，整体介绍与一键体验见工作区 README」。

**Files:**
- Create: `wx-component-pro-server/README.md` `README.en.md` `CONTRIBUTING.md`
- Rewrite: `wx-component-pro-admin/README.md`；Create: `README.en.md` `CONTRIBUTING.md`
- Rewrite: `wx-component-pro-public/README.md`；Create: `README.en.md` `CONTRIBUTING.md`

- [ ] **Step 1: server `README.md`**

必备章节：简介与边界（来源 server `CLAUDE.md` Project Overview）；技术栈；目录结构（来源 server `CLAUDE.md` Project Structure，补上 `sqls/full`）；**接口分组**表（`/health`、`/wx/*`、`/inner/*`、`/api/admin/v1/*`、`/ops/*`，各自的信封与是否鉴权）与 `/wx` 三条出口表（直接引用 server `CLAUDE.md`）；本地开发（准备 MySQL/Redis 可直接 `docker compose up -d mysql redis`（在工作区根目录）→ `cp .env.example .env` 填 `CONFIG_ENCRYPTION_KEY` 与 DB → `go run ./cmd/server`）；配置速查（必填与常用项各一行，详细见 `.env.example` 与 `.claude/rules/coding/config.md`）；数据库（`full/` 新装、`release/` 升级、`develop/` 未归档增量，三者关系一段话）；`admin-cli` 子命令；构建与部署（二进制 + `scripts/server.sh` / `scripts/deploy.sh` 概要，详细链到工作区 `docs/deployment.md`；容器 `docker build -t wx-component-pro-server .`）；测试与质量门控（单元测试、`-tags integration` 及其 `WXC_TEST_DSN`）；许可证。

- [ ] **Step 2: admin `README.md` 重写**

保留现有 README 中仍然正确的技术内容（本地开发、`VITE_DEV_API_TARGET`、Safari 与 `Secure` Cookie、同源拓扑图、Nginx 片段、首次上线步骤、实现范围表），删掉与 Jenkins 和固定生产机相关的叙述；「构建与部署」改为三种方式：`npm run build` 后自行托管 `dist/`、`scripts/deploy.sh`（`wxc_admin_host` / `wxc_admin_path`）、Docker（`docker build` + `API_UPSTREAM`）。加「质量门控」与「许可证」两节。

- [ ] **Step 3: public `README.md` 重写**

同 Step 2 的处理方式：保留本地开发、`site.ts` 配置（品牌名、ICP 备案号、联系邮箱，留空不渲染；境内网站必须展示 ICP 备案号）、Nginx 多页站片段；部署改为 `dist/` 自托管 / `scripts/deploy.sh`（`wxc_public_host` / `wxc_public_path`）/ Docker 三种；补「质量门控」「许可证」。

- [ ] **Step 4: 三份 `README.en.md`**

各自中文 README 的英文版，章节一一对应。

- [ ] **Step 5: 三份 `CONTRIBUTING.md`**

内容只有：

```markdown
# 参与贡献

请阅读工作区的贡献指南：<https://gitee.com/qiuxsgit/wx-component-pro-workspace/blob/master/CONTRIBUTING.md>

本仓库的质量门控：

<该仓的门控命令，取自 Global Constraints>
```

尖括号那一行在写入时替换成该仓的实际命令代码块。

- [ ] **Step 6: 扫描、门控与提交（每个子仓分别执行）**

```bash
for r in server admin public; do
  cd $WS/wx-component-pro-$r
  grep -n -i -E -f $B/sensitive-patterns.txt README.md README.en.md CONTRIBUTING.md; echo "$r exit=$?"
done
```

Expected: 三个 `exit=1`。admin、public 再各跑一次 `npm run lint`（README 不参与 lint，确认没有误改源码）。然后在每个子仓：

```bash
git add README.md README.en.md CONTRIBUTING.md
git commit -m "docs: 新增开源 README（中英）与贡献指引

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 11: PR / Issue 模板（四个仓库）

**Files（每个仓库都一样，`<R>` 为工作区根或子仓根）：**
- Rewrite: `<R>/.gitee/PULL_REQUEST_TEMPLATE.zh-CN.md`
- Delete: `<R>/.gitee/ISSUE_TEMPLATE.zh-CN.md`（被下面的目录取代）
- Create: `<R>/.gitee/ISSUE_TEMPLATE/bug_report.md`、`<R>/.gitee/ISSUE_TEMPLATE/feature_request.md`
- Create: `<R>/.github/PULL_REQUEST_TEMPLATE.md`（内容与 Gitee 版相同）、`<R>/.github/ISSUE_TEMPLATE/{bug_report.yml,feature_request.yml,config.yml}`

**Interfaces:**
- 各仓 PR 模板唯一的差别是「质量门控」那一行命令：工作区写「改到哪个子仓就跑哪个子仓的门控；父仓只改文档时检查链接」，子仓写 Global Constraints 里该仓的命令。

- [ ] **Step 1: PR 模板（`.gitee/PULL_REQUEST_TEMPLATE.zh-CN.md` 与 `.github/PULL_REQUEST_TEMPLATE.md`）**

```markdown
## 关联 Issue

<!-- 例：close #12；没有就写「无」 -->

## 改了什么、为什么

<!-- 用一两句话说清目的，再列出主要改动 -->

## 如何验证

<!-- 你跑了哪些命令、手动点了哪些页面；涉及微信回调的请说明用什么报文验证 -->

## 检查清单

- [ ] 质量门控已通过：`<本仓门控命令>`
- [ ] 新增 DDL 只追加在 `sqls/develop/develop.sql`，主键不用 `AUTO_INCREMENT`（不涉及可勾掉）
- [ ] `/inner/*` 接口保持向后兼容，`code:0` 信封未改（不涉及可勾掉）
- [ ] 没有把密钥、令牌、真实域名或内网地址写进代码、日志或文档
- [ ] 文档已随改动更新（README / docs / `.env.example`）
```

`<本仓门控命令>` 写入时替换成该仓的实际命令。

- [ ] **Step 2: Gitee Issue 模板**

`.gitee/ISSUE_TEMPLATE/bug_report.md`：

```markdown
---
name: 问题报告
about: 报告一个可以复现的错误
---

### 问题描述

### 复现步骤

1.
2.

### 期望结果与实际结果

### 环境

- 提交：`git rev-parse --short HEAD` 的输出
- 部署方式：docker compose / 二进制 / 其他
- 相关日志（**请先删除 token、AppSecret 等敏感值**）：
```

`.gitee/ISSUE_TEMPLATE/feature_request.md`：

```markdown
---
name: 功能建议
about: 提出新能力或改进
---

### 想解决什么问题

### 建议的做法

### 是否属于本项目范围

<!-- 本项目只做微信服务商通道；用户体系、业务逻辑归下游服务。见 docs/capability-inventory.md -->
```

- [ ] **Step 3: GitHub Issue 表单**

`.github/ISSUE_TEMPLATE/bug_report.yml`：

```yaml
name: 问题报告 / Bug report
description: 报告一个可以复现的错误
labels: [bug]
body:
  - type: textarea
    id: what
    attributes:
      label: 问题描述
    validations:
      required: true
  - type: textarea
    id: steps
    attributes:
      label: 复现步骤
      placeholder: "1. ...\n2. ..."
    validations:
      required: true
  - type: textarea
    id: expected
    attributes:
      label: 期望结果与实际结果
  - type: input
    id: commit
    attributes:
      label: 提交（git rev-parse --short HEAD）
  - type: dropdown
    id: deploy
    attributes:
      label: 部署方式
      options: [docker compose, 二进制, 其他]
  - type: textarea
    id: logs
    attributes:
      label: 相关日志
      description: 请先删除 token、AppSecret 等敏感值
      render: text
```

`.github/ISSUE_TEMPLATE/feature_request.yml`：

```yaml
name: 功能建议 / Feature request
description: 提出新能力或改进
labels: [enhancement]
body:
  - type: textarea
    id: problem
    attributes:
      label: 想解决什么问题
    validations:
      required: true
  - type: textarea
    id: proposal
    attributes:
      label: 建议的做法
  - type: textarea
    id: scope
    attributes:
      label: 是否属于本项目范围
      description: 本项目只做微信服务商通道；用户体系、业务逻辑归下游服务（见 docs/capability-inventory.md）
```

`.github/ISSUE_TEMPLATE/config.yml`：

```yaml
blank_issues_enabled: false
contact_links:
  - name: 安全问题 / Security
    url: https://gitee.com/qiuxsgit/wx-component-pro-workspace/blob/master/SECURITY.md
    about: 请不要公开报告漏洞，按 SECURITY.md 发邮件
  - name: 主仓库（Gitee）
    url: https://gitee.com/qiuxsgit/wx-component-pro-workspace
    about: GitHub 是镜像，Issue 与 PR 优先提到 Gitee
```

- [ ] **Step 4: 写入四个仓库并校验 YAML**

对工作区根与三个子仓重复 Step 1–3（`git rm -q .gitee/ISSUE_TEMPLATE.zh-CN.md` 先删旧文件），然后：

```bash
for R in $WS $WS/wx-component-pro-public $WS/wx-component-pro-server $WS/wx-component-pro-admin; do
  for f in $R/.github/ISSUE_TEMPLATE/*.yml; do ruby -ryaml -e "YAML.load_file('$f')" && echo "ok $f"; done
  grep -n '<本仓门控命令>' $R/.gitee/PULL_REQUEST_TEMPLATE.zh-CN.md $R/.github/PULL_REQUEST_TEMPLATE.md; echo "placeholder exit=$?"
done
```

Expected: 每个 yml 都打印 `ok`；每个仓库 `placeholder exit=1`（占位已替换）。

- [ ] **Step 5: 提交（每个仓库分别提交，不推送）**

```bash
git add .gitee .github
git commit -m "chore: 新增 Gitee 与 GitHub 的 PR / Issue 模板

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

工作区根执行时用 `git add .gitee .github`（不会带上子模块指针）。

### Task 12: 前移子模块指针、整体扫描、更新代码地图

- [ ] **Step 1: 四个 HEAD 的整体扫描**

```bash
for R in $WS $WS/wx-component-pro-public $WS/wx-component-pro-server $WS/wx-component-pro-admin; do
  echo "== $R"
  git -C $R status --short                                   # 只允许未跟踪的 .agents/、父仓的子模块指针 M
  git -C $R grep -n -i -E -f $B/sensitive-patterns.txt ; echo "sensitive exit=$?"
  git -C $R ls-files | grep -E '(^|/)(Jenkinsfile|\.mcp\.json)$' ; echo "files exit=$?"
done
```

Expected: 每个仓库 `sensitive exit=1`、`files exit=1`。

- [ ] **Step 2: 提示用户运行 `/code-map-update`**

本次有结构性改动（各仓 Dockerfile、`docker/`、`sqls/full/`、工作区 compose 与 `scripts/docker/`、新文档；删除 Jenkinsfile）。停下来请用户运行 `/code-map-update`，完成后再继续。它产生的提交同样要满足 Step 1 的扫描。

- [ ] **Step 3: 前移父仓指针（不推送）**

```bash
cd $WS
git add wx-component-pro-public wx-component-pro-server wx-component-pro-admin
git commit -m "chore: bump 三个子模块指针至开源准备（脱敏、Dockerfile、README、模板）

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git status --short   # 只剩未跟踪内容
```

### Task 13: 用 git filter-repo 清洗全部历史

全部在 `$B/rewrite/` 下的**裸仓库**里进行：不动 `$WS` 的工作树、不建分支、不建 worktree。

**Files:**
- Create: `$B/rewrite/<repo>.git`（×4）、`$B/commit-map-{public,server,admin}.txt`

- [ ] **Step 1: 安装工具**

```bash
brew install git-filter-repo && git filter-repo --version
```

- [ ] **Step 2: 清洗三个子仓**

`--prune-empty never`：不丢任何提交，保证每个旧 SHA 在 commit-map 里都有新 SHA，父仓的指针才能一一映射。

```bash
mkdir -p $B/rewrite
for r in public server admin; do
  git clone -q --bare --no-local $WS/wx-component-pro-$r $B/rewrite/wx-component-pro-$r.git
  git -C $B/rewrite/wx-component-pro-$r.git filter-repo --force --prune-empty never \
    --replace-text $B/replacements.txt --replace-message $B/replacements.txt \
    --invert-paths --path Jenkinsfile --path .mcp.json
  cp $B/rewrite/wx-component-pro-$r.git/filter-repo/commit-map $B/commit-map-$r.txt
done
wc -l $B/commit-map-*.txt
```

Expected: 每个 commit-map 行数 = 该仓提交数 + 1（表头）。

- [ ] **Step 3: 清洗父仓并改写子模块指针**

先确认父仓历史里出现过的每个子模块指针都在对应子仓的 master 上（写计划时已检查过一次，全部在）：

```bash
cd $WS
for c in $(git rev-list --all); do git ls-tree $c | awk '$2=="commit"{print $4, $3}'; done | sort -u |
  while read p s; do git -C $p merge-base --is-ancestor $s master 2>/dev/null || echo "NOT-ON-MASTER $p $s"; done
```

Expected: 无输出。

```bash
git clone -q --bare --no-local $WS $B/rewrite/wx-component-pro-workspace.git
git -C $B/rewrite/wx-component-pro-workspace.git filter-repo --force --prune-empty never \
  --replace-text $B/replacements.txt --replace-message $B/replacements.txt \
  --invert-paths --path Jenkinsfile --path .mcp.json \
  --commit-callback '
import os
B = os.path.expanduser("~/codes/wx-component-pro-backup-2026-12-02")
m = {}
for r in ("public", "server", "admin"):
    with open(os.path.join(B, "commit-map-%s.txt" % r), "rb") as f:
        for line in f:
            old, new = line.split()
            m[old] = new
for ch in commit.file_changes:
    if ch.mode == b"160000":
        if ch.blob_id not in m:
            raise SystemExit("未映射的子模块指针 %s -> %s" % (ch.filename, ch.blob_id))
        ch.blob_id = m[ch.blob_id]
'
```

Expected: 正常结束，没有「未映射的子模块指针」。若出现，说明父仓某个历史指针指向的子仓提交不在 master 上：停下来报告，不要跳过。

- [ ] **Step 4: 验证清洗结果**

```bash
set -o pipefail   # 让 grep 无命中的退出码 1 穿过 | head
cd $B/rewrite
for r in workspace public server admin; do
  g=wx-component-pro-$r.git
  echo "== $r"
  git -C $g log -p --all | grep -n -i -E -f $B/sensitive-patterns.txt | head -5; echo "content exit=$?"
  git -C $g log --all --format=%B | grep -n -i -E -f $B/sensitive-patterns.txt | head -5; echo "message exit=$?"
  git -C $g log --all --name-only --format= | grep -E '(^|/)(Jenkinsfile|\.mcp\.json)$' | head -3; echo "files exit=$?"
  echo "commits old=$(git -C $WS/$( [ $r = workspace ] && echo . || echo wx-component-pro-$r ) rev-list --count master) new=$(git -C $g rev-list --count master)"
done
# 子仓：HEAD 树必须与重写前完全一致（HEAD 在 Task 3–11 已干净，替换表不该改到任何东西）
for r in public server admin; do
  diff <(git -C $WS/wx-component-pro-$r ls-tree -r master) <(git -C wx-component-pro-$r.git ls-tree -r master) && echo "$r tree identical"
done
# 父仓：只允许 160000 子模块指针不同，且新指针 = 子仓新 master
diff <(git -C $WS ls-tree -r master | grep -v '^160000') <(git -C wx-component-pro-workspace.git ls-tree -r master | grep -v '^160000') && echo "workspace non-gitlink tree identical"
for r in public server admin; do
  [ "$(git -C wx-component-pro-workspace.git rev-parse master:wx-component-pro-$r)" = "$(git -C wx-component-pro-$r.git rev-parse master)" ] && echo "$r pointer ok"
done
```

Expected:
- 每个仓库 `content exit=1`、`message exit=1`、`files exit=1`，且前面没有任何命中行。
- 新旧提交数相同。
- 三个 `tree identical`、`workspace non-gitlink tree identical`、三个 `pointer ok`。

任何一项不符：停下来报告，**不要**进入 Task 14。

### Task 14: 推送与收尾（逐项先经用户确认）

- [ ] **Step 1: 向用户展示 Task 13 的验证输出，请求确认强推**

说明将要做的事：四个仓库 `git push --force origin master`；删除三个子仓远端停滞的 `develop` 分支。得到明确同意再继续。

- [ ] **Step 1b: 冻结检查（防止并行改动丢失）**

Task 13 建裸仓库时记下四个仓库 `master` 的 SHA（写进 `$B/rewrite/frozen-shas.txt`）。推送前与 Step 3 的 `reset --hard` 前各检查一次：每个仓库的 `master` 仍等于记下的 SHA，且 `git status --porcelain` 只有 `??` 行。任一不符就停下，重新从 Task 13 开始。另外清理只指向旧历史的本地引用（父仓 `refs/codex/*`、public 的 `public-site-redesign` 分支），先经用户同意；推送一律按分支名，不用 `--all` / `--mirror`。

- [ ] **Step 2: 强推（子仓在前，父仓最后）**

```bash
cd $B/rewrite
for r in public server admin workspace; do
  g=wx-component-pro-$r.git
  git -C $g remote add origin https://gitee.com/qiuxsgit/wx-component-pro-$r.git 2>/dev/null || true
  git -C $g push --force origin master
done
for r in public server admin; do git -C $B/rewrite/wx-component-pro-$r.git push origin --delete develop; done
```

- [ ] **Step 3: 本地工作副本切到新历史（先经用户确认）**

Task 13 已证明新 master 的树与本地 master 的树一致，所以 `reset --hard` 不会改动任何文件内容，只换提交对象。未跟踪的 `.agents/`、`.mcp.json`（Task 8 起已不被跟踪）不受影响。

```bash
for r in public server admin; do
  git -C $WS/wx-component-pro-$r fetch origin --prune
  git -C $WS/wx-component-pro-$r reset --hard origin/master
done
git -C $WS fetch origin --prune && git -C $WS reset --hard origin/master
git -C $WS submodule update
for R in $WS $WS/wx-component-pro-*; do git -C $R status --short; git -C $R log --oneline -1; done
```

Expected: 各仓只剩未跟踪内容；HEAD 等于远端新 master。

- [ ] **Step 4: 去掉 Jenkins 内联脚本里的过渡行**

```bash
python3 - <<'PY'
import os, re, pathlib
p = pathlib.Path(os.path.expanduser("~/codes/wx-component-pro-backup-2026-12-02/jenkins/wx-component-pro-server.groovy"))
s = p.read_text(encoding="utf-8")
s, n = re.subn(r"^\s*env\.wxc_(?!config_)\w+_version = result\.version\n", "", s, count=1, flags=re.M)
assert n == 1
s = s.replace("  // 开源版 deploy-lib.sh 读这个名字；强推后删掉上一行", "")
p.write_text(s, encoding="utf-8")
PY
curl -s -u "$JENKINS_USER:$JENKINS_TOKEN" -X POST --data-urlencode "jenkinsfile@$B/jenkins/wx-component-pro-server.groovy" "${JENKINS_URL%/}/pipeline-model-converter/validate"; echo
python3 $B/jenkins-inline.py wx-component-pro-server $B/jenkins/wx-component-pro-server.groovy
```

Expected: `Jenkinsfile successfully validated.` 与 `wx-component-pro-server 已切为内联脚本`。

- [ ] **Step 5: 交给用户的操作清单（只在对话里给，不写进仓库）**

1. **下次发布服务端之前**，在两台服务端部署机上创建 `$APP_DIR/.lb.conf`，写入原 `server.sh` 里的四个摘流量值（值见记忆 `pro-private-infra`），用维护者惯用的批量 ssh 命令执行；不建这个文件，部署照常但不再摘流量。
2. Gitee：四个仓库「管理 → 仓库设置」设为公开；新建 Issue 页确认两个 Issue 模板可选（不认目录形式时，把两份合并回单文件 `.gitee/ISSUE_TEMPLATE.zh-CN.md`）。
3. GitHub：建四个同名空仓库；在 Gitee 每个仓库「管理 → 仓库镜像管理 → 添加镜像 → Push」，填 GitHub 地址与 GitHub 私人令牌。
4. 第一次手动构建三个 Jenkins job 时留意「检出」阶段。
5. `$B/` 保存着镜像备份与 commit-map，确认一切正常后由用户自行决定何时删除。

- [ ] **Step 6: 更新记忆**

在 `pro-launch-status.md` 里补一条：2026-12 已开源（Gitee 主仓 + GitHub 镜像），历史已重写；本地旧克隆（如有）需重新克隆。

---

## Self-Review 记录

- Spec §1 脱敏 → Task 3/5/6/8（文件）、Task 13（历史）、Task 8 Step 1（私有信息转入记忆）。
- Spec §2 文档 → Task 9（工作区）、Task 10（子仓）、Task 11（模板）。
- Spec §3 容器化 → Task 4（server 镜像）、Task 5/6（admin/public 镜像）、Task 7（compose 与实跑）。
- Spec §4 完整 SQL → Task 4 Step 4–8。
- Spec §5 执行顺序 → Task 1（备份）→ Task 2（Jenkins，先于删除 Jenkinsfile）→ Task 3–12（普通提交）→ Task 13（重写与验证）→ Task 14（推送与收尾）。
- 计划本身不含敏感字符串：Task 8 Step 2 会验证替换脚本没有改到本文件；Task 13 的树一致性检查也覆盖这一点。
