//
//  CustomAppManager.swift
//  PocketPrefs
//
//  Custom app management for Settings interface
//

import AppKit
import Foundation
import Observation
import os.log

@Observable
@MainActor
final class CustomAppManager {
    private(set) var customApps: [AppConfig] = []
    var selectedApp: AppConfig?
    var selectedAppIds: Set<String> = []
    var newlyAddedAppId: String?
    var pendingRevealAppId: String?
    
    private let logger = Logger(subsystem: "com.me2.PocketPrefs", category: "CustomAppManager")
    let userStore: UserConfigStore
    @ObservationIgnored
    private var clearNewlyAddedBadgeTask: Task<Void, Never>?
    
    init(userStore: UserConfigStore = .shared) {
        self.userStore = userStore
        syncFromStore()
    }

    func observeStore() async {
        let changes = userStore.subscribe()
        syncFromStore()
        defer { clearNewlyAddedBadgeTask?.cancel() }
        for await event in changes {
            guard !Task.isCancelled else { break }
            syncFromStore()
            if case .appAdded(let app) = event {
                selectedApp = app
                markAppAsNew(app.id)
                pendingRevealAppId = app.id
            }
        }
    }

    // MARK: - State Synchronization
    
    private func syncFromStore() {
        let conflicts = userStore.conflictingIDs
        customApps = userStore.customApps.filter { !conflicts.contains($0.id) }
        
        let validIds = Set(customApps.map(\.id))
        selectedAppIds.formIntersection(validIds)
        
        if let currentSelectedId = selectedApp?.id {
            selectedApp = customApps.first { $0.id == currentSelectedId }
        }
        
        logger.debug("Synced \(self.customApps.count) apps")
    }
    
    private func markAppAsNew(_ appId: String) {
        clearNewlyAddedBadgeTask?.cancel()
        newlyAddedAppId = appId

        clearNewlyAddedBadgeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))

            guard !Task.isCancelled else { return }
            self?.clearNewlyAddedAppIfNeeded(appId)
        }
    }

    private func clearNewlyAddedAppIfNeeded(_ appId: String) {
        guard newlyAddedAppId == appId else { return }
        newlyAddedAppId = nil
        clearNewlyAddedBadgeTask = nil
    }

    func consumePendingRevealAppId(_ appId: String) {
        guard pendingRevealAppId == appId else { return }
        pendingRevealAppId = nil
    }
    
    // MARK: - App Management
    
    func createNewApp(name: String, bundleId: String) -> AppConfig {
        AppConfig(
            name: name,
            bundleId: bundleId,
            configPaths: [],
            isSelected: false,
            isInstalled: true,
            category: .custom,
            isUserAdded: true,
        )
    }
    
    func addApp(_ app: AppConfig) throws {
        try userStore.addApp(app)
    }

    func updateApp(_ app: AppConfig) throws {
        try userStore.updateApp(app)
    }

    func removeSelectedApps() throws {
        try userStore.removeApps(selectedAppIds)
        if let newlyAddedAppId, selectedAppIds.contains(newlyAddedAppId) {
            self.newlyAddedAppId = nil
        }
        if let pendingRevealAppId, selectedAppIds.contains(pendingRevealAppId) {
            self.pendingRevealAppId = nil
        }
        selectedAppIds.removeAll()
    }

    // MARK: - Selection Management
    
    func toggleSelection(for appId: String) {
        if selectedAppIds.contains(appId) {
            selectedAppIds.remove(appId)
        } else {
            selectedAppIds.insert(appId)
        }
    }
    
    func selectAll() {
        selectedAppIds = Set(customApps.map(\.id))
    }
    
    func deselectAll() {
        selectedAppIds.removeAll()
    }
}
