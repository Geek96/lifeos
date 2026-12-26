"""推进图的读取、校验、原子写入。规则和 App 里的 LifeOSCore/BoardFlow.swift 一致（改一边要改另一边）。"""
import json, os, re, sys, tempfile
from datetime import datetime
from zoneinfo import ZoneInfo

STATES = ("没开始", "在做", "做完", "不做了")
YOU = ("你", "用户", "我")
AGENT = ("后台", "总管", "Claude", "Gemini", "agent")
STATUS = ("在用", "收起", "完成")
FINISHED = ("做完", "不做了")
MAX_STEPS, NICE_STEPS = 200, 20
DATE = re.compile(r"^\d{4}-\d{2}-\d{2}( \d{2}:\d{2})?$")


def parse_date(s):
    if not isinstance(s, str) or not DATE.match(s): return None
    try: return datetime.strptime(s, "%Y-%m-%d %H:%M" if " " in s else "%Y-%m-%d")
    except ValueError: return None


def device_timezone():
    """这台机器的时区名"""
    name = os.environ.get("TZ") or os.path.realpath("/etc/localtime").split("/zoneinfo/")[-1]
    try: ZoneInfo(name); return name
    except (ValueError, OSError, KeyError): return "UTC"


def board_timezone(vault):
    """看板的时区：派活/看板.json 的 timezone；没有这个文件或写错，用这台机器的（规则同 LifeOSCore/BoardClock.swift）"""
    p = os.path.join(vault, "派活", "看板.json") if vault else None
    if not p or not os.path.exists(p): return device_timezone()
    try:
        name = load(p)["timezone"]
        if "/" not in name: raise ValueError(name)
        ZoneInfo(name); return name
    except (OSError, ValueError, KeyError, TypeError):
        d = device_timezone(); print(f"看板.json 的时区看不懂，先按这台机器的 {d}", file=sys.stderr); return d


def read_raw(path):
    """原样读，不动换行符"""
    with open(path, encoding="utf-8", newline="") as f: return f.read()


def add_progress(card, line):
    """在“## 进展记录”最上面加一行；没有这一节就在末尾新建。代码块里的标题不算，换行符跟着原文，其他内容一字不动"""
    nl = "\r\n" if "\r\n" in card else "\n"
    lines = card.splitlines(keepends=True)
    fences = [i for i, l in enumerate(lines) if l.strip().startswith("```")]
    code = {i for a, b in zip(fences[::2], fences[1::2]) for i in range(a, b + 1)}       # 没配上对的 ``` 当普通文字，和 App 一样
    at = next((i for i, l in enumerate(lines) if i not in code and l.startswith("## ") and l[3:].strip() == "进展记录"), None)
    if at is None:
        gap = "" if not card else nl if card.endswith(("\n", "\r")) else nl * 2
        return card + gap + "## 进展记录" + nl + line + nl
    if not lines[at].endswith(("\n", "\r")): lines[at] += nl
    at += 1
    while at < len(lines) and not lines[at].strip(): at += 1
    if not lines[at - 1].endswith(("\n", "\r")): lines[at - 1] += nl
    # 标题下只有空行、马上又是下一节：加在标题后面，空行留在新的一行后面
    if at < len(lines) and lines[at].startswith("#"):
        while not lines[at - 1].strip(): at -= 1
    lines.insert(at, line + nl); return "".join(lines)


def load(path):
    with open(path, encoding="utf-8") as f: return json.load(f)


def check(flow, projects=None):
    """返回 (错误, 提醒)。错误要改好才能写；提醒不拦。projects 给了就核对项目卡标题。"""
    err, warn = [], []
    if not isinstance(flow, dict): return ["最外层应该是 { … }"], []
    if flow.get("version", 1) != 1: err.append(f"version 只认 1，写的是 {flow.get('version')}")
    for k in ("title", "project", "goal"):
        if not isinstance(flow.get(k), str) or not flow[k].strip(): err.append(f"没写 {k}")
    if flow.get("status", "在用") not in STATUS: err.append(f"status 只能是 {' / '.join(STATUS)}")
    if not parse_date(flow.get("updated")): err.append("updated 要写成 2026-12-26 21:36")
    if projects is not None and flow.get("project") and flow["project"] not in projects:
        err.append(f"没有标题叫“{flow['project']}”的项目卡（要一字不差）")
    steps = flow.get("steps")
    if not isinstance(steps, list) or not steps: return err + ["steps 是空的"], warn
    if len(steps) > MAX_STEPS: return err + [f"有 {len(steps)} 步，太多了"], warn
    if len(steps) > NICE_STEPS: warn.append(f"有 {len(steps)} 步，超过 {NICE_STEPS} 步，建议拆成两张图")
    ids = {}
    for n, s in enumerate(steps, 1):
        if not isinstance(s, dict): err.append(f"第 {n} 个步骤不是 {{ … }}"); continue
        i = s.get("id")
        if isinstance(i, bool) or not isinstance(i, (int, str)) or not str(i).strip(): err.append(f"第 {n} 个步骤没有编号"); continue
        i = str(i).strip(); who = f"{i} 号"
        if i in ids: err.append(f"有两步都是 {who}"); continue
        ids[i] = s
        for k, name in (("title", "名字"), ("goal", "目标"), ("doneWhen", "怎样算做完")):
            if not isinstance(s.get(k), str) or not s[k].strip(): err.append(f"{who} 没写{name}（{k}）")
        if isinstance(s.get("title"), str) and len(s["title"]) > 12: warn.append(f"{who} 的名字超过 12 个字，图上会被截短")
        if s.get("who") not in YOU + AGENT: err.append(f"{who} 的 who 要写“你”或“后台”")
        if s.get("state") not in STATES: err.append(f"{who} 的 state 只能是 {' / '.join(STATES)}")
        for k in ("after", "better"):
            v = s.get(k, [])
            if not isinstance(v, list) or any(isinstance(x, bool) or not isinstance(x, (int, str)) for x in v): err.append(f"{who} 的 {k} 要写成编号的列表")
        m = s.get("minutes")
        if m is not None and (isinstance(m, bool) or not isinstance(m, (int, float)) or not 0 < m < 1e6): err.append(f"{who} 的 minutes 要写分钟数")
        elif m is None and s.get("state") not in FINISHED: warn.append(f"{who} 没估时间")
        for k in ("start", "end", "due"):
            if s.get(k) not in (None, "") and not parse_date(s[k]): err.append(f"{who} 的 {k} 日期写得不对：{s[k]}")
        a, b = parse_date(s.get("start")), parse_date(s.get("end"))
        if a and b and b < a and not (b.date() == a.date() and " " not in s["end"]): err.append(f"{who} 完成早于开始")
        if s.get("end") and s.get("state") not in FINISHED: err.append(f"{who} 写了完成日期，状态却是“{s.get('state')}”")
    if err: return err, warn
    after = {i: [str(x) for x in s.get("after", [])] for i, s in ids.items()}
    better = {i: [str(x) for x in s.get("better", [])] for i, s in ids.items()}
    for i in ids:
        for x in after[i] + better[i]:
            if x not in ids: err.append(f"{i} 号的前置 {x} 号不在图里")
    if err: return err, warn
    loop = find_cycle({i: after[i] + better[i] for i in ids})
    if loop: return err + ["绕成了圈：" + " → ".join(loop)], warn
    for i, s in ids.items():
        if s["state"] == "做完":
            for x in after[i]:
                if ids[x]["state"] not in FINISHED: warn.append(f"{i} 号写着做完了，它前面的 {x} 号还没做完")
    return err, warn


def find_cycle(pre):
    """pre：编号 → 前置编号。有圈返回圈上的编号（首尾相同，按先后），没有返回 None。不用递归。"""
    color, cycle = {}, None
    for root in pre:
        if color.get(root): continue
        stack = [(root, iter(pre[root]))]; color[root] = 1
        while stack:
            u, it = stack[-1]
            v = next(it, None)
            if v is None: color[u] = 2; stack.pop(); continue
            if color.get(v) == 1:
                path = [x for x, _ in stack]
                return (path[path.index(v):] + [v])[::-1]
            if not color.get(v): color[v] = 1; stack.append((v, iter(pre[v])))
    return None


def waiting_for(flow, step):
    ids = {str(s["id"]): s for s in flow["steps"]}
    return [str(x) for x in step.get("after", []) if ids[str(x)]["state"] not in FINISHED]


def dump(flow):
    """一步一行，改一步只动一行，好看差别"""
    head = {k: v for k, v in flow.items() if k != "steps"}
    lines = [f"  {json.dumps(k, ensure_ascii=False)}: {json.dumps(v, ensure_ascii=False)}," for k, v in head.items()]
    steps = ",\n".join("    " + json.dumps(s, ensure_ascii=False) for s in flow["steps"])
    return "{\n" + "\n".join(lines) + '\n  "steps": [\n' + steps + "\n  ]\n}\n"


def write_atomic(path, text):
    """同一个文件夹里先写临时文件再替换，读的人只会看到旧的或新的"""
    d = os.path.dirname(os.path.abspath(path)); os.makedirs(d, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".board-", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as f:
            f.write(text); f.flush(); os.fsync(f.fileno())
        os.chmod(tmp, 0o644); os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp): os.unlink(tmp)
        raise


def front(text, key):
    """frontmatter 里的一个字段"""
    m = re.match(r"---\n(.*?)\n---(\n|$)", text.replace("\r\n", "\n"), re.S)
    m = m and re.search(rf"^{re.escape(key)}: *(.*)$", m[1], re.M)
    return m[1].strip().strip('"') if m else ""


def project_cards(vault):
    """项目卡标题 → 路径（跳过同步冲突副本）"""
    d, out = os.path.join(vault, "派活", "项目"), {}
    for f in sorted(os.listdir(d)) if os.path.isdir(d) else []:
        if not f.endswith(".md") or f.startswith(".") or ".sync-conflict-" in f: continue
        p = os.path.join(d, f)
        with open(p, encoding="utf-8") as h: t = front(h.read(), "title")
        out[t or f[:-3]] = p
    return out
