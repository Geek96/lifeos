import SwiftUI
import LifeOSCore

/// 专注“做什么”的选择器：分组、可搜索。来源：今天的事项（写了 `focus` 的选中后记分类路径）、最近用过的、分类（`健康/专注分类.md`，12-20）、期末总进度的块、远景项目没勾的步骤。
/// 分类一层层点进去（方向 › 具体 › 可选的细分），第三层自动多一个“没细分”（停在第二层）；选中的写成 `科研 › agentic judge › 读论文`。
/// 搜索时分类直接列出能选的整条路径。没有分类文件时这一节不出现。
/// 选了期末 / 远景的，专注结束时会问“这块怎么样了”，记在专注记录里（App 不改期末总进度；远景步骤选“做完了”时手机直接勾上）。
struct FocusPickerSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onPick: (String, FocusLink?) -> Void
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                let today = filtered(todayChoices)
                if !today.isEmpty {
                    Section("今天的事项") { ForEach(today) { row($0) } }
                }
                let recent = filtered(recentChoices)
                if !recent.isEmpty {
                    Section("最近用过") { ForEach(recent) { row($0) } }
                }
                if !model.focusCategories.isEmpty {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        Section("分类") {
                            ForEach(model.focusCategories.roots) { c in categoryRow(c, path: []) }
                        }
                    } else {
                        let paths = matchingCategoryPaths
                        if !paths.isEmpty {
                            Section("分类") {
                                ForEach(paths, id: \.self) { p in row(Choice(label: FocusCategories.label(p))) }
                            }
                        }
                    }
                }
                ForEach(model.finals) { course in
                    let blocks = course.blocks.filter { matches($0.name, course.name) }
                    if !blocks.isEmpty {
                        Section("期末 · \(course.name)") {
                            ForEach(blocks) { b in
                                row(linked(FocusLink(kind: .finals, group: course.name, item: b.name),
                                           title: b.name, status: b.status, detail: b.estimate))
                            }
                        }
                    }
                }
                ForEach(model.vision.openSteps, id: \.project.id) { entry in
                    let steps = entry.steps.filter { matches($0.text, entry.project.title) }
                    if !steps.isEmpty {
                        Section("远景 · \(entry.project.title)") {
                            ForEach(steps) { st in
                                row(linked(FocusLink(kind: .project, group: entry.project.title, item: st.text),
                                           title: st.text, detail: st.date.map { Fmt.string($0, "M/d") } ?? ""))
                            }
                        }
                    }
                }
                if isEmpty {
                    Text(query.isEmpty ? "没有可选的。可以直接在上面写做什么。" : "没找到“\(query)”。")
                        .foregroundStyle(.secondary)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索事项、课、题型、项目")
            #if DEBUG
            // 调试：`-debugFocusQuery <文字>` 打开时先搜这个
            .task { if let q = UserDefaults.standard.string(forKey: "debugFocusQuery") { query = q } }
            #endif
            .navigationTitle("做什么")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .navigationDestination(for: CategoryRoute.self) { route in
                FocusCategoryList(path: route.path, categories: model.focusCategories) { label in
                    onPick(label, nil)
                    dismiss()
                }
            }
        }
    }

    // MARK: - 分类

    /// 分类里点进下一层（按路径）
    struct CategoryRoute: Hashable { var path: [String] }

    /// 分类的一项：有下一层的点进去，没有的直接选
    @ViewBuilder private func categoryRow(_ c: FocusCategory, path: [String]) -> some View {
        if c.children.isEmpty {
            row(Choice(label: FocusCategories.label(path + [c.name]), title: c.name))
        } else {
            NavigationLink(value: CategoryRoute(path: path + [c.name])) { Text(c.name) }
        }
    }

    /// 搜索时：能直接选的整条路径里包含搜索词的
    private var matchingCategoryPaths: [[String]] {
        model.focusCategories.selectablePaths.filter { matches(FocusCategories.label($0)) }
    }

    // MARK: - 一行

    struct Choice: Identifiable {
        var id: String { (link?.marker ?? "") + "#" + label + "#" + (title ?? "") }
        var label: String
        var link: FocusLink?
        /// 行里显示的字（期末 / 远景只显示块名或步骤，组名在小节标题上）
        var title: String?
        var status: FinalsBlock.Status?
        var detail: String = ""
        /// 标题下面的小字（今天的事项写了 `focus` 时显示分类路径）
        var caption: String?
    }

    // 有来源的一律用 `link.label`，和设置页 onChange 比较的是同一个字符串，选完不会被清掉
    private func linked(_ link: FocusLink, title: String, status: FinalsBlock.Status? = nil, detail: String = "") -> Choice {
        Choice(label: link.label, link: link, title: title, status: status, detail: detail)
    }

    private func row(_ c: Choice) -> some View {
        Button {
            onPick(c.label, c.link)
            dismiss()
        } label: {
            HStack(spacing: Theme.Space.s) {
                if let s = c.status {
                    Text(s.rawValue).foregroundStyle(s == .done ? .secondary : .primary)
                        .accessibilityLabel(statusName(s))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.title ?? c.label)
                        .foregroundStyle(c.status == .done ? .secondary : .primary)
                        .multilineTextAlignment(.leading)
                    if let caption = c.caption {
                        Text(caption).font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
                if !c.detail.isEmpty {
                    Text(c.detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .tint(.primary)
    }

    private func statusName(_ s: FinalsBlock.Status) -> String {
        switch s {
        case .todo: "没做"
        case .partial: "做了一半"
        case .done: "做完了"
        }
    }

    // MARK: - 来源

    /// 今天的时间窗、带时间的安排（课除外）。事项写了 `focus` 的，行里显示标题、下面小字是分类，选中后“做什么”写分类路径（v0.4.0）
    private var todayChoices: [Choice] {
        FocusItemChoice.build(model.occurrences(in: model.dayRange(model.clock)), items: model.items,
                              categories: model.focusCategories).map { ch in
            Choice(label: ch.label, title: ch.title,
                   caption: ch.category.map { ch.notInCategories ? $0 + "（分类表里没有）" : $0 })
        }
    }

    /// 最近用过的“做什么”（新的在前，去重，最多 12 个）；当时联动过的，接着带上来源
    private var recentChoices: [Choice] {
        var seen = Set<String>()
        return model.focus.reversed()
            .filter { !$0.label.isEmpty && seen.insert($0.label).inserted }
            .prefix(12)
            .map { s in
                var link = s.link
                link?.progress = nil
                return Choice(label: s.label, link: link)
            }
    }

    private func matches(_ texts: String...) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return texts.contains { $0.localizedStandardContains(q) }
    }

    private func filtered(_ cs: [Choice]) -> [Choice] { cs.filter { matches($0.label, $0.title ?? "") } }

    private var isEmpty: Bool {
        filtered(todayChoices).isEmpty && filtered(recentChoices).isEmpty
            && (query.trimmingCharacters(in: .whitespaces).isEmpty ? model.focusCategories.isEmpty : matchingCategoryPaths.isEmpty)
            && !model.finals.contains { c in c.blocks.contains { matches($0.name, c.name) } }
            && !model.vision.openSteps.contains { e in e.steps.contains { matches($0.text, e.project.title) } }
    }
}

/// 分类的下一层：有再下一层的点进去，没有的直接选；第二层点进来的（第三层的列表）最后多一个“没细分”，选了就停在第二层
struct FocusCategoryList: View {
    let path: [String]
    let categories: FocusCategories
    let onPick: (String) -> Void

    private var node: FocusCategory? {
        var list = categories.roots
        var found: FocusCategory?
        for name in path {
            guard let n = list.first(where: { $0.name == name }) else { return nil }
            found = n
            list = n.children
        }
        return found
    }

    var body: some View {
        List {
            if let node {
                Section(path.joined(separator: FocusCategories.separator)) {
                    ForEach(node.children) { c in
                        if c.children.isEmpty || path.count + 1 >= FocusCategories.maxDepth {
                            pickRow(c.name, label: FocusCategories.label(path + [c.name]))
                        } else {
                            NavigationLink(value: FocusPickerSheet.CategoryRoute(path: path + [c.name])) { Text(c.name) }
                        }
                    }
                    if path.count == 2 {
                        pickRow(FocusCategories.noDetail, label: FocusCategories.label(path), secondary: true)
                    }
                }
            } else {
                Text("这个分类不在了。").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(path.last ?? "分类")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pickRow(_ title: String, label: String, secondary: Bool = false) -> some View {
        Button { onPick(label) } label: {
            HStack {
                Text(title).foregroundStyle(secondary ? .secondary : .primary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .tint(.primary)
        .accessibilityHint(label)
    }
}

/// 拨盘：一圈 = `range` 的上限（专注 180 分钟，休息 60 分钟），每格 5 分钟；沿圆环拖，或点中间的 − / + 调。
/// 旋过 0 点不会绕回去（拨到头就停在头上）。
struct MinuteDial: View {
    @Binding var minutes: Int
    var range = FocusModel.dialRange
    /// 读屏念的名字
    var title = "专注时长"
    private let step = FocusModel.dialStep
    private let size: CGFloat = 220
    private let line: CGFloat = 14

    var body: some View {
        let frac = Double(minutes) / Double(range.upperBound)
        ZStack {
            Circle().stroke(Color.accentColor.opacity(0.15), lineWidth: line)
            // 一圈 180：每 15 分钟一个刻度、每小时一个长刻度；一圈 60：每 5 分钟一个、每 15 分钟一个长的
            let tick = range.upperBound <= 60 ? 5 : 15
            let major = range.upperBound <= 60 ? 15 : 60
            ForEach(0..<(range.upperBound / tick), id: \.self) { i in
                Capsule().fill(Color.secondary.opacity(i * tick % major == 0 ? 0.6 : 0.3))
                    .frame(width: 2, height: i * tick % major == 0 ? 10 : 6)
                    .offset(y: -(size / 2 - line - 10))
                    .rotationEffect(.degrees(Double(i) / Double(range.upperBound / tick) * 360))
            }
            Circle().trim(from: 0, to: frac)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle().fill(Color.white).frame(width: line + 12, height: line + 12)
                .shadow(radius: 2)
                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                .offset(y: -size / 2)
                .rotationEffect(.degrees(frac * 360))
            VStack(spacing: 2) {
                Text("\(minutes)").font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                Text("分钟").font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: Theme.Space.l) {
                    Button { adjust(-step) } label: { Image(systemName: "minus.circle") }
                        .disabled(minutes <= range.lowerBound)
                        .accessibilityLabel("少 5 分钟")
                    Button { adjust(step) } label: { Image(systemName: "plus.circle") }
                        .disabled(minutes >= range.upperBound)
                        .accessibilityLabel("多 5 分钟")
                }
                .font(.title2)
                .buttonStyle(.borderless)
                .padding(.top, 4)
            }
        }
        .frame(width: size, height: size)
        .padding(line)
        .contentShape(Circle())
        // 起点落在圆环带上才算拨；从别处开始的拖动（比如滑列表）不改分钟
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { v in
            if onRing(v.startLocation) { drag(v.location) }
        })
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(minutes) 分钟")
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: adjust(step)
            case .decrement: adjust(-step)
            @unknown default: break
            }
        }
    }

    private func adjust(_ delta: Int) {
        minutes = min(max(minutes + delta, range.lowerBound), range.upperBound)
    }

    /// 手指位置 → 角度 → 分钟（取整到 5）。跨过 12 点那一下不绕圈：从快满拨过头就停在最大，从很小往回拨就停在最小。
    private var center: CGPoint { CGPoint(x: (size + 2 * line) / 2, y: (size + 2 * line) / 2) }

    /// 圆环带（中间的数字和 − / + 不算，圆外太远也不算）
    private func onRing(_ p: CGPoint) -> Bool {
        let d = hypot(p.x - center.x, p.y - center.y)
        return d > size / 2 - 45 && d < size / 2 + line + 20
    }

    private func drag(_ p: CGPoint) {
        let dx = p.x - center.x, dy = p.y - center.y
        guard dx * dx + dy * dy > 40 * 40 else { return }    // 手指滑到圆心附近时角度乱跳，不更新
        var angle = atan2(dx, -dy) * 180 / .pi               // 12 点 = 0，顺时针为正
        if angle < 0 { angle += 360 }
        var m = Int((angle / 360 * Double(range.upperBound) / Double(step)).rounded()) * step
        let quarter = range.upperBound / 4
        if minutes > range.upperBound - quarter && m < quarter { m = range.upperBound }
        else if minutes < quarter && m > range.upperBound - quarter { m = range.lowerBound }
        let clamped = min(max(m, range.lowerBound), range.upperBound)
        if clamped != minutes {
            minutes = clamped
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }
}
