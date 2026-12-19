import Testing
import Foundation
@testable import LifeOSCore

private let full = """
---
type: app-version
title: LifeOS
version: 0.6.3            # 最新版本（GitHub main 上的）
updated: 2026-12-19 10:00 # 这张卡最后更新的时间
repo: Geek96/lifeos       # 可选
platforms: Mac, iPhone    # 可选
installed_mac: 0.6.2      # 可选
installed_phone: 0.6.3
summary: 学习之外的生活放在日历上
order: 1
---
## 版本记录
### v0.6.3 · 2026-12-19
- 看板加草案栏
- 电脑版加看板
  - 嵌套的不算一条
- 版本栏
- 第四条不在前 3 条里
### v0.6.2 · 2026-12-17
- 看板只读

## 别的
### v9.9.9 · 不在版本记录一节里
- 不算
"""

private func url(_ name: String) -> URL { URL(fileURLWithPath: "/v/派活/版本/\(name).md") }

@Suite struct BoardVersionTests {
    @Test func versionNumberComparison() throws {
        func v(_ s: String) throws -> VersionNumber { try #require(VersionNumber(s)) }
        #expect(try v("0.10.0") > v("0.9.9"))
        #expect(try v("1.0.0") > v("0.99.99"))
        #expect(try v("v0.6.3") == v("0.6.3"))
        #expect(try v("1.2") == v("1.2.0"))
        #expect(try v("1.2.1") > v("1.2"))
        #expect(try v("2.0.0-beta") < v("2.0.0"))   // 预发布比正式版小
        #expect(try v("0.6.2") < v("0.6.10"))
        #expect(VersionNumber("") == nil)
        #expect(VersionNumber("最新") == nil)
        #expect(try v("V1.0").text == "1.0")
    }

    @Test func parsesVersionHeadings() {
        #expect(AppVersionEntry.parseHeading("### v0.6.3 · 2026-12-19")! == ("0.6.3", "2026-12-19"))
        #expect(AppVersionEntry.parseHeading("### 0.6.3 - 2026-12-19")! == ("0.6.3", "2026-12-19"))
        #expect(AppVersionEntry.parseHeading("### v0.6.3（2026-12-19）")! == ("0.6.3", "2026-12-19"))
        #expect(AppVersionEntry.parseHeading("### v1.0.0")! == ("1.0.0", ""))
        #expect(AppVersionEntry.parseHeading("### v0.10.0 · 2027-01-02 · 大改版")! == ("0.10.0", "2027-01-02 · 大改版"))
        #expect(AppVersionEntry.parseHeading("## v0.6.3 · 2026-12-19") == nil)
        #expect(AppVersionEntry.parseHeading("### 说明") == nil)
    }

    @Test func parsesFullCard() throws {
        let c = try #require(AppVersionCard.parse(text: full, fileURL: url("LifeOS")))
        #expect(c.title == "LifeOS")
        #expect(c.version == "0.6.3")
        #expect(c.updated == "2026-12-19 10:00")
        #expect(c.repo == "Geek96/lifeos")
        #expect(c.platforms == "Mac, iPhone")
        #expect(c.order == 1)
        #expect(c.entries.map(\.version) == ["0.6.3", "0.6.2"])
        #expect(c.entries[0].items.count == 4)
        #expect(c.displayDate == "2026-12-19")
        #expect(c.topUpdates() == ["看板加草案栏", "电脑版加看板", "版本栏"])
        // Mac 装的旧，手机是最新
        #expect(c.outdatedInstalls.map(\.device) == ["Mac"])
        #expect(c.outdatedInstalls.first?.installed == "0.6.2")
    }

    @Test func missingFieldsAreTolerated() throws {
        let text = """
        ---
        type: app-version
        ---
        ## 版本记录
        ### v1.2.0 · 2026-12-01
        - 第一条
        """
        let c = try #require(AppVersionCard.parse(text: text, fileURL: url("ReaderOS")))
        #expect(c.title == "ReaderOS")          // 没写 title 用文件名
        #expect(c.version.isEmpty)
        #expect(c.displayVersion == "1.2.0")    // 没写 version 用最上面那条
        #expect(c.order == nil)
        #expect(c.outdatedInstalls.isEmpty)     // 没写 installed_* 不提示
        #expect(c.topUpdates() == ["第一条"])

        // 什么都没有：没有版本记录、没有日期
        let bare = try #require(AppVersionCard.parse(text: "---\ntype: app-version\ntitle: X\nversion: 0.1.0\n---\n", fileURL: url("X")))
        #expect(bare.entries.isEmpty)
        #expect(bare.latestEntry == nil)
        #expect(bare.topUpdates().isEmpty)
        #expect(bare.displayDate.isEmpty)

        // 不是版本卡
        #expect(AppVersionCard.parse(text: "---\ntype: project-board\n---\n", fileURL: url("Y")) == nil)
    }

    @Test func outdatedUsesNumericComparison() throws {
        let text = "---\ntype: app-version\ntitle: A\nversion: 0.10.0\ninstalled_mac: 0.9.9\ninstalled_phone: 0.10.0\n---\n"
        let c = try #require(AppVersionCard.parse(text: text, fileURL: url("A")))
        #expect(c.outdatedInstalls.map(\.device) == ["Mac"])
        // 装的比最新还新（还没更新卡片）、写的认不出：都不提示
        let c2 = try #require(AppVersionCard.parse(text: "---\ntype: app-version\nversion: 0.6.3\ninstalled_mac: 0.7.0\ninstalled_phone: 不知道\n---\n", fileURL: url("B")))
        #expect(c2.outdatedInstalls.isEmpty)
    }

    @Test func latestEntryFollowsFrontmatterVersion() throws {
        // version 指的那版不在最上面时，以 version 为准
        let text = "---\ntype: app-version\nversion: v0.5.0\n---\n## 版本记录\n### v0.6.0 · 未发布\n- 新\n### v0.5.0 · 2026-12-01\n- 旧\n"
        let c = try #require(AppVersionCard.parse(text: text, fileURL: url("C")))
        #expect(c.version == "0.5.0")
        #expect(c.topUpdates() == ["旧"])
        #expect(c.displayDate == "2026-12-01")
    }

    @Test func loadSortsAndSkipsConflictCopies() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("versions-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("派活/版本")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ name: String, _ text: String) throws { try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        try write("ReaderOS.md", "---\ntype: app-version\ntitle: ReaderOS\nversion: 0.3.0\n---\n")
        try write("LifeOS.md", full)
        try write("Beta.md", "---\ntype: app-version\ntitle: Beta\nversion: 0.1.0\n---\n")
        try write("LifeOS.sync-conflict-20261219-101010-ABCDEFG.md", full)
        try write(".隐藏.md", full)
        try write("说明.md", "随手写的说明，不是版本卡")
        let list = BoardStore(vault: root).loadVersions()
        #expect(list.map(\.title) == ["LifeOS", "Beta", "ReaderOS"])
        #expect(BoardStore(vault: root.appendingPathComponent("没有")).loadVersions().isEmpty)
    }

    // MARK: - 审查第一轮

    @Test func versionMustStartWithASCIIDigits() {
        #expect(VersionNumber("１.２.３") == nil)     // 全角数字
        #expect(VersionNumber("三.0") == nil)          // 中文数字
        #expect(VersionNumber("0.6") != nil)
        #expect(VersionNumber("0.6.") == nil)
        #expect(VersionNumber("0..6") == nil)
        #expect(VersionNumber("0.6.3a") == nil)
        #expect(VersionNumber("0.6.3-") == nil)
        #expect(VersionNumber("v") == nil)
        #expect(VersionNumber("very") == nil)
    }

    @Test func prereleaseSortsBeforeRelease() throws {
        func v(_ s: String) throws -> VersionNumber { try #require(VersionNumber(s)) }
        #expect(try v("1.0.0-beta") < v("1.0.0"))
        #expect(try v("1.0.0-alpha") < v("1.0.0-alpha.1"))
        #expect(try v("1.0.0-alpha.1") < v("1.0.0-alpha.beta"))
        #expect(try v("1.0.0-beta.2") < v("1.0.0-beta.11"))
        #expect(try v("1.0.0-rc.1") < v("1.0.0"))
        #expect(try v("1.0.0-rc.1") > v("0.9.9"))
        #expect(try v("1.0.0-beta").prerelease == "beta")
        // 装的是预发布版、最新是正式版：算装的不是最新
        let c = AppVersionCard.parse(text: "---\ntype: app-version\nversion: 1.0.0\ninstalled_phone: 1.0.0-rc.1\n---\n", fileURL: url("P"))!
        #expect(c.outdatedInstalls.map(\.device) == ["手机"])
    }

    @Test func dateOnlyAndColonHeadings() {
        #expect(AppVersionEntry.parseHeading("### 2026-12-17")! == ("", "2026-12-17"))
        #expect(AppVersionEntry.parseHeading("### 2026-12-17 · 小修")! == ("", "2026-12-17 · 小修"))
        #expect(AppVersionEntry.parseHeading("### v0.6.3：2026-12-19")! == ("0.6.3", "2026-12-19"))
        #expect(AppVersionEntry.parseHeading("### v0.6.3:2026-12-19")! == ("0.6.3", "2026-12-19"))
        #expect(AppVersionEntry.parseHeading("### v1.0.0-beta.1 · 2026-12-19")! == ("1.0.0-beta.1", "2026-12-19"))
        #expect(AppVersionEntry.parseHeading("### １.０ · 全角") == nil)
        // 只写日期的那版：版本号空，日期照常；卡片版本用下面第一条写了版本号的
        let text = "---\ntype: app-version\n---\n## 版本记录\n### 2026-12-18\n- 只有日期\n### v0.5.0 · 2026-12-01\n- 旧\n"
        let c = AppVersionCard.parse(text: text, fileURL: url("D"))!
        #expect(c.entries.map(\.version) == ["", "0.5.0"])
        #expect(c.displayVersion == "0.5.0")
    }

    @Test func versionLabelOnlyPrefixesRealVersions() {
        let a = AppVersionCard.parse(text: "---\ntype: app-version\nversion: 未定版本\n---\n", fileURL: url("A"))!
        #expect(a.version == "未定版本")
        #expect(a.versionLabel == "未定版本")
        #expect(a.outdatedInstalls.isEmpty)
        let b = AppVersionCard.parse(text: "---\ntype: app-version\nversion: v0.6.3\n---\n", fileURL: url("B"))!
        #expect(b.versionLabel == "v0.6.3")
        let c = AppVersionCard.parse(text: "---\ntype: app-version\n---\n", fileURL: url("C"))!
        #expect(c.versionLabel.isEmpty)
    }

    @Test func normalizesCRLF() throws {
        let text = "---\r\ntype: app-version\r\ntitle: L\r\nversion: 0.2.0\r\n---\r\n## 版本记录\r\n### v0.2.0 · 2026-12-19\r\n- 一条\r\n"
        let c = try #require(AppVersionCard.parse(text: text, fileURL: url("L")))
        #expect(c.version == "0.2.0")
        #expect(c.entries.map(\.date) == ["2026-12-19"])
        #expect(c.topUpdates() == ["一条"])
    }
}
