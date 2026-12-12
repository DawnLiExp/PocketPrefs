//
//  ImportExportManager.swift
//  PocketPrefs
//
//  Import and export functionality for custom applications
//

import AppKit
import Foundation
import Observation
import os.log
import UniformTypeIdentifiers

@Observable
@MainActor
final class ImportExportManager {
    var pendingAlert: AlertModel?

    private let logger = Logger(subsystem: "com.me2.PocketPrefs", category: "ImportExport")
    private let userStore: UserConfigStore
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(userStore: UserConfigStore = .shared) {
        self.userStore = userStore
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    }

    // MARK: - Export

    func exportCustomApps(selectedIds: Set<String>? = nil) async {
        let appsToExport: [AppConfig]
        let exportTypeMessage: String

        if let selectedIds, !selectedIds.isEmpty {
            appsToExport = userStore.customApps.filter { selectedIds.contains($0.id) }
            exportTypeMessage = String(localized: "Export_Selected_Message", defaultValue: "Export \(appsToExport.count) selected apps configuration")
        } else {
            appsToExport = userStore.customApps
            exportTypeMessage = String(localized: "Export_All_Message")
        }

        guard !appsToExport.isEmpty else {
            logger.warning("No apps to export")
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "PocketPrefs_CustomApps_\(dateString()).json"
        panel.title = String(localized: "Export_Title")
        panel.message = exportTypeMessage

        let response: NSApplication.ModalResponse = if let window = NSApp.keyWindow {
            await panel.beginSheetModal(for: window)
        } else {
            panel.runModal()
        }
        guard response == .OK, let url = panel.url else {
            logger.info("Export cancelled by user")
            return
        }

        await performExport(apps: appsToExport, to: url)
    }

    private func performExport(apps: [AppConfig], to url: URL) async {
        do {
            let exportData = ExportData(
                version: 1,
                exportDate: Date(),
                customApps: apps
            )

            let data = try encoder.encode(exportData)
            try data.write(to: url)

            logger.info("Successfully exported \(apps.count) custom apps")
            pendingAlert = AlertModel.info(
                title: String(localized: "Success"),
                message: String(localized: "Export_Success", defaultValue: "Successfully exported \(apps.count) app configuration(s)")
            )
        } catch {
            logger.error("Export failed: \(error)")
            pendingAlert = AlertModel.info(
                title: String(localized: "Export_Failed"),
                message: error.localizedDescription
            )
        }
    }

    // MARK: - Import

    func importCustomApps() async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.title = String(localized: "Import_Title")
        panel.message = String(localized: "Import_Message")

        let response: NSApplication.ModalResponse = if let window = NSApp.keyWindow {
            await panel.beginSheetModal(for: window)
        } else {
            panel.runModal()
        }
        guard response == .OK, let url = panel.url else {
            logger.info("Import cancelled by user")
            return
        }

        await prepareImport(from: url)
    }

    private func prepareImport(from url: URL) async {
        do {
            let data = try Data(contentsOf: url)
            let exportData = try decoder.decode(ExportData.self, from: data)

            guard exportData.version <= 1 else {
                throw ImportError.incompatibleVersion
            }

            previewImport(exportData.customApps)
        } catch {
            logger.error("Import preparation failed: \(error)")
            let message: String = if let importError = error as? ImportError {
                importError.localizedDescription
            } else {
                error.localizedDescription
            }

            pendingAlert = AlertModel.info(
                title: String(localized: "Import_Failed"),
                message: message
            )
        }
    }

    func previewImport(_ imported: [AppConfig]) {
        let plan = ImportPlan(imported, store: userStore)
        let title = String(localized: "Import_Confirmation_Title")
        guard plan.added + plan.updated > 0 else {
            pendingAlert = .info(title: title, message: plan.summary)
            return
        }
        pendingAlert = AlertModel(
            title: title, message: plan.preview,
            primaryLabel: String(localized: "Import_Proceed"), style: .confirm
        ) { [weak self] in
            guard let self else { return }
            do {
                try userStore.apply(plan)
                pendingAlert = .info(title: String(localized: "Success"), message: plan.summary)
            } catch {
                pendingAlert = .info(title: String(localized: "Import_Failed"), message: error.localizedDescription)
            }
        }
    }

    private func dateString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}

// MARK: - Data Models

struct ExportData: Codable {
    let version: Int
    let exportDate: Date
    let customApps: [AppConfig]
}

enum ImportError: LocalizedError {
    case incompatibleVersion
    case invalidFormat

    var errorDescription: String? {
        switch self {
        case .incompatibleVersion:
            return String(localized: "Import_Error_Version")
        case .invalidFormat:
            return String(localized: "Import_Error_Format")
        }
    }
}
