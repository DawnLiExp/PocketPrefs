import Foundation
import Testing
@testable import PocketPrefs

@Suite("恢复筛选与选择")
@MainActor
struct RestoreListViewModelTests {
    @Test("筛选全选与取消只影响可见项，并保留隐藏勾选")
    func scopedSelection() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let (coordinator, model) = makeSetup(in: temp.url)
        model.searchText = "Beta"
        model.toggleSelectAll()
        model.searchText = "Alpha"
        #expect(model.selection.selected == 0)
        #expect(model.selection.total == 1)
        #expect(model.selection.overall == 1)
        model.toggleSelectAll()
        #expect(model.selection.allSelected)
        #expect(model.selection.overall == 2)
        #expect(Set(coordinator.currentSelectedBackup!.apps.filter(\.isSelected).map(\.name)) == ["Alpha", "Beta"])
        model.toggleSelectAll()
        #expect(model.selection.overall == 1)
        #expect(coordinator.currentSelectedBackup?.apps.first(where: { $0.name == "Beta" })?.isSelected == true)
        model.searchText = ""
        #expect(model.selection.total == 3)
        #expect(model.selection.selected == 1)
        #expect(!model.selection.allSelected)
    }

    @Test("空结果全选不改变隐藏勾选；bundle ID 搜索与列表一致")
    func emptyAndBundleSearch() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let (coordinator, model) = makeSetup(in: temp.url)
        model.toggleSelectAll()
        model.searchText = "missing"
        #expect(model.selection.total == 0)
        #expect(!model.selection.allSelected)
        model.toggleSelectAll()
        #expect(model.selection.overall == 3)
        model.searchText = "COM.TEST.ALPHA"
        #expect(model.filteredApps.map(\.name) == ["Alpha"])
        #expect(model.selection.selected == 1)
        let mainModel = MainViewModel(coordinator: coordinator)
        let detail = DetailViewModel(coordinator: coordinator, mainViewModel: mainModel)
        #expect(detail.selectedRestoreAppsCount == 3)
    }

    @Test("切换备份即时更新筛选计数和总数")
    func switchBackup() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let (coordinator, model) = makeSetup(in: temp.url)
        model.toggleSelectAll()
        let other = BackupInfo(path: "/tmp/other", name: "Other", date: .now, apps: [.make(name: "Delta")])
        coordinator.reconcileBackups(coordinator.currentBackups + [other])
        coordinator.selectBackup(other)
        #expect(coordinator.currentSelectedBackup?.id == other.id)
        #expect(model.selection.total == 1)
        #expect(model.selection.selected == 0)
        #expect(model.selection.overall == 0)
    }

    private func makeSetup(in directory: URL) -> (MainCoordinator, RestoreListViewModel) {
        let backup = BackupInfo(path: directory.appending(path: "backup").path, name: "Backup", date: .now,
                                apps: ["Alpha", "Beta", "Gamma"].map { .make(name: $0) })
        let coordinator = MainCoordinator(backups: [backup], userStore: UserConfigStore(storageURL: directory.appending(path: "apps.json")))
        let model = RestoreListViewModel(coordinator: coordinator)
        return (coordinator, model)
    }

    @Test("重扫只清除已变化的恢复勾选，目录切换不带入旧项")
    func reconcileArchives() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let (coordinator, model) = makeSetup(in: temp.url)
        let original = try #require(coordinator.currentSelectedBackup)
        model.toggleSelectAll()
        coordinator.reconcileBackups([original])
        #expect(model.selection.overall == 3)

        var changed = original
        changed.apps[0].fileDates = [.now]
        changed.apps.removeLast()
        coordinator.reconcileBackups([changed])
        #expect(model.selection.overall == 1)
        #expect(model.selectedBackup?.apps.first(where: \.isSelected)?.name == "Beta")

        coordinator.reconcileBackups([BackupInfo(path: "another/root", name: "New", date: .now, apps: original.apps)])
        #expect(model.selection.overall == 0)
        #expect(model.selectedBackup?.name == "New")
    }

    @Test("增量基准消失后等待重选，避免使用其他备份")
    func incrementalBaseRemoved() throws {
        let temp = try TempDirectory()
        defer { temp.cleanup() }
        let (coordinator, _) = makeSetup(in: temp.url)
        let model = MainViewModel(coordinator: coordinator)
        model.isIncrementalMode = true
        #expect(model.incrementalBaseBackup != nil)
        let other = BackupInfo(path: "other", name: "Other", date: .now, apps: [.make(name: "Alpha")])
        coordinator.reconcileBackups([other])
        #expect(model.incrementalBaseBackup == nil)
        model.requestBackup()
        #expect(model.operationResult?.status == .notPerformed)
        model.selectIncrementalBase(other)
        #expect(model.incrementalBaseBackup?.id == other.id)
    }
}
