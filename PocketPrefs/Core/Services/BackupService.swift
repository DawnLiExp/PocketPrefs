//
//  BackupService.swift
//  PocketPrefs
//
//  Backup operations service with dynamic directory support
//

import Foundation
import os.log

actor BackupService {
    private let logger = Logger(subsystem: "com.me2.PocketPrefs", category: "BackupService")
    private let fileOps = FileOperationService.shared
    private let baseDirectory: URL?

    init(baseDirectory: URL? = nil) {
        self.baseDirectory = baseDirectory
    }
    
    enum Config {
        static let backupDateFormat = "yyyy-MM-dd_HH-mm-ss"
        static let backupPrefix = "Backup_"
    }
    
    /// Reusable date formatter for backup timestamps
    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = Config.backupDateFormat
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
    
    private func getBaseDirectory() async -> String {
        if let baseDirectory { return baseDirectory.path }
        return await PreferencesManager.shared.getBackupDirectory()
    }
    
    // MARK: - Public Interface
    
    /// Performs backup operation with optional incremental mode
    /// - Parameters:
    ///   - apps: Available applications for backup
    ///   - mode: Explicit selection captured at the start of the request
    ///   - onProgress: Progress callback handler
    /// - Returns: Backup result with success/failure statistics
    func performBackup(
        apps: [AppConfig],
        mode: BackupMode = .regular,
        onProgress: ProgressHandler? = nil,
    ) async -> TransferResult {
        let selectedApps = apps.filter { $0.isSelected && $0.isInstalled }
        
        guard !selectedApps.isEmpty else {
            logger.error("No apps selected for backup")
            return TransferResult(successCount: 0, failedApps: [], totalProcessed: 0)
        }
        
        await onProgress?(.idle)
        
        var work: [BackupWork] = []
        if case .incremental(let baseBackup) = mode {
            guard validateIncrementalBase(baseBackup) else {
                let notice = String(localized: "Incremental_Reselect_Base") + "\n" + baseBackup.path
                return TransferResult(notice: notice, successCount: 0, failedApps: [], totalProcessed: 0)
            }
            let selectedIDs = Set(selectedApps.map(\.bundleId))
            work = baseBackup.apps.filter { !selectedIDs.contains($0.bundleId) }.map(BackupWork.inherit)
        }
        work.append(contentsOf: selectedApps.map(BackupWork.update))

        let root = URL(fileURLWithPath: await getBaseDirectory(), isDirectory: true)
        let destination = Self.destination(in: root)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            // A timestamp collision must not append apps to a pre-existing archive.
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        } catch {
            return TransferResult(
                successCount: 0, failedApps: work.map { ($0.name, error) }, totalProcessed: work.count
            )
        }

        var failedApps: [(String, Error)] = []
        for (index, item) in work.enumerated() {
            do {
                switch item {
                case .inherit(let archived):
                    try await fileOps.copyArchivedApp(archived, to: destination)
                case .update(let app):
                    try backupSingleApp(app, to: destination)
                }
            } catch {
                failedApps.append((item.name, error))
                logger.error("Failed to back up \(item.name): \(error)")
            }
            await onProgress?(ProgressUpdate(
                completed: index + 1, total: work.count,
                message: String(localized: "Backup_Progress_Message", defaultValue: "Backing up \(item.name)...")
            ))
        }
        return TransferResult(
            successCount: work.count - failedApps.count, failedApps: failedApps, totalProcessed: work.count
        )
    }

    private enum BackupWork {
        case inherit(BackupAppInfo)
        case update(AppConfig)

        var name: String {
            switch self {
            case .inherit(let app): app.name
            case .update(let app): app.name
            }
        }
    }

    private func backupSingleApp(_ app: AppConfig, to backupDir: URL) throws {
        let directory = BackupManifest.directory(in: backupDir, bundleID: app.bundleId)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)

        var saved: [BackupEntry] = []
        var issues = ConfigurationFileIssues()
        var manifestWritten = false
        defer {
            if !manifestWritten { try? manager.removeItem(at: directory) }
        }
        for entry in BackupManifest.entries(for: app.configPaths) {
            let source = URL(fileURLWithPath: NSString(string: entry.originalPath).expandingTildeInPath)
            let destination = directory.appendingPathComponent(entry.storedName)
            do {
                try manager.copyItem(at: source, to: destination)
                saved.append(entry)
            } catch {
                // copyItem can leave an incomplete directory after a descendant fails.
                try? manager.removeItem(at: destination)
                if let error = error as? CocoaError, [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
                    issues.reasons.append(String(localized: "Backup_Skipped_Missing_Path", defaultValue: "Skipped missing source: \(entry.originalPath)"))
                } else {
                    issues.record(error, at: entry.originalPath)
                }
            }
        }
        guard !saved.isEmpty else { throw issues }
        let manifest = BackupManifest(app: app, savedEntries: saved)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: directory.appendingPathComponent(BackupManifest.filename), options: .atomic)
        manifestWritten = true
        issues.completed = saved.count
        if !issues.reasons.isEmpty { throw issues }
    }

    // MARK: - Validation
    
    private func validateIncrementalBase(_ backup: BackupInfo) -> Bool {
        guard backup.canBeIncrementalBase else { return false }
        let current = readArchive(at: backup.path)
        guard current.issues.isEmpty, current.apps.count == backup.apps.count else { return false }
        let byPath = Dictionary(uniqueKeysWithValues: current.apps.map { ($0.path, $0) })
        return backup.apps.allSatisfy { expected in
            byPath[expected.path]?.hasSameArchive(as: expected) == true
        }
    }

    // MARK: - Backup Scanning
    
    /// Scans backup directory for existing backups
    func scanBackups() async -> [BackupInfo] {
        let baseDir = await getBaseDirectory()
        let fileManager = FileManager.default
        
        guard fileManager.fileExists(atPath: baseDir) else {
            try? await fileOps.createDirectory(at: baseDir)
            return []
        }
        
        do {
            let backupDirs = try fileManager.contentsOfDirectory(atPath: baseDir)
                .filter { $0.hasPrefix(Config.backupPrefix) }
                .sorted(by: >)
            
            var backups: [BackupInfo] = []
            
            for dirName in backupDirs {
                let backupPath = "\(baseDir)/\(dirName)"
                
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: backupPath, isDirectory: &isDirectory),
                      isDirectory.boolValue else { continue }

                guard let date = parseBackupDate(from: dirName) else {
                    logger.warning("Skipping backup '\(dirName)' due to unparseable date format")
                    continue
                }
                
                var backup = BackupInfo(
                    path: backupPath,
                    name: dirName,
                    date: date,
                )
                
                (backup.apps, backup.scanIssues) = readArchive(at: backupPath)
                for index in backup.apps.indices {
                    let id = backup.apps[index].bundleId
                    backup.apps[index].isCurrentlyInstalled = await fileOps.checkIfAppInstalled(bundleId: id)
                }
                
                if !backup.apps.isEmpty || !backup.scanIssues.isEmpty {
                    backups.append(backup)
                }
            }
            
            return backups
        } catch {
            logger.error("Failed to scan backups: \(error)")
            return []
        }
    }
    
    /// Preserve readable apps even if a sibling cannot be decoded. Inheriting requires the full list.
    func readArchive(at path: String) -> (apps: [BackupAppInfo], issues: [String]) {
        let manager = FileManager.default
        let root = URL(fileURLWithPath: path, isDirectory: true)
        var apps: [BackupAppInfo] = []
        var issues: [String] = []
        do {
            let children = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
            for directory in children where !directory.lastPathComponent.hasPrefix(".") {
                let url = directory.appendingPathComponent(BackupManifest.filename)
                do {
                    guard try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { continue }
                    let manifest = try JSONDecoder().decode(BackupManifest.self, from: Data(contentsOf: url))
                    let config = manifest.app
                    let plan = BackupManifest.restorePlan(paths: config.configPaths, mapping: manifest.entries)
                    if plan.entries.isEmpty || !plan.issues.reasons.isEmpty {
                        issues.append(AppError.invalidBackupFormat(path: url.path).localizedDescription)
                    }
                    apps.append(BackupAppInfo(
                        name: config.name, path: directory.path, bundleId: config.bundleId,
                        configPaths: config.configPaths, isCurrentlyInstalled: false, isSelected: false,
                        category: config.category, backupEntries: manifest.entries,
                        fileDates: plan.entries.map { entry in
                            let item = directory.appendingPathComponent(entry.storedName)
                            return (try? manager.attributesOfItem(atPath: item.path))?[.modificationDate] as? Date
                        }
                    ))
                } catch {
                    issues.append("\(url.path) — \(error.localizedDescription)")
                }
            }
        } catch {
            issues.append("\(path) — \(error.localizedDescription)")
        }
        return (apps, issues.sorted())
    }

    // MARK: - Helpers
    
    static func destination(in root: URL, date: Date = .now) -> URL {
        root.appendingPathComponent(Config.backupPrefix + dateFormatter.string(from: date), isDirectory: true)
    }

    private func parseBackupDate(from name: String) -> Date? {
        let dateString = name.replacingOccurrences(of: Config.backupPrefix, with: "")
        return Self.dateFormatter.date(from: dateString)
    }
}
