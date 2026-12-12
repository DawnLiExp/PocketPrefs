//
//  PathPickerView.swift
//  PocketPrefs
//
//  Optimized path selection with cached validation
//

import SwiftUI
import UniformTypeIdentifiers

struct PathPickerView: View {
    let paths: [String]
    let savePaths: ([String]) throws -> Void
    @State private var showingPicker = false
    @State private var editingPathIndex: Int?
    @State private var editingPathText = ""
    @State private var pathValidationError: String?
    @State private var pathSelectionType: PathSelectionType = .directory
    @State private var pathValidator = PathValidator()
    @Environment(\.colorScheme) var colorScheme
    
    enum PathSelectionType {
        case file
        case directory
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                Label("Settings_Config_Paths",
                      systemImage: "folder.badge.gearshape")
                    .font(DesignConstants.Typography.headline)
                    .foregroundColor(Color.App.primary.color(for: colorScheme))
                
                Spacer()
                
                // Add path menu
                Menu {
                    Button(action: {
                        pathSelectionType = .directory
                        showingPicker = true
                    }) {
                        Label("Settings_Add_Directory",
                              systemImage: "folder.badge.plus")
                    }
                    
                    Button(action: {
                        pathSelectionType = .file
                        showingPicker = true
                    }) {
                        Label("Settings_Add_File",
                              systemImage: "doc.badge.plus")
                    }
                    
                    Divider()
                    
                    Button(action: addManualPath) {
                        Label("Settings_Add_Path_Manually",
                              systemImage: "text.cursor")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(LinearGradient.appAccent(for: colorScheme))
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel(Text("Accessibility_Add_Path"))
            }
            
            if editingPathIndex == nil, let pathValidationError {
                Label(pathValidationError, systemImage: "exclamationmark.triangle")
                    .font(DesignConstants.Typography.caption)
                    .foregroundStyle(.primary)
            }

            // Paths list
            if paths.isEmpty {
                EmptyPathsView()
                    .frame(maxWidth: .infinity)
                    .frame(height: 100)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(paths.enumerated()), id: \.offset) { index, path in
                            PathItemView(
                                path: path,
                                validation: pathValidator.validate(path),
                                onEdit: { startEditing(index: index, path: path) },
                                onRemove: {
                                    var proposed = paths
                                    proposed.remove(at: index)
                                    if commit(proposed) { pathValidator.invalidate(path) }
                                },
                            )
                        }
                    }
                }
                .frame(maxHeight: 200)
                .background(Color.App.tertiaryBackground.color(for: colorScheme).opacity(0.3))
                .clipShape(RoundedRectangle(cornerRadius: DesignConstants.Layout.smallCornerRadius))
            }
        }
        .fileImporter(
            isPresented: $showingPicker,
            allowedContentTypes: pathSelectionType == .directory
                ? [.folder]
                : [.data, .text, .json, .xml, .propertyList, .plainText, .sourceCode, .item],
            allowsMultipleSelection: false,
        ) { result in
            handleFileSelection(result)
        }
        .sheet(item: $editingPathIndex) { _ in
            PathEditSheet(
                pathText: Binding(
                    get: { editingPathText },
                    set: { editingPathText = $0; pathValidationError = nil }
                ),
                onSave: saveEditedPath,
                onCancel: {
                    editingPathIndex = nil
                    pathValidationError = nil
                },
                validationError: pathValidationError,
            )
        }
        .onChange(of: paths) { _, newPaths in
            pathValidator.validateBatch(newPaths)
        }
        .onAppear {
            pathValidator.validateBatch(paths)
        }
    }
    
    private func handleFileSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            if let url = urls.first {
                let path = url.path
                let homePath = NSHomeDirectory()
                let displayPath = path.hasPrefix(homePath + "/")
                    ? "~" + path.dropFirst(homePath.count)
                    : path
                
                switch ConfigurationPathInput.validate(displayPath, existing: paths) {
                case .success(let path):
                    if !commit(paths + [path]) {
                        editingPathIndex = -1
                        editingPathText = path
                    }
                case .failure(let error):
                    pathValidationError = error.localizedDescription
                }
            }
        case .failure(let error):
            print("File selection error: \(error)")
        }
    }
    
    private func startEditing(index: Int, path: String) {
        pathValidationError = nil
        editingPathIndex = index
        editingPathText = path
    }
    
    private func addManualPath() {
        pathValidationError = nil
        editingPathIndex = -1
        editingPathText = ""
    }

    private func commit(_ proposed: [String]) -> Bool {
        do {
            try savePaths(proposed)
            pathValidationError = nil
            return true
        } catch {
            pathValidationError = error.localizedDescription
            return false
        }
    }

    private func saveEditedPath() {
        guard let editingPathIndex else { return }
        let index = editingPathIndex >= 0 ? editingPathIndex : nil
        switch ConfigurationPathInput.validate(editingPathText, existing: paths, editingIndex: index) {
        case .success(let path):
            var proposed = paths
            if let index { proposed[index] = path }
            else { proposed.append(path) }
            guard commit(proposed) else { return }
            if let index { pathValidator.invalidate(paths[index]) }
            self.editingPathIndex = nil
        case .failure(let error):
            pathValidationError = error.localizedDescription
        }
    }
}

enum ConfigurationPathInput {
    enum ValidationError: LocalizedError, Equatable {
        case empty, duplicate, unavailable

        var errorDescription: String? {
            switch self {
            case .empty: String(localized: "Path_Validation_Empty")
            case .duplicate: String(localized: "Path_Validation_Duplicate")
            case .unavailable: String(localized: "Path_Validation_Unavailable")
            }
        }
    }

    static func validate(_ draft: String, existing: [String], editingIndex: Int? = nil) -> Result<String, ValidationError> {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.empty) }
        if let editingIndex, !existing.indices.contains(editingIndex) { return .failure(.unavailable) }
        let expanded = NSString(string: draft).expandingTildeInPath
        let duplicate = existing.enumerated().contains { index, path in
            index != editingIndex && NSString(string: path).expandingTildeInPath == expanded
        }
        // Preserve path spelling and symbolic-link semantics; existence is only advisory.
        return duplicate ? .failure(.duplicate) : .success(draft)
    }
}

// MARK: - Path Validator

@Observable
@MainActor
final class PathValidator {
    private var cache: [String: PathValidation] = [:]
    
    struct PathValidation {
        let exists: Bool
        let type: PathType
    }
    
    enum PathType {
        case file, directory, unknown
        
        var icon: String {
            switch self {
            case .file: "doc.fill"
            case .directory: "folder.fill"
            case .unknown: "questionmark.circle"
            }
        }
    }
    
    func validate(_ path: String) -> PathValidation {
        if let cached = cache[path] {
            return cached
        }
        
        let expandedPath = NSString(string: path).expandingTildeInPath
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: expandedPath, isDirectory: &isDirectory)
        
        let type: PathType = exists ? (isDirectory.boolValue ? .directory : .file) : .unknown
        let validation = PathValidation(exists: exists, type: type)
        
        cache[path] = validation
        return validation
    }
    
    func validateBatch(_ paths: [String]) {
        for path in paths where cache[path] == nil {
            _ = validate(path)
        }
    }
    
    func invalidate(_ path: String) {
        cache.removeValue(forKey: path)
    }
}

// MARK: - Path Item View

struct PathItemView: View {
    let path: String
    let validation: PathValidator.PathValidation
    let onEdit: () -> Void
    let onRemove: () -> Void

    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: validation.type.icon)
                .font(.system(size: 14))
                .foregroundColor(validation.exists ? Color.App.accent.color(for: colorScheme) : Color.App.warning.color(for: colorScheme))

            Text(path)
                .font(DesignConstants.Typography.body)
                .foregroundColor(validation.exists ? Color.App.primary.color(for: colorScheme) : Color.App.secondary.color(for: colorScheme))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            HStack(spacing: 4) {
                Button(action: onEdit) {
                    Image(systemName: "pencil.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(Color.App.accent.color(for: colorScheme))
                }
                .buttonStyle(.plain)
                .keyboardFocusOutline()
                .accessibilityLabel(Text(String(localized: "Accessibility_Edit_Path", defaultValue: "Edit \(path)")))
                .help("Common_Edit")

                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(Color.App.error.color(for: colorScheme))
                }
                .buttonStyle(.plain)
                .keyboardFocusOutline()
                .accessibilityLabel(Text(String(localized: "Accessibility_Remove_Path", defaultValue: "Remove \(path)")))
                .help("Common_Delete")
            }

            if !validation.exists {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Color.App.warning.color(for: colorScheme))
                    .help("Settings_Path_Not_Found")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.App.secondaryBackground.color(for: colorScheme).opacity(0.5)),
        )
    }
}

// MARK: - Empty Paths View

struct EmptyPathsView: View {
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 32))
                .foregroundColor(Color.App.secondary.color(for: colorScheme))
            
            Text("Settings_No_Paths_Added")
                .font(DesignConstants.Typography.body)
                .foregroundColor(Color.App.secondary.color(for: colorScheme))
            
            Text("Settings_Add_Path_Hint")
                .font(DesignConstants.Typography.caption)
                .foregroundColor(Color.App.secondary.color(for: colorScheme))
                .multilineTextAlignment(.center)
        }
    }
}

// MARK: - Path Edit Sheet

struct PathEditSheet: View {
    @Binding var pathText: String
    let onSave: () -> Void
    let onCancel: () -> Void
    var validationError: String? = nil
    @Environment(\.colorScheme) var colorScheme
    @FocusState private var isPathFocused: Bool

    var body: some View {
        VStack(spacing: 20) {
            Text("Settings_Edit_Path")
                .font(DesignConstants.Typography.title)

            TextField(
                "Settings_Path_Placeholder",
                text: $pathText
            )
            .textFieldStyle(.roundedBorder)
            .frame(width: 400)
            .focused($isPathFocused)
            .onSubmit(onSave)

            if let validationError {
                Label(validationError, systemImage: "exclamationmark.triangle")
                    .font(DesignConstants.Typography.caption)
                    .frame(width: 400, alignment: .leading)
            }

            HStack(spacing: 12) {
                Button("Common_Cancel", action: onCancel)
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)

                Button("Common_Save", action: onSave)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(pathText.isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(30)
        .frame(width: 500)
        .background(Color.App.secondaryBackground.color(for: colorScheme))
        .task { isPathFocused = true }
    }
}

// MARK: - Int Extension for Identifiable

extension Int: @retroactive Identifiable {
    public var id: Int {
        self
    }
}
