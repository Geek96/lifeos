import SwiftUI
import LifeOSCore

/// 只改重复事项里的这一次：时间（可以挪到另一天）、标题、地点、备注。写进 frontmatter 的 `exceptions`，重复规则不动。
struct OccurrenceEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let occurrence: Occurrence

    @State private var start: Date
    @State private var end: Date
    @State private var title: String
    @State private var location: String
    @State private var note: String

    /// 内容在第一次画之前就备好（同 `ItemEditorSheet`）
    init(occurrence: Occurrence) {
        self.occurrence = occurrence
        _start = State(initialValue: occurrence.start)
        _end = State(initialValue: occurrence.end ?? occurrence.start)
        _title = State(initialValue: occurrence.title)
        _location = State(initialValue: occurrence.location)
        _note = State(initialValue: occurrence.note)
    }

    var body: some View {
        let item = model.item(for: occurrence)
        VStack(alignment: .leading, spacing: 0) {
            Form {
                if let series = occurrence.seriesStart {
                    Text("原本是 \(Fmt.day(series))\(timed ? " " + Fmt.time(series) : "") 的这一次。只改这一次，其余照常。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                TextField("标题", text: $title)
                DatePicker(item?.kind == .window ? "从" : "开始", selection: startBinding,
                           displayedComponents: timed ? [.date, .hourAndMinute] : [.date])
                if hasEnd {
                    DatePicker(item?.kind == .window ? "到" : "结束", selection: $end, in: start...,
                               displayedComponents: timed ? [.date, .hourAndMinute] : [.date])
                }
                TextField("地点", text: $location, prompt: Text("可选"))
                TextField("备注", text: $note, prompt: Text("只属于这一次，比如“改到晚上”"))
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("只改这一次") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || item == nil)
            }
            .padding()
        }
        .frame(width: 420)
    }

    private var timed: Bool {
        guard let item = model.item(for: occurrence) else { return true }
        return item.startHasTime && item.kind != .window
    }

    private var hasEnd: Bool {
        guard let item = model.item(for: occurrence) else { return false }
        return (item.kind == .event && timed) || item.kind == .window
    }

    /// 用户改开始时保持时长。只在用户改的时候动：放在 onChange 里会把载入时的赋值也算进去，结束时间就乱了
    private var startBinding: Binding<Date> {
        Binding(get: { start }, set: { new in
            if hasEnd { end = end.addingTimeInterval(new.timeIntervalSince(start)) }
            if end < new { end = new }
            start = new
        })
    }

    /// 只写和系列不一样的字段
    private func save() {
        guard let item = model.item(for: occurrence), let series = occurrence.seriesStart else { return }
        let x = RecurrenceException.changes(of: item, seriesStart: series, start: start, end: hasEnd ? end : nil,
                                            title: title, location: location, note: note, calendar: model.calendar)
        model.setException(x, date: series, of: item,
                           message: x.isEmpty ? "这一次和系列一样" : "已保存：只改 \(Fmt.shortDay(series)) 这一次")
        dismiss()
    }
}
