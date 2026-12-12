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
        #expect(throws: (any Error).self) { try store.apply(ImportPlan([app], store: store)) }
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

    // MARK: - Import

    @Test("应用导入计划保留未涉及的应用")
    func importKeepsOtherApps() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        try store.addApp(AppConfig.makeCustom(name: "OldApp"))
        let newApps = [
            AppConfig.makeCustom(name: "BatchApp1"),
            AppConfig.makeCustom(name: "BatchApp2"),
        ]
        try store.apply(ImportPlan(newApps, store: store))
        #expect(store.customApps.count == 3)
        #expect(store.customApps.contains { $0.name == "OldApp" })
        #expect(store.customApps.contains { $0.name == "BatchApp1" })
        #expect(store.customApps.contains { $0.name == "BatchApp2" })
    }

    @Test("导入统一自定义应用的来源和分类")
    func batchUpdateNormalizes() throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        // Pass preset-style apps; import must enforce isUserAdded/category
        let apps = [
            AppConfig.makePreset(name: "ShouldBeCustom1"),
            AppConfig.makePreset(name: "ShouldBeCustom2"),
        ]
        try store.apply(ImportPlan(apps, store: store))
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
    // addApp/removeApps/apply call broadcast(_:) synchronously, which yields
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

    @Test("导入广播 .batchUpdated 事件，app 数量匹配")
    func batchUpdateBroadcastsEvent() async throws {
        let store = UserConfigStore(storageURL: makeTempURL())
        let newApps = [AppConfig.makeCustom(name: "BatchEvt1"), AppConfig.makeCustom(name: "BatchEvt2")]

        let stream = store.subscribe()
        var iterator = stream.makeAsyncIterator()
        try store.apply(ImportPlan(newApps, store: store))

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
        #expect(throws: (any Error).self) { try store.apply(ImportPlan([added], store: store)) }
        let manager = ImportExportManager(userStore: store)
        manager.previewImport([added])
        let confirmation = try #require(manager.pendingAlert)
        confirmation.primaryAction()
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

    @Test("预览和确认共用计划，跳过预设冲突、重复和未变化项")
    func importPreviewAndConfirmation() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let preset = AppConfig.makePreset(name: "Git", bundleId: "git")
        let url = temp.url.appending(path: "apps.json")
        let store = UserConfigStore(storageURL: url, presets: [preset])
        #expect(throws: ConfigurationIDError.duplicate) { try store.addApp(preset) }
        let first = AppConfig.makeCustom(name: "One")
        let same = AppConfig.makeCustom(name: "Same")
        let repeated = AppConfig.makeCustom(name: "Repeat")
        try store.addApp(first)
        try store.addApp(same)
        try store.addApp(repeated)
        let original = store.customApps
        var replacement = first
        replacement.name = "Updated"
        var conflicting = repeated
        conflicting.configPaths = ["/example"]
        let imported = [preset, same, replacement, repeated, conflicting, .makeCustom(name: "New")]
        let plan = ImportPlan(imported, store: store)
        #expect(plan.added == 1 && plan.updated == 1 && plan.skipped == 1)
        #expect(plan.conflicts == ["git", repeated.id])
        let manager = ImportExportManager(userStore: store)
        manager.previewImport(imported)
        let preview = try #require(manager.pendingAlert)
        #expect(preview.style == .confirm)
        #expect(preview.message.contains(plan.summary))
        #expect(preview.message.contains(repeated.id))
        #expect(store.customApps == original)
        preview.primaryAction()
        #expect(manager.pendingAlert?.message == plan.summary)
        #expect(store.customApps == plan.apps)
        #expect(store.customApps[2] == original[2])
        #expect(UserConfigStore(storageURL: url).customApps == plan.apps)

        manager.previewImport([preset, same])
        #expect(manager.pendingAlert?.style == .info)
        store.removePreset(preset.id)
        try store.addApp(preset)
        #expect(store.customApps.last?.id == preset.id)
    }

    @Test("历史重复项暂停备份，移除指定条目后只保留另一项")
    func resolveHistoricalConflict() async throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let url = temp.url.appending(path: "apps.json")
        let preset = AppConfig.makePreset(name: "Preset", bundleId: "com.test.preset")
        let custom = AppConfig.makeCustom(name: "Custom", bundleId: preset.id)
        let left = AppConfig.makeCustom(name: "Left", bundleId: "com.test.duplicate")
        let right = AppConfig.makeCustom(name: "Right", bundleId: left.id)
        let other = AppConfig.makeCustom(name: "Other")
        try JSONEncoder().encode([custom, left, right, other]).write(to: url)
        let store = UserConfigStore(storageURL: url, presets: [preset])
        let coordinator = MainCoordinator(backups: [], userStore: store)
        await coordinator.loadApps()
        #expect(Set(coordinator.conflictingAppIDs) == [preset.id, left.id])
        #expect(coordinator.currentApps.map(\.id) == [other.id])
        #expect(throws: ConfigurationIDError.duplicate) { try store.removeApps([left.id]) }
        #expect(throws: ConfigurationIDError.duplicate) { try store.updateApp(custom) }
        try store.apply(ImportPlan([right, .makeCustom(name: "Extra")], store: store))
        #expect(Array(store.customApps.prefix(4)) == [custom, left, right, other])
        try store.removeConflict(at: 1, matching: left)
        store.removePreset(preset.id)
        await coordinator.loadApps()
        #expect(coordinator.conflictingAppIDs.isEmpty)
        #expect(coordinator.app(withID: preset.id)?.name == "Custom")
        #expect(coordinator.app(withID: left.id)?.name == "Right")
    }
}
