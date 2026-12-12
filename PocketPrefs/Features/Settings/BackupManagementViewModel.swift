//
//  BackupManagementViewModel.swift
//  PocketPrefs
//
//  State and business logic for the Backup Management settings tab.
//

import Foundation
import os.log
import SwiftUI

@Observable
@MainActor
final class BackupManagementViewModel {
    // MARK: - State

    var backups: [BackupInfo] = []

    /// Left-column checkbox multi-selection (used for merge / batch delete).
    var selectedBackupIds: Set<String> = []

    /// Backing ID for detailBackup — only the identifier is stored, not the value copy.
    /// Computed property `detailBackup` always derives from `backups`, ensuring the
    /// right-column UI reflects the latest app count after any mutation.
    private var detailBackupId: String?

    /// Right-column detail target (independent from checkbox selection).
    /// Precondition: `backups` must be populated before this returns a non-nil value.
    var detailBackup: BackupInfo? {
        backups.first(where: { $0.id == detailBackupId }) ?? backups.first
    }

    /// Right-column app-level multi-selection (used for batch delete).
    var selectedDetailAppIds: Set<String> = []

    var pendingAlert: AlertModel?

    // MARK: - Size Caches

    /// Backup directory path → formatted total size string.
    var backupSizeCache: [String: String] = [:]

    /// App sub-directory path → formatted size string.
    var appSizeCache: [String: String] = [:]

    private(set) var backupsChanged = false
    var isLoading = false
    var isRefreshing = false
    var isMerging = false
    private(set) var isDeleting = false

    var canChangeSelection: Bool { !isLoading && !isDeleting && !isMerging }

    // MARK: - Computed

    var canMerge: Bool {
        selectedBackupIds.count >= 2 && canChangeSelection
    }

    var canBatchDelete: Bool {
        !selectedBackupIds.isEmpty && canChangeSelection
    }

    var selectedCount: Int {
        selectedBackupIds.count
    }

    var selectedDetailCount: Int {
        selectedDetailAppIds.count
    }

    var canRefresh: Bool {
        !isLoading && !isRefreshing && !isMerging && !isDeleting
    }

    // MARK: - Dependencies

    private let managementService: BackupManagementService
    private(set) var sizeRevision = UUID()
    private let logger = Logger(subsystem: "com.me2.PocketPrefs", category: "BackupManagementViewModel")
    @ObservationIgnored private var pendingMutationTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let scanOperation: @MainActor () async -> [BackupInfo]
    @ObservationIgnored private let deleteBackupOperation: @MainActor (BackupInfo) async throws -> Void
    @ObservationIgnored private let deleteAppOperation: @MainActor (BackupAppInfo) async throws -> Void

    init(
        scanOperation: (@MainActor () async -> [BackupInfo])? = nil,
        deleteBackupOperation: (@MainActor (BackupInfo) async throws -> Void)? = nil,
        deleteAppOperation: (@MainActor (BackupAppInfo) async throws -> Void)? = nil
    ) {
        let scanner = BackupService()
        let manager = BackupManagementService()
        managementService = manager
        self.scanOperation = scanOperation ?? { await scanner.scanBackups(for: .management) }
        self.deleteBackupOperation = deleteBackupOperation ?? { try await manager.deleteBackup($0) }
        self.deleteAppOperation = deleteAppOperation ?? { try await manager.deleteAppFromBackup($0) }
    }

    // MARK: - Load

    func loadBackups() async {
        isLoading = true
        sizeRevision = UUID()
        defer { isLoading = false }

        let scanned = await scanOperation()
        guard !Task.isCancelled else { return }
        backups = scanned
        reconcileSelectionWithCurrentBackups()

        selectedDetailAppIds.removeAll()

        sizeRevision = UUID()
    }

    func reconcileSelectionWithCurrentBackups() {
        let currentBackupIds = Set(backups.map(\.id))
        selectedBackupIds.formIntersection(currentBackupIds)

        guard let detailBackupId, currentBackupIds.contains(detailBackupId) else {
            self.detailBackupId = backups.first?.id
            return
        }
    }

    // MARK: - Size Computation

    /// A visible row or the current detail owns this task; SwiftUI cancels it on disappearance.
    func loadSizes(for backup: BackupInfo) async {
        guard !isLoading, backupSizeCache[backup.id] == nil else { return }
        let revision = sizeRevision
        do {
            let sizes = try await FileSizeService.shared.measure(at: backup.path, withChildSizes: true)
            guard !Task.isCancelled, revision == sizeRevision else { return }
            backupSizeCache[backup.id] = FileSizeService.Measurement.display(sizes.bytes)
            for app in backup.apps {
                appSizeCache[app.id] = FileSizeService.Measurement.display(sizes.childBytes[app.path] ?? 0)
            }
        } catch is CancellationError {
            return
        } catch {
            logger.debug("Could not measure \(backup.path): \(error)")
        }
    }

    // MARK: - Backup Selection (left column)

    func toggleBackupSelection(_ id: String) {
        guard canChangeSelection else { return }
        if selectedBackupIds.contains(id) {
            selectedBackupIds.remove(id)
        } else {
            selectedBackupIds.insert(id)
        }
    }

    /// Switches the right-column detail view; resets app selection.
    func selectDetailBackup(_ backup: BackupInfo) {
        guard canChangeSelection else { return }
        detailBackupId = backup.id
        selectedDetailAppIds.removeAll()
    }

    // MARK: - App Selection (right column)

    func toggleDetailAppSelection(_ id: String) {
        guard canChangeSelection else { return }
        if selectedDetailAppIds.contains(id) {
            selectedDetailAppIds.remove(id)
        } else {
            selectedDetailAppIds.insert(id)
        }
    }

    func clearDetailSelection() {
        guard canChangeSelection else { return }
        selectedDetailAppIds.removeAll()
    }

    // MARK: - Batch Delete Apps (right-column confirmation)

    /// Precondition: `detailBackup` must be non-nil and `selectedDetailAppIds` must be non-empty.
    func deleteSelectedDetailApps() {
        guard canChangeSelection, let backup = detailBackup else { return }
        let toDelete = backup.apps.filter { selectedDetailAppIds.contains($0.id) }
        guard !toDelete.isEmpty else { return }

        pendingAlert = AlertModel(
            title: String(localized: "Settings_Delete_Confirmation_Title"),
            message: String(
                localized: "Backup_Management_Delete_Apps_Message",
                defaultValue: "Delete \(toDelete.count) selected app backup(s) from this backup? This action cannot be undone."
            ),
            primaryLabel: String(localized: "Common_Delete"),
            style: .destructive,
            primaryAction: { [weak self] in
                self?.executeDeleteDetailApps(toDelete, backupID: backup.id)
            }
        )
    }

    // MARK: - Batch Delete Backups (toolbar confirmation)

    func batchDeleteSelectedBackups() {
        guard canBatchDelete else { return }
        let toDelete = backups.filter { selectedBackupIds.contains($0.id) }
        guard !toDelete.isEmpty else { return }

        pendingAlert = AlertModel(
            title: String(localized: "Backup_Management_Batch_Delete_Title"),
            message: String(
                localized: "Backup_Management_Batch_Delete_Message",
                defaultValue: "Delete \(toDelete.count) selected backups? This action cannot be undone."
            ),
            primaryLabel: String(localized: "Common_Delete"),
            style: .destructive,
            primaryAction: { [weak self] in
                self?.executeBatchDeleteBackups(toDelete)
            }
        )
    }

    // MARK: - Merge (confirmation)

    func performMerge() {
        guard canMerge else { return }
        let toMerge = backups.filter { selectedBackupIds.contains($0.id) }
        guard toMerge.count >= 2 else { return }

        var uniqueBundleIds = Set<String>()
        toMerge.forEach { $0.apps.forEach { uniqueBundleIds.insert($0.bundleId) } }

        pendingAlert = AlertModel(
            title: String(
                localized: "Backup_Management_Merge_Title",
                defaultValue: "Merge \(toMerge.count) Backups?"
            ),
            message: String(
                localized: "Backup_Management_Merge_Message",
                defaultValue: "Will merge \(toMerge.count) backups containing \(uniqueBundleIds.count) apps. Same app keeps the newest version. Original backups are preserved."
            ),
            primaryLabel: String(localized: "Backup_Management_Merge_Button"),
            style: .confirm,
            primaryAction: { [weak self] in
                self?.executeMerge(toMerge)
            }
        )
    }

    // MARK: - Refresh

    func refresh() async {
        guard canRefresh else { return }

        backupsChanged = true
        isRefreshing = true
        let startedAt = Date()
        defer { isRefreshing = false }

        backupSizeCache.removeAll()
        appSizeCache.removeAll()
        await loadBackups()

        let minimumFeedbackDuration = 0.35
        let elapsed = Date().timeIntervalSince(startedAt)
        let remaining = minimumFeedbackDuration - elapsed

        if remaining > 0 {
            try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
        }
    }

    /// Waits until all tracked mutation tasks have completed.
    func waitForPendingMutations() async {
        while true {
            let pendingTasks = Array(pendingMutationTasks.values)
            guard !pendingTasks.isEmpty else { return }

            for task in pendingTasks {
                await task.value
            }
        }
    }

    // MARK: - Private Helpers

    private func runTrackedMutation(_ operation: @escaping @MainActor () async -> Void) {
        let taskId = UUID()
        let task = Task { @MainActor [weak self] in
            defer { self?.pendingMutationTasks.removeValue(forKey: taskId) }
            await operation()
        }
        pendingMutationTasks[taskId] = task
    }

    private func executeDeleteDetailApps(_ toDelete: [BackupAppInfo], backupID: String) {
        guard canChangeSelection else { return }
        isDeleting = true
        runTrackedMutation { [weak self] in
            guard let self else { return }
            defer { self.isDeleting = false }

            var failures: [(id: String, name: String, reason: String)] = []
            for app in toDelete {
                do {
                    try await self.deleteAppOperation(app)
                    self.backupsChanged = true
                    self.appSizeCache.removeValue(forKey: app.id)
                    self.backupSizeCache.removeValue(forKey: backupID)
                } catch {
                    failures.append((app.id, app.name, error.localizedDescription))
                }
            }
            await self.loadBackups()
            if self.detailBackup?.id == backupID {
                let remainingIDs = Set(self.detailBackup?.apps.map(\.id) ?? [])
                self.selectedDetailAppIds = Set(failures.map(\.id)).intersection(remainingIDs)
            }
            self.reportDeletionFailures(failures)
        }
    }

    private func executeBatchDeleteBackups(_ toDelete: [BackupInfo]) {
        guard canChangeSelection else { return }
        isDeleting = true
        runTrackedMutation { [weak self] in
            guard let self else { return }
            defer { self.isDeleting = false }

            var failures: [(id: String, name: String, reason: String)] = []
            for backup in toDelete {
                do {
                    try await self.deleteBackupOperation(backup)
                    self.backupsChanged = true
                    self.backupSizeCache.removeValue(forKey: backup.id)
                    for app in backup.apps { self.appSizeCache.removeValue(forKey: app.id) }
                } catch {
                    failures.append((backup.id, backup.formattedName, error.localizedDescription))
                }
            }
            await self.loadBackups()
            self.selectedBackupIds = Set(failures.map(\.id)).intersection(Set(self.backups.map(\.id)))
            self.reportDeletionFailures(failures)
        }
    }

    private func executeMerge(_ toMerge: [BackupInfo]) {
        guard canMerge else { return }
        isMerging = true
        runTrackedMutation { [weak self] in
            guard let self else { return }
            defer { self.isMerging = false }

            do {
                _ = try await self.managementService.mergeBackups(toMerge)
                self.backupsChanged = true
                await self.loadBackups()
            } catch {
                self.logger.error("Merge failed: \(error)")
                self.pendingAlert = AlertModel.info(
                    title: String(localized: "Error"),
                    message: error.localizedDescription
                )
            }
        }
    }

    private func reportDeletionFailures(_ failures: [(id: String, name: String, reason: String)]) {
        guard !failures.isEmpty else { return }
        pendingAlert = AlertModel.info(
            title: String(localized: "Backup_Management_Delete_Failed_Title"),
            message: failures.map { "\($0.name): \($0.reason)" }.joined(separator: "\n\n")
        )
    }
}
