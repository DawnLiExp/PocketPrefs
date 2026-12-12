//
//  PreferencesManager.swift
//  PocketPrefs
//
//  Manages application preferences
//

import Foundation
import os.log
import SwiftUI

// MARK: - Preferences Manager

@Observable
@MainActor
final class PreferencesManager {
    enum DirectoryStatus: Equatable {
        case unknown
        case valid
        case invalid(reason: String)
        case creating
    }

    static let shared = PreferencesManager()
    
    private let logger = Logger(subsystem: "com.me2.PocketPrefs", category: "PreferencesManager")
    private static let defaultBackupPath = NSHomeDirectory() + "/Documents/PocketPrefsBackups"
    
    @ObservationIgnored @AppStorage("backupDirectory") private var storedBackupDirectory: String = ""
    var backupDirectory: String = ""
    var directoryStatus: DirectoryStatus = .unknown
    
    @ObservationIgnored @AppStorage("createBackupBeforeRestore") private var storedCreateBackupBeforeRestore: Bool = true
    var createBackupBeforeRestore: Bool = true {
        didSet {
            storedCreateBackupBeforeRestore = createBackupBeforeRestore
        }
    }
    
    private init() {
        if storedBackupDirectory.isEmpty {
            storedBackupDirectory = Self.defaultBackupPath
            backupDirectory = Self.defaultBackupPath
        } else {
            backupDirectory = storedBackupDirectory
        }
        
        createBackupBeforeRestore = storedCreateBackupBeforeRestore
        
        Task {
            await validateAndCreateDirectory()
        }
    }

    // MARK: - Public API
    
    func setBackupDirectory(_ path: String) async {
        let expandedPath = NSString(string: path).expandingTildeInPath
        guard expandedPath != backupDirectory else { return }
        backupDirectory = expandedPath
        storedBackupDirectory = expandedPath
        
        await validateAndCreateDirectory()
        
        SettingsEventPublisher.shared.publish(.directoryChanged)
        logger.info("Backup directory changed: \(expandedPath)")
    }
    
    func getBackupDirectory() -> String {
        backupDirectory
    }
    
    func validateAndCreateDirectory() async {
        directoryStatus = .creating
        
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        
        if fileManager.fileExists(atPath: backupDirectory, isDirectory: &isDirectory) {
            let newStatus: DirectoryStatus = isDirectory.boolValue
                ? .valid
                : .invalid(reason: String(localized: "Preferences_Error_Not_Directory", defaultValue: "Path is not a directory"))
            
            directoryStatus = newStatus
            
            if case .valid = newStatus {
                logger.info("Directory validated: \(self.backupDirectory)")
            } else {
                logger.error("Path exists but not directory: \(self.backupDirectory)")
            }
        } else {
            do {
                try fileManager.createDirectory(
                    atPath: backupDirectory,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
                directoryStatus = .valid
                logger.info("Directory created: \(self.backupDirectory)")
            } catch {
                let newStatus = DirectoryStatus.invalid(reason: error.localizedDescription)
                directoryStatus = newStatus
                logger.error("Failed to create directory: \(error)")
            }
        }
    }
    
    // MARK: - Helpers
    
    func isDefaultPath() -> Bool {
        backupDirectory == Self.defaultBackupPath
    }
    
    func getDisplayPath() -> String {
        let homePath = NSHomeDirectory()
        if backupDirectory == homePath || backupDirectory.hasPrefix(homePath + "/") {
            return "~" + backupDirectory.dropFirst(homePath.count)
        }
        return backupDirectory
    }
}
