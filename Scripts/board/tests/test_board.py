"""python3 -m unittest discover -s Scripts/board/tests"""
import copy, json, os, subprocess, sys, tempfile, unittest, warnings
sys.dont_write_bytecode = True; warnings.simplefilter('ignore', ResourceWarning)
HERE = os.path.dirname(os.path.realpath(__file__)); BIN = os.path.dirname(HERE)
sys.path.insert(0, BIN)
import flowlib as F
SAMPLE = os.path.join(BIN, "examples/派活/推进/登封上线.json")
CARD = """---
type: project-board
title: 山石录（访古）
updated: 2026-12-26 18:00
---
## 要你做的
- [ ] ⚡ 一件事

## 进展记录
- 2026-12-26 下午 旧的一条
"""


def run(name, *args, **env):
    return subprocess.run([sys.executable, os.path.join(BIN, name), *args], capture_output=True, text=True, env={**os.environ, "BOARD_TEST_MACHINE": "Mac mini", **env})


class Base(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory(); self.v = self.t.name
        for d in ("推进", "项目"): os.makedirs(f"{self.v}/派活/{d}")
        self.zone("Asia/Shanghai")
        self.flow = F.load(SAMPLE); self.fp = f"{self.v}/派活/推进/登封上线.json"; self.cp = f"{self.v}/派活/项目/访古.md"
        self.put(self.flow); open(self.cp, "w").write(CARD)

    def zone(self, name): json.dump(dict(timezone=name), open(f"{self.v}/派活/看板.json", "w"))
    def tearDown(self): self.t.cleanup()
    def put(self, flow): open(self.fp, "w").write(F.dump(flow))
    def read(self, p): return open(p, encoding="utf-8").read()


class Check(Base):
    def errors(self, change):
        f = copy.deepcopy(self.flow); change(f, {str(s["id"]): s for s in f["steps"]}); return " ".join(F.check(f)[0])

    def test_sample_ok(self):
        self.assertEqual(F.check(self.flow), ([], [])); self.assertEqual(json.loads(F.dump(self.flow)), self.flow)
        self.assertEqual(run("flow-check", "--vault", self.v).returncode, 0)

    def test_bad(self):
        self.assertIn("5 → 10 → 5", self.errors(lambda f, s: s["5"]["after"].append(10)))
        self.assertIn("99 号不在图里", self.errors(lambda f, s: s["10"]["after"].append(99)))
        self.assertIn("两步都是 3 号", self.errors(lambda f, s: f["steps"].append(dict(s["3"]))))
        self.assertIn("state 只能是", self.errors(lambda f, s: s["5"].update(state="快了")))
        self.assertIn("who 要写", self.errors(lambda f, s: s["5"].update(who="谁")))
        self.assertIn("日期写得不对", self.errors(lambda f, s: s["5"].update(due="2026-13-40")))
        self.assertIn("minutes", self.errors(lambda f, s: s["5"].update(minutes=-1)))
        self.assertIn("是空的", self.errors(lambda f, s: f.update(steps=[])))
        for bad in ([], None, 3, {"steps": [1]}, {"steps": {}}): self.assertTrue(F.check(bad)[0])

    def test_self_loop(self): self.assertIn("5 → 5", self.errors(lambda f, s: s["5"]["after"].append(5)))

    def test_project_title(self):
        self.flow["project"] = "访古"; self.put(self.flow)
        r = run("flow-check", "--vault", self.v); self.assertEqual(r.returncode, 1); self.assertIn("项目卡", r.stdout)

    def test_not_json(self):
        open(self.fp, "w").write('{"steps": ['); r = run("flow-check", self.fp); self.assertEqual(r.returncode, 1); self.assertIn("不是合法的 JSON", r.stdout)


class Step(Base):
    def test_updates_both(self):
        r = run("flow-step", "--vault", self.v, "登封上线", "5", "做完", "四条都定了", "--date", "2026-12-27"); self.assertEqual(r.returncode, 0, r.stderr)
        s = {x["id"]: x for x in F.load(self.fp)["steps"]}[5]; self.assertEqual((s["state"], s["end"]), ("做完", "2026-12-27")); self.assertNotIn("start", s)
        self.assertIn("## 进展记录\n- 2026-12-27 登封上线第 5 步“定收录标准”做完：四条都定了\n- 2026-12-26 下午 旧的一条", self.read(self.cp))
        self.assertNotIn("updated: 2026-12-26 18:00", self.read(self.cp)); self.assertIn("- [ ] ⚡ 一件事", self.read(self.cp))
        self.assertEqual([f for f in os.listdir(f"{self.v}/派活/推进")], ["登封上线.json"])

    def refuse(self, *args):
        a, b = self.read(self.fp), self.read(self.cp); r = run("flow-step", "--vault", self.v, *args); self.assertNotEqual(r.returncode, 0)
        self.assertEqual((a, b), (self.read(self.fp), self.read(self.cp))); return r.stderr

    def test_refuses_without_writing(self):
        self.assertIn("没有 99 号", self.refuse("登封上线", "99", "做完", "x"))
        self.refuse("登封上线", "5", "快了", "x"); self.refuse("没有这张", "5", "做完", "x"); self.refuse("../登封上线", "5", "做完", "x"); self.refuse("登封上线", "5", "做完", " ")
        self.flow["steps"][4]["after"].append(10); self.put(self.flow); self.assertIn("绕成了圈", self.refuse("登封上线", "5", "做完", "x"))

    def test_card_failure_restores_flow(self):
        a = self.read(self.fp); os.chmod(f"{self.v}/派活/项目", 0o555)
        try: self.assertNotEqual(run("flow-step", "--vault", self.v, "登封上线", "5", "做完", "x").returncode, 0)
        finally: os.chmod(f"{self.v}/派活/项目", 0o755)
        self.assertEqual(a, self.read(self.fp))

    def test_new_section_and_dry_run(self):
        open(self.cp, "w").write(CARD.split("## 进展记录")[0]); a = self.read(self.cp)
        self.assertEqual(run("flow-step", "--vault", self.v, "登封上线", "6", "在做", "开始看", "--dry-run").returncode, 0); self.assertEqual(a, self.read(self.cp))
        self.assertEqual(run("flow-step", "--vault", self.v, "登封上线", "6", "在做", "开始看").returncode, 0); self.assertIn("## 进展记录\n- ", self.read(self.cp))


class Card(unittest.TestCase):
    def add(self, s): return F.add_progress(s, "- 新")
    def test_positions(self):
        for old, new in (
            ("## 进展记录", "## 进展记录\n- 新\n"),                                   # 结尾没换行
            ("a\n## 进展记录\n", "a\n## 进展记录\n- 新\n"),
            ("## 进展记录\n\n- 旧", "## 进展记录\n\n- 新\n- 旧"),
            ("## 进展记录\n\n## 文档\n", "## 进展记录\n- 新\n\n## 文档\n"),
            ("a", "a\n\n## 进展记录\n- 新\n"), ("a\n", "a\n\n## 进展记录\n- 新\n"),
            ("```\n## 进展记录\n```\n## 进展记录\n- 旧\n", "```\n## 进展记录\n```\n## 进展记录\n- 新\n- 旧\n"),
            ("```\n## 进展记录\n```\n", "```\n## 进展记录\n```\n\n## 进展记录\n- 新\n"),
            ("a\r\n## 进展记录\r\n- 旧\r\n", "a\r\n## 进展记录\r\n- 新\r\n- 旧\r\n"),
            ("a\r\n## 进展记录", "a\r\n## 进展记录\r\n- 新\r\n"),
            ("### 进展记录\n", "### 进展记录\n\n## 进展记录\n- 新\n")):
            self.assertEqual(self.add(old), new, repr(old))


class Zone(Base):
    def test_fallback(self):
        self.assertEqual(F.board_timezone(self.v), "Asia/Shanghai")
        os.environ["TZ"] = "America/New_York"
        try:
            for bad in ("{", "[]", "{}", '{"timezone": 8}', '{"timezone": "北京"}', '{"timezone": "Asia/Hangzhou"}', '{"timezone": "../x"}'):
                open(f"{self.v}/派活/看板.json", "w").write(bad); self.assertEqual(F.board_timezone(self.v), "America/New_York", bad)
            os.unlink(f"{self.v}/派活/看板.json"); self.assertEqual(F.board_timezone(self.v), "America/New_York")
        finally: del os.environ["TZ"]

    def test_scripts_use_it(self):
        from datetime import datetime; from zoneinfo import ZoneInfo
        for z in ("Pacific/Kiritimati", "Pacific/Pago_Pago"):          # 差 25 小时，永远不是同一天
            self.zone(z); day = f"{datetime.now(ZoneInfo(z)):%Y-%m-%d}"; self.put(self.flow)
            self.assertEqual(run("flow-step", "--vault", self.v, "登封上线", "5", "做完", "x").returncode, 0); self.assertEqual(F.load(self.fp)["steps"][4]["end"], day); self.assertIn(f"- {day} 登封上线", self.read(self.cp))
            self.assertEqual(run("ledger-add", "--vault", self.v, "Flow", "1").returncode, 0); self.assertTrue(self.read(f"{self.v}/派活/数据/资源账.csv").strip().split("\n")[-1].startswith(day))

    def test_step_keeps_crlf(self):
        raw = CARD.replace("\n", "\r\n"); open(self.cp, "w", newline="").write(raw); self.assertEqual(run("flow-step", "--vault", self.v, "登封上线", "5", "做完", "x").returncode, 0)
        new = F.read_raw(self.cp); self.assertEqual(new.count("\n"), new.count("\r\n")); self.assertEqual(new.count("## 进展记录"), 1); self.assertEqual(len(new.splitlines()), len(raw.splitlines()) + 1)


def msg(i, ts, out, side=False, secret="私密的对话内容"):
    return json.dumps(dict(type="assistant", timestamp=ts, isSidechain=side, message=dict(id=i, model="m", content=[dict(text=secret)],
        usage=dict(input_tokens=10, cache_creation_input_tokens=100, cache_read_input_tokens=1000, output_tokens=out))), ensure_ascii=False) + "\n"


class Usage(Base):
    def setUp(self):
        super().setUp(); self.logs = f"{self.v}/logs/-Users-x-PlanVault"; self.sub = f"{self.logs}/s1/subagents"; os.makedirs(self.sub); os.makedirs(f"{self.v}/agy")
        self.main = f"{self.logs}/s1.jsonl"; self.agent = f"{self.sub}/agent-a.jsonl"
        # 同一条消息记两行、又抄进后台日志：只算一次，取最大
        open(self.main, "w").write(msg("m1", "2026-12-26T01:00:00.000Z", 1) + msg("m1", "2026-12-26T01:00:01.000Z", 50) + msg("m2", "2026-12-25T16:30:00.000Z", 10))
        open(self.agent, "w").write(msg("m1", "2026-12-26T01:00:00.000Z", 50, True) + msg("a1", "2026-12-26T02:00:00.000Z", 20, True) + '{"半行')
        json.dump(dict(description="d20 秘密任务名"), open(f"{self.sub}/agent-a.meta.json", "w"))

    def go(self, *extra):
        r = run("usage.py", "--vault", self.v, "--claude-logs", f"{self.v}/logs", "--gemini-logs", f"{self.v}/agy", "--shanshilu", f"{self.v}/访古", "--cache", f"{self.v}/c/u.sqlite", "--now", "2026-12-26T14:00:00+00:00", *extra)
        self.assertEqual(r.returncode, 0, r.stderr); return F.load(f"{self.v}/派活/数据/用量.json"), r.stdout

    def test_dedupe_timezone_projects(self):
        j, _ = self.go(); w = lambda o: 10 + 125 + 100 + 5 * o
        self.assertEqual([d["date"] for d in j["claude"]["days"]], ["2026-12-26"])        # 16:30 UTC = 北京 26 日 0:30
        d = j["claude"]["days"][0]; self.assertEqual(d["weighted"], w(50) + w(10) + w(20)); self.assertEqual(d["projects"], {"主对话": w(50) + w(10), "d20": w(20)}); self.assertEqual(d["calls"], 3)
        self.assertNotIn("quota", j); self.assertNotIn("ledger", j); self.assertNotIn("shanshilu", j)

    def test_no_text_leaks(self):
        self.go(); s = self.read(f"{self.v}/派活/数据/用量.json"); self.assertNotIn("私密", s); self.assertNotIn("秘密", s); self.assertNotIn("s1", s)

    def test_incremental(self):
        self.go(); _, o = self.go(); self.assertIn("读了 0 个", o)
        open(self.agent, "w").write(msg("m1", "2026-12-26T01:00:00.000Z", 50, True) + msg("a1", "2026-12-26T02:00:00.000Z", 20, True) + msg("a2", "2026-12-26T03:00:00.000Z", 5, True))
        j, o = self.go(); self.assertIn("读了 1 个", o); self.assertEqual(j["claude"]["days"][0]["calls"], 4)
        a = j["claude"]; full = run("usage.py", "--vault", self.v, "--claude-logs", f"{self.v}/logs", "--gemini-logs", f"{self.v}/agy", "--shanshilu", "/无", "--cache", f"{self.v}/c/2.sqlite", "--now", "2026-12-26T14:00:00+00:00")
        self.assertEqual(full.returncode, 0); self.assertEqual(F.load(f"{self.v}/派活/数据/用量.json")["claude"], a)
        os.unlink(self.agent); os.unlink(self.agent[:-6] + '.meta.json'); self.assertEqual(self.go()[0]["claude"], a)                 # 日志清掉了，旧数字还在

    def test_partial_line_read_later(self):
        line = msg("m3", "2026-12-26T04:00:00.000Z", 7); open(self.main, "a").write(line[:40]); self.assertEqual(self.go()[0]["claude"]["days"][0]["calls"], 3)
        open(self.main, "a").write(line[40:]); self.assertEqual(self.go()[0]["claude"]["days"][0]["calls"], 4)

    def test_quota_kept_with_time(self):
        j, _ = self.go("--week-percent", "22", "--week-resets", "2026-12-28 05:00", "--quota-at", "2026-12-26 21:36"); self.assertEqual(j["quota"], dict(weekPercent=22, weekResets="2026-12-28 05:00", weekAt="2026-12-26 21:36"))
        self.assertEqual(self.go()[0]["quota"], j["quota"])
        # 只传 5 小时：每周的留着，各带各的时间
        k = self.go("--five-percent", "30", "--quota-at", "2026-12-26 22:10")[0]["quota"]
        self.assertEqual(k, dict(j["quota"], fiveHourPercent=30, fiveHourAt="2026-12-26 22:10"))
        # 只更新每周的百分比，重置时间还没到就沿用；过了就不留
        self.assertEqual(self.go("--week-percent", "25", "--quota-at", "2026-12-27 09:00")[0]["quota"]["weekResets"], "2026-12-28 05:00")
        self.assertNotIn("weekResets", self.go("--week-percent", "2", "--quota-at", "2026-12-28 06:00")[0]["quota"])

    def test_old_quota_format(self):
        p = f"{self.v}/派活/数据"; os.makedirs(p); json.dump(dict(quota=dict(at="2026-12-26 21:36", weekPercent=22, fiveHourPercent=16)), open(p + "/用量.json", "w"))
        self.assertEqual(self.go("--five-percent", "30", "--quota-at", "2026-12-26 22:10")[0]["quota"], dict(weekPercent=22, weekAt="2026-12-26 21:36", fiveHourPercent=30, fiveHourAt="2026-12-26 22:10"))

    def test_only_mac_mini_writes_board_file(self):
        self.go("--week-percent", "22"); p = f"{self.v}/派活/数据/用量.json"; before = self.read(p)
        base = ("--claude-logs", f"{self.v}/logs", "--gemini-logs", "/无", "--shanshilu", "/无", "--cache", f"{self.v}/c/3.sqlite")
        for args in (("--vault", self.v), ("--out", p)):
            r = run("usage.py", *args, *base, BOARD_TEST_MACHINE="MacBook Pro"); self.assertNotEqual(r.returncode, 0); self.assertIn("MacBook Pro", r.stderr)
        self.assertEqual(before, self.read(p))
        r = run("usage.py", "--vault", self.v, "--out", f"{self.v}/另一份.json", *base, BOARD_TEST_MACHINE="MacBook Pro"); self.assertEqual(r.returncode, 0, r.stderr); self.assertEqual(F.load(f"{self.v}/另一份.json")["machine"], "MacBook Pro")

    def test_days_follow_board_zone(self):
        self.zone("America/New_York"); j, _ = self.go()        # 26 日 1:00、2:00 UTC 和 25 日 16:30 UTC，在美东都是 25 日
        self.assertEqual((j["timezone"], [d["date"] for d in j["claude"]["days"]], j["generated"]), ("America/New_York", ["2026-12-25"], "2026-12-26 09:00"))

    def test_ledger_and_cities(self):
        for args in (["Tripo", "240", "--project", "d20", "--balance", "2490", "--date", "2026-12-26"], ["Flow", "40", "--warning", "--date", "2026-12-26"]): self.assertEqual(run("ledger-add", "--vault", self.v, *args).returncode, 0)
        self.assertNotEqual(run("ledger-add", "--vault", self.v, "Tripo", "-3").returncode, 0)
        os.makedirs(f"{self.v}/访古/地点/A"); os.makedirs(f"{self.v}/访古/封面"); open(f"{self.v}/访古/封面/HZ-1-AI.png", "w").close()
        open(f"{self.v}/访古/地点/A/档案.md", "w").write("---\nid: HZ-1\nregion: 浙江 · 杭州\nstatus: 到过\n---\n")
        j, _ = self.go(); self.assertEqual(j["ledger"]["entries"][0], dict(date="2026-12-26", resource="Tripo", project="d20", warning=False, amount=240.0, balance=2490.0)); self.assertTrue(j["ledger"]["entries"][1]["warning"])
        self.assertEqual(j["shanshilu"]["cities"], [dict(name="杭州", total=1, visited=1, covers=1, states={"到过": 1})])

    def test_gemini(self):
        for n, body in (("20261226-080000-1", '{"status":"SUCCESS","duration_seconds":10,"response":"私密"}'), ("20261226-080100-2", '{"status":"ERROR"}'), ("20261220-080100-3", None)):
            open(f"{self.v}/agy/{n}.prompt.txt", "w").close()
            if body: open(f"{self.v}/agy/{n}.json", "w").write(body)
        g = self.go()[0]["gemini"]["days"]; self.assertEqual((g[-1]["calls"], g[-1]["ok"], g[-1]["failed"]), (2, 1, 1)); self.assertEqual(g[0]["failed"], 1)


if __name__ == "__main__": unittest.main()
