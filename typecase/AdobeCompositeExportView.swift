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

/// The export only writes a user-selected JSX file. The user runs it inside
/// Adobe to register the definition, so TypeCase needs no automation access.
struct AdobeCompositeExportView: View {
    let pair: FontPair
    @Bindable var catalog: FontCatalog
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var target = AdobeCompositeFont.Target.illustrator
    @State private var validationMessage: String?
    @State private var exportError: String?
    @State private var isSaving = false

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
            Text(String(localized: "Use 1–29 English letters, digits, or hyphens for the Adobe font name."))
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(instructions)
                .font(.callout)
            Text(String(localized: "Exports the font assignments. Tracking, kerning, tsume, Japanese–Latin spacing, and OpenType settings must be set in Adobe. Activate the component fonts in Adobe before running the script."))
                .font(.callout)
                .foregroundStyle(.secondary)
            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(String(localized: "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Export Script…")) { export() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!AdobeCompositeFont.isValidName(name) || validationMessage != nil || isSaving)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear {
            name = "TypeCase-" + pair.id.uuidString.prefix(8)
            validateFonts()
        }
        .onChange(of: target) { validateFonts() }
        .alert(String(localized: "Export Failed"), isPresented: Binding(
            get: { exportError != nil }, set: { if !$0 { exportError = nil } }
        )) {
            Button(String(localized: "OK")) { exportError = nil }
        } message: {
            Text(exportError ?? "")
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
        validationMessage = nil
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
        let fonts = Dictionary(uniqueKeysWithValues: pair.references.map { ($0.script, $0.reference.postScriptName) })
        let japanese = pair.japanese.postScriptName
        let latin = pair.latin.postScriptName
        let numbers = MixedText.font(for: .numbers, in: fonts) ?? latin
        let symbols = MixedText.font(for: .symbols, in: fonts) ?? latin
        let customSets = [(MixedScript.latin, "TypeCase-Latin", latin),
                          (.numbers, "TypeCase-Numbers", numbers),
                          (.symbols, "TypeCase-Symbols", symbols)].map { script, name, font in
            AdobeCompositeFont.CharacterSet(name: name, font: font, ranges: Self.characterRanges[script] ?? [])
        }
        return try AdobeCompositeFont(name: name, japanese: japanese, latin: latin, numbers: numbers, customSets: customSets)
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
