import SwiftUI

struct ConfigurationConflictsView: View {
    let store: UserConfigStore
    @Environment(\.dismiss) private var dismiss
    @State private var pendingAlert: AlertModel?

    var body: some View {
        let ids = store.conflictingIDs
        VStack(alignment: .leading, spacing: 12) {
            Text("Config_Review_Conflicts").font(.headline)
            Text("Config_Conflict_Explanation").fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(ids.sorted(), id: \.self) { id in
                    Section(id) {
                        if let preset = store.activePresets.first(where: { $0.id == id }) {
                            row(preset, source: "Config_Source_Preset") { store.removePreset(id) }
                        }
                        ForEach(Array(store.customApps.enumerated()), id: \.offset) { index, app in
                            if app.id == id {
                                row(app, source: "Config_Source_Custom") {
                                    try store.removeConflict(at: index, matching: app)
                                }
                            }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Operation_Result_Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 580, height: 390)
        .bindAlert($pendingAlert)
    }

    private func row(_ app: AppConfig, source: LocalizedStringKey, remove: @escaping @MainActor () throws -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.headline)
                Text(source).foregroundStyle(.secondary)
                Text(verbatim: app.configPaths.joined(separator: "\n")).font(.caption).textSelection(.enabled)
            }
            Spacer()
            Button("Config_Remove_Entry", role: .destructive) {
                pendingAlert = AlertModel(
                    title: String(localized: "Config_Remove_Entry"),
                    message: ([app.name, app.id] + app.configPaths).joined(separator: "\n"),
                    primaryLabel: String(localized: "Config_Remove_Entry"), style: .destructive
                ) {
                    do {
                        try remove()
                        if store.conflictingIDs.isEmpty { dismiss() }
                    } catch {
                        pendingAlert = .info(title: String(localized: "Config_Save_Failed"), message: error.localizedDescription)
                    }
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }
}
