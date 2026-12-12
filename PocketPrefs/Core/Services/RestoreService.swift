//
//  RestoreService.swift
//  PocketPrefs
//
//  Restore operations service
//

import Foundation
import os.log

actor RestoreService {
    private let logger = Logger(subsystem: "com.me2.PocketPrefs", category: "RestoreService")
    private let fileOps = FileOperationService.shared
    
    // MARK: - Public Interface
    
    /// Perform restore operation from selected backup
    /// - Parameters:
    ///   - backup: Backup info containing apps to restore
    ///   - onProgress: Progress callback for UI updates
    /// - Returns: Restore result with success/failure counts
    func performRestore(
        backup: BackupInfo,
        createBackupBeforeRestore: Bool = true,
        onProgress: ProgressHandler? = nil,
    ) async -> TransferResult {
        let selectedApps = backup.apps.filter(\.isSelected)
        
        guard !selectedApps.isEmpty else {
            logger.warning("No apps selected for restore")
            return TransferResult(successCount: 0, failedApps: [], totalProcessed: 0)
        }
        
        logger.info("Starting restore: \(selectedApps.count) apps")
        await onProgress?(.idle)
        
        let plans = selectedApps.map(RestorePlan.init)
        // A second successful swap at the same destination would displace the pre-restore copy.
        var owners: [String: [String]] = [:]
        for plan in plans {
            for entry in plan.entries {
                owners[entry.destination, default: []].append("\(plan.app.name) (\(plan.app.bundleId))")
            }
        }

        var successCount = 0
        var failedApps: [(String, Error)] = []
        for (index, plan) in plans.enumerated() {
            var issues = plan.issues
            for entry in plan.entries {
                if let apps = owners[entry.destination], apps.count > 1 {
                    let names = apps.joined(separator: ", ")
                    issues.reasons.append(String(localized: "Restore_Shared_Destination",
                                                 defaultValue: "Skipped \(entry.originalPath). Multiple entries target this path: \(names)"))
                    continue
                }
                let source = URL(fileURLWithPath: plan.app.path).appendingPathComponent(entry.storedName)
                do {
                    try await fileOps.restoreItem(from: source, to: entry.originalPath, keepPrevious: createBackupBeforeRestore)
                    issues.completed += 1
                } catch {
                    issues.record(error, at: entry.originalPath)
                }
            }
            if issues.completed == 0 || !issues.reasons.isEmpty {
                failedApps.append((plan.app.name, issues))
            } else {
                successCount += 1
            }
            await onProgress?(ProgressUpdate(
                completed: index + 1, total: plans.count,
                message: String(localized: "Restore_Progress_Message", defaultValue: "Restoring \(plan.app.name)...")
            ))
        }
        return TransferResult(successCount: successCount, failedApps: failedApps, totalProcessed: plans.count)
    }
}

private struct RestorePlan {
    let app: BackupAppInfo
    let entries: [BackupEntry]
    let issues: ConfigurationFileIssues

    init(app: BackupAppInfo) {
        self.app = app
        (entries, issues) = BackupManifest.restorePlan(paths: app.configPaths, mapping: app.backupEntries)
    }
}

private extension BackupEntry {
    // Match restoreItem's spelling without following symbolic links.
    var destination: String { NSString(string: originalPath).expandingTildeInPath }
}
