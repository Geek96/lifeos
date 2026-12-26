import Foundation
import Testing
@testable import LifeOSCore

// 看板 v2（0.5.0）：首页、推进图、阅读、用量

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return c
}()
private func at(_ s: String) -> Date { DateText.parse(s, calendar: cal)! }
private let now = at("2026-12-26 21:36")

private func project(_ title: String, _ body: String, status: String = "进行中") -> BoardProject {
    BoardProject.parse(text: "---\ntype: project-board\ntitle: \(title)\nstatus: \(status)\nsummary: 一句现状\n---\n\(body)",
                       fileURL: URL(fileURLWithPath: "/v/派活/项目/\(title).md"))!
}
private func todo(_ s: String) -> BoardTodo { BoardTodo.parse(s, project: "P", projectID: "p", calendar: cal) }
private func flow(_ steps: [FlowStep]) -> FlowAnalysis { FlowAnalysis(BoardFlow(name: "f", title: "f", steps: steps)) }
private func s(_ id: Int, _ after: [Int] = [], soft: [Int] = [], who: FlowOwner = .agent, _ state: FlowState = .todo, min: Int? = 10) -> FlowStep {
    FlowStep(id: "\(id)", title: "步\(id)", owner: who, after: after.map(String.init), better: soft.map(String.init), state: state, estimate: min)
}
private func sample() throws -> BoardFlow {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardizedFileURL
    return BoardFlow.parse(data: try Data(contentsOf: root.appendingPathComponent("Scripts/board/examples/派活/推进/登封上线.json")), name: "登封上线", calendar: cal)
}

@Suite struct BoardTodoTests {
    @Test func oldLinesStillWork() {
        let t = todo("✍️ 看[网站评审](<派活/草案/山石录-网站评审（合并，12-26）.md>)，回：先做三页样板行不行；能不能再借")
        #expect(t.size == .short)
        #expect(t.deadline == nil && !t.waitsOnUser && t.minutes == nil && t.refs.isEmpty)
        #expect(t.title == "看网站评审")
        #expect(t.detail.hasPrefix("先做三页样板"))
        #expect(t.markdown.contains("](<派活/草案/"))
        #expect(todo("没有图标的老写法").title == "没有图标的老写法")
        #expect(todo("✍ 少了变体选择符").size == .short)
        #expect(todo("⏳ 1-4 起：看候补").size == .blocked)
    }

    @Test func tags() {
        let t = todo("⚡ 约明早去机场的车〔时限 2026-12-26 22:00〕〔5 分钟〕")
        #expect(t.deadline == at("2026-12-26 22:00") && t.deadlineHasTime && t.minutes == 5)
        #expect(t.title == "约明早去机场的车" && t.effortLabel == "约 5 分钟")
        let d = todo("买年卡 〔时限 2026-12-31 前〕")
        #expect(d.deadline == at("2026-12-31 23:59:59") && !d.deadlineHasTime)
        let b = todo("看评审〔挡着 登封上线#12、#13〕〔等你〕")
        #expect(b.waitsOnUser && b.refs == [FlowRef(flow: "登封上线", step: "12"), FlowRef(flow: "登封上线", step: "13")])
    }

    @Test func brokenTagsAreNotLost() {
        #expect(todo("做事〔时限 明天〕").badDeadline == "明天")
        #expect(todo("做事〔时限 明天〕").title == "做事")
        #expect(todo("正文里〔别的括号〕留着").title == "正文里〔别的括号〕留着")
        #expect(todo("没闭合〔时限 2026").title == "没闭合〔时限 2026")
        #expect(todo("〔挡着 〕x").waitsOnUser)
        #expect(todo("").title == "")
    }

    @Test func onlyOpenOnesInSection() {
        let p = project("A", "## 要你做的\n- [ ] ⚡ 一\n- [x] 二\n- [ ] ⚡ 一\n说明\n\n## 进展记录\n- [ ] 不是待办")
        let list = BoardTodo.open(in: p, calendar: cal)
        #expect(list.map(\.title) == ["一", "一"])
        #expect(Set(list.map(\.id)).count == 2)
        #expect(BoardTodo.open(in: project("要你做的", "## 要你做的\n- [ ] 重复"), calendar: cal).isEmpty)
    }

    @Test func plainText() {
        #expect(PlainText.strip("**粗** `码` ![图](a.png) [字](x(1).md)尾") == "粗 码 图 字尾")
        #expect(PlainText.strip("[没闭合](x") == "[没闭合](x")
        #expect(PlainText.headline("定：以后").title == "定：以后")
        #expect(PlainText.headline("看它（两段：谈成、谈崩）：脸顺不顺").title == "看它（两段：谈成、谈崩）")
        let long = PlainText.headline("定了去登封的话，12-31 前在微信“嵩山旅游”看看年卡（外地 100 元；含少林）；付款前看清规则")
        #expect(long.title == "定了去登封的话，12-31 前在微信“嵩山旅游”看看年卡" && long.detail == "（外地 100 元；含少林）；付款前看清规则")
    }
}

@Suite struct BoardHomeTests {
    @Test func buildsSections() throws {
        let f = try sample()
        let shan = project("山石录（访古）", """
        ## 要你做的
        - [ ] ⚡ 约车〔时限 2026-12-26 22:00〕
        - [ ] ⚡ 过期的〔时限 2026-12-25〕
        - [ ] ✍️ 看网站评审〔挡着 登封上线#12〕
        - [ ] ⚡ 随便什么时候做
        - [ ] ⏳ 等条件〔等你〕

        ## 进展记录
        - 2026-12-26 晚 **新添** 6 份档案。后面还有
        - 2026-12-26 下午 旧一点的
        - 2026-12-22 更早
        - 2027-01-04 写错的将来
        - 没有日期的一条
        """)
        let quiet = project("安静", "## 进展记录\n- 2026-12-01 很久以前")
        let decision = try #require(BoardDecision.parse(text: "---\ntype: decision\ntitle: 定一件\nstate: 等你\neffort: ⚡\n---\n## 总管建议\n照做。", fileURL: URL(fileURLWithPath: "/d.md")))
        let h = BoardHome.build(projects: [shan, quiet], decisions: [decision], flows: [f], now: now, calendar: cal)
        #expect(h.timed.map(\.title) == ["约车"])
        #expect(h.expired.map(\.title) == ["过期的"])
        // 5 号没有待办说到，自己列出来；6 号已经有“看网站评审”（挡着 12）；7 号可选，不催
        #expect(h.waiting.map(\.title) == ["定收录标准", "看网站评审", "定一件"])
        #expect(h.waiting[0].blocks == 7 && h.waiting[1].blocks == 6)
        #expect(h.rest.map(\.title) == ["随便什么时候做", "等条件"])
        #expect(h.moving.map(\.project.title) == ["山石录（访古）"] && h.quiet.map(\.project.title) == ["安静"])
        let p = h.moving[0]
        #expect(p.latest == "新添 6 份档案")
        #expect(p.days == [false, false, true, false, false, false, true])
        #expect(p.flowName == "登封上线" && p.flowDone == 6 && p.flowTotal == 20 && !p.flowStale)
        #expect(h.quiet[0].latest == "很久以前")
    }

    @Test func nothingIsDropped() {
        let lines = (1...30).map { "- [ ] 事\($0)号啊〔时限 2027-01-\(String(format: "%02d", $0))〕" } + (1...9).map { "- [ ] 等\($0)号啊〔等你〕" } + ["- [ ] 普通"]
        let h = BoardHome.build(projects: [project("A", "## 要你做的\n" + lines.joined(separator: "\n"))], decisions: [], flows: [], now: now, calendar: cal)
        #expect(h.timed.count == 5 && h.waiting.count == 5 && h.waitingMore.count == 4)
        #expect(h.timed.count + h.waiting.count + h.waitingMore.count + h.rest.count == 40)
        #expect(h.attentionCount == 39)
        #expect(h.rest.first?.title == "事6号啊")
        #expect(h.restGroups.count == 1)
    }

    @Test func emptyAndStale() throws {
        let h = BoardHome.build(projects: [], decisions: [], flows: [], now: now, calendar: cal)
        #expect(h == BoardHome())
        var f = try sample()
        f.updated = at("2026-12-22 10:00")
        let p = project("山石录（访古）", "## 进展记录\n- 2026-12-26 新")
        #expect(BoardHome.build(projects: [p], decisions: [], flows: [f], now: now, calendar: cal).moving[0].flowStale)
        #expect(BoardHome.build(projects: [project("B", "")], decisions: [], flows: [], now: now, calendar: cal).quiet[0].latest == "一句现状")
    }

    @Test func progressLines() {
        func t(_ s: String) -> String? { ProgressEntry.parse(s, calendar: cal)?.text }
        #expect(t("2026-12-26 晚 **做了**") == "**做了**" && t("2026-12-24 12:30 看截图") == "看截图" && t("2026-12-26：晚上：到家") == "到家")
        #expect(t("2026-12-26 晚饭后走走") == "晚饭后走走" && t("2026-12-26 夜里") == "夜里")
        for bad in ["2026-02-30 x", "2026-13-01 x", "二〇二六年 x", "2026-1-1 x", "2026-12-26", "", "2026-12-26 晚"] { #expect(t(bad) == nil, "\(bad)") }
    }

    @Test func projectBodyKeepsEveryLine() {
        let body = "开头\n## 要你做的\n- [ ] 一\n\n## 进展记录\n- 2026-12-26 新\n  补充\n- 2026-12-24 三天内\n- 2026-12-20 旧\n  旧的补充\n```\n## 不是标题\n```\n## 空的"
        let s = ProjectSection.split(body)
        #expect(s.map(\.title) == ["", "要你做的", "进展记录", "空的"])
        #expect(s.flatMap(\.lines).count + 3 == body.components(separatedBy: "\n").count)
        let (recent, older) = s[2].recentProgress(calendar: cal)
        #expect(recent == ["- 2026-12-26 新", "  补充", "- 2026-12-24 三天内"] && older.first == "- 2026-12-20 旧" && recent.count + older.count == s[2].lines.count)
        let many = ProjectSection(title: "进展记录", lines: (0..<30).map { "- 2026-12-26 第\($0)条" }).recentProgress(calendar: cal)
        #expect(many.recent.count == 12 && many.older.count == 18)
        #expect(ProjectSection(title: "进展记录", lines: ["没日期"]).recentProgress(calendar: cal).older.isEmpty)
    }

    /// 真卡片大小（几百条进展、上百条待办）也要快：首页每次重画都会算
    @Test func homeIsFast() {
        let body = "## 要你做的\n" + (0..<120).map { "- [ ] ✍️ 看[稿子\($0)](<派活/草案/稿子（合并，12-26）\($0).md>)，回：先做三页样板行不行；能不能再借〔时限 2026-12-2\($0 % 9)〕" }.joined(separator: "\n")
            + "\n## 进展记录\n" + (0..<400).map { "- 2026-12-2\($0 % 7) 下午 做了第 \($0) 件事，`代码` 和 **重点**。后面还有一句" }.joined(separator: "\n")
        let ps = (0..<12).map { project("项目\($0)", body) }
        let t = Date()
        _ = BoardHome.build(projects: ps, decisions: [], flows: [], now: now, calendar: cal)
        let used = Date().timeIntervalSince(t)
        print("首页 12 个项目 × 520 行：\(Int(used * 1000)) 毫秒（未优化）")
        #expect(used < 5)
    }

    @Test func versionGoesToProject() {
        let ps = ["山石录进度", "山石录（访古）", "LifeOS 手机 App", "d20"].map { project($0, "") }
        func card(_ t: String) -> AppVersionCard { AppVersionCard.parse(text: "---\ntype: app-version\ntitle: \(t)\nversion: 1.0\n---\n", fileURL: URL(fileURLWithPath: "/x.md"))! }
        #expect(card("山石录").project(in: ps)?.title == "山石录（访古）")
        #expect(card("LifeOS").project(in: ps)?.title == "LifeOS 手机 App")
        #expect(card("d20").project(in: ps)?.title == "d20")
        #expect(card("ScanOS").project(in: ps) == nil)
    }
}

@Suite struct BoardFlowTests {
    @Test func sampleMatchesPlan() throws {
        let a = FlowAnalysis(try sample())
        func ids(_ p: FlowPhase) -> [String] { a.indices(p).map { a.steps[$0].id } }
        #expect(a.issues.isEmpty)
        #expect(ids(.yours) == ["5", "6", "7"] && ids(.agentReady) == ["14"] && ids(.done).count == 6 && ids(.waiting).count == 10)
        #expect(a.criticalPath.map { a.steps[$0].id } == ["6", "12", "16", "17", "19", "20"])
        #expect(a.criticalMinutes == 315)
        #expect(a.steps.indices.filter { a.optional[$0] }.map { a.steps[$0].id } == ["7", "13", "14", "15"])
        #expect(a.layers[a.step("16")!] > a.layers[a.step("15")!])
        #expect(a.blockedCount[a.step("5")!] == 7)
        #expect(a.waitingFor(a.step("12")!).map { a.steps[$0].id } == ["6"])
        #expect(a.related(to: a.step("13")!).contains(a.step("20")!))
    }

    @Test func criticalPathTakesLongestNotMostSteps() {
        let a = flow([s(1, [], .done), s(2, [1], min: 100), s(3, [1], min: 10), s(4, [3], min: 10), s(5, [2, 4], min: 5)])
        #expect(a.criticalPath == [1, 4] && a.criticalMinutes == 105)
        // 估时不够八成就不标
        let b = flow([s(1, min: nil), s(2, [1])])
        #expect(b.criticalPath.isEmpty && b.criticalNote?.contains("没估时间") == true)
        #expect(flow([s(1, [], .done)]).criticalNote == "都做完了")
    }

    @Test func cycles() {
        let a = flow([s(1), s(2, [1, 4]), s(3, [2]), s(4, [3]), s(5, [4])])
        #expect(Set(a.cycle) == [1, 2, 3])
        #expect(a.phases[1] == .broken && a.phases[4] == .waiting && a.phases[0] == .agentReady)
        #expect(a.criticalPath.isEmpty)
        #expect(a.issues.contains { $0.text.contains("绕成了圈") })
        #expect(FlowLayout.make(a, width: 320, minNode: 70, maxNode: 100).nodes.count == 5)
        let me = flow([s(1, [1])])
        #expect(me.phases[0] == .broken && me.issues[0].text.contains("自己"))
        #expect(FlowLayout.make(me, width: 320, minNode: 70, maxNode: 100).nodes.count == 1)
        // 两个互不相干的圈也不会有哪步被判成能开工
        let two = flow([s(1, [2]), s(2, [1]), s(3, [4]), s(4, [3])])
        #expect(!two.phases.contains(.agentReady))
    }

    @Test func missingPrerequisiteNeverReady() {
        let a = flow([s(1, [99], who: .you), s(2, soft: [98])])
        #expect(a.phases == [.broken, .agentReady])
        #expect(a.issues.count == 2 && a.criticalPath.isEmpty)
    }

    @Test func droppedAndSoftDoNotBlock() {
        let a = flow([s(1, [], .dropped), s(2), s(3, [1], soft: [2], who: .you)])
        #expect(a.phases[2] == .yours && a.optional[1] && !a.optional[2])
        let early = flow([s(1), s(2, [1], .done)])
        #expect(early.issues.contains { $0.text.contains("还没做完") && !$0.blocking })
    }

    @Test func badFiles() {
        func p(_ t: String) -> BoardFlow { BoardFlow.parse(data: Data(t.utf8), name: "x", calendar: cal) }
        for t in ["", "{", "[]", "3", "{}", #"{"steps":{}}"#, #"{"version":9,"steps":[]}"#] { #expect(p(t).problem != nil, "\(t)") }
        #expect(p(#"{"steps":[]}"#).problem == nil)
        #expect(FlowAnalysis(p(#"{"steps":[]}"#)).criticalNote == "还没有步骤")
        #expect(BoardFlow.parse(data: Data([0xff, 0xfe, 0x00]), name: "x").problem != nil)
        let f = p(#"{"steps":[1,{"title":"没编号"},{"id":1,"title":"甲","who":"你","state":"快了","minutes":-3,"end":"明天"},{"id":"1","title":"重"},{"id":2,"title":"乙","who":"谁","state":"做完","after":"1"},{"id":3,"who":"你","state":"没开始","after":[1,1,2],"minutes":true}]}"#)
        #expect(f.steps.map(\.id) == ["1", "2", "3"] && f.steps[2].after == ["1", "2"])
        #expect(f.steps.allSatisfy { $0.estimate == nil })
        let a = FlowAnalysis(f)
        #expect(a.phases == [.broken, .broken, .waiting])
        #expect(a.issues.count >= 7)
        #expect(p(#"{"steps":[\#((0..<201).map { "{\"id\":\($0)}" }.joined(separator: ","))]}"#).problem != nil)
    }

    @Test func layoutFitsAndDoesNotOverlap() throws {
        let a = FlowAnalysis(try sample())
        for width in [240.0, 311, 335, 700, 1100] {
            for minNode in [60.0, 100, 160] {
                let l = FlowLayout.make(a, width: width, minNode: minNode, maxNode: minNode * 1.6)
                #expect(l.nodes.count == 20 && Set(l.nodes.map(\.step)).count == 20)
                for r in 0..<l.rowCount {
                    let row = l.nodes.filter { $0.row == r }.sorted { $0.x < $1.x }
                    #expect(!row.isEmpty)
                    for n in row { #expect(n.x - n.width / 2 >= -0.01 && n.x + n.width / 2 <= width + 0.01) }
                    for (p, q) in zip(row, row.dropFirst()) { #expect(p.x + p.width / 2 <= q.x - q.width / 2 + 0.01) }
                }
                for line in l.lines {
                    // 线一行一行往下，中间经过的点不落在别的步骤身上
                    #expect(zip(line.points, line.points.dropFirst()).allSatisfy { $1.row == $0.row + 1 })
                    for p in line.points.dropFirst().dropLast() {
                        #expect(!l.nodes.contains { $0.row == p.row && abs($0.x - p.x) < $0.width / 2 - 0.01 })
                    }
                }
            }
        }
        #expect(FlowLayout.make(flow([]), width: 300, minNode: 60, maxNode: 80) == FlowLayout())
        #expect(FlowLayout.make(a, width: 0, minNode: 60, maxNode: 80).nodes.isEmpty)
    }

    @Test func bigChainIsFast() {
        let a = flow((0..<200).map { s($0, $0 == 0 ? [] : Array(max(0, $0 - 6)..<$0)) })
        #expect(a.criticalPath.count == 200)
        #expect(FlowLayout.make(a, width: 320, minNode: 60, maxNode: 80).rowCount == 200)
    }

    @Test func barsNeverInventDates() throws {
        let a = FlowAnalysis(try sample())
        #expect(a.bars(now: now).count == 5)
        #expect(a.undated(now: now).count == 15)
        var d = s(1, [], .doing); d.start = at("2026-12-25")
        var e = s(2); e.due = at("2026-12-30")
        let b = flow([d, e, s(3)]).bars(now: now)
        #expect(b.map(\.kind) == [.ongoing, .dueOnly] && b[0].end == now)
    }
}

@Suite struct BoardReadingTests {
    private func article(_ text: String, _ source: BoardArticle.Source) -> BoardArticle {
        let u = URL(fileURLWithPath: "/v/x.md")
        return BoardArticle.make(BoardDraft.parse(text: text, fileURL: u, modified: now), source: source, fields: Frontmatter.parse(text).fields)
    }

    @Test func kinds() {
        #expect(article("---\nstatus: 待你看\n---\n正文", .draft).kind == .decide)
        #expect(article("正文", .draft).kind == .decide)
        #expect(article("---\nstatus: 已看过\n---\n正文", .draft).kind == .browse)
        #expect(article("正文", .article).kind == .browse)
        #expect(article("---\nkind: 要你定\n---\n正文", .article).kind == .decide)
    }

    @Test func minutesAndMarks() {
        #expect(BoardArticle.readingMinutes("") == 1)
        #expect(BoardArticle.readingMinutes(String(repeating: "字", count: 2400)) == 6)
        #expect(BoardArticle.readingMinutes("![很长的说明](a.png)\n" + String(repeating: "word ", count: 600)) == 3)
        var m = ReadingMarks()
        let a = article("一", .article), b = article("二", .article)
        m.set(a, read: true)
        #expect(m.isRead(a) && !m.isRead(b) && m.changedSinceRead(b))
        m.set(a, read: false)
        #expect(!m.isRead(a) && !m.changedSinceRead(b))
    }

    @Test func imagesStayInVault() throws {
        #expect(MarkdownImage.parse("![首页](<../资料/样 稿（1）.png>)") == MarkdownImage(alt: "首页", target: "../资料/样 稿（1）.png"))
        #expect(MarkdownImage.parse("![a](b%20c.png)")?.target == "b c.png")
        #expect(MarkdownImage.parse("前面有字 ![a](b.png)") == nil && MarkdownImage.parse("[a](b.png)") == nil && MarkdownImage.parse("![a](") == nil)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let v = tmp.appendingPathComponent("vault"), doc = v.appendingPathComponent("派活/草案/x.md")
        for d in ["派活/草案", "派活/资料"] { try FileManager.default.createDirectory(at: v.appendingPathComponent(d), withIntermediateDirectories: true) }
        try Data([1]).write(to: v.appendingPathComponent("派活/资料/a.png"))
        try Data([1]).write(to: tmp.appendingPathComponent("外面.png"))
        try FileManager.default.createSymbolicLink(at: v.appendingPathComponent("派活/资料/link.png"), withDestinationURL: tmp.appendingPathComponent("外面.png"))
        #expect(MarkdownImage.resolve("../资料/a.png", document: doc, vault: v) != nil)
        #expect(MarkdownImage.resolve("派活/资料/a.png", document: doc, vault: v) != nil)
        for bad in ["../../../外面.png", "../资料/link.png", "https://x.com/a.png", "/etc/hosts", "../资料/没有.png", "x.md"] {
            #expect(MarkdownImage.resolve(bad, document: doc, vault: v) == nil, "\(bad)")
        }
    }

    @Test func articleLinks() throws {
        let out = DraftLinks.rewriteTargets("看[长文](<派活/长文/讲 解.md>)")
        let url = try #require(URL(string: String(out.dropFirst(6).dropLast())))
        #expect(DraftLinks.articleName(from: url) == "讲 解" && DraftLinks.name(from: url) == nil && DraftLinks.referencePath(from: url) == nil)
        #expect(DraftLinks.articleName(fromTarget: "派活/长文/a/b.md") == nil)
    }
}

@Suite struct BoardUsageTests {
    private func parse(_ s: String) -> BoardUsage.Loaded { BoardUsage.parse(Data(s.utf8)) }

    @Test func compareWeeksWithoutZeroFilling() throws {
        let u = try #require(parse(#"""
        {"version":1,"timezone":"Asia/Shanghai","generated":"2026-12-26 21:36","claude":{"through":"2026-12-26 21:36","days":[
         {"date":"2026-12-19","weighted":100,"projects":{"主对话":100}},{"date":"2026-12-25","weighted":300,"projects":{"d20":200,"其他":100}},
         {"date":"2026-12-26","weighted":100,"projects":{"d20":40,"山石录":60}},{"date":"坏","weighted":1},{"date":"2026-12-20"}]},
         "gemini":{"days":[{"date":"2026-12-26","calls":4,"ok":3}]},"quota":{"at":"2026-12-26 21:36","weekPercent":22}}
        """#).value)
        let c = try #require(u.claudeComparison(now: now))
        #expect(c.days.count == 7 && c.days[6].value == 100 && c.days[6].previous == 100)
        #expect(c.days[0].value == nil)
        #expect(c.total == 400 && c.previousTotal == 100 && c.ratio == 4)
        #expect(u.claudeProjects(now: now).map(\.name) == ["d20", "山石录", "其他"])
        #expect(u.claudeProjects(now: now, limit: 1).last?.value == 160)
        #expect(u.geminiSuccess(now: now)?.ok == 3)
        #expect(u.quota?.week?.percent == 22 && u.quota?.week?.at == now && u.quota?.fiveHour == nil)
        #expect(u.ledger == nil && u.cities == nil && u.ledgerSummaries(now: now).isEmpty)
    }

    @Test func emptyAndBroken() throws {
        #expect(parse("").value == nil && parse("[]").value == nil && parse(#"{"version":2}"#).value == nil)
        let u = try #require(parse("{}").value)
        #expect(u.claudeComparison(now: now) == nil && u.geminiSuccess(now: now) == nil && u.claudeProjects(now: now).isEmpty)
        let e = try #require(parse(#"{"claude":{"days":[]}}"#).value?.claudeComparison(now: now))
        #expect(e.isEmpty && e.ratio == nil)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = BoardStore(vault: tmp)
        #expect(store.loadUsage() == .missing && store.loadFlows().isEmpty && store.loadArticles().isEmpty)
    }

    @Test func ledgerAndCities() throws {
        let u = try #require(parse(#"""
        {"timezone":"Asia/Shanghai","ledger":{"entries":[{"date":"2026-12-24","resource":"Tripo","amount":240,"balance":2730,"project":"d20"},
         {"date":"2026-12-26","resource":"Tripo","amount":10,"project":""},{"date":"2026-12-01","resource":"Flow","amount":5,"warning":true}]},
         "shanshilu":{"at":"2026-12-26 21:00","cities":[{"name":"登封","total":25,"visited":0,"covers":99},{"name":"杭州","total":81,"visited":25,"covers":76},{"name":"空","total":0}]}}
        """#).value)
        let l = u.ledgerSummaries(now: now)
        #expect(l.map(\.resource) == ["Tripo", "Flow"])
        #expect(l[0].weekAmount == 250 && l[0].balance == 2730 && l[0].projects.first?.name == "d20")
        #expect(l[1].weekAmount == nil && l[1].warnings == 0)
        #expect(u.cities?.map(\.name) == ["杭州", "登封"] && u.cities?[1].covers == 25)
    }

    @Test func habits() {
        let f = [FocusSession(start: at("2026-12-26 09:00"), end: at("2026-12-26 10:00"), minutes: 50, label: "读")]
        let c = HabitWeeks.focus(f, now: now, calendar: cal)
        #expect(c.total == 50 && c.previousTotal == nil && c.days[5].value == nil)
        let w = HabitWeeks.workouts([at("2026-12-26"), at("2026-12-21"), at("2026-12-19")], weeks: 3, now: now, calendar: cal)
        #expect(w.map(\.count) == [nil, 1, 2])
    }

    @Test func text() {
        #expect(UsageText.tokens(521_210_000) == "5.21 亿" && UsageText.tokens(8_940_000) == "894 万")
        #expect(UsageText.ratio(9.73) == "是前 7 天的 9.7 倍" && UsageText.ratio(0.62) == "是前 7 天的 62%" && UsageText.ratio(1) == "和前 7 天差不多")
    }
}

// MARK: - 审查后补的

private func zone(_ id: String) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: id)!
    return c
}

@Suite struct BoardReviewTests {
    @Test func waitingOverflowKeepsEverySource() throws {
        let p = project("A", "## 要你做的\n" + (1...5).map { "- [ ] 等你的第\($0)件〔等你〕" }.joined(separator: "\n"))
        let d = try #require(BoardDecision.parse(text: "---\ntype: decision\ntitle: 一张决策卡\nstate: 等你\n---\n", fileURL: URL(fileURLWithPath: "/d.md")))
        var f = BoardFlow(name: "图", title: "图", steps: [s(1, who: .you)])
        f.status = "在用"
        let h = BoardHome.build(projects: [p], decisions: [d], flows: [f], now: now, calendar: cal)
        let all = (h.waiting + h.waitingMore).map(\.title)
        #expect(h.waiting.count == 5 && h.waitingMore.count == 2 && h.rest.isEmpty)
        #expect(Set(all) == Set((1...5).map { "等你的第\($0)件" } + ["一张决策卡", "步1"]))
        #expect(h.attentionCount == 7)
    }

    @Test func dateFollowsBoardZoneNotDevice() throws {
        let json = { (z: String) in Data("{\"timezone\": \"\(z)\"}".utf8) }
        let p = project("A", "## 要你做的\n- [ ] 约车去机场〔时限 2026-12-27 09:00〕\n- [ ] 昨晚就该做〔时限 2026-12-26〕\n\n## 进展记录\n- 2026-12-27 早上 今天的进展\n- 2026-12-26 昨天的进展")
        // 北京 12-27 08:00 = 美东 12-26 19:00
        let moment = at("2026-12-27 08:00")
        for device in ["America/New_York", "Asia/Shanghai", "Pacific/Auckland"] {
            let c = BoardClock.parse(json("Asia/Shanghai"), device: zone(device)).calendar
            let h = BoardHome.build(projects: [p], decisions: [], flows: [], now: moment, calendar: c)
            #expect(h.moving[0].latest == "今天的进展" && h.moving[0].days.suffix(2) == [true, true], "\(device)")
            #expect(h.timed.map(\.title) == ["约车去机场"] && h.expired.map(\.title) == ["昨晚就该做"], "\(device)")
            let t = BoardFmt.deadline(h.timed[0].deadline!, hasTime: true, now: moment, calendar: c)
            #expect(t.big == "今天" && t.small == "9:00 前" && t.soon)
            #expect(BoardFmt.stamp(at("2026-12-26 21:36"), now: moment, calendar: c) == "昨天 21:36")
        }
        // 用户回到美东：同一刻是 12-26 晚上，12-27 的还没到
        let ny = BoardClock.parse(json("America/New_York"), device: zone("Asia/Shanghai")).calendar
        let h = BoardHome.build(projects: [p], decisions: [], flows: [], now: moment, calendar: ny)
        #expect(h.moving[0].latest == "昨天的进展" && h.expired.isEmpty && h.timed.map(\.title) == ["昨晚就该做", "约车去机场"])
        #expect(BoardFmt.deadline(h.timed[0].deadline!, hasTime: false, now: moment, calendar: ny).big == "今天")
        #expect(BoardFmt.deadline(h.timed[1].deadline!, hasTime: true, now: moment, calendar: ny).big == "明天")
    }

    @Test func clockFallsBackToDevice() {
        let device = zone("America/New_York")
        #expect(BoardClock.parse(nil, device: device) == BoardClock(calendar: device))
        for bad in ["", "{", "[]", "{}", #"{"timezone": 8}"#, #"{"timezone": "北京"}"#, #"{"timezone": "GMT+8"}"#, #"{"timezone": "Asia/Hangzhou"}"#] {
            let c = BoardClock.parse(Data(bad.utf8), device: device)
            #expect(c.calendar == device && c.problem != nil, "\(bad)")
        }
        let bj = TimeZone(identifier: "Asia/Shanghai")!
        #expect(BoardFmt.zoneNote(bj, device: device.timeZone, now: now) == "按北京时间")
        #expect(BoardFmt.zoneNote(bj, device: TimeZone(identifier: "Asia/Singapore")!, now: now) == nil)
        #expect(BoardFmt.zoneNote(device.timeZone, device: bj, now: now)?.contains("东部") == true)
    }

    @Test func usageKeepsItsOwnZone() throws {
        let u = try #require(BoardUsage.parse(Data(#"""
        {"timezone":"Asia/Shanghai","generated":"2026-12-27 08:00","claude":{"through":"2026-12-27 08:00","days":[{"date":"2026-12-27","weighted":5}]},
         "quota":{"weekPercent":22,"weekAt":"2026-12-26 21:36","fiveHourPercent":30,"fiveHourAt":"2026-12-27 07:50"},
         "ledger":{"entries":[{"date":"2026-12-27","resource":"Flow","amount":3}]}}
        """#.utf8), fallback: TimeZone(identifier: "America/New_York")!).value)
        let moment = at("2026-12-27 08:00")
        #expect(u.claudeComparison(now: moment)?.days.last?.value == 5)
        #expect(BoardFmt.stamp(u.claudeThrough!, now: moment, calendar: u.calendar) == "今天 8:00")
        #expect(BoardFmt.day(u.ledgerSummaries(now: moment)[0].lastDay, now: moment, calendar: u.calendar) == "今天")
        #expect(u.quota?.week?.at == at("2026-12-26 21:36") && u.quota?.fiveHour?.at == at("2026-12-27 07:50"))
        #expect(BoardUsage.parse(Data("{}".utf8), fallback: zone("Asia/Tokyo").timeZone).value?.timeZone.identifier == "Asia/Tokyo")
    }

    @Test func blockedCountStopsAtFinished() {
        #expect(flow([s(1), s(2, [1], .dropped), s(3, [2])]).blockedCount == [0, 1, 0])
        #expect(flow([s(1), s(2, [1], .done), s(3, [2]), s(4, [1])]).blockedCount == [1, 1, 0, 0])
        let a = flow([s(1), s(2, [1], .dropped), s(3, [2])])
        #expect(a.optional == [true, false, false] && a.criticalPath == [2])
        // 另有一条路绕过去，还是算数
        #expect(flow([s(1), s(2, [1], .dropped), s(3, [1, 2])]).blockedCount[0] == 1)
    }

    @Test func criticalCaveats() {
        // 并行那条上有一步没估时
        let a = flow([s(1), s(2, [1], min: 60), s(3, [1], min: nil), s(4, [2, 3]), s(5, [4])])
        #expect(a.criticalPath == [0, 1, 3, 4] && a.criticalCaveats == ["有 1 步没估时，可能不准"])
        let tie = flow([s(1), s(2, [1], min: 60), s(3, [1], min: 60), s(4, [2, 3])])
        #expect(tie.criticalPath == [0, 1, 3] && tie.criticalCaveats.count == 1 && tie.criticalCaveats[0].contains("一样长"))
        #expect(flow([s(1, min: 5), s(2, min: 5)]).criticalCaveats.count == 1)
        #expect(flow([s(1), s(2, [1]), s(3, [1], min: 5), s(4, [2, 3])]).criticalCaveats.isEmpty)
    }

    @Test func unclearDeadlineShowsOnHome() {
        let p = project("A", "## 要你做的\n- [ ] 做这件事吧〔时限 明天〕〔等你〕\n- [ ] 普通的")
        let h = BoardHome.build(projects: [p], decisions: [], flows: [], now: now, calendar: cal)
        #expect(h.unclear.map(\.badDeadline) == ["明天"] && h.waiting.isEmpty && h.rest.map(\.title) == ["普通的"] && h.attentionCount == 1)
    }

    @Test func badReferencesAreReported() {
        let f = BoardFlow(name: "图", title: "图", steps: [s(1)])
        func problems(_ tag: String) -> [String] { todo("做事〔\(tag)〕").checked(against: [f, BoardFlow(name: "坏", title: "坏", problem: "读不了")]).refProblems }
        #expect(problems("挡着 图#1").isEmpty)
        #expect(problems("挡着 图#9") == ["“图”里没有 9 号"])
        #expect(problems("挡着 图#1、#9") == ["“图”里没有 9 号"])
        #expect(problems("挡着 没有#1") == ["没有叫“没有”的推进图"])
        #expect(problems("挡着 坏#1") == ["推进图“坏”读不了"])
        for t in ["挡着", "挡着 图", "挡着 图#", "挡着 #1"] { #expect(problems(t).count == 1, "\(t)") }
        let h = BoardHome.build(projects: [project("A", "## 要你做的\n- [ ] 做事〔挡着 图#9〕")], decisions: [], flows: [f], now: now, calendar: cal)
        #expect(h.waiting.count == 1)
        if case .todo(let t)? = h.waiting.first?.source { #expect(!t.refProblems.isEmpty) }
    }

    @Test func headingsInCodeAreNotSections() {
        let p = project("A", "```\n## 要你做的\n- [ ] 假的\n```\n## 要你做的\n- [ ] 真的\n```\n- [ ] 代码里的\n```\n## 进展记录\n- 2026-12-26 有")
        #expect(BoardTodo.open(in: p, calendar: cal).map(\.title) == ["真的"])
        #expect(ProgressEntry.all(in: p, calendar: cal).map(\.text) == ["有"])
    }
}
