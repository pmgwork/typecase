import AppKit
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Font families dragged from the library. Declared in Info.plist; only
    /// TypeCase reads it, so other apps fall back to the rows' plain-text names.
    nonisolated static let typeCaseFontFamily = UTType(exportedAs: "pmgwork.typecase.font-family")
}

/// The part of a font drag that the sidebar's Favorites, Quick Collection and
/// tag rows accept. The native list creates one provider per selected row;
/// style rows carry their parent family, and destinations deduplicate them.
nonisolated struct FontFamilyDrag: Codable, Hashable, Sendable, Transferable {
    let familyIDs: [FontFamily.ID]
    /// Exact dragged rows let comparison preserve a selected style; sidebar
    /// destinations still use the family IDs for membership.
    var selectionIDs: [String]? = nil

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .typeCaseFontFamily)
    }
}

/// Reads every selected row before changing the catalog. Providers can finish
/// out of order; keeping their order also keeps add-feedback deterministic.
@MainActor
enum FontFamilyDrop {
    static func load(_ providers: [NSItemProvider]) async -> [FontFamilyDrag] {
        await withTaskGroup(of: (Int, FontFamilyDrag?).self) { group in
            for (index, provider) in providers.enumerated()
                where provider.hasItemConformingToTypeIdentifier(UTType.typeCaseFontFamily.identifier) {
                group.addTask {
                    let value: FontFamilyDrag? = await withCheckedContinuation { continuation in
                        _ = provider.loadTransferable(type: FontFamilyDrag.self) { result in
                            continuation.resume(returning: try? result.get())
                        }
                    }
                    return (index, value)
                }
            }
            var loaded: [(Int, FontFamilyDrag)] = []
            for await (index, value) in group {
                if let value { loaded.append((index, value)) }
            }
            return loaded.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}

/// Explicitly proposes a copy: dropping on a collection adds membership and
/// must never move a row out of the source list.
struct FontFamilyDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    /// Runs the moment the drop lands, before the dropped rows are read.
    var dropped: (@MainActor () -> Void)?
    let perform: @MainActor @Sendable ([FontFamilyDrag]) -> Bool

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.typeCaseFontFamily])
    }

    func dropEntered(info: DropInfo) { isTargeted = validateDrop(info: info) }
    func dropExited(info: DropInfo) { isTargeted = false }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .copy : .cancel)
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        let providers = info.itemProviders(for: [.typeCaseFontFamily])
        guard !providers.isEmpty else { return false }
        dropped?()
        Task { @MainActor in
            let drops = await FontFamilyDrop.load(providers)
            if !drops.isEmpty { _ = perform(drops) }
        }
        return true
    }
}
