import SwiftUI

@MainActor
@Observable
final class RestoreListViewModel {
    let coordinator: MainCoordinator
    var searchText = ""
    var isRefreshing = false

    var selectedBackup: BackupInfo? { coordinator.currentSelectedBackup }

    struct Selection {
        let selected: Int
        let total: Int
        let overall: Int
        var allSelected: Bool { total > 0 && selected == total }
    }

    var selection: Selection {
        let source = selectedBackup?.apps ?? []
        let visible = matchingApps(in: source)
        return Selection(selected: visible.count(where: \.isSelected), total: visible.count,
                         overall: source.count(where: \.isSelected))
    }

    // MARK: - Persistent Sort Option

    /// Observable stored property — @Observable macro tracks this for UI re-renders.
    /// didSet syncs the new value to UserDefaults via @AppStorage.
    var currentSortOption: SortOption = .nameAscending {
        didSet {
            guard oldValue != currentSortOption else { return }
            guard supportedSortOptions.contains(currentSortOption) else {
                currentSortOption = oldValue
                return
            }
            sortOptionRawValue = currentSortOption.rawValue
        }
    }

    /// Persistence only — @ObservationIgnored prevents macro conflicts with @AppStorage.
    @ObservationIgnored
    @AppStorage("restoreSortOption") private var sortOptionRawValue: String = SortOption.nameAscending.rawValue

    // MARK: - Public Properties

    /// Define available sort options for restore list (exclude date added)
    var supportedSortOptions: [SortOption] {
        [.nameAscending, .nameDescending]
    }

    var filteredApps: [BackupAppInfo] {
        currentSortOption.apply(to: matchingApps(in: selectedBackup?.apps ?? []))
    }

    // MARK: - Initialization

    init(coordinator: MainCoordinator) {
        self.coordinator = coordinator
        // Restore persisted sort option without triggering didSet
        let saved = UserDefaults.standard.string(forKey: "restoreSortOption") ?? ""
        let restored = SortOption(rawValue: saved) ?? .nameAscending
        self.currentSortOption = [SortOption.nameAscending, .nameDescending].contains(restored) ? restored : .nameAscending
    }

    // MARK: - Public Interface

    /// Set sort option — didSet handles persistence and list refresh.
    func setSortOption(_ option: SortOption) {
        guard supportedSortOptions.contains(option) else { return }
        currentSortOption = option
    }

    func toggleSelection(for app: BackupAppInfo) {
        coordinator.toggleRestoreSelection(for: app)
    }

    func toggleSelectAll() {
        let visible = matchingApps(in: selectedBackup?.apps ?? [])
        coordinator.setRestoreSelection(for: Set(visible.map(\.id)), isSelected: !visible.allSatisfy(\.isSelected))
    }

    func refreshBackups() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await coordinator.scanBackups()
    }

    private func matchingApps(in apps: [BackupAppInfo]) -> [BackupAppInfo] {
        if searchText.isEmpty {
            apps
        } else {
            apps.filter { app in
                app.name.localizedCaseInsensitiveContains(searchText) ||
                    app.bundleId.localizedCaseInsensitiveContains(searchText)
            }
        }
    }
}
