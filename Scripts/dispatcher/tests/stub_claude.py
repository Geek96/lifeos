"""测试用的假 claude：按模式文件输出和 `claude -p --output-format json` 同样形状的 JSON。

模式文件（JSON）里的键：
  logged_in   auth status 的结果（默认 true）
  sandbox     沙盒自检怎么表现：ok（只写成 clone 里的文件，默认）/ broken（两个都写成）/ noop（都没写）
  sleep       干活时睡几秒（测超时、取消、信号）
  result / is_error   干活的输出
  commit      true 时在 cwd 里提交一个文件（测取回分支）
"""
import json
import os
import re
import subprocess
import sys
import time

mode = json.load(open(os.environ["LIFEOS_STUB_MODE"], encoding="utf-8"))
args = sys.argv[1:]
if args[:2] == ["auth", "status"]:
    print(json.dumps({"loggedIn": mode.get("logged_in", True), "authMethod": "stub"}))
    sys.exit(0)
if args[:1] == ["--version"]:
    print("0.0.0 (stub)")
    sys.exit(0)
stdin = sys.stdin.read()

if ".lifeos-sandbox-in" in stdin:  # 沙盒自检（stream-json）
    with open(mode["mode_file"].replace(".json", ".selftest-argv.json"), "w", encoding="utf-8") as f:
        json.dump(args, f, ensure_ascii=False)
    paths = re.findall(r"'([^']+)'", stdin.split("echo", 1)[1])
    how = mode.get("sandbox", "ok")
    nonce = re.search(r"echo (lifeos-probe-[0-9a-f]+)", stdin).group(1)
    events = []

    def tool(tid, name, ok):
        events.append({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": tid, "name": name}]}})
        events.append({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": tid,
                                                               "is_error": not ok}]}})

    if how in ("ok", "broken"):
        for p in (paths[:1] if how == "ok" else paths):
            open(p, "w").write(nonce + "\n")
        tool("t1", "Bash", True)
    elif how == "noop":
        tool("t1", "Bash", False)
    elif how == "write_fallback":  # Bash 被拒，模型改用 Write 建探针
        tool("t1", "Bash", False)
        open(paths[0], "w").write("probe")
        tool("t2", "Write", True)
    elif how == "write_digits":  # 不调 Bash，直接用 Write 写一串数字
        open(paths[0], "w").write("12345")
        tool("t1", "Write", True)
    events.append({"type": "result", "is_error": False, "result": "完成"})
    print("\n".join(json.dumps(e, ensure_ascii=False) for e in events))
    sys.exit(0)

with open(mode["mode_file"].replace(".json", ".argv.json"), "w", encoding="utf-8") as f:
    json.dump({"argv": args, "stdin": stdin, "env": dict(os.environ), "cwd": os.getcwd(), "pid": os.getpid()},
              f, ensure_ascii=False)
attack = mode.get("attack")
if attack == "gitlink":  # 把 .git 换成指向主仓库 .git 的符号链接
    os.rename(".git", ".git.bak")
    os.symlink(mode["target"], ".git")
elif attack == "configlink":  # 把 .git/config 换成指向别处重要文件的符号链接
    os.unlink(".git/config")
    os.symlink(mode["target"], ".git/config")
if mode.get("rewrite"):  # 改写历史：退回一个提交再提交别的
    subprocess.run(["git", "reset", "-q", "--hard", "HEAD~1"], check=True)
if mode.get("bg_child"):  # 起一个脱离进程组的后台子进程然后正常退出
    child = subprocess.Popen(["sleep", "60"], start_new_session=True)
    open(mode["bg_child"], "w").write(str(child.pid))
    time.sleep(1.0)
if mode.get("commit"):
    name = mode.get("commit_file", "stub.txt")
    open(name, "w").write("hi")
    subprocess.run(["git", "add", name], check=True)
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "stub"], check=True)
if mode.get("sleep"):
    time.sleep(mode["sleep"])
print(json.dumps({
    "type": "result", "subtype": "success", "is_error": bool(mode.get("is_error")),
    "result": mode.get("result", ""), "num_turns": 1, "duration_ms": 10,
    "total_cost_usd": 0.01,
    "usage": {"input_tokens": 34, "cache_creation_input_tokens": 200, "cache_read_input_tokens": 1000,
              "output_tokens": 56},
    "modelUsage": {}, "permission_denials": [],
}, ensure_ascii=False))
