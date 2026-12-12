//
//  UserConfigStoreTests.swift
//  PocketPrefsTests
//
//  UserConfigStore is @MainActor @Observable; all test methods run on MainActor.
//  Each test creates an isolated store backed by a UUID-named temp JSON file.
//

import Foundation
import Testing
@testable import PocketPrefs

@Suite("UserConfigStore 单元测试")
@MainActor
struct UserConfigStoreTests {

    private func makeTempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "ucs-test-\(UUID().uuidString).json")
    }

    // MARK: - addApp

    @Test("v1.1 配置列表和导出保留旧项，新增后可再次读取")
    func legacyConfigSurvivesEdit() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let url = temp.url.appending(path: "custom_apps.json")
        let record = #"{"name":"Legacy","bundleId":"com.test.legacy","configPaths":["~/legacy.json"],"category":"Custom","isUserAdded":true}"#
        try Data("[\(record)]".utf8).write(to: url)
        let store = UserConfigStore(storageURL: url)
        let legacy = try #require(store.customApps.first)
        #expect(legacy.createdAt == Date(timeIntervalSince1970: 0))
        let export = #"{"version":1,"exportDate":0,"customApps":[\#(record)]}"#
        #expect(try JSONDecoder().decode(ExportData.self, from: Data(export.utf8)).customApps == [legacy])
        try store.addApp(.makeCustom(name: "New"))
        let reloaded = UserConfigStore(storageURL: url)
        #expect(reloaded.customApps.map(\.name) == ["Legacy", "New"])
        #expect(reloaded.customApps.first == legacy)
    }

    @Test("无法解析的已有列表不会被新增、删除或导入覆写")
    func unreadableConfigIsPreserved() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let url = temp.url.appending(path: "custom_apps.json")
        let original = Data("unreadable existing config".utf8)
        try original.write(to: url)
        let store = UserConfigStore(storageURL: url)
        #expect(store.loadError != nil)
        let app = AppConfig.makeCustom(name: "New")
        #expect(throws: (any Error).self) { try store.addApp(app) }
        #expect(throws: (any Error).self) { try store.removeApps([app.id]) }
        #expect(throws: (any Error).self) { try store.batchUpdate([app]) }
        #expect(store.customApps.isEmpty)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test("addApp：customApps 包含新 app")
    func addAppContains() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        let app = AppConfig.makeCustom(name: "AddMe", bundleId: "com.test.addme")
        try store.addApp(app)
        #expect(store.customApps.contains { $0.bundleId == "com.test.addme" })
    }

    @Test("addApp：isUserAdded 强制设为 true")
    func addAppSetsUserAdded() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        // Pass a preset-style config with isUserAdded == false
        let app = AppConfig.makePreset(name: "PresetApp")
        try store.addApp(app)
        let stored = store.customApps.first { $0.bundleId == app.bundleId }
        #expect(stored?.isUserAdded == true)
    }

    @Test("addApp：category 强制设为 .custom")
    func addAppSetsCategory() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        let app = AppConfig.makePreset(name: "DevApp", category: .development)
        try store.addApp(app)
        let stored = store.customApps.first { $0.bundleId == app.bundleId }
        #expect(stored?.category == .custom)
    }

    @Test("addApp：createdAt 近似当前时间（误差 < 5s）")
    func addAppCreatedAt() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        let before = Date()
        let app = AppConfig.makePreset(name: "TimedApp")
        try store.addApp(app)
        let after = Date().addingTimeInterval(5)
        let stored = store.customApps.first { $0.bundleId == app.bundleId }!
        #expect(stored.createdAt >= before)
        #expect(stored.createdAt <= after)
    }

    // MARK: - updateApp

    @Test("updateApp：name 更新后体现在 customApps")
    func updateAppName() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        try store.addApp(AppConfig.makeCustom(name: "OldName", bundleId: "com.test.update"))
        guard var stored = store.customApps.first(where: { $0.bundleId == "com.test.update" }) else {
            Issue.record("App not found after addApp")
            return
        }
        stored.name = "NewName"
        try store.updateApp(stored)
        #expect(store.customApps.first(where: { $0.id == stored.id })?.name == "NewName")
    }

    @Test("updateApp：不存在的 id → customApps 不变，无崩溃")
    func updateNonExistent() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        try store.addApp(AppConfig.makeCustom(name: "ExistingApp"))
        let countBefore = store.customApps.count
        // App with a fresh UUID won't exist in the store
        let ghost = AppConfig.makeCustom(name: "Ghost")
        try store.updateApp(ghost)
        #expect(store.customApps.count == countBefore)
    }

    // MARK: - removeApps

    @Test("removeApps：正确 id 被移除")
    func removeAppsById() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        try store.addApp(AppConfig.makeCustom(name: "RemoveMe", bundleId: "com.test.remove"))
        guard let stored = store.customApps.first(where: { $0.bundleId == "com.test.remove" }) else {
            Issue.record("App not found after addApp")
            return
        }
        try store.removeApps([stored.id])
        #expect(!store.customApps.contains { $0.id == stored.id })
    }

    @Test("removeApps：传入空 Set → 无操作")
    func removeAppsEmptySet() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        try store.addApp(AppConfig.makeCustom(name: "KeepMe"))
        let countBefore = store.customApps.count
        try store.removeApps([])
        #expect(store.customApps.count == countBefore)
    }

    // MARK: - batchUpdate

    @Test("batchUpdate：全量替换 customApps")
    func batchUpdateReplaces() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        try store.addApp(AppConfig.makeCustom(name: "OldApp"))
        let newApps = [
            AppConfig.makeCustom(name: "BatchApp1"),
            AppConfig.makeCustom(name: "BatchApp2"),
        ]
        try store.batchUpdate(newApps)
        #expect(store.customApps.count == 2)
        #expect(store.customApps.contains { $0.name == "BatchApp1" })
        #expect(store.customApps.contains { $0.name == "BatchApp2" })
    }

    @Test("batchUpdate：每个 app 的 isUserAdded / category 被正规化")
    func batchUpdateNormalizes() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        // Pass preset-style apps; batchUpdate must enforce isUserAdded/category
        let apps = [
            AppConfig.makePreset(name: "ShouldBeCustom1"),
            AppConfig.makePreset(name: "ShouldBeCustom2"),
        ]
        try store.batchUpdate(apps)
        #expect(store.customApps.allSatisfy { $0.isUserAdded && $0.category == .custom })
    }

    // MARK: - bundleIdExists

    @Test("bundleIdExists：已存在时返回 true")
    func bundleIdExistsTrue() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        try store.addApp(AppConfig.makeCustom(name: "CheckApp", bundleId: "com.check.exists"))
        #expect(store.bundleIdExists("com.check.exists"))
    }

    @Test("bundleIdExists：不存在时返回 false")
    func bundleIdExistsFalse() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        #expect(!store.bundleIdExists("com.nonexistent.app"))
    }

    // MARK: - Event broadcasting
    //
    // addApp/removeApps/batchUpdate call broadcast(_:) synchronously, which yields
    // to all active continuations immediately. Since AsyncStream uses .unbounded
    // buffering, the event is already in the buffer when iterator.next() is awaited.

    @Test("addApp 广播 .appAdded 事件")
    func addAppBroadcastsEvent() async throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        let stream = store.subscribe()
        try store.addApp(AppConfig.makeCustom(name: "EventApp", bundleId: "com.event.add"))

        var iterator = stream.makeAsyncIterator()
        let event = await iterator.next()

        guard case .appAdded(let received) = event else {
            Issue.record("Expected .appAdded, got \(String(describing: event))")
            return
        }
        #expect(received.name == "EventApp")
        #expect(received.isUserAdded)
        #expect(received.category == .custom)
    }

    @Test("removeApps 广播 .appsRemoved 事件，包含目标 id")
    func removeAppsBroadcastsEvent() async throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        try store.addApp(AppConfig.makeCustom(name: "EventRemove", bundleId: "com.event.remove"))
        guard let stored = store.customApps.first(where: { $0.bundleId == "com.event.remove" }) else {
            Issue.record("App not found after addApp")
            return
        }

        let stream = store.subscribe()
        var iterator = stream.makeAsyncIterator()
        try store.removeApps([stored.id])

        let event = await iterator.next()
        guard case .appsRemoved(let ids) = event else {
            Issue.record("Expected .appsRemoved, got \(String(describing: event))")
            return
        }
        #expect(ids.contains(stored.id))
    }

    @Test("batchUpdate 广播 .batchUpdated 事件，app 数量匹配")
    func batchUpdateBroadcastsEvent() async throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        let newApps = [AppConfig.makeCustom(name: "BatchEvt1"), AppConfig.makeCustom(name: "BatchEvt2")]

        let stream = store.subscribe()
        var iterator = stream.makeAsyncIterator()
        try store.batchUpdate(newApps)

        let event = await iterator.next()
        guard case .batchUpdated(let apps) = event else {
            Issue.record("Expected .batchUpdated, got \(String(describing: event))")
            return
        }
        #expect(apps.count == newApps.count)
    }

    @Test("写入失败时保留磁盘与内存内容，不发送变更通知，也不报告导入成功")
    func writeFailure() async throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let url = temp.url.appending(path: "apps.json")
        let store = UserConfigStore(storageURL: url)
        try store.addApp(.makeCustom(name: "Existing"))
        let original = store.customApps
        let bytes = try Data(contentsOf: url)
        let events = store.subscribe()
        var updated = try #require(original.first)
        updated.name = "Changed"
        let added = AppConfig.makeCustom(name: "New")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }
        #expect(throws: (any Error).self) { try store.addApp(added) }
        #expect(throws: (any Error).self) { try store.updateApp(updated) }
        #expect(throws: (any Error).self) { try store.removeApps([updated.id]) }
        #expect(throws: (any Error).self) { try store.batchUpdate([added]) }
        let manager = ImportExportManager(userStore: store)
        manager.executeImport(exportData: ExportData(version: 1, exportDate: .now, customApps: [added]))
        #expect(manager.pendingAlert?.title == String(localized: "Import_Failed"))
        #expect(store.customApps == original)
        #expect(try Data(contentsOf: url) == bytes)

        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
        try store.updateApp(updated)
        var iterator = events.makeAsyncIterator()
        guard case .appUpdated(let event) = await iterator.next() else {
            Issue.record("A failed write was broadcast")
            return
        }
        #expect(event.name == "Changed")
        #expect(UserConfigStore(storageURL: url).customApps == [updated])
    }
}
