//
//  typecaseApp.swift
//  typecase
//
//  Created by Yuto Chiba on 2026/09/15.
//

import AppKit
import SwiftUI

@main
struct typecaseApp: App {
    @StateObject private var updater = AppUpdater()
    @State private var catalog = FontCatalog(preloadSnapshot: true)
    @State private var settings = AppSettings()
    @StateObject private var mixedPairDraft = MixedPairDraft()

    init() {
        // The library is not a tabbed document window; without this, macOS
        // adds Show Tab Bar and Show All Tabs to the View menu.
        NSWindow.allowsAutomaticWindowTabbing = false
        SpecimenAccent.install()
    }

    var body: some Scene {
        // One library window: a second one adds nothing a font manager needs.
        Window("TypeCase", id: LibraryWindows.id) {
            // The chosen specimen text color inks the whole window, toolbar
            // included, so the chrome and the specimens share one palette.
            ContentView()
                .specimenInk(for: settings.previewTextColor)
                .environment(catalog)
                .environment(settings)
                .environmentObject(mixedPairDraft)
                .task { catalog.start() }
        }
        .defaultSize(width: 1280, height: 760)
        .windowResizability(.contentMinSize)
        // The library draws its own chrome: the sidebar on the window's
        // background and the controls inside the library's panel.
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(String(localized: "Check for Updates…")) {
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
            }
            CommandGroup(after: .newItem) {
                AddFontFolderCommand(catalog: catalog, settings: settings)
            }
            CommandGroup(replacing: .sidebar) {
                SidebarCommand()
            }
            CommandGroup(after: .sidebar) {
                Button(String(localized: "Refresh Font Library")) {
                    catalog.refresh()
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        Window(String(localized: "New Mixed Pair"), id: MixedPairWindow.id) {
            MixedPairEditorView(catalog: catalog)
                .specimenInk(for: settings.previewTextColor)
                .environment(settings)
                .environmentObject(mixedPairDraft)
        }
        .defaultSize(width: 980, height: 600)
        .defaultPosition(.center)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(settings)
                .environment(catalog)
                .environmentObject(updater)
        }
    }
}

/// Adds a font folder from the File menu. An open library window shows the
/// folder; with none open, a new library window opens on it.
private struct AddFontFolderCommand: View {
    let catalog: FontCatalog
    let settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(String(localized: "Add Font Folder…")) {
            if LibraryWindows.frontmost != nil {
                NotificationCenter.default.post(name: .addFontFolder, object: nil)
            } else {
                catalog.addFolder { url in
                    // A new window opens on the folder without clobbering the saved location.
                    settings.setPendingLocation(.folder(url))
                    openWindow(id: LibraryWindows.id)
                }
            }
        }
        .keyboardShortcut("o", modifiers: [.command, .shift])
    }
}

extension Notification.Name {
    static let addFontFolder = Notification.Name("addFontFolder")
}
