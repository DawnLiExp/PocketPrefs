//
//  DetailContainerView.swift
//  PocketPrefs
//
//  Detail view routing and container
//

import SwiftUI

struct DetailContainerView: View {
    let selectedApp: AppConfig?
    let currentMode: MainView.AppMode
    @Binding var showingRestorePicker: Bool
    @Environment(MainCoordinator.self) private var coordinator
    @Environment(MainViewModel.self) private var mainViewModel
    @State private var returningToDetail = false

    var body: some View {
        let showingOperation = mainViewModel.isProcessing || mainViewModel.operationResult != nil
        DetailContent(
            selectedApp: selectedApp,
            coordinator: coordinator,
            mainViewModel: mainViewModel,
            currentMode: currentMode,
            showingRestorePicker: $showingRestorePicker,
        )
        .transaction { transaction in
            // IMPORTANT: detail content must not inherit selection animations; animating text/layout changes causes visible ghosting when switching apps.
            transaction.animation = nil
        }
        // Keep the selected detail and its scroll position alive underneath the operation.
        .disabled(showingOperation && !returningToDetail)
        .allowsHitTesting(!showingOperation)
        .accessibilityHidden(showingOperation)
        .opacity(showingOperation && !returningToDetail ? 0 : 1)
        .overlay {
            if showingOperation {
                OperationDetailView(model: mainViewModel, onSuccess: returnToDetail)
                    .opacity(returningToDetail ? 0 : 1)
                    .animation(.easeOut(duration: 0.12), value: returningToDetail)
            }
        }
    }

    private func returnToDetail() {
        // Let the percentage fade first so it doesn't overlap the returning detail text.
        withAnimation(.easeOut(duration: 0.12).delay(0.06), completionCriteria: .removed) {
            returningToDetail = true
        } completion: {
            mainViewModel.dismissOperationResult()
            returningToDetail = false
        }
    }
}

private struct DetailContent: View {
    let selectedApp: AppConfig?
    let currentMode: MainView.AppMode
    @Binding var showingRestorePicker: Bool
    @State private var viewModel: DetailViewModel

    init(
        selectedApp: AppConfig?,
        coordinator: MainCoordinator,
        mainViewModel: MainViewModel,
        currentMode: MainView.AppMode,
        showingRestorePicker: Binding<Bool>,
    ) {
        self.selectedApp = selectedApp
        self.currentMode = currentMode
        self._showingRestorePicker = showingRestorePicker
        self._viewModel = State(wrappedValue: DetailViewModel(
            coordinator: coordinator,
            mainViewModel: mainViewModel
        ))
    }

    var body: some View {
        if currentMode == .backup {
            if let app = selectedApp {
                AppDetailView(
                    app: app,
                    currentMode: currentMode,
                    showingRestorePicker: $showingRestorePicker,
                    viewModel: viewModel,
                )
            } else {
                BackupPlaceholderView(viewModel: viewModel)
            }
        } else {
            RestorePlaceholderView(viewModel: viewModel)
        }
    }
}
