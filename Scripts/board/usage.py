#!/usr/bin/env python3
"""生成看板“数据”页读的 用量.json：只有按天、按项目的汇总数字，不含任务名和对话。
用法：usage.py --vault <vault>                      写到 <vault>/派活/数据/用量.json
     usage.py --out 文件.json                       写到别处（--vault 仍用来读手记账）
     额度（从 Claude 对话里看到以后传进来；不传就留着上一次的快照）：
       --week-percent 22 --week-resets "2026-12-28 05:00" --five-percent 16 --five-resets "2026-12-27 00:10" [--quota-at "2026-12-26 21:36"]

口径：加权 = 输入 + 1.25×写缓存 + 0.1×读缓存 + 5×输出；所有日志按消息编号去重，各项取最大；按看板的时区（派活/看板.json，可用 --timezone 改）分天。
只在 Mac mini 上写看板那份 用量.json；别的电脑要写，用 --out 指定另一个文件，免得把 Mac mini 的数字盖掉。
只读日志新增的部分：读过的位置和数字记在 ~/.cache/lifeos-board/usage.sqlite（日志被清掉以后，旧数字还在）。"""
import argparse, collections, csv, glob, hashlib, json, os, re, sqlite3, subprocess, sys, time
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo
HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, HERE)
import flowlib as F

SCHEMA = 2
MAIN, OTHER = "主对话", "其他"


def open_cache(path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    db = sqlite3.connect(path); os.chmod(path, 0o600)
    if db.execute("PRAGMA user_version").fetchone()[0] != SCHEMA:
        db.executescript(f"""DROP TABLE IF EXISTS files; DROP TABLE IF EXISTS msgs;
          CREATE TABLE files(id INTEGER PRIMARY KEY, path TEXT UNIQUE, ino INT, size INT, mtime INT, offset INT, head TEXT, meta TEXT);
          CREATE TABLE msgs(file INT, id TEXT, ts TEXT, i INT, cw INT, cr INT, o INT, side INT, PRIMARY KEY(id, file)) WITHOUT ROWID;
          CREATE INDEX msgs_file ON msgs(file); PRAGMA user_version={SCHEMA};""")
    return db


def head_hash(f, size):
    f.seek(0); return hashlib.sha1(f.read(min(size, 512))).hexdigest() + f":{min(size, 512)}"


def scan_file(db, path):
    """读一个日志新增的完整行。返回读了多少字节（没变 = 0）"""
    st = os.stat(path)
    row = db.execute("SELECT id, ino, size, mtime, offset, head FROM files WHERE path=?", (path,)).fetchone()
    if row and (row[1], row[2], row[3]) == (st.st_ino, st.st_size, st.st_mtime_ns): return 0
    with open(path, "rb") as f:
        offset = 0
        if row:
            n = int(row[5].rsplit(":", 1)[1])
            # 只在末尾追加的才接着读；变短、换了文件、开头变了都从头来
            if row[1] == st.st_ino and st.st_size >= row[4] and head_hash(f, n) == row[5]: offset = row[4]
            else: db.execute("DELETE FROM msgs WHERE file=?", (row[0],))
            fid = row[0]
        else:
            fid = db.execute("INSERT INTO files(path) VALUES(?)", (path,)).lastrowid
        head = head_hash(f, st.st_size) if offset == 0 else row[5]
        f.seek(offset); start = offset; got = {}
        for line in f:
            if not line.endswith(b"\n"): break      # 正在写的半行，下次再读
            offset += len(line)
            if b'"assistant"' not in line or b'"usage"' not in line: continue
            try: d = json.loads(line)
            except ValueError: continue
            if not isinstance(d, dict) or d.get("type") != "assistant": continue
            m = d.get("message") or {}; u = m.get("usage")
            if not isinstance(u, dict) or m.get("model") == "<synthetic>": continue
            i, ts = m.get("id") or d.get("uuid"), d.get("timestamp")
            if not i or not isinstance(ts, str): continue
            v = [int(u.get(k) or 0) for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens")]
            side = int(bool(d.get("isSidechain")))
            o = got.get(i)
            got[i] = (min(o[0], ts), [max(a, b) for a, b in zip(o[1], v)], min(o[2], side)) if o else (ts, v, side)
    db.executemany("""INSERT INTO msgs VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(id, file) DO UPDATE SET ts=min(ts,excluded.ts), i=max(i,excluded.i),
        cw=max(cw,excluded.cw), cr=max(cr,excluded.cr), o=max(o,excluded.o), side=min(side,excluded.side)""",
        [(fid, i, ts, *v, s) for i, (ts, v, s) in got.items()])
    # 任务名只记在本机缓存里，用来归项目；日志以后被清掉也还归得对
    try: meta = json.load(open(path[:-6] + ".meta.json", encoding="utf-8")); meta = [str(meta.get("description") or ""), str(meta.get("parentAgentId") or "")]
    except (OSError, ValueError, AttributeError): meta = None
    db.execute("UPDATE files SET ino=?, size=?, mtime=?, offset=?, head=?, meta=coalesce(?, meta) WHERE id=?",
        (st.st_ino, st.st_size, st.st_mtime_ns, offset, head, meta and json.dumps(meta, ensure_ascii=False), fid))
    return offset - start


def scan_claude(db, root):
    n = size = 0
    for p, _, fs in os.walk(root):
        for f in fs:
            if not f.endswith(".jsonl"): continue
            try: got = scan_file(db, os.path.join(p, f))
            except FileNotFoundError: continue
            n += got > 0; size += got
    db.commit(); return n, size


def hit(text, table):
    t = text.lower()
    return next((name for name, keys in table if any(k.lower() in t for k in keys)), None)


def file_project(path, metas, conf, memo):
    """一个日志归哪个项目：后台任务看任务名（没命中看派它的那个任务），主对话看文件夹"""
    if path in memo: return memo[path]
    memo[path] = OTHER      # 防互相指
    if "/subagents/" not in path:
        r = hit(path, conf["folders"]) or MAIN
    else:
        about, parent = metas.get(path) or ("", "")
        r = hit(about, conf["projects"])
        if not r and parent:
            r = file_project(os.path.join(os.path.dirname(path), f"agent-{re.sub(r'^agent-', '', parent)}.jsonl"), metas, conf, memo)
        r = r or hit(path, conf["folders"]) or OTHER
    memo[path] = r; return r


def claude_days(db, conf, tz, since):
    memo = {}; sub, project = {}, {}
    files = db.execute("SELECT id, path, meta FROM files").fetchall()
    metas = {p: json.loads(m) for _, p, m in files if m}
    for fid, path, _ in files:
        sub[fid] = "/subagents/" in path; project[fid] = file_project(path, metas, conf, memo)
    seen = {}
    lo = (since - timedelta(days=1)).isoformat()     # 时间是世界时的文字，留一天余量
    # 同一条消息可能抄进几个日志：各项取最大；只要有一份在主对话里就算主对话
    for fid, i, ts, a, b, c, o, side in db.execute("SELECT file, id, ts, i, cw, cr, o, side FROM msgs WHERE ts >= ? ORDER BY file", (lo,)):
        is_sub = sub[fid] or bool(side)
        r = seen.get(i)
        if r is None: seen[i] = [ts, a, b, c, o, is_sub, project[fid]]; continue
        r[0] = min(r[0], ts); r[1] = max(r[1], a); r[2] = max(r[2], b); r[3] = max(r[3], c); r[4] = max(r[4], o)
        if r[5] and not is_sub: r[5], r[6] = False, project[fid]
    days = {}
    for ts, a, b, c, o, is_sub, proj in seen.values():
        try: day = datetime.fromisoformat(ts.replace("Z", "+00:00")).astimezone(tz).date()
        except ValueError: continue
        if day < since: continue
        d = days.setdefault(day, dict(main=0.0, sub=0.0, calls=0, input=0, cacheWrite=0, cacheRead=0, output=0, projects=collections.Counter()))
        w = a + 1.25 * b + 0.1 * c + 5 * o
        d["sub" if is_sub else "main"] += w; d["projects"][proj] += w
        d["calls"] += 1; d["input"] += a; d["cacheWrite"] += b; d["cacheRead"] += c; d["output"] += o
    return [dict(date=str(k), weighted=round(v["main"] + v["sub"]), main=round(v["main"]), sub=round(v["sub"]), calls=v["calls"], input=v["input"],
                 cacheWrite=v["cacheWrite"], cacheRead=v["cacheRead"], output=v["output"],
                 projects={n: round(x) for n, x in v["projects"].most_common()}) for k, v in sorted(days.items())]


def gemini_days(root, tz, since, now):
    days = {}
    for p in glob.glob(os.path.join(root, "*.prompt.txt")):
        base = p[:-len(".prompt.txt")]
        try: t = datetime.strptime(os.path.basename(base)[:15], "%Y%m%d-%H%M%S").astimezone()    # 文件名是这台机器的本地时间
        except ValueError: continue
        try: j = json.loads(open(base + ".json", encoding="utf-8").read().strip().splitlines()[-1])
        except (OSError, ValueError, IndexError): j = None
        if not isinstance(j, dict):
            if now - t < timedelta(hours=1): continue       # 多半还在跑，不算失败
            j = {}
        day = t.astimezone(tz).date()
        if day < since: continue
        d = days.setdefault(day, [0, 0, 0.0]); d[0] += 1; d[1] += j.get("status") == "SUCCESS"; d[2] += float(j.get("duration_seconds") or 0)
    return [dict(date=str(k), calls=n, ok=ok, failed=n - ok, seconds=round(s)) for k, (n, ok, s) in sorted(days.items())]


LEDGER = ["日期", "资源", "数量", "余额", "项目", "警告"]


def ledger(path):
    """手记账 资源账.csv；没有这个文件 = 没记"""
    if not os.path.exists(path): return None
    out = []
    with open(path, encoding="utf-8-sig", newline="") as f:
        for n, r in enumerate(csv.DictReader(f), 2):
            day, res = (r.get("日期") or "").strip(), (r.get("资源") or "").strip()
            if not F.parse_date(day) or not res: print(f"资源账第 {n} 行看不懂，跳过", file=sys.stderr); continue
            e = dict(date=day, resource=res, project=(r.get("项目") or "").strip(), warning=(r.get("警告") or "").strip() in ("有", "是", "1"))
            for k, name in (("amount", "数量"), ("balance", "余额")):
                v = (r.get(name) or "").strip()
                if v:
                    try: e[k] = float(v)
                    except ValueError: print(f"资源账第 {n} 行的{name}不是数字，当没记", file=sys.stderr)
            out.append(e)
    return dict(through=max(e["date"] for e in out), entries=out) if out else None


def shanshilu(lib, stamp):
    """各城市的档案：几处、去过几处、有封面几处、各状态几处（口径同 shanshi-progress）"""
    cities = collections.OrderedDict()
    for p in sorted(glob.glob(os.path.join(lib, "地点", "*", "档案.md"))):
        with open(p, encoding="utf-8") as f: t = f.read()
        i = F.front(t, "id"); part = [x.strip() for x in F.front(t, "region").split("·")]; status = F.front(t, "status")
        if status not in ("听说", "功课", "到过", "完整"): status = "没写"
        c = cities.setdefault("登封" if i.startswith("DF") else part[1] if len(part) > 1 else "其他", dict(total=0, visited=0, covers=0, states=collections.Counter()))
        c["total"] += 1; c["visited"] += status in ("到过", "完整"); c["states"][status] += 1
        c["covers"] += bool(i) and os.path.exists(os.path.join(lib, "封面", f"{i}-AI.png"))
    return dict(at=stamp, cities=[dict(name=k, **v) for k, v in cities.items()]) if cities else None


def machine_name():
    """这台电脑的型号名（Mac mini / MacBook Pro……），读不出返回空"""
    if os.environ.get("BOARD_TEST_MACHINE"): return os.environ["BOARD_TEST_MACHINE"]      # 只给测试用
    try:
        out = subprocess.run(["/usr/sbin/system_profiler", "SPHardwareDataType", "-json"], capture_output=True, text=True, timeout=20).stdout
        return json.loads(out)["SPHardwareDataType"][0]["machine_name"]
    except (OSError, ValueError, KeyError, IndexError, subprocess.SubprocessError): return ""


def merge_quota(old, week, five, now_text):
    """每周和 5 小时分开存，各带看到的时间；这次没传的那个留着上次的。week / five = (百分比, 重置时间) 或 None"""
    old = old if isinstance(old, dict) else {}; q = {}
    for name, new in (("week", week), ("fiveHour", five)):
        last = {k: old.get(name + k) for k in ("Percent", "Resets", "At")}
        last["At"] = last["At"] or old.get("at")          # 早一版只有一个共用的时间
        if new:
            # 没说几号重置：上次记的还没到，就还是它
            resets = new[1] or (last["Resets"] if (last["Resets"] or "") > now_text else None)
            last = dict(Percent=new[0], Resets=resets, At=now_text)
        if last["Percent"] is not None: q.update({name + k: v for k, v in last.items() if v is not None})
    return q


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--vault"); ap.add_argument("--out"); ap.add_argument("--timezone", help="默认读 派活/看板.json"); ap.add_argument("--days", type=int, default=60)
    ap.add_argument("--claude-logs", default="~/.claude/projects"); ap.add_argument("--gemini-logs", default="~/.cache/agy-ask")
    ap.add_argument("--shanshilu", default="~/Desktop/SharedDocs/访古"); ap.add_argument("--cache", default="~/.cache/lifeos-board/usage.sqlite")
    ap.add_argument("--keywords", default=os.path.join(HERE, "项目关键词.json"));
    ap.add_argument("--now", help="测试用：当成这个时刻（世界时 ISO）")
    ap.add_argument("--week-percent", type=float); ap.add_argument("--week-resets"); ap.add_argument("--five-percent", type=float); ap.add_argument("--five-resets"); ap.add_argument("--quota-at")
    a = ap.parse_args(argv); x = os.path.expanduser
    if not a.vault and not a.out: ap.error("要写 --vault 或 --out")
    out = x(a.out) if a.out else os.path.join(x(a.vault), "派活", "数据", "用量.json")
    machine = machine_name(); board = os.path.join("派活", "数据", "用量.json")
    if machine != "Mac mini" and os.path.realpath(out).endswith(os.sep + board):
        sys.exit(f"没写：这台是“{machine or '认不出的电脑'}”，不是 Mac mini，不覆盖看板的用量.json。要单独存一份就加 --out 另一个文件")
    zone = a.timezone or F.board_timezone(x(a.vault) if a.vault else None)
    tz = ZoneInfo(zone); t0 = time.time()
    now = datetime.fromisoformat(a.now) if a.now else datetime.now(timezone.utc)
    stamp = f"{now.astimezone(tz):%Y-%m-%d %H:%M}"; since = now.astimezone(tz).date() - timedelta(days=a.days - 1)
    for k in ("week_percent", "five_percent"):
        v = getattr(a, k)
        if v is not None and not 0 <= v <= 100: ap.error("百分比要在 0 到 100")
    if (a.week_resets and a.week_percent is None) or (a.five_resets and a.five_percent is None): ap.error("写了重置时间，也要写百分比")
    for k in ("week_resets", "five_resets", "quota_at"):
        v = getattr(a, k)
        if v and not (F.parse_date(v) and " " in v): ap.error(f"--{k.replace('_', '-')} 要写成 \"2026-12-28 05:00\"")

    result = dict(version=1, generated=stamp, machine=machine, timezone=zone)
    if os.path.isdir(x(a.claude_logs)):
        with open(x(a.keywords), encoding="utf-8") as f: conf = json.load(f)
        db = open_cache(x(a.cache)); n, size = scan_claude(db, x(a.claude_logs))
        result["claude"] = dict(through=stamp, days=claude_days(db, conf, tz, since)); db.close()
        print(f"Claude：读了 {n} 个有变化的日志，{size / 1e6:.0f} MB")
    try: old = F.load(out).get("quota")       # 上一次的快照留着，时间写在里面
    except (OSError, ValueError, AttributeError): old = None
    pair = lambda p, r: (p, r) if p is not None else None
    q = merge_quota(old, pair(a.week_percent, a.week_resets), pair(a.five_percent, a.five_resets), a.quota_at or stamp)
    if q: result["quota"] = q
    if os.path.isdir(x(a.gemini_logs)): result["gemini"] = dict(through=stamp, days=gemini_days(x(a.gemini_logs), tz, since, now))
    if a.vault:
        l = ledger(os.path.join(x(a.vault), "派活", "数据", "资源账.csv"))
        if l: result["ledger"] = l
    s = shanshilu(x(a.shanshilu), stamp)
    if s: result["shanshilu"] = s
    F.write_atomic(out, json.dumps(result, ensure_ascii=False, indent=1) + "\n")
    print(f"写好 {out}（{time.time() - t0:.1f} 秒）")


if __name__ == "__main__": main()
