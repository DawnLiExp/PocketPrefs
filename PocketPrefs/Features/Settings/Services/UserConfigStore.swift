//
//  UserConfigStore.swift
//  PocketPrefs
//
//  Persistent storage for user-added custom applications
//

import Foundation
import Observation
import os.log

// MARK: - Change Events

enum UserConfigEvent {
    case appAdded(AppConfig)
    case appUpdated(AppConfig)
    case appsRemoved(Set<String>)
    case batchUpdated([AppConfig])
}

// MARK: - User Config Store

@Observable
@MainActor
final class UserConfigStore {
    static let shared = UserConfigStore()
    
    private(set) var customApps: [AppConfig] = []
    private(set) var loadError: String?
    private(set) var activePresets: [AppConfig]
    private let persistPresetRemoval: (String) -> Void

    var conflictingIDs: Set<String> {
        var seen = Set(activePresets.map(\.id))
        var conflicts = Set<String>()
        for app in customApps where !seen.insert(app.id).inserted {
            conflicts.insert(app.id)
        }
        return conflicts
    }
    
    private let logger = Logger(subsystem: "com.me2.PocketPrefs", category: "UserConfigStore")
    private let storageURL: URL
    @ObservationIgnored
    private var continuations: [UUID: AsyncStream<UserConfigEvent>.Continuation] = [:]
    
    private init() {
        let deleted = DeletedPresetStore.shared
        activePresets = AppConfig.presetConfigs.filter { !deleted.deletedBundleIds.contains($0.id) }
        persistPresetRemoval = deleted.markDeleted
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
        ).first!
        let appDir = appSupport.appendingPathComponent("PocketPrefs", isDirectory: true)
        
        try? FileManager.default.createDirectory(
            at: appDir,
            withIntermediateDirectories: true,
        )
        
        storageURL = appDir.appendingPathComponent("custom_apps.json")
        loadCustomApps()
    }

    // IMPORTANT: For testing only. Injects storageURL so tests never touch
    // the real Application Support directory and can be cleaned up after each run.
    init(storageURL: URL, presets: [AppConfig] = []) {
        activePresets = presets
        persistPresetRemoval = { _ in }
        self.storageURL = storageURL
        loadCustomApps()
    }
    
    // MARK: - Event Broadcasting
    
    func subscribe() -> AsyncStream<UserConfigEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<UserConfigEvent>.makeStream(
            bufferingPolicy: .unbounded,
        )
        
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.continuations.removeValue(forKey: id)
                self?.logger.debug("Event subscriber unregistered: \(id)")
            }
        }
        
        continuations[id] = continuation
        logger.debug("Event subscriber registered: \(id)")
        
        return stream
    }
    
    private func broadcast(_ event: UserConfigEvent) {
        logger.debug("Broadcasting event to \(self.continuations.count) subscribers")
        continuations.values.forEach { $0.yield(event) }
    }
    
    // MARK: - Storage Operations
    
    private func loadCustomApps() {
        do {
            let data = try Data(contentsOf: storageURL)
            customApps = try JSONDecoder().decode([AppConfig].self, from: data)
            logger.info("Loaded \(self.customApps.count) custom apps")
        } catch CocoaError.fileReadNoSuchFile {
            logger.info("No custom apps file found")
        } catch {
            loadError = "\(storageURL.path)\n\(error.localizedDescription)"
            logger.error("Failed to load custom apps: \(error.localizedDescription)")
        }
    }
    
    private func commit(_ apps: [AppConfig], event: UserConfigEvent) throws {
        if let loadError {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: loadError])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(apps).write(to: storageURL, options: .atomic)
        customApps = apps
        broadcast(event)
    }

    // MARK: - App Management

    func addApp(_ app: AppConfig) throws {
        try validateNewID(app.id)
        var newApp = app
        newApp.isUserAdded = true
        newApp.category = .custom
        newApp.createdAt = Date()
        try commit(customApps + [newApp], event: .appAdded(newApp))
    }

    func updateApp(_ app: AppConfig) throws {
        guard !conflictingIDs.contains(app.id) else { throw ConfigurationIDError.duplicate }
        guard let index = customApps.firstIndex(where: { $0.id == app.id }) else { return }
        var apps = customApps
        apps[index] = app
        try commit(apps, event: .appUpdated(app))
    }

    func removeApps(_ appIds: Set<String>) throws {
        guard !appIds.isEmpty else { return }
        guard conflictingIDs.isDisjoint(with: appIds) else { throw ConfigurationIDError.duplicate }
        try commit(customApps.filter { !appIds.contains($0.id) }, event: .appsRemoved(appIds))
    }

    func apply(_ plan: ImportPlan) throws {
        guard plan.added + plan.updated > 0 else { return }
        try commit(plan.apps, event: .batchUpdated(plan.apps))
    }

    func removePreset(_ id: String) {
        activePresets.removeAll { $0.id == id }
        persistPresetRemoval(id)
        broadcast(.batchUpdated(customApps))
    }

    /// Conflicting custom records cannot safely be addressed by bundle identifier.
    func removeConflict(at index: Int, matching app: AppConfig) throws {
        guard conflictingIDs.contains(app.id), customApps.indices.contains(index), customApps[index] == app
        else { throw ConfigurationIDError.duplicate }
        var remaining = customApps
        remaining.remove(at: index)
        try commit(remaining, event: .batchUpdated(remaining))
    }

    func bundleIdExists(_ bundleId: String) -> Bool {
        activePresets.contains { $0.id == bundleId } || customApps.contains { $0.id == bundleId }
    }

    func validateNewID(_ id: String) throws {
        guard Self.validID(id) else { throw ConfigurationIDError.invalid }
        guard !bundleIdExists(id) else { throw ConfigurationIDError.duplicate }
    }

    static func validID(_ id: String) -> Bool {
        id.wholeMatch(of: /[a-zA-Z][a-zA-Z0-9.-]*/) != nil
    }
}

enum ConfigurationIDError: LocalizedError {
    case invalid, duplicate

    var errorDescription: String? {
        switch self {
        case .invalid: String(localized: "Settings_Validation_Invalid_BundleId")
        case .duplicate: String(localized: "Settings_Validation_Duplicate_BundleId")
        }
    }
}
