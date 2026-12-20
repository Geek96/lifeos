import Testing
import Foundation
@testable import LifeOSCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    c.firstWeekday = 2
    return c
}()

private func at(_ s: String) -> Date { DateText.parse(s, calendar: cal)! }

private let sample = """
---
type: focus-categories
updated: 2026-12-20
---
# 专注分类

> 说明

## 分类
- 学习
  - 音乐课
  - 其他学习
- 科研
  - agentic judge
    - 读论文
    - 复现
      - 太深了，忽略
    - 和老师 / 总管讨论
  - 其他科研
- 开发
\t- d20
\t- LifeOS
- 杂事

## 旧名字对照
> 按“包含”匹配

| 旧写法包含 | 归到 |
|---|---|
| CS复习 | 学习 › CS 1331 |
| CS | 学习 › CS 1331（泛） |
| 线代 | 学习 › MATH 3406 |
| Zhang 老师 | 科研 › agentic judge |
"""

@Suite struct FocusCategoryTests {
    @Test func parsesNestedTreeUpToThreeLevels() {
        let c = FocusCategories.parse(sample)
        #expect(c.roots.map(\.name) == ["学习", "科研", "开发", "杂事"])
        #expect(c.roots[0].children.map(\.name) == ["音乐课", "其他学习"])
        let judge = c.roots[1].children[0]
        #expect(judge.name == "agentic judge")
        // 第四层忽略；名字里的 `/` 保留，`›` 这种会被洗掉
        #expect(judge.children.map(\.name) == ["读论文", "复现", "和老师 / 总管讨论"])
        #expect(judge.children[1].children.isEmpty)
        #expect(c.roots[2].children.map(\.name) == ["d20", "LifeOS"])   // Tab 缩进
        #expect(c.roots[3].children.isEmpty)
        #expect(c.aliases.count == 4)
        #expect(c.aliases[0] == FocusAlias(contains: "CS复习", path: ["学习", "CS 1331"]))
    }

    @Test func selectablePathsAddNoDetailForLevelTwoWithChildren() {
        let c = FocusCategories.parse(sample)
        let labels = c.selectablePaths.map(FocusCategories.label)
        #expect(labels.contains("科研 › agentic judge › 读论文"))
        #expect(labels.contains("科研 › agentic judge"))        // 第三层的“没细分”
        #expect(labels.contains("开发 › d20"))
        #expect(labels.contains("杂事"))                         // 没孩子的第一层直接选
        #expect(!labels.contains("科研"))                        // 有孩子的第一层不能直接选
        #expect(!labels.contains("学习"))
    }

    @Test func labelSanitizesEachSegment() {
        #expect(FocusCategories.label(["科研", "agentic judge", "读论文"]) == "科研 › agentic judge › 读论文")
        #expect(FocusCategories.label(["开发", "a|b", "x›y"]) == "开发 › a／b › x>y")
        #expect(FocusCategories.label(["开发", "  "]) == "开发")
    }

    @Test func missingOrEmptyFileIsEmpty() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cats-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(FocusCategories.load(vault: root).isEmpty)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("健康"), withIntermediateDirectories: true)
        try "".write(to: root.appendingPathComponent(FocusCategories.relativePath), atomically: true, encoding: .utf8)
        #expect(FocusCategories.load(vault: root) == .empty)
        try sample.write(to: root.appendingPathComponent(FocusCategories.relativePath), atomically: true, encoding: .utf8)
        #expect(FocusCategories.load(vault: root).roots.count == 4)
        // 没有 `## 分类` 只有对照表
        #expect(FocusCategories.parse("## 旧名字对照\n| 旧写法包含 | 归到 |\n|---|---|\n| a | 学习 › A |").isEmpty)
    }

    @Test func classifyPathsAliasesAndFallback() {
        let c = FocusCategories.parse(sample)
        #expect(c.classify("科研 › agentic judge › 读论文") == ["科研", "agentic judge", "读论文"])
        #expect(c.classify("开发 › d20") == ["开发", "d20"])
        // 分层文字不在分类表里也照样按它分
        #expect(c.classify("学习 › 新课") == ["学习", "新课"])
        // 第一条命中的算数
        #expect(c.classify("CS复习 第三章") == ["学习", "CS 1331"])
        #expect(c.classify("CS simulation") == ["学习", "CS 1331（泛）"])
        #expect(c.classify("线代hw8") == ["学习", "MATH 3406"])
        #expect(c.classify("第一次见 Zhang 老师：自己写一页 pitch") == ["科研", "agentic judge"])
        #expect(c.classify("散步") == ["未分类"])
        #expect(c.classify("") == ["未分类"])
        // 没有空格的 `›` 不算分层文字（期末联动的标签里会出现 `>`、`：`）
        #expect(c.classify("a›b") == ["未分类"])
        #expect(FocusCategories.empty.classify("线代") == ["未分类"])
    }

    @Test func workoutDurationFormats() {
        #expect(HealthStore.minutes("20:29")! == 20 + 29.0 / 60)
        #expect(HealthStore.minutes("50:00") == 50)
        #expect(HealthStore.minutes("1:05:00") == 65)
        #expect(HealthStore.minutes("9:49")! == 9 + 49.0 / 60)
        #expect(HealthStore.minutes("") == nil)
    }

    @Test func weeklyBreakdownKeepsWorkoutsSeparate() {
        let c = FocusCategories.parse(sample)
        func f(_ start: String, _ m: Double, _ label: String, rest: Bool = false) -> FocusSession {
            FocusSession(start: at(start), end: at(start).addingTimeInterval(m * 60), minutes: m, label: label, kind: rest ? .rest : .focus)
        }
        func w(_ day: String, _ kind: HealthSession.Kind, _ duration: Double?) -> HealthSession {
            HealthSession(fileURL: URL(fileURLWithPath: "/v/\(day)-\(kind).md"), date: at(day), kind: kind, title: "", note: "")
                .with(minutes: duration)
        }
        let focus = [
            f("2026-12-14 09:00", 40, "科研 › agentic judge › 读论文"),
            f("2026-12-14 10:00", 20, "科研 › agentic judge"),
            f("2026-12-15 10:00", 30, "线代hw8"),
            f("2026-12-15 11:00", 10, "散步"),
            f("2026-12-15 12:00", 15, "喝水", rest: true),            // 休息不算
            f("2026-12-21 09:00", 99, "开发 › d20"),                    // 下一周
            f("2026-12-08 09:00", 25, "科研 › agentic judge › 读论文"), // 上一周
        ]
        let workouts = [w("2026-12-16", .run, 20 + 29.0 / 60), w("2026-12-17", .strength, 50), w("2026-12-18", .strength, nil),
                        w("2026-12-19", .other, 30)]
        let week = HealthPeriod(scale: .week, anchor: at("2026-12-16")).interval(calendar: cal)
        let b = FocusBreakdown.build(focus: focus, workouts: workouts, in: week, categories: c)
        // 专注总数和其他地方一样（不含锻炼、不含休息）
        #expect(b.focusMinutes == 100)
        #expect(b.focusMinutes == focus.filter { $0.kind == .focus && week.containsHalfOpen($0.start) }.reduce(0) { $0 + $1.minutes })
        #expect(abs(b.workoutMinutes - (100 + 29.0 / 60)) < 0.001)
        #expect(b.items.map(\.name) == ["科研", "学习", "未分类", "锻炼"])
        #expect(b.items.last?.fromWorkouts == true)
        #expect(b.items.dropLast().allSatisfy { !$0.fromWorkouts })
        #expect(b.minutes(at: ["科研"]) == 60)
        #expect(b.minutes(at: ["科研", "agentic judge"]) == 60)
        #expect(b.minutes(at: ["科研", "agentic judge", "读论文"]) == 40)
        #expect(b.minutes(at: ["学习", "MATH 3406"]) == 30)
        #expect(b.minutes(at: ["锻炼", "力量"], fromWorkouts: true) == 50)
        #expect(b.minutes(at: ["锻炼", "其他"], fromWorkouts: true) == 30)
        #expect(b.minutes(at: ["开发"]) == 0)

        let prev = FocusBreakdown.build(focus: focus, workouts: workouts,
                                        in: HealthPeriod(scale: .week, anchor: at("2026-12-09")).interval(calendar: cal), categories: c)
        #expect(prev.minutes(at: ["科研", "agentic judge", "读论文"]) == 25)
        #expect(prev.workoutMinutes == 0)
    }
}

// 审查后补的：锻炼同名、同名合并、同期比较
@Suite struct FocusCategoryReviewTests {
    private func f(_ start: String, _ m: Double, _ label: String) -> FocusSession {
        FocusSession(start: at(start), end: at(start).addingTimeInterval(m * 60), minutes: m, label: label)
    }
    private func w(_ day: String, _ kind: HealthSession.Kind, _ m: Double) -> HealthSession {
        HealthSession(fileURL: URL(fileURLWithPath: "/v/\(day).md"), date: at(day), kind: kind, title: "", note: "").with(minutes: m)
    }

    @Test func focusWorkoutCategoryDoesNotCollideWithWorkoutRecords() {
        let c = FocusCategories.parse("## 旧名字对照\n| 旧写法包含 | 归到 |\n|---|---|\n| 拉伸 | 锻炼 › 拉伸 |")
        let week = HealthPeriod(scale: .week, anchor: at("2026-12-16")).interval(calendar: cal)
        let b = FocusBreakdown.build(focus: [f("2026-12-14 09:00", 20, "锻炼 › 跑步"), f("2026-12-14 10:00", 10, "拉伸")],
                                     workouts: [w("2026-12-15", .run, 30)], in: week, categories: c)
        #expect(b.items.count == 2)
        #expect(Set(b.items.map(\.id)).count == 2)
        #expect(b.focusMinutes == 30)
        #expect(b.minutes(at: ["锻炼"]) == 30)
        #expect(b.minutes(at: ["锻炼", "跑步"]) == 20)
        #expect(b.minutes(at: ["锻炼"], fromWorkouts: true) == 30)
        #expect(b.minutes(at: ["锻炼", "跑步"], fromWorkouts: true) == 30)
        #expect(b.minutes(at: ["锻炼", "拉伸"], fromWorkouts: true) == 0)
        // 只有训练记录时，专注那支取不到
        let only = FocusBreakdown.build(focus: [], workouts: [w("2026-12-15", .run, 30)], in: week, categories: c)
        #expect(only.minutes(at: ["锻炼"]) == 0)
        #expect(only.minutes(at: ["锻炼"], fromWorkouts: true) == 30)
    }

    @Test func sameNameMergeDedupesGrandchildren() {
        let c = FocusCategories.parse("""
        ## 分类
        - 科研
          - judge
            - 读论文
        - 科研
          - judge
            - 读论文
            - 写作
          - 其他科研
        """)
        #expect(c.roots.map(\.name) == ["科研"])
        #expect(c.roots[0].children.map(\.name) == ["judge", "其他科研"])
        #expect(c.roots[0].children[0].children.map(\.name) == ["读论文", "写作"])
    }

    @Test func comparesSameLengthWhilePeriodIsRunning() {
        // 2026-12-16 是周三（周一开始），本周到今天 3 天，和上周前 3 天比
        let week = HealthPeriod(scale: .week, anchor: at("2026-12-16"))
        let r = FocusBreakdown.comparison(period: week, now: at("2026-12-16 15:00"), calendar: cal)
        #expect(r.partialDays == 3)
        #expect(r.current == DateInterval(start: at("2026-12-14"), end: at("2026-12-17")))
        #expect(r.previous == DateInterval(start: at("2026-12-07"), end: at("2026-12-10")))
        // 过完的周：完整比较
        let past = FocusBreakdown.comparison(period: week, now: at("2026-12-25 10:00"), calendar: cal)
        #expect(past.partialDays == nil)
        #expect(past.current == week.interval(calendar: cal))
        // 最后一天也算过完
        #expect(FocusBreakdown.comparison(period: week, now: at("2026-12-20 23:00"), calendar: cal).partialDays == nil)
        // 3 月 30 日：上个月（2 月）只有 28 天，取到 2 月底
        let month = HealthPeriod(scale: .month, anchor: at("2027-03-30"))
        let m = FocusBreakdown.comparison(period: month, now: at("2027-03-30 09:00"), calendar: cal)
        #expect(m.partialDays == 30)
        #expect(m.previous == DateInterval(start: at("2027-02-01"), end: at("2027-03-01")))
    }
}

private extension HealthSession {
    func with(minutes: Double?) -> HealthSession { var s = self; s.minutes = minutes; return s }
}
