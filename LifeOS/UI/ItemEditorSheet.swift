import SwiftUI
import LifeOSCore

/// 新建 / 编辑事项。字段随类型变化：约定（起止）、期限（截止时刻）、时间窗（起止日 + 大概要多久）。
struct ItemEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: AppModel.EditorRequest

    @State private var draft: ItemDraft

    /// 内容在第一次画之前就备好：等 onAppear 再填的话，日期选择器会停在默认的“现在”
    init(request: AppModel.EditorRequest, calendar: Calendar) {
        self.request = request
        _draft = State(initialValue: Self.load(request, calendar))
    }

    private var isEditing: Bool { request.item != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Picker("类型", selection: $draft.kind) {
                    ForEach(LifeItem.Kind.allCases, id: \.self) { k in Label(k.label, systemImage: k.systemImage).tag(k) }
                }
                .pickerStyle(.segmented)
                Text(kindHint).font(.caption).foregroundStyle(.secondary)

                TextField("标题", text: $draft.title, prompt: Text("比如：看牙、续签 I-20、买菜"))

                switch draft.kind {
                case .event:
                    Toggle("全天", isOn: Binding(get: { !draft.hasTime }, set: { draft.hasTime = !$0 }))
                    DatePicker("开始", selection: startBinding, displayedComponents: draft.hasTime ? [.date, .hourAndMinute] : [.date])
                    if draft.hasTime {
                        DatePicker("结束", selection: $draft.end, in: draft.start..., displayedComponents: [.date, .hourAndMinute])
                    }
                case .deadline:
                    Toggle("有具体时刻", isOn: $draft.hasTime)
                    DatePicker("截止", selection: startBinding, displayedComponents: draft.hasTime ? [.date, .hourAndMinute] : [.date])
                    Stepper("提前 \(draft.remindDays) 天提醒", value: $draft.remindDays, in: 0...30)
                case .window:
                    DatePicker("从", selection: startBinding, displayedComponents: [.date])
                    DatePicker("到", selection: $draft.end, in: draft.start..., displayedComponents: [.date])
                    Stepper("大概要 \(Fmt.hours(draft.estimate))", value: $draft.estimate, in: 0.5...12, step: 0.5)
                }

                TextField("地点", text: $draft.location, prompt: Text("可选"))

                Picker("重复", selection: $draft.repeats) {
                    ForEach(ItemDraft.Repeat.allCases) { Text($0.rawValue).tag($0) }
                }
                if draft.repeats == .weekly {
                    HStack {
                        ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { d in
                            Toggle(["", "日", "一", "二", "三", "四", "五", "六"][d], isOn: Binding(
                                get: { draft.weekdays.contains(d) },
                                set: { if $0 { draft.weekdays.insert(d) } else { draft.weekdays.remove(d) } }))
                            .toggleStyle(.button)
                        }
                    }
                }
                if draft.repeats != .none {
                    Toggle("重复到", isOn: $draft.hasUntil)
                    if draft.hasUntil { DatePicker("截止日期", selection: $draft.until, displayedComponents: [.date]) }
                }
            }
            .formStyle(.grouped)

            HStack {
                if isEditing {
                    Text("准备信息（正文）不在这里改。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "保存" : "放进日历") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(width: 460)
    }

    private var kindHint: String {
        switch draft.kind {
        case .event: return "约定：有具体时间要去的事。"
        case .deadline: return "期限：过了会出事的日子（续签、交税、退租）。"
        case .window: return "时间窗：这段时间内找空做就行，不催。"
        }
    }

    /// 用户改开始时保持时长。只在用户改的时候动：放在 onChange 里会把载入时的赋值也算进去，结束时间就乱了
    private var startBinding: Binding<Date> {
        Binding(get: { draft.start }, set: { new in
            if draft.kind == .event { draft.end = draft.end.addingTimeInterval(new.timeIntervalSince(draft.start)) }
            if draft.end < new { draft.end = new }
            draft.start = new
        })
    }

    private static func load(_ request: AppModel.EditorRequest, _ cal: Calendar) -> ItemDraft {
        var draft = ItemDraft()
        if let item = request.item {
            draft = ItemDraft(item: item, calendar: cal)
        } else {
            draft.kind = request.kind
            draft.title = request.title
            draft.start = request.start
            draft.hasTime = draft.kind != .window
            draft.end = draft.kind == .window ? (cal.date(byAdding: .day, value: 6, to: draft.start) ?? draft.start) : draft.start.addingTimeInterval(3600)
        }
        draft.until = draft.hasUntil ? draft.until : (cal.date(byAdding: .month, value: 3, to: draft.start) ?? draft.start)
        return draft
    }

    private func create(_ cal: Calendar) {
        let kind = draft.kind, t = draft.title
        let timed = kind != .window && draft.hasTime
        let s = timed ? draft.start : cal.startOfDay(for: draft.start)
        let e: Date? = kind == .event ? (timed ? draft.end : nil) : kind == .window ? cal.startOfDay(for: draft.end) : nil
        let rule = draft.repeatRule(calendar: cal)
        model.create(kind: kind, title: t, start: s, end: e, hasTime: timed, location: draft.location,
                     repeatRule: rule, estimate: kind == .window ? draft.estimate : nil)
        // 新建后补上不在 createItem 参数里的字段
        var extra: [(String, String?)] = []
        if kind == .deadline && draft.remindDays != 3 { extra.append(("remind_days", "\(draft.remindDays)")) }
        if rule != nil && draft.hasUntil { extra.append(("repeat_until", DateText.format(draft.until, withTime: false, calendar: cal))) }
        if !extra.isEmpty, let created = model.items.first(where: { $0.title == t && $0.start == s }) {
            try? model.store?.updateItem(at: created.fileURL, set: extra)
            model.reload()
        }
    }

    private func save() {
        let cal = model.calendar
        draft.title = draft.title.trimmingCharacters(in: .whitespaces)
        if let item = request.item {
            let changes = draft.changes(from: item, calendar: cal)
            if !changes.isEmpty { model.update(item, set: changes, message: "已保存：\(draft.title)") }
        } else {
            create(cal)
        }
        dismiss()
    }
}

extension Fmt {
    static func estimateText(_ h: Double) -> String {
        h == h.rounded() ? "\(Int(h))h" : String(format: "%.1fh", h)
    }
}
