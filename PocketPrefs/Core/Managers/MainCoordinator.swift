//
//  MainCoordinator.swift
//  PocketPrefs
//
//  Core business logic coordination with event-driven architecture
//

import Foundation
import os.log
import SwiftUI

@MainActor
@Observable
final class MainCoordinator {
    // MARK: - Internal State

    // MARK: - Published State

    private(set) var currentApps: [AppConfig] = []
    private(set) var conflictingAppIDs: [String] = []
    private(set) var availableBackups: [BackupInfo] = []
    private var selectedBackupID: String?
    
    // MARK: - Icon Refresh
    
    var iconRefreshTrigger = UUID()
    
    // MARK: - Services
    
    @ObservationIgnored private let logger = Logger(subsystem: "com.me2.PocketPrefs", category: "MainCoordinator")
    @ObservationIgnored private let iconService = IconService.shared
    @ObservationIgnored private let backupService = BackupService()
    @ObservationIgnored private let restoreService = RestoreService()
    @ObservationIgnored private let fileOps = FileOperationService.shared
    @ObservationIgnored private let userStore: UserConfigStore
    
    // MARK: - Tasks Management
    
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    
    // MARK: - Initialization
    
    init() {
        userStore = .shared
        Task {
            await loadApps()
            await scanBackups()
        }
        
        subscribeToEvents()
    }

    /// Snapshot-backed initialization avoids startup scans and shared storage in tests.
    init(apps: [AppConfig] = [], backups: [BackupInfo], userStore: UserConfigStore) {
        self.userStore = userStore
        currentApps = apps
        availableBackups = backups
        selectedBackupID = backups.first?.id
    }
    
    // MARK: - Public Accessors
    
    var currentBackups: [BackupInfo] {
        availableBackups
    }

    var currentSelectedBackup: BackupInfo? {
        availableBackups.first { $0.id == selectedBackupID }
    }

    func app(withID id: String?) -> AppConfig? {
        guard let id else { return nil }
        return currentApps.first { $0.id == id }
    }
    
    // MARK: - Event Subscriptions
    
    private func subscribeToEvents() {
        tasks.append(Task { await subscribeToUserConfigEvents() })
        tasks.append(Task { await subscribeToSettingsEvents() })
        tasks.append(Task { await subscribeToIconEvents() })
    }
    
    private func subscribeToUserConfigEvents() async {
        let eventStream = userStore.subscribe()
        
        for await event in eventStream {
            guard !Task.isCancelled else { break }
            
            switch event {
            case .appAdded(let app):
                logger.info("User config event: app added - \(app.name)")
            case .appUpdated(let app):
                logger.info("User config event: app updated - \(app.name)")
            case .appsRemoved(let ids):
                logger.info("User config event: apps removed - \(ids.count) apps")
            case .batchUpdated(let apps):
                logger.info("User config event: batch update - \(apps.count) apps")
            }
            
            await loadApps()
        }
    }
    
    private func subscribeToSettingsEvents() async {
        let eventStream = SettingsEventPublisher.shared.subscribe()
        
        for await event in eventStream {
            guard !Task.isCancelled else { break }
            
            if case .directoryChanged = event {
                availableBackups = []
                selectedBackupID = nil
            }
            await scanBackups()
        }
    }

    private func subscribeToIconEvents() async {
        var loadedIcons: Set<String> = []
        
        for await bundleId in iconService.events {
            guard !Task.isCancelled else { break }
            loadedIcons.insert(bundleId)
            
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled else { break }
            
            if !loadedIcons.isEmpty {
                logger.debug("Batch icon update: \(loadedIcons.count) icons loaded")
                loadedIcons.removeAll()
                iconRefreshTrigger = UUID()
            }
        }
    }
    
    // MARK: - App Management
    
    func loadApps() async {
        let conflicts = userStore.conflictingIDs
        conflictingAppIDs = conflicts.sorted()
        let allApps = (userStore.activePresets + userStore.customApps).filter { !conflicts.contains($0.id) }

        var updated = allApps
        await withTaskGroup(of: (Int, Bool).self) { group in
            for (index, app) in allApps.enumerated() {
                group.addTask { [fileOps] in
                    (index, await fileOps.checkIfAppInstalled(bundleId: app.bundleId))
                }
            }
            for await (index, installed) in group {
                updated[index].isInstalled = installed
            }
        }
        guard !Task.isCancelled else { return }
        reconcileApps(updated)
    }

    func reconcileApps(_ apps: [AppConfig]) {
        let checked = Dictionary(uniqueKeysWithValues: currentApps.filter(\.isSelected).map { ($0.id, $0.configPaths) })
        currentApps = apps.map { app in
            var updated = app
            updated.isSelected = app.isInstalled && checked[app.id] == app.configPaths
            return updated
        }
    }

    // MARK: - Icon Management
    
    func getIcon(for app: AppConfig) -> NSImage {
        iconService.getIcon(for: app.bundleId, category: app.category)
    }
    
    func getIcon(for backupApp: BackupAppInfo) -> NSImage {
        iconService.getIcon(for: backupApp.bundleId, category: backupApp.category)
    }
    
    // MARK: - Backup Management
    
    func scanBackups() async {
        let backups = await backupService.scanBackups()
        guard !Task.isCancelled else { return }

        reconcileBackups(backups)
    }

    func reconcileBackups(_ scanned: [BackupInfo]) {
        let previous = Dictionary(uniqueKeysWithValues: availableBackups.map { ($0.id, $0) })
        availableBackups = scanned.map { backup in
            guard let old = previous[backup.id] else { return backup }
            let checked = Dictionary(uniqueKeysWithValues: old.apps.filter(\.isSelected).map { ($0.id, $0) })
            guard !checked.isEmpty else { return backup }
            var refreshed = backup
            for index in refreshed.apps.indices {
                let app = refreshed.apps[index]
                guard let prior = checked[app.id] else { continue }
                refreshed.apps[index].isSelected = app.hasSameArchive(as: prior) && app.fileDates == prior.fileDates
            }
            return refreshed
        }
        if currentSelectedBackup == nil {
            selectedBackupID = availableBackups.first?.id
        }
    }

    func selectBackup(_ backup: BackupInfo) {
        guard availableBackups.contains(where: { $0.id == backup.id }) else { return }
        selectedBackupID = backup.id
    }

    // MARK: - App Deletion
    
    func deleteApp(_ app: AppConfig) throws {
        if app.isUserAdded {
            try userStore.removeApps([app.id])
        } else {
            userStore.removePreset(app.id)
        }
    }
    
    // MARK: - Selection Management
    
    func toggleSelection(for app: AppConfig) {
        guard let index = currentApps.firstIndex(where: { $0.id == app.id }) else { return }
        currentApps[index].isSelected.toggle()
    }
    
    func selectAll() {
        currentApps = currentApps.map { app in
            var updated = app
            if updated.isInstalled {
                updated.isSelected = true
            }
            return updated
        }
    }
    
    func deselectAll() {
        currentApps = currentApps.map { app in
            var updated = app
            updated.isSelected = false
            return updated
        }
    }
    
    func toggleRestoreSelection(for app: BackupAppInfo) {
        modifyBackupApps { apps in
            guard let index = apps.firstIndex(where: { $0.id == app.id }) else { return }
            apps[index].isSelected.toggle()
        }
    }

    func setRestoreSelection(for appIDs: Set<String>, isSelected: Bool) {
        guard !appIDs.isEmpty else { return }
        modifyBackupApps { apps in
            for index in apps.indices where appIDs.contains(apps[index].id) {
                apps[index].isSelected = isSelected
            }
        }
    }
    
    func deselectAllRestoreApps() {
        modifyBackupApps { apps in
            apps = apps.map { app in
                var updated = app
                updated.isSelected = false
                return updated
            }
        }
    }
    
    // MARK: - Operations
    
    func performBackupOperation(
        apps: [AppConfig],
        mode: BackupMode,
        onProgress: @escaping ProgressHandler,
    ) async -> BackupResult {
        await onProgress(ProgressUpdate(
            fraction: 0.0,
            message: String(localized: "Backup_Starting", defaultValue: "Starting configuration backup..."),
        ))
        
        let result = await backupService.performBackup(
            apps: apps,
            mode: mode,
            onProgress: onProgress,
        )
        
        await onProgress(.completed(message: result.statusMessage))
        await scanBackups()
        return result
    }
    
    func performRestoreOperation(
        backup: BackupInfo,
        createBackupBeforeRestore: Bool,
        onProgress: @escaping ProgressHandler,
    ) async -> RestoreResult {
        await onProgress(ProgressUpdate(
            fraction: 0.0,
            message: String(localized: "Restore_Starting", defaultValue: "Starting configuration restore..."),
        ))
        
        let result = await restoreService.performRestore(
            backup: backup,
            createBackupBeforeRestore: createBackupBeforeRestore,
            onProgress: onProgress,
        )
        
        await onProgress(.completed(message: result.statusMessage))
        await loadApps()
        return result
    }
    
    // MARK: - Private Helpers
    
    private func modifyBackupApps(_ modify: (inout [BackupAppInfo]) -> Void) {
        guard let index = availableBackups.firstIndex(where: { $0.id == selectedBackupID }) else { return }
        modify(&availableBackups[index].apps)
    }
}
