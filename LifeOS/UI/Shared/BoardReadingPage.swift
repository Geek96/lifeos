import SwiftUI
import LifeOSCore

// 看板“阅读”：草案（要你定的）和长文（总结、调研、讲解）。“读过”只记在这台设备上。

struct BoardReadingPage: View {
    let data: BoardData

    var body: some View {
        let marks = ReadingStore.shared.marks
        let fresh = data.articles.filter { !marks.isRead($0) }
        let read = data.articles.filter { marks.isRead($0) }
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            if data.articles.isEmpty {
                ContentUnavailableView("还没有要读的", systemImage: "book", description: Text("草案、总结、调研、讲解都会放在这里。"))
            } else if fresh.isEmpty {
                BoardNotice(text: "都读过了", icon: "checkmark.circle")
            }
            section("要你定", "checkmark.bubble", BoardColor.you, fresh.filter { $0.kind == .decide }, note: "想法在对话里告诉总管")
            section("只看看", "eyeglasses", BoardColor.third, fresh.filter { $0.kind == .browse }, note: nil)
            if !read.isEmpty {
                BoardFold("读过的 \(read.count) 篇", open: fresh.isEmpty) { BoardRows(items: read) { ArticleRow(article: $0, data: data) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func section(_ title: String, _ icon: String, _ tint: Color, _ list: [BoardArticle], note: String?) -> some View {
        if !list.isEmpty {
            let total = list.reduce(0) { $0 + $1.minutes }
            BoardSection(title: title, icon: icon, tint: tint, note: ["\(list.count) 篇，共约 \(total) 分钟", note].compactMap(\.self).joined(separator: " · ")) {
                BoardRows(items: list) { ArticleRow(article: $0, data: data, showsKind: false) }
            }
        }
    }
}

/// 一篇：左边几分钟，右边标题、项目、哪天到的
struct ArticleRow: View {
    let article: BoardArticle
    let data: BoardData
    /// 已经按“要你定 / 只看看”分好节的地方不用再写一遍
    var showsKind = true
    @Environment(\.openBoard) private var open
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .headline) private var badge: CGFloat = 46

    var body: some View {
        let changed = ReadingStore.shared.marks.changedSinceRead(article)
        Button { open(article.destination) } label: {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                if !type.isAccessibilitySize {
                    VStack(spacing: 0) {
                        Text("\(article.minutes)").font(.title3.weight(.semibold).monospacedDigit())
                        Text("分钟").font(.caption2).foregroundStyle(Theme.quiet)
                    }
                    .frame(width: badge).padding(.vertical, 4)
                    .background((article.kind == .decide ? BoardColor.you : BoardColor.third).opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(article.doc.title).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    Text(facts).font(.boardSmall).foregroundStyle(Theme.quiet)
                    FlowWrap(spacing: 6, lineSpacing: 4) {
                        if showsKind { BoardChip(text: article.kind.rawValue, tint: article.kind == .decide ? Theme.orange : Theme.teal) }
                        if changed { BoardChip(text: "读过以后改了", icon: "arrow.triangle.2.circlepath", tint: Theme.blue) }
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var facts: String {
        ([type.isAccessibilitySize ? "约 \(article.minutes) 分钟" : "", article.project,
          BoardFmt.day(article.doc.modified, now: data.now, calendar: data.calendar) + "更新"]).filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension BoardArticle {
    var destination: BoardDestination { source == .draft ? .draft(doc.name) : .article(doc.name) }
}

/// 读全文：标题、多久、正文（图片能显示），最后标读过
struct ArticleReader: View {
    let article: BoardArticle
    let vault: URL?

    var body: some View {
        let store = ReadingStore.shared, read = store.marks.isRead(article)
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            HStack(spacing: Theme.Space.s) {
                BoardChip(text: article.kind.rawValue, tint: article.kind == .decide ? Theme.orange : Theme.teal)
                BoardChip(text: "约 \(article.minutes) 分钟", icon: "clock")
                if !article.project.isEmpty { BoardChip(text: article.project) }
            }
            DraftReaderContent(draft: article.doc, folder: article.source.rawValue)
                .environment(\.markdownFiles, vault.map { MarkdownFiles(document: article.doc.fileURL, vault: $0) })
            Divider()
            Button { withAnimation { store.set(article, read: !read) } } label: {
                Label(read ? "读过了，点一下改回没读" : "标成读过", systemImage: read ? "checkmark.circle.fill" : "circle")
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.bordered).tint(read ? .secondary : BoardColor.agent)
            Text("只记在这台设备上。").font(.boardSmall).foregroundStyle(Theme.quiet).frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
