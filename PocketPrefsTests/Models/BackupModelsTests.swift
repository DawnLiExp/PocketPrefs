//
//  BackupModelsTests.swift
//  PocketPrefsTests
//

import Foundation
import Testing
@testable import PocketPrefs

// MARK: - BackupInfo.formattedName

@Suite("BackupInfo.formattedName")
struct BackupInfoFormattedNameTests {

    @Test("标准时间戳格式化为非空本地化字符串，且不含原始下划线分隔符")
    func validTimestamp() {
        let info = BackupInfo(path: "/tmp", name: "Backup_2025-09-27_14-35-00", date: .now)
        #expect(!info.formattedName.isEmpty)
        // 原始时间戳中的 "_" 应被本地化日期格式替换掉
        #expect(!info.formattedName.contains("_"))
    }

    @Test("无 Backup_ 前缀时原样返回 name 本身")
    func missingPrefix() {
        let info = BackupInfo(path: "/tmp", name: "SomeOtherFolder", date: .now)
        #expect(info.formattedName == "SomeOtherFolder")
    }

    @Test("日期部分格式错误时返回去除前缀后的原始 dateString")
    func malformedDate() {
        let info = BackupInfo(path: "/tmp", name: "Backup_not-a-date", date: .now)
        #expect(info.formattedName == "not-a-date")
    }
}

@Suite("备份选择器时间显示")
struct BackupPickerDateTests {
    @Test("同日相差一秒的备份显示不同时间")
    func distinguishSeconds() {
        let date = Date(timeIntervalSince1970: 1_792_650_000)
        let first = BackupInfo(path: "/tmp/a", name: "A", date: date)
        let second = BackupInfo(path: "/tmp/b", name: "B", date: date.addingTimeInterval(1))
        #expect(first.selectionDate == second.selectionDate)
        #expect(first.selectionTime != second.selectionTime)
        #expect(!first.selectionDate.isEmpty)
    }
}
