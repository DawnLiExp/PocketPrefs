import Foundation

/// Preview and confirmation use the same proposed edits. Existing records keep their order.
struct ImportPlan {
    private(set) var added = 0
    private(set) var updated = 0
    private(set) var skipped = 0
    private(set) var conflicts: [String] = []
    private(set) var apps: [AppConfig]
    private var changes: [AppConfig] = []

    @MainActor
    init(_ imported: [AppConfig], store: UserConfigStore) {
        apps = store.customApps
        let groups = Dictionary(grouping: imported, by: \.id)
        let existing = Dictionary(grouping: apps.indices, by: { apps[$0].id })
        let reserved = Set(store.activePresets.map(\.id))
        var seen = Set<String>()

        for var app in imported where seen.insert(app.id).inserted {
            let id = app.id
            guard UserConfigStore.validID(id), !reserved.contains(id),
                  groups[id]?.count == 1, (existing[id]?.count ?? 0) <= 1 else {
                conflicts.append(id.isEmpty ? app.name : id)
                continue
            }
            app.isUserAdded = true
            app.category = .custom
            if let index = existing[id]?.first {
                let current = apps[index]
                guard current.name != app.name || Set(current.configPaths) != Set(app.configPaths) else {
                    skipped += 1
                    continue
                }
                apps[index] = app
                updated += 1
            } else {
                apps.append(app)
                added += 1
            }
            changes.append(app)
        }
    }

    var summary: String {
        var text = String(localized: "Import_Plan_Counts", defaultValue: "Add \(added) · Replace \(updated) · Unchanged \(skipped)")
        if !conflicts.isEmpty {
            text += "\n\n" + String(localized: "Import_Conflict_IDs") + "\n" + conflicts.joined(separator: "\n")
        }
        return text
    }

    var preview: String {
        let details = changes.prefix(5).map { app in
            let count = String(localized: "Import_Path_Count", defaultValue: "\(app.configPaths.count) path(s)")
            return "\(app.name) · \(count)"
        }
        return ([summary] + details + (changes.count > 5 ? ["…"] : [])).joined(separator: "\n")
    }
}
