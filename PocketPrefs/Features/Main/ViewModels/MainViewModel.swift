//
//  MainViewModel.swift
//  PocketPrefs
//
//  Global UI state management and operation coordination
//

import Foundation
import SwiftUI

@MainActor
@Observable
final class MainViewModel {
    // MARK: - Operation State
    
    private(set) var isProcessing = false
    private(set) var operationResult: OperationSummary?
    private(set) var progress = ProgressUpdate.idle
    
    // MARK: - Incremental Backup State
    
    var isIncrementalMode = false {
        didSet {
            if isIncrementalMode && !oldValue && incrementalBaseID == nil {
                incrementalBaseID = coordinator.currentBackups.first(where: \.canBeIncrementalBase)?.id
            }
        }
    }
    private var incrementalBaseID: String?

    var incrementalBaseBackup: BackupInfo? {
        coordinator.currentBackups.first { $0.id == incrementalBaseID && $0.canBeIncrementalBase }
    }

    // MARK: - Dependencies
    
    private let coordinator: MainCoordinator
    typealias BackupOperation = @MainActor ([AppConfig], BackupMode, @escaping ProgressHandler) async -> TransferResult
    typealias RestoreOperation = @MainActor (BackupInfo, Bool, @escaping ProgressHandler) async -> TransferResult
    @ObservationIgnored private let backupOperation: BackupOperation
    @ObservationIgnored private let restoreOperation: RestoreOperation
    @ObservationIgnored private let restoreBackupPreference: @MainActor () -> Bool
    @ObservationIgnored private var operationTask: Task<Void, Never>?
    
    // MARK: - Initialization
    
    init(
        coordinator: MainCoordinator,
        backupOperation: BackupOperation? = nil,
        restoreOperation: RestoreOperation? = nil,
        restoreBackupPreference: @escaping @MainActor () -> Bool = { PreferencesManager.shared.createBackupBeforeRestore }
    ) {
        self.coordinator = coordinator
        self.backupOperation = backupOperation ?? { apps, mode, progress in
            await coordinator.performBackupOperation(apps: apps, mode: mode, onProgress: progress)
        }
        self.restoreOperation = restoreOperation ?? { backup, createBackup, progress in
            await coordinator.performRestoreOperation(backup: backup, createBackupBeforeRestore: createBackup, onProgress: progress)
        }
        self.restoreBackupPreference = restoreBackupPreference
    }
    
    deinit {
        operationTask?.cancel()
    }
    
    // MARK: - Window-owned Operation

    private func startOperation(_ operation: @escaping @MainActor (@escaping ProgressHandler) async -> OperationSummary) {
        isProcessing = true
        progress = .idle
        operationTask = Task { [weak self] in
            let result = await operation { [weak self] update in
                // The last processed app can still be a failure. Only the result confirms success.
                guard update != .idle, update.fraction < 1 else { return }
                self?.progress = update
            }
            guard !Task.isCancelled, let self else { return }
            self.operationResult = result
            self.isProcessing = false
            self.operationTask = nil
        }
    }

    // MARK: - Public Interface
    
    /// Select base backup for incremental operations
    func selectIncrementalBase(_ backup: BackupInfo) {
        guard backup.canBeIncrementalBase else { return }
        incrementalBaseID = backup.id
    }
    
    /// Request backup operation
    func requestBackup() {
        guard !isProcessing, operationResult == nil else { return }
        let apps = coordinator.currentApps
        var mode = BackupMode.regular
        if isIncrementalMode {
            guard let base = incrementalBaseBackup else {
                operationResult = OperationSummary(kind: .backup, result: TransferResult(
                    notice: String(localized: "Incremental_Reselect_Base"),
                    successCount: 0, failedApps: [], totalProcessed: 0
                ))
                return
            }
            mode = .incremental(base)
        }
        startOperation { [backupOperation] progress in
            OperationSummary(kind: .backup, result: await backupOperation(apps, mode, progress))
        }
    }
    
    /// Request restore operation
    func requestRestore() {
        guard !isProcessing, operationResult == nil else { return }
        guard let backup = coordinator.currentSelectedBackup else {
            operationResult = OperationSummary(kind: .restore, result: TransferResult(
                notice: String(localized: "Operation_Result_Missing_Backup"),
                successCount: 0, failedApps: [], totalProcessed: 0
            ))
            return
        }
        let createBackup = restoreBackupPreference()
        startOperation { [restoreOperation] progress in
            OperationSummary(kind: .restore, result: await restoreOperation(backup, createBackup, progress))
        }
    }

    func dismissOperationResult() {
        guard !isProcessing else { return }
        progress = .idle
        operationResult = nil
    }

    func waitForOperation() async {
        await operationTask?.value
    }
}
