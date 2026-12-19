import SwiftUI
import LifeOSCore

// 看板两端共用的小视图（电脑 `BoardViews.swift`、手机 `PhoneBoardView.swift`）。只拿数据，不依赖 AppModel / PhoneModel。
// 看板只读：这里没有任何写文件的操作。

/// 状态点：等你 黄、卡住 红、进行中 绿、暂停 灰、完成 灰勾
struct BoardStatusDot: View {
    let status: BoardStatus

    var body: some View {
        Group {
            if status == .done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.gray)
            } else {
                Circle().fill(color).frame(width: 10, height: 10)
            }
        }
        .accessibilityLabel(status.rawValue)
    }

    private var color: Color {
        switch status {
        case .waiting: .yellow
        case .blocked: .red
        case .active: .green
        case .paused, .done: .gray
        }
    }
}

/// 草案的 status 小标签（没写就不显示）
struct DraftStatusTag: View {
    let status: String

    var body: some View {
        if !status.isEmpty {
            Text(status)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Theme.indigo)
                .tagCapsule(Theme.indigo, horizontal: 6, vertical: 1)
        }
    }
}

enum DraftFmt {
    /// 修改时间：今年的不写年份
    static func modified(_ d: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        return cal.component(.year, from: d) == cal.component(.year, from: now)
            ? Fmt.string(d, "M月d日 H:mm") : Fmt.string(d, "yyyy年M月d日")
    }
}

/// 草案列表的一行：标题、状态标签、修改时间
struct DraftRow: View {
    let draft: BoardDraft

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Image(systemName: "doc.richtext").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(draft.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.Space.s) {
                    DraftStatusTag(status: draft.status)
                    Text("改于 \(DraftFmt.modified(draft.modified))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 草案全文：标题 + 状态 + 修改时间 + 正文（标题放大、表格、列表；正文里提到的别的草案能点）
struct DraftReaderContent: View {
    let draft: BoardDraft
    /// 用来把正文里的 `派活/草案/…`、`[[…]]` 变成链接
    let allDrafts: [BoardDraft]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(draft.title).font(.title.bold()).textSelection(.enabled)
                HStack(spacing: Theme.Space.s) {
                    DraftStatusTag(status: draft.status)
                    Text("改于 \(DraftFmt.modified(draft.modified)) · 派活/草案/\(draft.fileURL.lastPathComponent)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("只读。要改在对话里告诉总管。").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            MarkdownBlocks(text: DraftLinks.linkify(draft.body, drafts: allDrafts), largeHeadings: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
