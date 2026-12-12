//
//  BackupManagementView.swift
//  PocketPrefs
//
//  Two-column backup management UI: left = backup list, right = app detail.
//

import SwiftUI

// MARK: - BackupManagementView

struct BackupManagementView: View {
    @Bindable var viewModel: BackupManagementViewModel

    var body: some View {
        HStack(spacing: 0) {
            BackupListColumn(viewModel: viewModel)
                .frame(width: 280)
                .disabled(!viewModel.canChangeSelection)

            Divider()

            BackupDetailColumn(viewModel: viewModel)
                .frame(maxWidth: .infinity)
                .disabled(!viewModel.canChangeSelection)
        }
        .task {
            await viewModel.loadBackups()
        }
        .bindAlert($viewModel.pendingAlert)
    }
}

// MARK: - Left Column

struct BackupListColumn: View {
    @Bindable var viewModel: BackupManagementViewModel
    @Environment(\.colorScheme) var colorScheme
    @FocusState private var focusedRowID: String?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(viewModel.backups) { backup in
                            BackupListRow(backup: backup, viewModel: viewModel, focus: $focusedRowID)
                        }
                    }
                    .padding(10)
                }
                .keyboardListNavigation(ids: viewModel.backups.map(\.id), focus: $focusedRowID) { id in
                    if let backup = viewModel.backups.first(where: { $0.id == id }) { viewModel.selectDetailBackup(backup) }
                }
                .onChange(of: focusedRowID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }

            Divider()

            BackupListToolbar(viewModel: viewModel)
                .frame(height: 44)
        }
        .background(Color.App.background.color(for: colorScheme))
    }
}

// MARK: - Backup List Row

struct BackupListRow: View {
    let backup: BackupInfo
    @Bindable var viewModel: BackupManagementViewModel
    let focus: FocusState<String?>.Binding
    @State private var isHovered = false
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Toggle(
                isOn: Binding(
                    get: { viewModel.selectedBackupIds.contains(backup.id) },
                    set: { _ in viewModel.toggleBackupSelection(backup.id) }
                )
            ) { Text(backup.formattedName) }
            .toggleStyle(CustomCheckboxToggleStyle())
            .labelsHidden()
            .accessibilityLabel(Text(backup.formattedName))

            Button(action: { viewModel.selectDetailBackup(backup) }) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(backup.formattedName)
                            .font(DesignConstants.Typography.headline)
                            .foregroundColor(Color.App.primary.color(for: colorScheme))

                        HStack(spacing: 4) {
                            Text(
                                String(
                                    localized: "Backup_Management_Apps_Count",
                                    defaultValue: "\(backup.apps.count) apps"
                                ))
                            Text(verbatim: "·")
                            Text(viewModel.backupSizeCache[backup.path] ?? "—")
                        }
                        .font(DesignConstants.Typography.caption)
                        .foregroundColor(Color.App.secondary.color(for: colorScheme))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12))
                        .foregroundColor(Color.App.secondary.color(for: colorScheme))
                        .opacity(viewModel.detailBackup?.id == backup.id ? 1 : (isHovered ? 0.5 : 0))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused(focus, equals: backup.id)
            .focusEffectDisabled()
            .accessibilityLabel(Text(String(localized: "Accessibility_Backup_Details", defaultValue: "View backup \(backup.formattedName)")))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .cardEffect(isSelected: viewModel.detailBackup?.id == backup.id)
        .rowFocusOutline(focus.wrappedValue == backup.id)
        .task(id: viewModel.detailBackup?.id == backup.id ? nil : viewModel.sizeRevision) {
            if viewModel.detailBackup?.id != backup.id {
                await viewModel.loadSizes(for: backup)
            }
        }
        .onHover { hovering in
            withAnimation(DesignConstants.Animation.quick) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Backup List Toolbar

struct BackupListToolbar: View {
    @Bindable var viewModel: BackupManagementViewModel
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            RefreshButton(
                isRefreshing: viewModel.isRefreshing,
                isEnabled: viewModel.canRefresh,
                action: {
                    Task { await viewModel.refresh() }
                }
            )

            Spacer()

            if viewModel.selectedCount > 0 {
                Text(String(
                    localized: "Backup_Management_Selected_Count",
                    defaultValue: "\(viewModel.selectedCount) selected"
                ))
                .font(DesignConstants.Typography.caption)
                .foregroundColor(Color.App.secondary.color(for: colorScheme))
            }

            Button(String(localized: "Backup_Management_Merge_Button")) {
                viewModel.performMerge()
            }
            .buttonStyle(ToolbarButtonStyle(isDestructive: false))
            .disabled(!viewModel.canMerge || viewModel.isMerging)

            Button(role: .destructive) {
                viewModel.batchDeleteSelectedBackups()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(ToolbarButtonStyle(isDestructive: true))
            .disabled(!viewModel.canBatchDelete || viewModel.isLoading)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.App.tertiaryBackground.color(for: colorScheme).opacity(0.3))
    }
}

// MARK: - Right Column

struct BackupDetailColumn: View {
    @Bindable var viewModel: BackupManagementViewModel
    @Environment(\.colorScheme) var colorScheme

    // Single-row highlight state (for Finder button), independent from multi-select checkboxes.
    @State private var selectedRowId: String?
    @FocusState private var focusedRowID: String?

    var body: some View {
        Group {
            if (viewModel.isLoading && viewModel.backups.isEmpty) || viewModel.isMerging {
                VStack(spacing: 12) {
                    SwiftUI.ProgressView()
                    Text(
                        viewModel.isMerging
                            ? String(localized: "Backup_Management_Merging")
                            : String(localized: "Backup_Management_Loading")
                    )
                    .font(DesignConstants.Typography.body)
                    .foregroundColor(Color.App.secondary.color(for: colorScheme))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            } else if let backup = viewModel.detailBackup {
                VStack(spacing: 0) {
                    BackupDetailHeader(
                        backup: backup,
                        totalSize: viewModel.backupSizeCache[backup.path]
                    )
                    .task(id: viewModel.sizeRevision) { await viewModel.loadSizes(for: backup) }
                    .id(backup.id)
                    .padding(16)

                    Divider()

                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(backup.apps) { app in
                                    BackupAppRow(
                                        app: app,
                                        sizeString: viewModel.appSizeCache[app.path] ?? "—",
                                        isChecked: viewModel.selectedDetailAppIds.contains(app.id),
                                        isRowSelected: selectedRowId == app.id,
                                        onToggleCheck: {
                                            viewModel.toggleDetailAppSelection(app.id)
                                        },
                                        onSelectRow: {
                                            selectedRowId = app.id
                                        },
                                        focus: $focusedRowID
                                    )
                                }
                            }
                            .padding(12)
                        }
                        .keyboardListNavigation(ids: backup.apps.map(\.id), focus: $focusedRowID) { selectedRowId = $0 }
                        .onChange(of: focusedRowID) { _, id in
                            if let id { proxy.scrollTo(id) }
                        }
                    }

                    Divider()

                    BackupDetailToolbar(
                        selectedCount: viewModel.selectedDetailCount,
                        isLoading: viewModel.isLoading,
                        onDelete: { viewModel.deleteSelectedDetailApps() },
                        onClearSelection: { viewModel.clearDetailSelection() }
                    )
                    .frame(height: 44)
                }
                // Reset single-row highlight whenever the detail backup switches.
                .onChange(of: viewModel.detailBackup?.id) { _, _ in
                    selectedRowId = nil
                    focusedRowID = nil
                }

            } else {
                BackupDetailEmptyState()
            }
        }
    }
}

// MARK: - Detail Header

struct BackupDetailHeader: View {
    let backup: BackupInfo
    let totalSize: String?
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: "externaldrive.badge.timemachine")
                .font(.system(size: 24))
                .foregroundColor(Color.App.accent.color(for: colorScheme))

            VStack(alignment: .leading, spacing: 4) {
                Text(backup.formattedName)
                    .font(DesignConstants.Typography.title)

                HStack(spacing: 6) {
                    Text(String(
                        localized: "Backup_Management_Apps_Count",
                        defaultValue: "\(backup.apps.count) apps"
                    ))
                    Text(verbatim: "·")
                    Text(totalSize ?? "—")
                }
                .font(DesignConstants.Typography.caption)
                .foregroundColor(Color.App.secondary.color(for: colorScheme))
            }

            Spacer()
        }
    }
}

// MARK: - Detail Toolbar (right column)

struct BackupDetailToolbar: View {
    let selectedCount: Int
    let isLoading: Bool
    let onDelete: () -> Void
    let onClearSelection: () -> Void
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            // "Deselect All" only visible when items are checked — provides bulk-cancel UX.
            if selectedCount > 0 {
                Button(action: onClearSelection) {
                    Text(String(localized: "Common_Deselect_All", defaultValue: "Deselect All"))
                        .font(DesignConstants.Typography.caption)
                        .foregroundColor(Color.App.secondary.color(for: colorScheme))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            // Button text uses monospacedDigit to prevent width jitter on count change.
            // No animation applied to this HStack; button state transitions are instant.
            Button(
                String(localized: "Settings_Delete_Selected", defaultValue: "Delete \(selectedCount) Selected"),
                role: .destructive,
                action: onDelete
            )
            .font(DesignConstants.Typography.headline.monospacedDigit())
            .buttonStyle(ToolbarButtonStyle(isDestructive: true))
            .disabled(selectedCount == 0 || isLoading)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.App.tertiaryBackground.color(for: colorScheme).opacity(0.3))
    }
}

// MARK: - App Row

struct BackupAppRow: View {
    let app: BackupAppInfo
    let sizeString: String
    /// Whether the checkbox is ticked (multi-select for batch delete).
    let isChecked: Bool
    /// Whether this row is the single-highlighted row (for Finder button).
    let isRowSelected: Bool
    let onToggleCheck: () -> Void
    let onSelectRow: () -> Void
    let focus: FocusState<String?>.Binding

    @State private var isHovered = false
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            Toggle(
                isOn: Binding(
                    get: { isChecked },
                    set: { _ in onToggleCheck() }
                )
            ) { Text(app.name) }
            .toggleStyle(CustomCheckboxToggleStyle())
            .labelsHidden()
            .accessibilityLabel(Text(app.name))

            Button(action: onSelectRow) {
                HStack(spacing: 10) {
                    Image(nsImage: IconService.shared.getIcon(for: app.bundleId, category: app.category))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 32, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name)
                            .font(DesignConstants.Typography.headline)
                            .lineLimit(1)
                            .help(app.name)
                            .foregroundColor(Color.App.primary.color(for: colorScheme))
                        Text(sizeString)
                            .font(DesignConstants.Typography.caption)
                            .foregroundColor(Color.App.secondary.color(for: colorScheme))
                    }

                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused(focus, equals: app.id)
            .focusEffectDisabled()
            .accessibilityLabel(Text(String(localized: "Accessibility_Select_App", defaultValue: "Select \(app.name)")))

            if isRowSelected {
                Button(action: {
                    NSWorkspace.shared.selectFile(app.path, inFileViewerRootedAtPath: "")
                }) {
                    Image(systemName: "magnifyingglass.circle")
                        .font(.system(size: 16))
                        .foregroundColor(Color.App.secondary.color(for: colorScheme))
                }
                .buttonStyle(.plain)
                .keyboardFocusOutline()
                .accessibilityLabel(Text(String(localized: "Accessibility_Show_Path_In_Finder", defaultValue: "Show \(app.name) in Finder")))
                .help("Show_In_Finder")
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundColor(Color.App.secondary.color(for: colorScheme))
                    .opacity(isHovered ? 0.5 : 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        // cardEffect follows single-row highlight, not checkbox state.
        .cardEffect(isSelected: isRowSelected)
        .rowFocusOutline(focus.wrappedValue == app.id)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(DesignConstants.Animation.quick) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Empty State

struct BackupDetailEmptyState: View {
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive")
                .font(.system(size: 48))
                .foregroundColor(Color.App.secondary.color(for: colorScheme).opacity(0.5))
            Text(String(localized: "Backup_Management_Empty_State"))
                .font(DesignConstants.Typography.headline)
                .foregroundColor(Color.App.secondary.color(for: colorScheme))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
