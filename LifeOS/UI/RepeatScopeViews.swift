import SwiftUI
import LifeOSCore

/// 改、删、拖动重复事项时问一句：只这一次，还是整个系列。
struct RepeatScopeDialog: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.confirmationDialog(
            title, isPresented: Binding(get: { model.scopeRequest != nil }, set: { if !$0 { model.scopeRequest = nil } }),
            presenting: model.scopeRequest
        ) { request in
            let role: ButtonRole? = request.action == .delete ? .destructive : nil
            Button("只这一次", role: role) { model.perform(request, wholeSeries: false) }
            Button("整个系列", role: role) { model.perform(request, wholeSeries: true) }
            Button("取消", role: .cancel) {}
        } message: { request in
            Text(message(request))
        }
    }

    private var title: String {
        guard let r = model.scopeRequest else { return "" }
        switch r.action {
        case .edit: return "编辑“\(r.occurrence.title)”"
        case .delete: return "删除“\(r.occurrence.title)”"
        case .move: return "移动“\(r.occurrence.title)”"
        }
    }

    private func message(_ r: AppModel.ScopeRequest) -> String {
        let day = Fmt.shortDay(r.occurrence.start)
        switch r.action {
        case .edit: return "这是重复事项，现在选的是 \(day) 这一次。"
        case .delete: return "这是重复事项，现在选的是 \(day) 这一次。删整个系列会把文件移到废纸篓。"
        case .move(let to): return "\(day) \(Fmt.time(r.occurrence.start)) → \(Fmt.shortDay(to)) \(Fmt.time(to))"
        }
    }
}

/// 检查器：这个系列里单独改过、取消过的几次，每条都能恢复（取消了的那次日历上点不到，只能在这里找回）
struct SeriesAdjustmentList: View {
    @Environment(AppModel.self) private var model
    let item: LifeItem
    /// 用户没点过时：几条就直接展开，多了先收着
    @State private var expanded: Bool?

    var body: some View {
        let list = Recurrence.adjustments(of: item, calendar: model.calendar)
        if !list.isEmpty {
            DisclosureGroup("单独改过的 \(list.count) 次", isExpanded: Binding(get: { expanded ?? (list.count <= 4) }, set: { expanded = $0 })) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(list) { a in
                        HStack(alignment: .firstTextBaseline) {
                            Label(text(a), systemImage: a.exception.skip ? "calendar.badge.minus" : Occurrence.adjustedSystemImage)
                            Spacer(minLength: 6)
                            Button(a.matches ? "恢复" : "去掉") { model.restoreOnce(item, date: a.exception.date) }
                                .buttonStyle(.link)
                                .accessibilityLabel("\(a.matches ? "恢复" : "去掉") \(Fmt.shortDay(a.exception.date)) 这一次")
                        }
                    }
                }
                .padding(.top, 4)
            }
            .font(.callout)
        }
    }

    private func text(_ a: SeriesAdjustment) -> String {
        let day = Fmt.shortDay(a.exception.date)
        if !a.matches { return "\(day)：系列里已经没有这一次" }
        if a.exception.skip { return "\(day)：已取消" }
        guard let o = a.occurrence, let s = o.seriesStart else { return day }
        if o.start == s { return "\(day)：改了内容" }
        let time = o.allDay ? "" : " " + Fmt.time(o.start)
        return "\(day) → \(model.calendar.isDate(o.start, inSameDayAs: s) ? "" : Fmt.shortDay(o.start))\(time)"
    }
}
