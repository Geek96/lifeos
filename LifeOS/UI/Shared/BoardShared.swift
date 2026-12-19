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

// MARK: - 版本

/// “装的不是最新”的小提示（没写 installed_* 或已是最新就什么都不显示）
struct VersionOutdatedHints: View {
    let card: AppVersionCard

    var body: some View {
        ForEach(card.outdatedInstalls, id: \.device) { hint in
            Label("\(hint.device)装的不是最新（装的 \(hint.installed)）", systemImage: "arrow.down.circle")
                .font(.caption)
                .foregroundStyle(Theme.orange)
        }
    }
}

/// 版本卡摘要：名字、最新版本号、日期、最新那一版的前 3 条更新、装的不是最新的提示
struct VersionCardSummary: View {
    let card: AppVersionCard

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Text(card.title).font(.headline)
                if !card.versionLabel.isEmpty {
                    Text(card.versionLabel)
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Theme.blue)
                }
                if !card.displayDate.isEmpty {
                    Text(card.displayDate).font(.caption).foregroundStyle(.secondary)
                }
            }
            let top = card.topUpdates(3)
            if top.isEmpty {
                if !card.summary.isEmpty { Text(card.summary).font(.subheadline).foregroundStyle(.secondary) }
            } else {
                ForEach(Array(top.enumerated()), id: \.offset) { _, item in
                    // 更新条目里可能有 **加粗**、`代码`、链接，按行内 Markdown 显示
                    Text(MarkdownBlocks.inline("• " + item)).font(.subheadline).lineLimit(2)
                }
            }
            VersionOutdatedHints(card: card)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 版本卡全文：名字、版本、平台、仓库、装的情况，然后整份版本记录
struct VersionDetailContent: View {
    let card: AppVersionCard

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                    Text(card.title).font(.title.bold())
                    if !card.versionLabel.isEmpty {
                        Text(card.versionLabel).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.blue)
                    }
                }
                if !card.summary.isEmpty { Text(card.summary).foregroundStyle(.secondary) }
                let meta = [card.platforms, card.repo,
                            card.installedMac.isEmpty ? "" : "Mac 装的 \(card.installedMac)",
                            card.installedPhone.isEmpty ? "" : "手机装的 \(card.installedPhone)",
                            card.updated.isEmpty ? "" : "卡片更新 \(card.updated)"].filter { !$0.isEmpty }
                if !meta.isEmpty { Text(meta.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                VersionOutdatedHints(card: card)
            }
            Divider()
            if card.body.isEmpty {
                Text("还没有版本记录").foregroundStyle(.secondary)
            } else {
                MarkdownBlocks(text: card.body, largeHeadings: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
