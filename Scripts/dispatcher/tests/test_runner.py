"""runner.py 的测试。只用标准库：python3 -m unittest discover -s Scripts/dispatcher/tests

端到端部分用一个假的 claude（tests/stub_claude.py）在临时目录里跑，
不碰真实 vault、不调真的 Claude Code。
"""
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import runner  # noqa: E402

TASK = """---
type: agent-task
title: {title}
project: {project}
urgency: {urgency}
budget: 小
state: {state}
created: {created}
from: phone{extra}
---
## 指令
{instr}

## 批准
{approve}
## 回复
{reply}"""


def write_task(d: Path, name: str, title="测试", project="demo", urgency="一般", state="待接",
               created="2026-12-07 15:30", instr="做点事", approve="", reply="", extra=""):
    p = d / (name + ".md")
    p.write_text(TASK.format(title=title, project=project, urgency=urgency, state=state,
                             created=created, instr=instr, approve=approve, reply=reply, extra=extra),
                 encoding="utf-8")
    return p


class ParseTests(unittest.TestCase):
    def test_frontmatter_strips_comments_and_quotes(self):
        fm, body = runner.split_frontmatter('---\nurgency: 急   # 急 / 一般\ntask: "[[a b]]"\n---\nhi\n')
        self.assertEqual(fm["urgency"], "急")
        self.assertEqual(fm["task"], "[[a b]]")
        self.assertEqual(body.strip(), "hi")

    def test_sections_need_flush_left_heading(self):
        # 细则 6：指令里用户写的 `## ` 行会被 App 加一个空格，不能当成节标题
        sec = runner.sections("## 指令\n ## 不是标题\n内容\n## 回复\n- 12-07 16:40 好\n")
        self.assertIn("不是标题", sec["指令"])
        self.assertEqual(runner.count_replies(sec), 1)

    def test_counts_only_dash_lines(self):
        # 细则 1：只数 `- ` 开头的行，空行和其他行不算
        sec = runner.sections("## 批准\n- [x] 合并 a\n\n  - 缩进的不算\n随便写\n- [ ] 没勾也是一行\n## 回复\n\n")
        self.assertEqual(runner.count_approvals(sec), 2)
        self.assertEqual(runner.count_replies(sec), 0)

    def test_approval_list(self):
        self.assertEqual(runner.approval_list("无"), "- 无")
        self.assertEqual(runner.approval_list("- 无"), "- 无")
        self.assertEqual(runner.approval_list(""), "- 无")
        self.assertEqual(runner.approval_list("1. 合并 x 到 main\n* [ ] push"), "- 合并 x 到 main\n- push")

    def test_parse_result_sections_fallback(self):
        s = runner.parse_result_sections("没按格式写的一段话")
        self.assertEqual(s["做了什么"], "没按格式写的一段话")
        self.assertTrue(s["一句话"])

    def test_usage_fields(self):
        d = {"usage": {"input_tokens": 10, "cache_creation_input_tokens": 5, "cache_read_input_tokens": 100,
                       "output_tokens": 7}, "total_cost_usd": 0.0123}
        self.assertEqual(runner.usage_fields(d), {"tokens_in": 115, "tokens_out": 7, "cost_usd": 0.0123})
        self.assertEqual(runner.usage_fields({"usage": {}, "total_cost_usd": 0}), {})

    def test_truncate_utf8(self):
        s = "中" * 100
        t = runner.truncate_utf8(s, 31)
        self.assertEqual(t, "中" * 10)


class DecideTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.d = Path(self.tmp.name)
        (self.d / "报告").mkdir()

    def tearDown(self):
        self.tmp.cleanup()

    def rep(self, name, **fm):
        fm.setdefault("status", "有报告")
        p = self.d / "报告" / (name + ".md")
        p.write_text(runner.render_report(dict(fm), "## 一句话\nx\n"), encoding="utf-8")
        return runner.Report(p)

    def test_cases(self):
        t = runner.Task(write_task(self.d, "a"))
        self.assertEqual(runner.decide(t, runner.Report(self.d / "报告/a.md")), ("新活", 1))
        self.assertEqual(runner.decide(t, self.rep("a", round=1, seen_reply=0, seen_approve=0)), (None, 0))
        t2 = runner.Task(write_task(self.d, "b", reply="- 12-07 16:40 继续"))
        self.assertEqual(runner.decide(t2, self.rep("b", round=1, seen_reply=0)), ("新回复或批准", 2))
        self.assertEqual(runner.decide(t2, self.rep("b", round=2, seen_reply=1)), (None, 0))
        t3 = runner.Task(write_task(self.d, "c", approve="- [x] 合并 x\n"))
        self.assertEqual(runner.decide(t3, self.rep("c", round=1, seen_approve=0))[1], 2)
        t4 = runner.Task(write_task(self.d, "d", state="取消", reply="- 新"))
        self.assertEqual(runner.decide(t4, runner.Report(self.d / "报告/d.md")), (None, 0))
        # 失败不自动重试
        self.assertEqual(runner.decide(t, self.rep("a", status="失败", round=1)), (None, 0))
        self.assertEqual(runner.decide(t, self.rep("a", status="排队", round=1)), ("排队中", 1))

    def test_queue_order(self):
        ts = [runner.Task(write_task(self.d, n, urgency=u, created=c)) for n, u, c in [
            ("x", "不急", "2026-12-07 10:00"), ("y", "一般", "2026-12-07 12:00"),
            ("z", "急", "2026-12-07 13:00"), ("w", "一般", "2026-12-07 11:00")]]
        self.assertEqual([t.name for t in sorted(ts, key=runner.queue_key)], ["z", "w", "y", "x"])


class E2ETests(unittest.TestCase):
    """临时 vault + 临时 git 仓库 + 假 claude。"""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.vault = root / "vault"
        self.tasks = self.vault / "派活"
        (self.tasks / "报告").mkdir(parents=True)
        self.repo = root / "repo"
        self.repo.mkdir()
        g = ["git", "-C", str(self.repo)]
        subprocess.run(g + ["init", "-q", "-b", "main"], check=True)
        (self.repo / "README.md").write_text("x")
        subprocess.run(g + ["add", "."], check=True)
        subprocess.run(g + ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "init"], check=True)
        self.stub_mode = root / "stub-mode.json"
        stub = root / "claude"
        # runner 给 claude 的环境是干净的，所以把模式文件路径写死在包装脚本里
        stub.write_text("#!/bin/sh\nLIFEOS_STUB_MODE='%s' exec '%s' '%s' \"$@\"\n"
                        % (self.stub_mode, sys.executable, HERE / "stub_claude.py"))
        stub.chmod(0o755)
        self.cfg = json.loads(json.dumps(runner.DEFAULTS))
        self.cfg.update({
            "vault": str(self.vault), "archive_dir": str(root / "归档"),
            "state_dir": str(root / "state"), "log_dir": str(root / "logs"),
            "claude_bin": str(stub), "poll_seconds": 0.1, "cancel_check_seconds": 0.2,
            "timeouts": {"小": 0.05, "中": 1, "大": 1},
            "projects": {"demo": dict(runner.DEFAULTS["projects"]["lifeos"], repo=str(self.repo),
                                      worktree_prefix=str(root / "wt-"))},
        })
        self.mode({"result": "## 一句话\n做完了\n## 做了什么\n- 读了文件\n## 需要你批\n无\n## 建议下一步\n- 没有"})

    def tearDown(self):
        self.tmp.cleanup()

    def mode(self, m):
        m.setdefault("mode_file", str(self.stub_mode))
        self.stub_mode.write_text(json.dumps(m, ensure_ascii=False), encoding="utf-8")

    def run_cycle(self):
        r = runner.Runner(self.cfg, echo=False)
        r.cycle()
        return r

    def report(self, name):
        return runner.Report(self.tasks / "报告" / (name + ".md"))

    def test_success_then_second_round(self):
        write_task(self.tasks, "2026-12-07 1530 测试活")
        self.run_cycle()
        rp = self.report("2026-12-07 1530 测试活")
        self.assertEqual(rp.status, "有报告")
        self.assertEqual(rp.fm["task"], "[[2026-12-07 1530 测试活]]")
        self.assertEqual(rp.fm["round"], "1")
        self.assertEqual(rp.fm["tokens_in"], "1234")
        self.assertEqual(rp.fm["tokens_out"], "56")
        self.assertEqual(rp.fm["cost_usd"], "0.01")
        self.assertIn("## 需要你批\n- 无", rp.body)
        self.assertNotIn(runner.TRANSIENT_MARK, rp.body)
        wt = Path(os.path.expanduser(rp.fm["worktree"]))
        self.assertTrue((wt / ".git").exists())
        # 第二轮：要批
        self.mode({"result": "## 一句话\n要你批\n## 做了什么\n- 改了\n## 需要你批\n- 合并 dispatch 分支到 main\n## 建议下一步\n- 批"})
        write_task(self.tasks, "2026-12-07 1530 测试活", reply="- 12-07 16:40 继续")
        self.run_cycle()
        rp = self.report("2026-12-07 1530 测试活")
        self.assertEqual(rp.status, "等你批")
        self.assertEqual(rp.fm["round"], "2")
        self.assertEqual(rp.fm["seen_reply"], "1")
        self.assertIn("## 第 2 轮（", rp.body)
        self.assertIn("### 需要你批\n- 合并 dispatch 分支到 main", rp.body)
        self.assertEqual(rp.body.count("## 一句话"), 2)  # 第 1 轮的 ## 和第 2 轮的 ###
        self.assertEqual(Path(os.path.expanduser(rp.fm["worktree"])), wt)  # 复用同一个 worktree
        # 没有新回复：不再跑
        before = (self.tasks / "报告" / "2026-12-07 1530 测试活.md").read_text()
        self.run_cycle()
        self.assertEqual(before, (self.tasks / "报告" / "2026-12-07 1530 测试活.md").read_text())

    def test_prompt_and_permissions_passed(self):
        write_task(self.tasks, "p", instr="总结一下")
        self.run_cycle()
        log = json.loads(Path(self.stub_mode.with_suffix(".argv.json")).read_text())
        argv, prompt = log["argv"], log["stdin"]
        self.assertIn("-p", argv)
        self.assertIn("dontAsk", argv)
        self.assertIn("Bash(git push:*)", argv)
        self.assertIn("Bash(rm:*)", argv)
        self.assertIn("总结一下", prompt)
        self.assertIn("只把活文件里用户写的", prompt)
        settings = json.loads(Path(argv[argv.index("--settings") + 1]).read_text())
        self.assertTrue(settings["sandbox"]["enabled"])
        self.assertTrue(settings["sandbox"]["failIfUnavailable"])
        self.assertEqual(settings["sandbox"]["network"]["allowedDomains"], [])
        self.assertNotIn("CLAUDECODE", log["env"])

    def test_timeout_writes_stuck(self):
        self.mode({"sleep": 30, "result": "x"})
        write_task(self.tasks, "slow")
        t0 = time.time()
        self.run_cycle()
        self.assertLess(time.time() - t0, 20)
        self.assertEqual(self.report("slow").status, "卡住了")

    def test_error_writes_failed_no_retry(self):
        self.mode({"result": "boom", "is_error": True})
        write_task(self.tasks, "bad")
        self.run_cycle()
        self.assertEqual(self.report("bad").status, "失败")
        self.mode({"result": "## 一句话\nok"})
        self.run_cycle()
        self.assertEqual(self.report("bad").status, "失败")

    def test_not_logged_in_queues(self):
        self.mode({"logged_in": False, "result": "x"})
        write_task(self.tasks, "q")
        self.run_cycle()
        rp = self.report("q")
        self.assertEqual(rp.status, "排队")
        self.assertIn("没有登录", rp.body)
        self.assertIn("需要你批\n- 无", rp.body)
        # 登录后自动开跑
        self.mode({"result": "## 一句话\n好了\n## 需要你批\n- 无"})
        self.run_cycle()
        rp = self.report("q")
        self.assertEqual(rp.status, "有报告")
        self.assertNotIn("排队中", rp.body)
        # 改写已有报告时 task 仍带引号（不带引号的 [[x]] 在 YAML 里是嵌套列表）
        self.assertIn('task: "[[q]]"', (self.tasks / "报告" / "q.md").read_text())

    def test_daily_cap(self):
        st = runner.State(Path(self.cfg["state_dir"]) / "state.json")
        st.add_minutes(180)
        write_task(self.tasks, "cap")
        self.run_cycle()
        self.assertEqual(self.report("cap").status, "排队")

    def test_unknown_project(self):
        write_task(self.tasks, "u", project="nope")
        self.run_cycle()
        self.assertEqual(self.report("u").status, "失败")

    def test_cancel_while_running(self):
        self.mode({"sleep": 30, "result": "x"})
        self.cfg["timeouts"]["小"] = 1
        p = write_task(self.tasks, "c")
        import threading

        def cancel():
            time.sleep(1.0)
            p.write_text(p.read_text().replace("state: 待接", "state: 取消"))
        threading.Thread(target=cancel).start()
        t0 = time.time()
        self.run_cycle()
        self.assertLess(time.time() - t0, 20)
        self.assertIn("取消", self.report("c").body)

    def test_report_size_cap(self):
        self.mode({"result": "## 一句话\n长\n## 做了什么\n" + ("很长的内容。" * 4000) + "\n## 需要你批\n- 无"})
        write_task(self.tasks, "big")
        self.run_cycle()
        p = self.tasks / "报告" / "big.md"
        self.assertLessEqual(len(p.read_bytes()), 20500)
        self.assertIn("已截断", p.read_text())

    def test_archive(self):
        old = time.time() - 8 * 86400
        a = write_task(self.tasks, "2026-11-20 1000 已收旧", state="已收", created="2026-11-20 10:00")
        ar = self.tasks / "报告" / a.name
        ar.write_text("---\nstatus: 有报告\n---\n")
        k = write_task(self.tasks, "2026-11-20 1100 留着", state="已收", extra="\nkeep: true")
        n = write_task(self.tasks, "2026-11-20 1200 新改过", state="取消")
        o = write_task(self.tasks, "2026-11-20 1300 还开着", state="待接")
        for f in (a, ar, k, n, o):
            os.utime(f, (old, old))
        nr = self.tasks / "报告" / n.name
        nr.write_text("---\nstatus: 有报告\n---\n")  # 报告最近改过 → 不归档
        # dry-run 不动文件
        r = runner.Runner(self.cfg, dry_run=True, echo=False)
        self.assertEqual(len(r.archive()), 2)
        self.assertTrue(a.exists())
        # 真跑
        moved = runner.Runner(self.cfg, echo=False).archive()
        self.assertEqual(len(moved), 2)
        dest = Path(self.cfg["archive_dir"]) / "2026-11"
        self.assertTrue((dest / a.name).exists())
        self.assertTrue((dest / "报告" / a.name).exists())
        self.assertFalse(a.exists())
        self.assertFalse(ar.exists())
        for f in (k, n, o):
            self.assertTrue(f.exists())

    def test_lock_single_instance(self):
        cfg_path = Path(self.tmp.name) / "cfg.json"
        cfg_path.write_text(json.dumps(self.cfg, ensure_ascii=False))
        import fcntl
        Path(self.cfg["state_dir"]).mkdir(parents=True, exist_ok=True)
        with open(Path(self.cfg["state_dir"]) / "runner.lock", "w") as f:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
            out = subprocess.run([sys.executable, str(HERE.parent / "runner.py"), "--config", str(cfg_path)],
                                 capture_output=True, text=True, timeout=30)
        self.assertIn("已经有一个 runner 在跑", out.stdout)


if __name__ == "__main__":
    unittest.main()
