//
//  BackupServiceUtilityTests.swift
//  PocketPrefsTests
//

import Foundation
import Testing
@testable import PocketPrefs

@Suite("BackupService 工具方法")
struct BackupServiceUtilityTests {

    // MARK: - dateFormatter

    @Test("dateFormatter 解析合法备份时间戳")
    func validTimestamp() {
        let date = BackupService.dateFormatter.date(from: "2025-09-27_14-35-00")
        #expect(date != nil)
    }

    @Test("dateFormatter 拒绝非法格式")
    func invalidTimestamp() {
        #expect(BackupService.dateFormatter.date(from: "not-a-date") == nil)
        #expect(BackupService.dateFormatter.date(from: "2025/09/27") == nil)
        #expect(BackupService.dateFormatter.date(from: "") == nil)
    }

    @Test("一次扫描仅查询一次安装状态，管理扫描跳过安装检测")
    func scanDeduplicatesInstallationQueries() async throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let probe = InstallationProbe()
        let scanner = BackupService(baseDirectory: temp.url, installed: { await probe.check($0) })
        for day in 1...3 {
            for id in ["com.probe.editor", "com.probe.reader"] {
                let folder = temp.url.appending(path: "Backup_2026-11-0\(day)_12-00-00/app-\(id)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let app = AppConfig(name: id, bundleId: id, configPaths: ["~/item"])
                try JSONEncoder().encode(app).write(to: folder.appending(path: BackupManifest.filename))
                try Data("ok".utf8).write(to: folder.appending(path: "item"))
            }
        }
        let first = await scanner.scanBackups()
        #expect(first.count == 3)
        #expect(await probe.calls == 2)
        #expect(first.flatMap(\.apps).filter(\.isCurrentlyInstalled).count == 3)
        let management = await scanner.scanBackups(for: .management)
        #expect(management.map(\.id) == first.map(\.id))
        #expect(await probe.calls == 2)
        _ = await scanner.scanBackups()
        #expect(await probe.calls == 4)
    }

    private actor InstallationProbe {
        private(set) var calls = 0
        func check(_ id: String) -> Bool {
            calls += 1
            return id == "com.probe.editor"
        }
    }

    @Test("扫描识别存档文件内容变化，管理扫描不读取恢复时间戳")
    func detectArchiveChange() async throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let root = temp.url.appending(path: "Backup_2026-11-01_10-00-00/Editor")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let app = AppConfig(name: "Editor", bundleId: "com.test.editor", configPaths: ["~/item"])
        try JSONEncoder().encode(app).write(to: root.appending(path: BackupManifest.filename))
        let file = root.appending(path: "item")
        try Data("one".utf8).write(to: file)
        let scanner = BackupService(baseDirectory: temp.url)
        let original = await scanner.scanBackups()
        try Data("two".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: file.path)
        let changed = await scanner.scanBackups()
        #expect(original.first?.apps.first?.fileDates != changed.first?.apps.first?.fileDates)
        let managed = await scanner.scanBackups(for: .management)
        #expect(managed.first?.apps.first?.fileDates.isEmpty == true)
    }

    @Test("目录按实际文件字节统计，包括隐藏配置与包内文件，不计目录元数据")
    func sizesIncludeHiddenAndPackages() async throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let first = temp.url.appending(path: "First")
        let nested = first.appending(path: "Content.app/Contents")
        let second = temp.url.appending(path: "Second")
        for folder in [nested, second] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data(repeating: 1, count: 17).write(to: first.appending(path: ".gitconfig"))
        try Data(repeating: 1, count: 20).write(to: nested.appending(path: "data"))
        try Data(repeating: 1, count: 8).write(to: second.appending(path: "prefs"))
        try Data(repeating: 1, count: 3).write(to: temp.url.appending(path: ".note"))
        let sizes = try await FileSizeService.shared.measure(at: temp.url.path, withChildSizes: true)
        #expect(sizes.bytes == 48)
        #expect(sizes.childBytes[first.path] == 37)
        #expect(sizes.childBytes[second.path] == 8)
    }
}
