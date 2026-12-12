//
//  BackupModels.swift
//  PocketPrefs
//
//  Backup-related data models
//

import Foundation

// MARK: - Backup Information

struct BackupInfo: Identifiable, Hashable {
    var id: String {
        path
    }

    let path: String
    let name: String
    let date: Date
    var apps: [BackupAppInfo] = []
    var scanIssues: [String] = []

    var canBeIncrementalBase: Bool { !apps.isEmpty && scanIssues.isEmpty }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: BackupInfo, rhs: BackupInfo) -> Bool {
        lhs.path == rhs.path &&
            lhs.name == rhs.name &&
            lhs.date == rhs.date &&
            lhs.apps == rhs.apps &&
            lhs.scanIssues == rhs.scanIssues
    }
}

// MARK: - Backup Entry (Path → StoredName Mapping)

struct BackupEntry: Codable, Equatable {
    let originalPath: String
    let storedName: String
}

/// An app can have usable files even when other configured paths could not be copied.
struct ConfigurationFileIssues: LocalizedError {
    var completed = 0
    var reasons: [String] = []

    mutating func record(_ error: Error, at path: String) {
        reasons.append("\(path) — \(error.localizedDescription)")
    }

    var errorDescription: String? {
        let summary = String(localized: "Operation_Files_Copied", defaultValue: "Files or folders copied: \(completed)")
        return ([summary] + reasons).joined(separator: "\n")
    }
}

// MARK: - Backup App Information

struct BackupAppInfo: Identifiable, Hashable {
    var id: String {
        path
    }

    let name: String
    let path: String
    let bundleId: String
    let configPaths: [String]
    var isCurrentlyInstalled: Bool
    var isSelected: Bool
    let category: AppCategory // Add category for icon retrieval
    var backupEntries: [BackupEntry]?
    // Scan-only state. A changed archive should not retain a previous restore selection.
    var fileDates: [Date?] = []

    func hasSameArchive(as other: BackupAppInfo) -> Bool {
        path == other.path && bundleId == other.bundleId
            && configPaths == other.configPaths && backupEntries == other.backupEntries
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: BackupAppInfo, rhs: BackupAppInfo) -> Bool {
        lhs.name == rhs.name &&
            lhs.path == rhs.path &&
            lhs.bundleId == rhs.bundleId &&
            lhs.configPaths == rhs.configPaths &&
            lhs.isCurrentlyInstalled == rhs.isCurrentlyInstalled &&
            lhs.isSelected == rhs.isSelected &&
            lhs.category == rhs.category &&
            lhs.backupEntries == rhs.backupEntries &&
            lhs.fileDates == rhs.fileDates
    }
}

// MARK: - Backup Operation Result

enum BackupMode {
    case regular
    case incremental(BackupInfo)
}

struct BackupResult {
    var notice: String? = nil
    let successCount: Int
    let failedApps: [(name: String, error: Error)]
    let totalProcessed: Int

    var isCompleteSuccess: Bool {
        failedApps.isEmpty && successCount > 0
    }

    var statusMessage: String {
        if isCompleteSuccess {
            return String(localized: "Backup_Success_Message", defaultValue: "✅ Backup complete! Successfully backed up \(successCount) app configurations")
        } else if failedApps.isEmpty, successCount == 0 {
            return String(localized: "Backup_No_Apps_Processed", defaultValue: "No app configurations were backed up")
        } else {
            let failedNames = failedApps.map(\.name).joined(separator: ", ")
            return String(localized: "Backup_Partial_Success_Message", defaultValue: "⚠️ Backup complete. Success: \(successCount), Failed: \(failedNames)")
        }
    }
}

// MARK: - Restore Operation Result

struct RestoreResult {
    let successCount: Int
    let failedApps: [(name: String, error: Error)]
    let totalProcessed: Int

    var isCompleteSuccess: Bool {
        failedApps.isEmpty && successCount > 0
    }

    var statusMessage: String {
        if isCompleteSuccess {
            return String(localized: "Restore_Success_Message", defaultValue: "✅ Restore complete! Successfully restored \(successCount) app configurations")
        } else if failedApps.isEmpty, successCount == 0 {
            return String(localized: "Restore_No_Apps_Processed", defaultValue: "No app configurations were restored")
        } else {
            let failedNames = failedApps.map(\.name).joined(separator: ", ")
            return String(localized: "Restore_Partial_Success_Message", defaultValue: "⚠️ Restore complete. Success: \(successCount), Failed: \(failedNames)")
        }
    }
}

struct OperationSummary: Identifiable {
    enum Kind { case backup, restore }
    enum Status { case success, partialFailure, failure, notPerformed }

    struct Failure {
        let name: String
        let reason: String
        let hasCopiedFiles: Bool

        init(name: String, error: Error) {
            self.name = name
            reason = error.localizedDescription
            hasCopiedFiles = ((error as? ConfigurationFileIssues)?.completed ?? 0) > 0
        }
    }

    let id = UUID()
    let kind: Kind
    let successCount: Int
    let totalProcessed: Int
    let failures: [Failure]
    var notice: String?

    var partialAppCount: Int { failures.count(where: \.hasCopiedFiles) }

    var status: Status {
        if totalProcessed == 0 { return .notPerformed }
        if failures.isEmpty, successCount > 0 { return .success }
        return successCount > 0 || partialAppCount > 0 ? .partialFailure : .failure
    }

    init(backup result: BackupResult) {
        kind = .backup
        notice = result.notice
        successCount = result.successCount
        totalProcessed = result.totalProcessed
        failures = result.failedApps.map { Failure(name: $0.name, error: $0.error) }
    }

    init(restore result: RestoreResult) {
        kind = .restore
        successCount = result.successCount
        totalProcessed = result.totalProcessed
        failures = result.failedApps.map { Failure(name: $0.name, error: $0.error) }
    }
}

// MARK: - BackupName Formatting Extension

extension BackupInfo {
    var selectionDate: String { date.formatted(date: .numeric, time: .omitted) }
    var selectionTime: String { date.formatted(.dateTime.hour().minute().second()) }

    /// Formats the backup name for display.
    /// It removes the "Backup_" prefix and attempts to reformat the timestamp into a more human-readable, localized string.
    /// - Returns: The formatted backup name (e.g., "2025年9月27日 下午2:35:00").
    var formattedName: String {
        let prefix = "Backup_"
        guard name.hasPrefix(prefix) else {
            return name // Return original if prefix not found
        }

        let dateString = name.replacingOccurrences(of: prefix, with: "")

        let inputFormatter = DateFormatter()
        inputFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        inputFormatter.locale = Locale(identifier: "en_US_POSIX") // Use POSIX locale for consistent parsing

        if let date = inputFormatter.date(from: dateString) {
            let outputFormatter = DateFormatter()
            outputFormatter.dateStyle = .long
            outputFormatter.timeStyle = .medium
            outputFormatter.locale = Locale.current // Use current locale for user-friendly display
            return outputFormatter.string(from: date)
        } else {
            return dateString // Fallback to raw date string if parsing fails
        }
    }
}
