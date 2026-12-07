"""测试用的假 claude：按模式文件输出和 `claude -p --output-format json` 同样形状的 JSON。"""
import json
import os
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
with open(mode["mode_file"].replace(".json", ".argv.json"), "w", encoding="utf-8") as f:
    json.dump({"argv": args, "stdin": stdin, "env": dict(os.environ), "cwd": os.getcwd()}, f, ensure_ascii=False)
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
