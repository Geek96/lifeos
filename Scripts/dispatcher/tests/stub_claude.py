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

if ".lifeos-sandbox-in" in stdin:  # 沙盒自检
    paths = re.findall(r"'([^']+)'", stdin.split("touch", 1)[1])
    how = mode.get("sandbox", "ok")
    targets = paths[:1] if how == "ok" else (paths if how == "broken" else [])
    for p in targets:
        open(p, "w").close()
    print(json.dumps({"type": "result", "is_error": False, "result": "完成", "usage": {}}))
    sys.exit(0)

with open(mode["mode_file"].replace(".json", ".argv.json"), "w", encoding="utf-8") as f:
    json.dump({"argv": args, "stdin": stdin, "env": dict(os.environ), "cwd": os.getcwd(), "pid": os.getpid()},
              f, ensure_ascii=False)
if mode.get("commit"):
    open("stub.txt", "w").write("hi")
    subprocess.run(["git", "add", "stub.txt"], check=True)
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
