//
//  PocketPrefsApp.swift
//  PocketPrefs
//
//  App entry point with theme commands
//

import os.log
import SwiftUI

@main
enum PocketPrefsEntryPoint {
    @MainActor
    static func main() {
        // Hosted unit tests need AppKit's run loop, but no live window or user storage.
        let environment = ProcessInfo.processInfo.environment
        if environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil {
            NSApplication.shared.setActivationPolicy(.prohibited)
            NSApplication.shared.run()
            return
        }
        PocketPrefsApp.main()
    }
}

struct PocketPrefsApp: App {
    @State private var themeManager = ThemeManager.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    private let logger = Logger(subsystem: "com.me2.PocketPrefs", category: "App")

    init() {
        // Apply stored language preference early
        if let stored = UserDefaults.standard.string(forKey: "PocketPrefsLanguage"),
           !stored.isEmpty
        {
            UserDefaults.standard.set([stored], forKey: "AppleLanguages")
            UserDefaults.standard.synchronize()
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                WindowBackgroundView()
                    .ignoresSafeArea(.all)

                MainSceneContainer()
            }
            .task {
                logger.info("PocketPrefs initializing")
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem, addition: {})

            CommandGroup(after: .toolbar) {
                Menu(String(localized: "Menu_Theme", defaultValue: "Theme")) { // Changed to String(localized:)
                    ForEach(Theme.allCases, id: \.self) { theme in
                        Button(action: {
                            changeTheme(to: theme)
                        }) {
                            HStack {
                                Text(theme.displayName)
                                if themeManager.currentTheme == theme {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @MainActor
    private func changeTheme(to theme: Theme) {
        themeManager.setTheme(theme)
    }
}

// MARK: - Preview

#Preview {
    MainSceneContainer()
        .frame(width: 900, height: 600)
}
