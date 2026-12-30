"""从微信服务商工作区根目录只读复核各仓版本与已跟踪的发布文件。"""
import argparse
import hashlib
from pathlib import Path
import subprocess
import sys

PROTECTED = (
    ".gitmodules", "scripts", "sqls", "docker", "Dockerfile", "docker-compose.yml",
    "go.mod", "go.sum", "package.json", "package-lock.json", "pnpm-lock.yaml",
    "pnpm-workspace.yaml", "docs/ai-agents",
)


def git(repo, *args):
    return subprocess.check_output(["git", "--no-optional-locks", "-C", repo, *args])


def fingerprint(repo, pointer):
    if repo.is_symlink() or not (repo / ".git").exists():
        sys.exit(f"{repo} 未初始化或为符号链接，无法核验")
    head = git(repo, "rev-parse", "HEAD").strip()
    digest = hashlib.sha256(head + pointer)
    paths = git(repo, "ls-files", "-z", "--", *PROTECTED).split(b"\0")[:-1]
    for name in paths:
        path = repo / name.decode()
        if path.resolve() != path.absolute() or not path.is_file():
            sys.exit(f"请核对缺失文件或符号链接 {path}")
        digest.update(name + b"\0")
        digest.update(path.stat().st_mode.to_bytes(4, "big"))
        digest.update(hashlib.sha256(path.read_bytes()).digest())
    note = "，HEAD 与父仓索引不同" if pointer and head != pointer else ""
    print(f"{repo}  {len(paths)} 个文件  {digest.hexdigest()[:12]}{note}")
    return digest.digest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", help="仅核对一个子模块目录，父仓用 .")
    parser.add_argument("--expect", help="首次输出的完整 SHA256")
    args = parser.parse_args()
    if not Path(".gitmodules").is_file() or not Path("docs/code-map/README.md").is_file():
        parser.error("请在 wx-component-pro 工作区根目录运行")

    repos = {".": b""}
    for entry in git(".", "ls-files", "--stage", "-z").split(b"\0"):
        if entry.startswith(b"160000 "):
            info, name = entry.split(b"\t", 1)
            _, pointer, stage = info.split()
            if stage != b"0":
                sys.exit(f"子模块指针存在冲突 {name.decode()}")
            repos[name.decode()] = pointer
    if args.repo is not None:
        if args.repo not in repos:
            parser.error("未登记的仓库，请使用 . 或子模块目录名")
        repos = {args.repo: repos[args.repo]}

    total = hashlib.sha256()
    for name, pointer in repos.items():
        total.update(name.encode() + b"\0" + fingerprint(Path(name), pointer))
    print("SHA256", total.hexdigest())
    if args.expect is not None and total.hexdigest() != args.expect:
        sys.exit("摘要不一致，请核对检查范围、各仓版本、子模块指针及发布文件")


if __name__ == "__main__":
    main()
