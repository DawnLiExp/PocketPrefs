//
//  DetailViewModelTests.swift
//  PocketPrefsTests
//
//  Regression tests for coordinator-derived detail state.
//

import AppKit
import Foundation
import Testing
@testable import PocketPrefs

@Suite("DetailViewModel 回归测试")
@MainActor
struct DetailViewModelTests {
    // MARK: - Backup Selection

    @Test("备份状态：全选后 hasValidBackupSelection 与 installed 集合一致")
    func backupSelectionDerivedFromCoordinatorApps() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let (coordinator, detailViewModel) = makeSetup(in: temp.url)

        coordinator.deselectAll()
        #expect(!detailViewModel.hasValidBackupSelection)

        coordinator.selectAll()
        let hasInstalledApps = coordinator.currentApps.contains(where: { $0.isInstalled })
        #expect(detailViewModel.hasValidBackupSelection == hasInstalledApps)
    }

    // MARK: - Restore Selection

    @Test("恢复状态：备份切换后已选数量/未安装数量/按钮可用态即时更新")
    func restoreSelectionDerivedFromSelectedBackup() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let (coordinator, detailViewModel) = makeSetup(in: temp.url)

        let partiallySelected = makeBackup(
            name: "Backup_Partial",
            apps: [
                makeRestoreApp(name: "AppA", isSelected: true, isInstalled: true),
                makeRestoreApp(name: "AppB", isSelected: true, isInstalled: false),
                makeRestoreApp(name: "AppC", isSelected: false, isInstalled: true),
            ]
        )
        coordinator.reconcileBackups(coordinator.currentBackups + [partiallySelected])
        coordinator.selectBackup(partiallySelected)

        #expect(detailViewModel.selectedBackup?.id == partiallySelected.id)
        #expect(detailViewModel.selectedRestoreAppsCount == 2)
        #expect(detailViewModel.uninstalledSelectedCount == 1)
        #expect(detailViewModel.hasSelectedRestoreApps)

        let allSelected = makeBackup(
            name: "Backup_All",
            apps: [
                makeRestoreApp(name: "AppA", isSelected: true, isInstalled: true),
                makeRestoreApp(name: "AppB", isSelected: true, isInstalled: true),
                makeRestoreApp(name: "AppC", isSelected: true, isInstalled: false),
            ]
        )
        coordinator.reconcileBackups(coordinator.currentBackups + [allSelected])
        coordinator.selectBackup(allSelected)

        #expect(detailViewModel.selectedBackup?.id == allSelected.id)
        #expect(detailViewModel.selectedRestoreAppsCount == 3)
        #expect(detailViewModel.uninstalledSelectedCount == 1)
        #expect(detailViewModel.hasSelectedRestoreApps)

        let noneSelected = makeBackup(
            name: "Backup_None",
            apps: [
                makeRestoreApp(name: "AppA", isSelected: false, isInstalled: true),
                makeRestoreApp(name: "AppB", isSelected: false, isInstalled: false),
            ]
        )
        coordinator.reconcileBackups(coordinator.currentBackups + [noneSelected])
        coordinator.selectBackup(noneSelected)

        #expect(detailViewModel.selectedBackup?.id == noneSelected.id)
        #expect(detailViewModel.selectedRestoreAppsCount == 0)
        #expect(detailViewModel.uninstalledSelectedCount == 0)
        #expect(!detailViewModel.hasSelectedRestoreApps)
    }

    // MARK: - Helpers

    @Test("按 ID 获取详情会跟随名称、路径更新，删除后返回空")
    func selectedAppFollowsStoreChanges() async throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let store = UserConfigStore(storageURL: temp.url.appending(path: "apps.json"))
        var app = AppConfig.makeCustom(name: "Alpha")
        try store.addApp(app)
        let coordinator = MainCoordinator(apps: [app], backups: [], userStore: store)
        let selectedID = app.id
        #expect(coordinator.app(withID: selectedID)?.name == "Alpha")
        app.name = "Updated Alpha"
        app.configPaths = ["~/new-config"]
        try store.updateApp(app)
        await coordinator.loadApps()
        #expect(coordinator.app(withID: selectedID)?.name == "Updated Alpha")
        #expect(coordinator.app(withID: selectedID)?.configPaths == ["~/new-config"])
        try store.removeApps([selectedID])
        await coordinator.loadApps()
        #expect(coordinator.app(withID: selectedID) == nil)
        #expect(coordinator.app(withID: nil) == nil)
    }

    @Test("宿主测试不创建主窗口或激活应用")
    func backgroundHost() {
        #expect(NSApplication.shared.activationPolicy() == .prohibited)
        #expect(NSApplication.shared.windows.allSatisfy { !$0.isVisible })
    }

    private func makeSetup(in directory: URL) -> (MainCoordinator, DetailViewModel) {
        let store = UserConfigStore(storageURL: directory.appending(path: "apps.json"))
        var missing = AppConfig.makeCustom(name: "Missing")
        missing.isInstalled = false
        let coordinator = MainCoordinator(apps: [.makePreset(name: "Installed"), missing], backups: [], userStore: store)
        let detail = DetailViewModel(coordinator: coordinator, mainViewModel: MainViewModel(coordinator: coordinator))
        return (coordinator, detail)
    }

    private func makeBackup(name: String, apps: [BackupAppInfo]) -> BackupInfo {
        var backup = BackupInfo(
            path: "/tmp/\(name)-\(UUID().uuidString)",
            name: name,
            date: .now
        )
        backup.apps = apps
        return backup
    }

    private func makeRestoreApp(name: String, isSelected: Bool, isInstalled: Bool) -> BackupAppInfo {
        BackupAppInfo(
            name: name,
            path: "/tmp/\(name)-\(UUID().uuidString)",
            bundleId: "com.test.\(name.lowercased())",
            configPaths: [],
            isCurrentlyInstalled: isInstalled,
            isSelected: isSelected,
            category: .custom
        )
    }

    @Test("保留未改路径的勾选，更名不影响勾选，路径变更或卸载后清除")
    func reconcileBackupSelection() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let store = UserConfigStore(storageURL: temp.url.appending(path: "apps.json"))
        var apps = ["One", "Two", "Three"].map { AppConfig.makeCustom(name: $0) }
        let coordinator = MainCoordinator(apps: apps, backups: [], userStore: store)
        coordinator.selectAll()
        coordinator.reconcileApps(apps)
        #expect(coordinator.currentApps.allSatisfy { $0.isSelected })
        apps[0].name = "Renamed"
        apps[1].configPaths = ["new"]
        apps[2].isInstalled = false
        coordinator.reconcileApps(apps)
        #expect(coordinator.currentApps.filter(\.isSelected).map(\.name) == ["Renamed"])
    }

    @Test("窗口和设置订阅跟随任务取消，释放旧对象")
    func subscriptionsEndWhenCancelled() async throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let store = UserConfigStore(storageURL: temp.url.appending(path: "apps.json"))
        weak var oldSettings: CustomAppManager?
        weak var oldWindow: MainCoordinator?
        do {
            let manager = CustomAppManager(userStore: store)
            let coordinator = MainCoordinator(userStore: store)
            oldSettings = manager
            oldWindow = coordinator
            let settings = Task { await manager.observeStore() }
            let window = Task { await coordinator.observeApps() }
            try store.addApp(.makeCustom(name: "Alpha"))
            let deadline = ContinuousClock.now + .seconds(2)
            while (manager.customApps.isEmpty || coordinator.currentApps.isEmpty) && ContinuousClock.now < deadline {
                await Task.yield()
            }
            #expect(manager.customApps.count == 1)
            #expect(coordinator.currentApps.count == 1)
            settings.cancel()
            window.cancel()
            await settings.value
            await window.value
        }
        #expect(oldSettings == nil)
        #expect(oldWindow == nil)
    }
}
