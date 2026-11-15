import AppKit
import SwiftUI

/// The Settings scene (⌘,): app-wide preferences shared by every window.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label(String(localized: "General"), systemImage: "gearshape") }
            SidebarSettingsView()
                .tabItem { Label(String(localized: "Sidebar"), systemImage: "sidebar.left") }
            PreviewSettingsView()
                .tabItem { Label(String(localized: "Preview"), systemImage: "textformat") }
        }
        .frame(width: 460)
    }
}

private struct GeneralSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @EnvironmentObject private var updater: AppUpdater
    @StateObject private var loginItem = LoginItemController()
    @State private var lastUpdateCheckDate: Date?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker(String(localized: "App Language"), selection: $settings.appLanguage) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(verbatim: language.title).tag(language)
                    }
                }
            } header: {
                Text(String(localized: "Language"))
            } footer: {
                Text(String(localized: "Restart TypeCase to apply language changes."))
            }

            Section(String(localized: "Startup")) {
                Toggle(String(localized: "Launch at login"), isOn: launchAtLogin)

                if loginItem.requiresApproval {
                    HStack(spacing: 8) {
                        Text(String(localized: "Allow TypeCase in Login Items to use this."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button(String(localized: "Open Login Items…")) { loginItem.openLoginItemsSettings() }
                            .controlSize(.small)
                    }
                }

                if let error = loginItem.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

            }

            Section {
                Picker(String(localized: "Dragging a font gives"), selection: $settings.dragNameFormat) {
                    ForEach(FontNameFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
            } header: {
                Text(String(localized: "Drag and Drop"))
            } footer: {
                Text(String(localized: "Drag a font from the list into a text field or a design app to enter its name."))
            }

            Section {
                Toggle(String(localized: "Receive beta updates"), isOn: $updater.receivesBetaUpdates)
                    .toggleStyle(.switch)
                Toggle(String(localized: "Automatically check for updates"), isOn: Binding(
                    get: { updater.automaticallyChecksForUpdates },
                    set: { updater.setAutomaticallyChecksForUpdates($0) }
                ))
                .toggleStyle(.switch)
                HStack {
                    VStack(alignment: .leading) {
                        Text(String(localized: "Check for updates"))
                        if let lastUpdateCheckDate {
                            Text(String(localized: "Last checked: \(lastUpdateCheckDate.formatted(date: .abbreviated, time: .shortened))"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(String(localized: "Check Now")) {
                        updater.checkForUpdates()
                    }
                    .disabled(!updater.canCheckForUpdates)
                }
            } header: {
                Text(String(localized: "Software Update"))
            } footer: {
                if !updater.receivesBetaUpdates {
                    Text(String(localized: "Stable updates are not available yet."))
                }
            }

            Section(String(localized: "Information")) {
                HStack {
                    Text(String(localized: "Version"))
                    Spacer()
                    Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                        .foregroundStyle(.secondary)
                }
            }

        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .task { loginItem.refresh() }
        .task {
            while !Task.isCancelled {
                lastUpdateCheckDate = updater.lastUpdateCheckDate
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user may have changed the login item in System Settings.
            loginItem.refresh()
        }
    }

    private var launchAtLogin: Binding<Bool> {
        Binding(
            get: { loginItem.isEnabled },
            set: { loginItem.setEnabled($0) }
        )
    }
}

private struct SidebarSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(FontCatalog.self) private var catalog

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section(String(localized: "Show these items in the sidebar:")) {
                SidebarItemToggle(
                    title: LibrarySection.all.title,
                    icon: LibrarySection.all.icon,
                    isOn: $settings.showAllSection
                )
                SidebarItemToggle(
                    title: LibrarySection.favorites.title,
                    icon: LibrarySection.favorites.icon,
                    isOn: $settings.showFavoritesSection
                )
                SidebarItemToggle(
                    title: LibrarySection.quickCollection.title,
                    icon: LibrarySection.quickCollection.icon,
                    isOn: $settings.showQuickCollectionSection
                )
                SidebarItemToggle(
                    title: LibrarySection.system.title,
                    icon: LibrarySection.system.icon,
                    isOn: $settings.showSystemSection
                )
                SidebarItemToggle(
                    title: LibrarySection.local.title,
                    icon: LibrarySection.local.icon,
                    isOn: $settings.showLocalSection
                )
                SidebarItemToggle(
                    title: LibrarySection.mixed.title,
                    icon: LibrarySection.mixed.icon,
                    isOn: $settings.showMixedSection
                )
                SidebarItemToggle(
                    title: LibrarySection.duplicates.title,
                    icon: LibrarySection.duplicates.icon,
                    isOn: $settings.showDuplicatesSection
                )
                ForEach(catalog.availableProviders) { provider in
                    SidebarItemToggle(
                        title: provider.title,
                        icon: provider.icon,
                        isOn: Binding(
                            get: { settings.isProviderSectionVisible(provider.id) },
                            set: { settings.setProviderSection(provider.id, visible: $0) }
                        )
                    )
                }
                SidebarItemToggle(title: String(localized: "Smart Filters"), systemImage: SmartFilter.symbolName,
                                  isOn: $settings.showSmartFiltersSection)
                SidebarItemToggle(title: String(localized: "Tags"), systemImage: "tag", isOn: $settings.showTagsSection)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One checkbox in the sidebar visibility list: checkbox, icon, name.
private struct SidebarItemToggle: View {
    let title: String
    let icon: SourceIcon
    @Binding var isOn: Bool

    init(title: String, systemImage: String, isOn: Binding<Bool>) {
        self.init(title: title, icon: .symbol(systemImage), isOn: isOn)
    }

    init(title: String, icon: SourceIcon, isOn: Binding<Bool>) {
        self.title = title
        self.icon = icon
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 10) {
                SourceIconView(icon: icon)
                    .frame(width: 24, alignment: .center)
                Text(title)
            }
        }
        .toggleStyle(.checkbox)
    }
}

private struct PreviewSettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Form {
            Section {
                ForEach(FontLanguage.allCases) { language in
                    TextField(
                        language.title,
                        text: sampleTextBinding(language),
                        prompt: Text(language.sampleDefault)
                    )
                }
                Button(String(localized: "Restore Defaults")) { settings.resetSampleText() }
            } header: {
                Text(String(localized: "Sample Text"))
            } footer: {
                Text(String(localized: "Used in previews while the preview text field is empty; a mixed specimen uses its own Japanese, English, digits, and symbols sample."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 360)
    }

    private func sampleTextBinding(_ language: FontLanguage) -> Binding<String> {
        Binding(
            get: { settings.sampleText(for: language) },
            set: { settings.setSampleText($0, for: language) }
        )
    }
}

#Preview {
    SettingsView()
        .environment(AppSettings())
        .environment(FontCatalog())
        .environmentObject(AppUpdater())
}
