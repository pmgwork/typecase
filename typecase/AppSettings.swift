import AppKit
import Observation
import Foundation
import SwiftUI

/// App-wide preferences, persisted in `UserDefaults`, shared by every window
/// and the Settings scene.
@MainActor
@Observable
final class AppSettings {
    var appLanguage: AppLanguage {
        didSet { appLanguage.save(to: defaults) }
    }

    static let defaultPreviewSize: Double = 32
    static let previewSizeRange: ClosedRange<Double> = 18...72

    var previewSize: Double {
        didSet { defaults.set(previewSize, forKey: Key.previewSize) }
    }
    /// The preview sample text per language. A missing entry means the
    /// language's built-in default.
    private(set) var sampleTexts: [FontLanguage: String] {
        didSet { storeSampleTexts() }
    }
    /// The colors of the font specimens, chosen from the toolbar. `nil` follows
    /// the system appearance; a chosen color stays fixed across appearances.
    var previewBackgroundColor: Color? {
        didSet {
            storePreviewColorsSoon()
            applyAppAppearance()
        }
    }
    var previewTextColor: Color? {
        didSet { storePreviewColorsSoon() }
    }
    /// A drag across the color picker changes the colors many times a second;
    /// they are written to the defaults once it settles.
    @ObservationIgnored private var pendingColorStore: DispatchWorkItem?
    var favoritesFirst: Bool {
        didSet { defaults.set(favoritesFirst, forKey: Key.favoritesFirst) }
    }
    var activatedFirst: Bool {
        didSet { defaults.set(activatedFirst, forKey: Key.activatedFirst) }
    }
    var showAllSection: Bool {
        didSet { defaults.set(showAllSection, forKey: Key.showAllSection) }
    }
    var showFavoritesSection: Bool {
        didSet { defaults.set(showFavoritesSection, forKey: Key.showFavoritesSection) }
    }
    var showSystemSection: Bool {
        didSet { defaults.set(showSystemSection, forKey: Key.showSystemSection) }
    }
    var showLocalSection: Bool {
        didSet { defaults.set(showLocalSection, forKey: Key.showLocalSection) }
    }
    /// Provider sidebar visibility, keyed by `FontProvider.id`.
    private(set) var providerSections: [String: Bool] {
        didSet { defaults.set(providerSections, forKey: Key.providerSections) }
    }
    var showTagsSection: Bool {
        didSet { defaults.set(showTagsSection, forKey: Key.showTagsSection) }
    }
    var showMixedSection: Bool {
        didSet { defaults.set(showMixedSection, forKey: Key.showMixedSection) }
    }
    var showDuplicatesSection: Bool {
        didSet { defaults.set(showDuplicatesSection, forKey: Key.showDuplicatesSection) }
    }
    var showQuickCollectionSection: Bool {
        didSet { defaults.set(showQuickCollectionSection, forKey: Key.showQuickCollectionSection) }
    }
    var showSmartFiltersSection: Bool {
        didSet { defaults.set(showSmartFiltersSection, forKey: Key.showSmartFiltersSection) }
    }
    /// The name a font row carries when it is dragged into another app.
    var dragNameFormat: FontNameFormat {
        didSet { defaults.set(dragNameFormat.rawValue, forKey: Key.dragNameFormat) }
    }
    /// Per-face variable-axis adjustments, keyed by PostScript name and the
    /// four-character axis tag.
    private(set) var variableAxes: [String: [String: Double]] {
        didSet { defaults.set(variableAxes, forKey: Key.variableAxes) }
    }

    /// The last non-folder sidebar destination, and the last selection. Kept
    /// here so the startup restore can read them before a window opens.
    // Persistence-only state: publishing it invalidates every font preview on
    // each row click, even though no view displays these stored values.
    @ObservationIgnored private(set) var lastSelection: [String]
    @ObservationIgnored private(set) var lastLocation: String
    /// A one-shot destination (such as opening a window for an added folder)
    /// that applies on the next restore without overwriting `lastLocation`.
    @ObservationIgnored private var pendingLocation: LibrarySelection?
    @ObservationIgnored nonisolated(unsafe) private var terminationObserver: (any NSObjectProtocol)?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appLanguage = AppLanguage.load(from: defaults, domain: Bundle.main.bundleIdentifier ?? "pmgwork.typecase")
        let storedSize = defaults.object(forKey: Key.previewSize) as? Double ?? Self.defaultPreviewSize
        previewSize = min(max(storedSize, Self.previewSizeRange.lowerBound), Self.previewSizeRange.upperBound)
        sampleTexts = Self.loadSampleTexts(defaults: defaults)
        previewBackgroundColor = defaults.string(forKey: Key.previewBackgroundColor)
            .flatMap(Color.init(specimenHex:))
        previewTextColor = defaults.string(forKey: Key.previewTextColor)
            .flatMap(Color.init(specimenHex:))
        favoritesFirst = defaults.object(forKey: Key.favoritesFirst) as? Bool ?? false
        activatedFirst = defaults.object(forKey: Key.activatedFirst) as? Bool ?? false
        showAllSection = defaults.object(forKey: Key.showAllSection) as? Bool ?? true
        showFavoritesSection = defaults.object(forKey: Key.showFavoritesSection) as? Bool ?? true
        showSystemSection = defaults.object(forKey: Key.showSystemSection) as? Bool ?? true
        showLocalSection = defaults.object(forKey: Key.showLocalSection) as? Bool ?? true
        providerSections = Self.loadProviderSections(defaults: defaults)
        showTagsSection = defaults.object(forKey: Key.showTagsSection) as? Bool ?? true
        showMixedSection = defaults.object(forKey: Key.showMixedSection) as? Bool ?? true
        showDuplicatesSection = defaults.object(forKey: Key.showDuplicatesSection) as? Bool ?? true
        showQuickCollectionSection = defaults.object(forKey: Key.showQuickCollectionSection) as? Bool ?? true
        showSmartFiltersSection = defaults.object(forKey: Key.showSmartFiltersSection) as? Bool ?? true
        dragNameFormat = defaults.string(forKey: Key.dragNameFormat).flatMap(FontNameFormat.init(rawValue:)) ?? .familyName
        variableAxes = (defaults.dictionary(forKey: Key.variableAxes) as? [String: [String: Double]]) ?? [:]
        lastSelection = defaults.stringArray(forKey: Key.lastSelection) ?? []
        lastLocation = defaults.string(forKey: Key.lastLocation) ?? ""
        // The removed PlayGround stored its pages here.
        Key.removedPlayground.forEach(defaults.removeObject(forKey:))
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushPendingPreviewColors()
            }
        }
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
    }

    // MARK: - Preview

    /// The sample text stored for a language; empty when the default is used.
    func sampleText(for language: FontLanguage) -> String {
        sampleTexts[language] ?? ""
    }

    /// Stores a language's sample text; an empty string restores the default.
    func setSampleText(_ text: String, for language: FontLanguage) {
        if text.isEmpty {
            sampleTexts.removeValue(forKey: language)
        } else {
            sampleTexts[language] = text
        }
    }

    /// The sample text a preview shows for a language: the stored text or its
    /// built-in default.
    func sample(for language: FontLanguage) -> String {
        sampleTexts[language] ?? language.sampleDefault
    }

    /// The text a preview shows: the entered text, or the language sample.
    func effectivePreviewText(for family: FontFamily, entered: String) -> String {
        let trimmed = entered.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return entered }
        return sample(for: family.previewLanguage)
    }

    /// The built-in mixed specimen, shown while the preview text field is
    /// empty. It mixes Japanese, English, digits, and symbols so each part's
    /// width and balance can be compared.
    static let mixedSampleDefault = "Typographyは、文字を読むための技術であり、Designの一部でもあります。日本語・English・0123456789に加えて、「」『』（）［］！？：；、。& / + − = % ¥ $ @ # などの記号が混ざると、Fontごとの字幅やバランスを確認しやすくなります。"

    /// The text a mixed specimen shows: the entered text, or the mixed sample
    /// while the field is empty.
    func effectiveMixedText(entered: String) -> String {
        let trimmed = entered.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return entered }
        return Self.mixedSampleDefault
    }

    func resetSampleText() {
        sampleTexts = [:]
    }

    /// Loads the per-language sample texts, migrating the Japanese and Latin
    /// fields that predated the other languages.
    private static func loadSampleTexts(defaults: UserDefaults) -> [FontLanguage: String] {
        if let stored = defaults.dictionary(forKey: Key.sampleTexts) as? [String: String] {
            return stored.reduce(into: [:]) { texts, entry in
                if let language = FontLanguage(rawValue: entry.key), !entry.value.isEmpty {
                    texts[language] = entry.value
                }
            }
        }
        var migrated: [FontLanguage: String] = [:]
        if let japanese = defaults.string(forKey: Key.legacyJapaneseSample), !japanese.isEmpty {
            migrated[.japanese] = japanese
        }
        if let latin = defaults.string(forKey: Key.legacyLatinSample), !latin.isEmpty {
            migrated[.latin] = latin
        }
        return migrated
    }

    private func storeSampleTexts() {
        defaults.set(
            Dictionary(uniqueKeysWithValues: sampleTexts.map { ($0.key.rawValue, $0.value) }),
            forKey: Key.sampleTexts
        )
    }

    // MARK: - Specimen colors

    /// Applies a specimen color pair; `nil` keeps the system colors.
    func setPreviewColors(background: Color?, text: Color?) {
        previewBackgroundColor = background
        previewTextColor = text
    }

    // MARK: - Variable axes

    /// The stored axis adjustments for a face; empty when its preview still
    /// uses the face's own coordinates.
    func variationValues(for postScriptName: String) -> [UInt32: Double] {
        guard let stored = variableAxes[postScriptName] else { return [:] }
        return Dictionary(uniqueKeysWithValues: stored.compactMap { key, value in
            VariationTag.tag(from: key).map { ($0, value) }
        })
    }

    /// The stored adjustments of a family's faces, omitting unchanged faces.
    func variationValues(for faces: [FontFace]) -> [FontFace.ID: [UInt32: Double]] {
        guard !variableAxes.isEmpty else { return [:] }
        var result: [FontFace.ID: [UInt32: Double]] = [:]
        for face in faces {
            let values = variationValues(for: face.postScriptName)
            if !values.isEmpty { result[face.id] = values }
        }
        return result
    }

    func variationValues(for face: FontFace?) -> [UInt32: Double]? {
        guard let face else { return nil }
        let values = variationValues(for: face.postScriptName)
        return values.isEmpty ? nil : values
    }

    func setVariation(_ value: Double, tag: UInt32, for postScriptName: String) {
        variableAxes[postScriptName, default: [:]][VariationTag.string(from: tag)] = value
    }

    func resetVariations(for postScriptName: String) {
        guard variableAxes[postScriptName] != nil else { return }
        variableAxes.removeValue(forKey: postScriptName)
    }

    // MARK: - Sidebar visibility

    /// The sidebar destinations the visibility settings leave visible, in
    /// sidebar order.
    var visibleSidebarSections: [LibrarySection] {
        var sections: [LibrarySection] = []
        if showAllSection { sections.append(.all) }
        if showFavoritesSection { sections.append(.favorites) }
        if showQuickCollectionSection { sections.append(.quickCollection) }
        if showSystemSection { sections.append(.system) }
        if showLocalSection { sections.append(.local) }
        if showMixedSection { sections.append(.mixed) }
        if showDuplicatesSection { sections.append(.duplicates) }
        for provider in FontProviderRegistry.all where isProviderSectionVisible(provider.id) {
            sections.append(.provider(provider))
        }
        return sections
    }

    func isSidebarItemVisible(_ selection: LibrarySelection) -> Bool {
        switch selection {
        case .section(let section):
            if let provider = section.provider { return isProviderSectionVisible(provider.id) }
            switch section {
            case .all: return showAllSection
            case .favorites: return showFavoritesSection
            case .quickCollection: return showQuickCollectionSection
            case .system: return showSystemSection
            case .local: return showLocalSection
            case .mixed: return showMixedSection
            case .duplicates: return showDuplicatesSection
            default: return false
            }
        case .systemScope: return showSystemSection
        case .folder: return true
        case .tag: return showTagsSection
        case .smartFilter: return showSmartFiltersSection
        }
    }

    // MARK: - Provider sections

    /// Whether a provider's sidebar row is shown. Providers default to visible.
    func isProviderSectionVisible(_ id: String) -> Bool {
        providerSections[id] ?? true
    }

    func setProviderSection(_ id: String, visible: Bool) {
        providerSections[id] = visible
    }

    /// Loads provider visibility, migrating the per-provider toggles that
    /// predated the provider table.
    private static func loadProviderSections(defaults: UserDefaults) -> [String: Bool] {
        if let stored = defaults.dictionary(forKey: Key.providerSections) as? [String: Bool] {
            return stored
        }
        var migrated: [String: Bool] = [:]
        for provider in FontProviderRegistry.all {
            migrated[provider.id] = defaults.object(forKey: legacyVisibilityKey(for: provider.id)) as? Bool ?? true
        }
        return migrated
    }

    private static func legacyVisibilityKey(for providerID: String) -> String {
        "show\(providerID.capitalized)Section"
    }

    // MARK: - Startup state

    func remember(selection: Set<FontFamily.ID>) {
        let sorted = selection.sorted()
        guard sorted != lastSelection else { return }
        lastSelection = sorted
        defaults.set(sorted, forKey: Key.lastSelection)
    }

    func setPendingLocation(_ location: LibrarySelection) {
        pendingLocation = location
    }

    func consumePendingLocation() -> LibrarySelection? {
        defer { pendingLocation = nil }
        return pendingLocation
    }

    func remember(location: LibrarySelection) {
        let encoded: String?
        switch location {
        case .section(let section): encoded = "section:\(section.rawValue)"
        case .systemScope(let scope): encoded = "scope:\(scope.rawValue)"
        case .tag(let tag): encoded = "tag:\(tag)"
        case .smartFilter(let id): encoded = "smart:\(id.uuidString)"
        case .folder: encoded = nil
        }
        guard let encoded, encoded != lastLocation else { return }
        lastLocation = encoded
        defaults.set(encoded, forKey: Key.lastLocation)
    }

    var lastLibrarySelection: LibrarySelection? {
        let parts = lastLocation.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "section":
            let section = LibrarySection(rawValue: parts[1])
            return section.isKnown ? LibrarySelection.section(section) : nil
        case "scope": return SystemFontScope(rawValue: parts[1]).map(LibrarySelection.systemScope)
        case "tag": return LibrarySelection.tag(parts[1])
        case "smart": return UUID(uuidString: parts[1]).map(LibrarySelection.smartFilter)
        default: return nil
        }
    }

    private enum Key {
        static let previewSize = "previewSize"
        static let sampleTexts = "sampleTexts"
        /// Keys used before the sample texts became per-language.
        static let legacyJapaneseSample = "japaneseSampleText"
        static let legacyLatinSample = "latinSampleText"
        static let removedPlayground = ["playgroundLayouts", "playgroundCurrentLayout", "playgroundTypeScaleApplied"]
        static let previewBackgroundColor = "previewBackgroundColor"
        static let previewTextColor = "previewTextColor"
        static let favoritesFirst = "favoritesFirst"
        static let activatedFirst = "activatedFirst"
        static let showAllSection = "showAllSection"
        static let showFavoritesSection = "showFavoritesSection"
        static let showSystemSection = "showSystemSection"
        static let showLocalSection = "showLocalSection"
        static let providerSections = "providerSections"
        static let showTagsSection = "showTagsSection"
        static let showMixedSection = "showMixedSection"
        static let showDuplicatesSection = "showDuplicatesSection"
        static let showQuickCollectionSection = "showQuickCollectionSection"
        static let showSmartFiltersSection = "showSmartFiltersSection"
        static let dragNameFormat = "dragNameFormat"
        static let variableAxes = "variableAxes"
        static let lastSelection = "lastSelection"
        static let lastLocation = "lastLocation"
    }
}

private extension AppSettings {
    /// Stores a specimen color as an sRGB hex string; `nil` (or a color with
    /// no sRGB representation) removes the stored value.
    func store(_ color: Color?, forKey key: String) {
        guard let hex = color?.specimenHexString else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(hex, forKey: key)
    }
}

/// The specimen color pairs offered in the toolbar's color popover and menu.
/// Which of a font's names goes to another app: when a row is dragged out
/// of the library.
nonisolated enum FontNameFormat: String, CaseIterable, Identifiable, Sendable {
    case familyName
    case englishName
    case postScriptName
    case cssFontFamily

    var id: String { rawValue }

    var title: String {
        switch self {
        case .familyName: String(localized: "Family Name")
        case .englishName: String(localized: "English Name")
        case .postScriptName: String(localized: "PostScript Name")
        case .cssFontFamily: String(localized: "CSS font-family")
        }
    }

    /// The text for a family row, or for one of its style rows when `face`
    /// is given. The PostScript name names the row's own face: the style, or
    /// the family's preview style.
    func text(for family: FontFamily, face: FontFace? = nil) -> String {
        switch self {
        case .familyName: family.name
        case .englishName: family.localizedName
        case .postScriptName: (face ?? family.previewFace)?.postScriptName ?? family.localizedName
        case .cssFontFamily: "font-family: \"\(family.name)\";"
        }
    }
}

enum PreviewColorPreset: CaseIterable, Identifiable {
    // Shown four to a row: light pairs first, then dark ones.
    case system, light, sepia, rose
    case cream, mint, sky, lavender
    case dark, midnight, blackboard, blueprint
    case black, amber, plum, wine

    var id: Self { self }

    var title: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        case .sepia: String(localized: "Sepia")
        case .rose: String(localized: "Rose")
        case .midnight: String(localized: "Midnight")
        case .blackboard: String(localized: "Blackboard")
        case .blueprint: String(localized: "Blueprint")
        case .cream: String(localized: "Cream")
        case .mint: String(localized: "Mint")
        case .sky: String(localized: "Sky")
        case .lavender: String(localized: "Lavender")
        case .black: String(localized: "Black")
        case .amber: String(localized: "Amber")
        case .plum: String(localized: "Plum")
        case .wine: String(localized: "Wine")
        }
    }

    var background: Color? {
        switch self {
        case .system: nil
        case .light: .white
        case .dark: Color(red: 0.11, green: 0.11, blue: 0.12)
        case .sepia: Color(specimenHex: "#F4ECD8")
        case .rose: Color(specimenHex: "#FBEAEC")
        case .midnight: Color(specimenHex: "#14213D")
        case .blackboard: Color(specimenHex: "#263A30")
        case .blueprint: Color(specimenHex: "#1F4E8C")
        case .cream: Color(specimenHex: "#FBF6EA")
        case .mint: Color(specimenHex: "#E4F3EA")
        case .sky: Color(specimenHex: "#E5EFFA")
        case .lavender: Color(specimenHex: "#EDE8F8")
        case .black: .black
        case .amber: Color(specimenHex: "#1A1408")
        case .plum: Color(specimenHex: "#2E1A2F")
        case .wine: Color(specimenHex: "#4A1A26")
        }
    }

    var text: Color? {
        switch self {
        case .system: nil
        case .light: .black
        case .dark: .white
        case .sepia: Color(specimenHex: "#5B4636")
        case .rose: Color(specimenHex: "#7A2E3B")
        case .midnight: Color(specimenHex: "#E8EDF5")
        case .blackboard: Color(specimenHex: "#EEF1E4")
        case .blueprint: Color(specimenHex: "#FFFFFF")
        case .cream: Color(specimenHex: "#3A3226")
        case .mint: Color(specimenHex: "#1F4D3A")
        case .sky: Color(specimenHex: "#1D3B5C")
        case .lavender: Color(specimenHex: "#3E3366")
        case .black: .white
        case .amber: Color(specimenHex: "#FFB54A")
        case .plum: Color(specimenHex: "#F2DDEB")
        case .wine: Color(specimenHex: "#F6E3D3")
        }
    }

    /// Compared through the stored hex form, so a preset still matches after
    /// its colors were saved and read back.
    func matches(background: Color?, text: Color?) -> Bool {
        background?.specimenHexString == self.background?.specimenHexString
            && text?.specimenHexString == self.text?.specimenHexString
    }
}

extension AppSettings {
    func apply(_ preset: PreviewColorPreset) {
        setPreviewColors(background: preset.background, text: preset.text)
    }

    var activePreviewColorPreset: PreviewColorPreset? {
        PreviewColorPreset.allCases.first {
            $0.matches(background: previewBackgroundColor, text: previewTextColor)
        }
    }
}

extension AppSettings {
    /// The whole app takes the appearance of the chosen specimen background,
    /// so the sidebar, inspector, toolbar, menus, and popovers read as one
    /// surface with the specimens. With no chosen background it follows macOS.
    func applyAppAppearance() {
        guard let app = NSApp else { return }
        let name: NSAppearance.Name? = previewBackgroundColor.map {
            $0.specimenColorScheme == .dark ? .darkAqua : .aqua
        }
        // Setting the appearance redraws every window, even with the same
        // value, so it is only set when the light/dark choice changes.
        guard app.appearance?.name != name else { return }
        app.appearance = name.flatMap(NSAppearance.init(named:))
    }

    func storePreviewColorsSoon() {
        pendingColorStore?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.flushPendingPreviewColors()
        }
        pendingColorStore = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func flushPendingPreviewColors() {
        guard pendingColorStore != nil else { return }
        pendingColorStore?.cancel()
        pendingColorStore = nil
        store(previewBackgroundColor, forKey: Key.previewBackgroundColor)
        store(previewTextColor, forKey: Key.previewTextColor)
    }
}

extension View {
    /// Paints the app's chrome (sidebar, inspector) a shade of the chosen
    /// specimen background, set slightly apart from the canvas.
    func specimenChrome(for background: Color?) -> some View {
        modifier(SpecimenChromeModifier(background: background))
    }

    /// Matches the appearance of the views inside to a chosen specimen
    /// background, so labels and controls stay legible on it. With no chosen
    /// background the system appearance is kept.
    func specimenColorScheme(for background: Color?) -> some View {
        modifier(SpecimenColorSchemeModifier(background: background))
    }

    /// Paints a sheet in the specimen palette: its background is the chosen
    /// canvas color, and its labels and controls take the matching
    /// appearance. With no chosen colors the system sheet is kept.
    func specimenSheet(background: Color?, text: Color?) -> some View {
        specimenColorScheme(for: background)
            .specimenInk(for: text)
            .presentationBackground(background.map(AnyShapeStyle.init) ?? AnyShapeStyle(.background))
    }
}

extension View {
    /// Inks the app's labels and controls with the chosen specimen text
    /// color: `.primary` and `.secondary` styles derive from it, and the tint
    /// colors sliders, toggles, and selection accents.
    func specimenInk(for text: Color?) -> some View {
        modifier(SpecimenInkModifier(text: text))
    }
}

/// A bordered text field in the specimen palette. The system field paints
/// its own near-black or white well, which sits apart from a chosen canvas
/// color; this one is a faint wash of the ink with a thin rim that thickens
/// while it has the keyboard. With no chosen background it stays the system
/// field. Its placeholder takes the ink too when given as a `prompt` styled
/// `.tertiary`. In a `Form`, wrap it in `LabeledContent` with its label
/// hidden, or the label is drawn inside the field.
struct SpecimenTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<_Label>) -> some View {
        Field(configuration: configuration)
    }

    private struct Field: View {
        let configuration: TextField<_Label>
        @Environment(AppSettings.self) private var settings
        // Chains with any `focused` binding the caller sets.
        @FocusState private var focused: Bool

        var body: some View {
            if settings.previewBackgroundColor == nil {
                configuration.textFieldStyle(.roundedBorder)
            } else {
                let ink = settings.previewTextColor ?? .primary
                configuration
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(ink.opacity(0.07), in: .rect(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(ink.opacity(focused ? 0.55 : 0.18), lineWidth: focused ? 2 : 1)
                    }
                    .animation(.easeOut(duration: 0.12), value: focused)
            }
        }
    }
}

extension TextFieldStyle where Self == SpecimenTextFieldStyle {
    static var specimen: SpecimenTextFieldStyle { SpecimenTextFieldStyle() }
}

private struct SpecimenInkModifier: ViewModifier {
    let text: Color?

    // One view structure for both states: an `if` here would give the custom
    // and system palettes different identities, so switching between them
    // would rebuild the whole window and flash.
    func body(content: Content) -> some View {
        content
            .foregroundStyle(text.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
            .tint(text)
    }
}

private struct SpecimenChromeModifier: ViewModifier {
    let background: Color?

    /// Kept structurally identical with and without a background, like
    /// `SpecimenInkModifier`, so the sidebar and inspector are not rebuilt.
    /// The content fills the column, so the background covers all of it even
    /// when the content is smaller, such as the inspector's empty state;
    /// otherwise the column's translucent material shows around it.
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(background == nil ? .automatic : .hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { (shade ?? .clear).ignoresSafeArea() }
    }

    private var shade: Color? {
        background.map { background in
            background.mix(with: background.specimenColorScheme == .dark ? .white : .black, by: 0.05, in: .device)
        }
    }
}

private struct SpecimenColorSchemeModifier: ViewModifier {
    let background: Color?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.environment(\.colorScheme, background?.specimenColorScheme ?? colorScheme)
    }
}

extension Color {
    /// The appearance whose labels read on this color as a background:
    /// light on light colors, dark on dark ones (by relative luminance).
    var specimenColorScheme: ColorScheme {
        relativeLuminance > 0.18 ? .light : .dark
    }

    /// WCAG relative luminance in sRGB; 0 for black, 1 for white.
    var relativeLuminance: Double {
        guard let srgb = NSColor(self).usingColorSpace(.sRGB) else { return 0 }
        func linear(_ c: CGFloat) -> Double {
            Double(c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4))
        }
        return 0.2126 * linear(srgb.redComponent)
            + 0.7152 * linear(srgb.greenComponent)
            + 0.0722 * linear(srgb.blueComponent)
    }

    /// The tint of the activation indicators on a specimen canvas: the
    /// complement of the background's hue, at a lightness taken from the
    /// text color so it reads like the text does. Gray, white, or black
    /// backgrounds have no hue to complement and keep system green.
    static func activationTint(background: Color?, text: Color?) -> Color {
        guard let background, let bg = NSColor(background).usingColorSpace(.sRGB) else { return .green }
        let r = bg.redComponent, g = bg.greenComponent, b = bg.blueComponent
        let high = max(r, g, b), low = min(r, g, b)
        let lightness = (high + low) / 2
        let chroma = high - low
        let saturation = chroma == 0 ? 0 : chroma / (1 - abs(2 * lightness - 1))
        guard saturation >= 0.1 else { return .green }

        var hue: CGFloat
        if high == r { hue = ((g - b) / chroma).truncatingRemainder(dividingBy: 6) }
        else if high == g { hue = (b - r) / chroma + 2 }
        else { hue = (r - g) / chroma + 4 }
        hue = (hue / 6 + 0.5).truncatingRemainder(dividingBy: 1)
        if hue < 0 { hue += 1 }

        // Pull the text's lightness toward the middle: as light as the text,
        // the tint would wash out to a near-white.
        let textLightness: CGFloat
        if let text, let ink = NSColor(text).usingColorSpace(.sRGB) {
            let inkHigh = max(ink.redComponent, ink.greenComponent, ink.blueComponent)
            let inkLow = min(ink.redComponent, ink.greenComponent, ink.blueComponent)
            textLightness = (inkHigh + inkLow) / 2
        } else {
            textLightness = background.specimenColorScheme == .dark ? 0.95 : 0.1
        }
        let targetLightness = 0.5 + (textLightness - 0.5) * 0.65
        // Strong complements side by side shimmer at their edge.
        let targetSaturation: CGFloat = 0.45
        return Color(hue: hue, saturation: targetSaturation, lightness: targetLightness)
    }

    /// An sRGB color from HSL components, each in 0...1.
    init(hue: CGFloat, saturation: CGFloat, lightness: CGFloat) {
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let sector = hue * 6
        let x = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (CGFloat, CGFloat, CGFloat)
        switch sector {
        case ..<1: (r, g, b) = (chroma, x, 0)
        case ..<2: (r, g, b) = (x, chroma, 0)
        case ..<3: (r, g, b) = (0, chroma, x)
        case ..<4: (r, g, b) = (0, x, chroma)
        case ..<5: (r, g, b) = (x, 0, chroma)
        default: (r, g, b) = (chroma, 0, x)
        }
        let m = lightness - chroma / 2
        self.init(.sRGB, red: Double(r + m), green: Double(g + m), blue: Double(b + m))
    }

    /// The color as an sRGB hex string, or `nil` when it cannot be converted.
    var specimenHexString: String? {
        guard let srgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let components = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent]
        let digits = components.map { component in
            String(format: "%02X", min(max(Int((component * 255).rounded()), 0), 255))
        }
        return "#" + digits.joined()
    }

    init?(specimenHex hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
