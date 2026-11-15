import AppKit
import CoreText
import SwiftUI
import UniformTypeIdentifiers

struct AdobeCompositeExportButton: View {
    let pair: FontPair
    @Bindable var catalog: FontCatalog
    @State private var showsExport = false

    var body: some View {
        Button { showsExport = true } label: {
            Label(String(localized: "Export for Adobe…"), systemImage: "square.and.arrow.up")
        }
        .sheet(isPresented: $showsExport) { AdobeCompositeExportView(pair: pair, catalog: catalog) }
    }
}

/// Direct registration uses Adobe scripting; JSX export remains available for
/// transferring a definition to another Mac or running it manually.
struct AdobeCompositeExportView: View {
    let pair: FontPair
    @Bindable var catalog: FontCatalog
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var target = AdobeCompositeFont.Target.illustrator
    @State private var validationMessage: String?
    @State private var exportError: String?
    @State private var isSaving = false
    @State private var isRegistering = false
    @State private var confirmsUpdate = false
    @State private var registrationMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(String(localized: "Export Composite Font"))
                .font(.headline)
            Form {
                Picker(String(localized: "Application"), selection: $target) {
                    ForEach(AdobeCompositeFont.Target.allCases) { target in
                        Text(verbatim: target.title).tag(target)
                    }
                }
                LabeledContent(String(localized: "Composite Font Name")) {
                    TextField(String(localized: "Composite Font Name"), text: $name)
                        .labelsHidden()
                        .textFieldStyle(.specimen)
                }
            }
            .disabled(isSaving || isRegistering)
            Text(String(localized: "Use 1–29 English letters, digits, or hyphens for the Adobe font name."))
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(String(localized: "Register directly in the selected Adobe application. macOS may ask you to allow automation."))
                .font(.callout)
            if target == .illustrator {
                Text(String(localized: "Restart Illustrator after registration to use the composite font."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            DisclosureGroup(String(localized: "Manual Script Export")) {
                Text(instructions).font(.callout).padding(.top, 4)
            }
            Text(String(localized: "Exports the font assignments. Tracking, kerning, tsume, Japanese–Latin spacing, and OpenType settings must be set in Adobe. Activate the component fonts in Adobe before running the script."))
                .font(.callout)
                .foregroundStyle(.secondary)
            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(String(localized: "Export Script…")) { export() }
                    .disabled(!canSubmit)
                Spacer()
                if isRegistering { ProgressView().controlSize(.small) }
                Button(String(localized: "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving || isRegistering)
                Button(String(localized: "Register in Adobe")) { register() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear {
            name = UserDefaults.standard.string(forKey: nameKey) ?? "TypeCase-" + pair.id.uuidString.prefix(8)
            target = AdobeCompositeFont.Target(rawValue: UserDefaults.standard.string(forKey: "adobeCompositeTarget") ?? "") ?? .illustrator
            validateFonts()
        }
        .onChange(of: target) { validateFonts() }
        .interactiveDismissDisabled(isSaving || isRegistering)
        .alert(String(localized: "Update Existing Composite Font?"), isPresented: $confirmsUpdate) {
            Button(String(localized: "Update"), role: .destructive) { register(replaceExisting: true) }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "A composite font with this name already exists. Update its font assignments, or cancel and enter a different name."))
        }
        .alert(String(localized: "Composite Font Registered"), isPresented: Binding(
            get: { registrationMessage != nil }, set: { if !$0 { registrationMessage = nil } }
        )) {
            Button(String(localized: "OK")) { registrationMessage = nil; dismiss() }
        } message: {
            Text(registrationMessage ?? "")
        }
        .alert(String(localized: "Composite Font Error"), isPresented: Binding(
            get: { exportError != nil }, set: { if !$0 { exportError = nil } }
        )) {
            Button(String(localized: "OK")) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private var nameKey: String { "adobeCompositeName." + pair.id.uuidString }

    private var canSubmit: Bool {
        AdobeCompositeFont.isValidName(name) && validationMessage == nil && !isSaving && !isRegistering
    }

    private func rememberChoices() {
        UserDefaults.standard.set(name, forKey: nameKey)
        UserDefaults.standard.set(target.rawValue, forKey: "adobeCompositeTarget")
    }

    private func register(replaceExisting: Bool = false) {
        guard !isRegistering && !isSaving else { return }
        validateFonts()
        guard validationMessage == nil else { return }
        isRegistering = true
        Task { @MainActor in
            defer { isRegistering = false }
            do {
                let result = try await AdobeCompositeRegistration.register(definition(), target: target,
                                                                    replaceExisting: replaceExisting)
                switch result {
                case .exists: confirmsUpdate = true
                case .registered:
                    rememberChoices()
                    registrationMessage = target == .illustrator
                        ? String(localized: "The composite font is registered. Restart Illustrator to select it from the font menu.")
                        : String(localized: "The composite font is registered in InDesign. You can select it from the font menu in a new document.")
                }
            } catch { exportError = error.localizedDescription }
        }
    }

    private var instructions: String {
        switch target {
        case .illustrator:
            String(localized: "In Illustrator, choose File > Scripts > Other Script and run the exported JSX file. Restart Illustrator to use the composite font from the font menu.")
        case .indesign:
            String(localized: "In InDesign, open Window > Utilities > Scripts, reveal the User folder, and place the exported JSX file there. Double-click the script to register the font for new documents.")
        }
    }

    private func validateFonts() {
        validationMessage = AdobeCompositeFont.availabilityMessage(for: target)
        guard validationMessage == nil else { return }
        for entry in pair.references {
            guard let face = catalog.face(for: entry.reference),
                  FontResolver.shared.isResolvable(postScriptName: face.postScriptName, fileURL: face.fileURL) else {
                validationMessage = String(localized: "One of the fonts is no longer in the library.")
                return
            }
            let font = FontResolver.shared.nsFont(postScriptName: face.postScriptName, fileURL: face.fileURL, size: 12) as CTFont
            if CTFontCopyTable(font, CTFontTableTag(0x66766172), []) != nil {
                validationMessage = String(localized: "Adobe composite font export requires static fonts. Choose a static face instead of a variable font.")
                return
            }
        }
    }

    /// The standard Adobe groups are supplemented by custom BMP groups to
    /// preserve TypeCase's Latin, number and symbol classification (including
    /// ASCII punctuation). Supplementary characters use Adobe's own fallback.
    private static let characterRanges: [MixedScript: [ClosedRange<UInt16>]] = {
        Dictionary(uniqueKeysWithValues: [MixedScript.latin, .numbers, .symbols].map { script in
            (script, AdobeCompositeFont.ranges { MixedText.script(of: Character(String($0))) == script })
        })
    }()

    private func definition() throws -> AdobeCompositeFont {
        var resolvedNames: [MixedScript: String] = [:]
        var resolvedFaces: [MixedScript: FontFace] = [:]
        for entry in pair.references {
            let face = catalog.face(for: entry.reference)
            resolvedNames[entry.script] = face?.postScriptName ?? entry.reference.postScriptName
            if let face { resolvedFaces[entry.script] = face }
        }
        func slot(_ script: MixedScript) -> (name: String, face: FontFace?) {
            for candidate in MixedText.fallbackScripts(for: script) {
                if let name = resolvedNames[candidate] {
                    return (name, resolvedFaces[candidate])
                }
            }
            return (pair.latin.postScriptName, resolvedFaces[.latin])
        }
        let japanese = slot(.japanese).name
        let latinSlot = slot(.latin)
        let numbersSlot = slot(.numbers)
        let symbolsSlot = slot(.symbols)
        let customSets = [(MixedScript.latin, "TypeCase-Latin", latinSlot),
                          (.numbers, "TypeCase-Numbers", numbersSlot),
                          (.symbols, "TypeCase-Symbols", symbolsSlot)].compactMap { script, name, font -> AdobeCompositeFont.CharacterSet? in
            let resolved = FontResolver.shared.nsFont(postScriptName: font.name, fileURL: font.face?.fileURL, size: 12) as CTFont
            let coverage = CTFontCopyCharacterSet(resolved) as CharacterSet
            let ranges = AdobeCompositeFont.supportedRanges(Self.characterRanges[script] ?? [], coverage: coverage)
            guard !ranges.isEmpty else { return nil }
            return AdobeCompositeFont.CharacterSet(name: name, font: font.name, ranges: ranges)
        }
        return try AdobeCompositeFont(name: name, japanese: japanese, latin: latinSlot.name, numbers: numbersSlot.name, customSets: customSets)
    }

    private func export() {
        validateFonts()
        guard validationMessage == nil else { return }
        do {
            let script = try definition().script(for: target)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "jsx") ?? .plainText]
            panel.nameFieldStringValue = "\(name)-\(target.title).jsx"
            panel.canCreateDirectories = true
            isSaving = true
            let completion: (NSApplication.ModalResponse) -> Void = { response in
                isSaving = false
                guard response == .OK, let url = panel.url else { return }
                do {
                    try script.write(to: url, atomically: true, encoding: .utf8)
                    rememberChoices()
                    dismiss()
                } catch { exportError = error.localizedDescription }
            }
            var window = NSApp.keyWindow ?? NSApp.mainWindow
            while let sheet = window?.attachedSheet { window = sheet }
            if let window {
                panel.beginSheetModal(for: window, completionHandler: completion)
            } else {
                panel.begin(completionHandler: completion)
            }
        } catch {
            exportError = String(localized: "The composite font contains a font name Adobe cannot export.")
        }
    }
}
