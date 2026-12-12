//
//  BackupManagementService.swift
//  PocketPrefs
//
//  Disk operations for backup deletion and merge.
//

import Darwin
import Foundation
import os.log

actor BackupManagementService {
    private let fileManager = FileManager.default
    private let fileOps = FileOperationService.shared
    private let logger = Logger(subsystem: "com.me2.PocketPrefs", category: "BackupManagementService")

    // MARK: - Delete

    /// Deletes the entire backup directory at `backup.path`.
    func deleteBackup(_ backup: BackupInfo) async throws {
        try fileManager.removeItem(atPath: backup.path)
        logger.info("Deleted backup: \(backup.name)")
    }

    /// Deletes a single app sub-directory from within a backup.
    /// The parent is removed only if it is physically empty, including hidden items.
    func deleteAppFromBackup(_ app: BackupAppInfo) async throws {
        let backupDir = URL(fileURLWithPath: app.path).deletingLastPathComponent().path
        try fileManager.removeItem(atPath: app.path)
        logger.info("Deleted app from backup: \(app.name)")

        if rmdir(backupDir) == 0 {
            logger.info("Removed empty backup directory: \(backupDir)")
        } else if errno != ENOTEMPTY && errno != ENOENT {
            logger.warning("Could not remove empty backup directory: \(backupDir), errno: \(errno)")
        }
    }

    // MARK: - Merge

    /// Merges multiple backups into a new backup using newest-wins strategy.
    ///
    /// Precondition: `backups.count >= 2`; each `backup.path` must exist on disk.
    /// Postcondition: A new backup directory is created under `baseDir`.
    ///   Original backups are **not** deleted.
    /// - Parameters:
    ///   - backups: Backups to merge (must contain ≥ 2 entries).
    ///   - baseDir: Directory to create the merged backup in. Defaults to the user's
    ///     configured backup directory when `nil`. Pass an explicit path in tests.
    /// - Returns: Path of the newly created backup directory.
    func mergeBackups(_ backups: [BackupInfo], baseDir: String? = nil) async throws -> String {
        if let damaged = backups.first(where: { !$0.scanIssues.isEmpty }) {
            throw AppError.invalidBackupFormat(path: damaged.path)
        }
        let sorted = backups.sorted { $0.date > $1.date }
        var seen = Set<String>()
        let winners = sorted.flatMap(\.apps).filter { seen.insert($0.bundleId).inserted }
        let resolvedBase = if let baseDir {
            baseDir
        } else {
            await PreferencesManager.shared.getBackupDirectory()
        }

        let root = URL(fileURLWithPath: resolvedBase, isDirectory: true)
        let destination = BackupService.destination(in: root)
        let staging = root.appendingPathComponent(".merge-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            for app in winners {
                try await fileOps.copyArchivedApp(app, to: staging)
            }
            try fileManager.moveItem(at: staging, to: destination)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
        logger.info("Merged \(winners.count) apps into \(destination.lastPathComponent)")
        return destination.path
    }
}
