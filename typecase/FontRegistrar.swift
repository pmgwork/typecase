import CoreText
import Foundation

nonisolated struct FontRegistrationAction: Sendable {
    let url: URL
    let names: Set<String>
    /// `true` activates the font for the user; `false` removes that registration.
    /// Deactivated fonts stay unregistered: previews read the font file directly,
    /// so no process-scope registration is needed.
    let enabled: Bool
    /// When `true`, the Core Text call is skipped if the font is already in the
    /// desired state. Scans use `false` so a replaced font file is re-registered.
    let skipIfAlreadyScoped: Bool
    /// Where an enabled font is registered: `.user` keeps it across logins,
    /// `.session` only until the user logs out (a temporary activation, which
    /// TypeCase also undoes when it quits). Removal always uses the scope the
    /// font is registered in.
    var scope: CTFontManagerScope = .user
}

nonisolated extension CTFontManagerScope {
    /// Whether the scope holds a registration TypeCase manages: per user or
    /// per login session.
    var isRegistered: Bool { self == .user || self == .session }
}

nonisolated struct FontRegistrationOutcome: Sendable {
    let url: URL
    let names: Set<String>
    let succeeded: Bool
    let errorDescription: String?
    /// The state after the request, including any attempt to restore a previous registration.
    let scope: CTFontManagerScope
}

/// A batch error can name multiple files. Unattributed errors fail the whole
/// batch conservatively rather than reporting an unknown result as success.
nonisolated struct FontRegistrationFailure: Sendable {
    let urls: Set<URL>
    let message: String
}

nonisolated struct FontRegistrationBackend: Sendable {
    var scope: @Sendable (URL) -> CTFontManagerScope
    var update: @Sendable ([URL], Bool, CTFontManagerScope) async -> [FontRegistrationFailure]
    var unregisterSessionAtQuit: (@Sendable (URL) -> Bool)?

    static let coreText = Self(
        scope: { CTFontManagerGetScopeForURL($0 as CFURL) },
        update: { urls, enabled, scope in
            await withCheckedContinuation { continuation in
                let result = FontRegistrationBatchResult()
                let handler: (CFArray, Bool) -> Bool = { errors, done in
                    let failures = (errors as? [CFError] ?? []).map { error in
                        let info = CFErrorCopyUserInfo(error) as NSDictionary
                        let urls = info[kCTFontManagerErrorFontURLsKey] as? [URL] ?? []
                        return FontRegistrationFailure(
                            urls: Set(urls.map(\.standardizedFileURL)),
                            message: CFErrorCopyDescription(error) as String
                        )
                    }
                    if let final = result.append(failures, done: done) {
                        continuation.resume(returning: final)
                    }
                    return true
                }
                if enabled {
                    CTFontManagerRegisterFontURLs(urls as CFArray, scope, true, handler)
                } else {
                    CTFontManagerUnregisterFontURLs(urls as CFArray, scope, handler)
                }
            }
        },
        unregisterSessionAtQuit: { CTFontManagerUnregisterFontsForURL($0 as CFURL, .session, nil) }
    )
}

/// Core Text may report errors over several callbacks, possibly on another
/// queue. Resume only at completion, retaining errors from earlier callbacks.
nonisolated private final class FontRegistrationBatchResult: @unchecked Sendable {
    private let lock = NSLock()
    private var failures: [FontRegistrationFailure] = []
    private var completed = false

    func append(_ errors: [FontRegistrationFailure], done: Bool) -> [FontRegistrationFailure]? {
        lock.withLock {
            guard !completed else { return nil }
            failures.append(contentsOf: errors)
            guard done else { return nil }
            completed = true
            return failures
        }
    }
}

/// Registration is serialized by the catalog's work queue. Core Text receives
/// a batch instead of paying registration/notification costs for every file.
actor FontRegistrar {
    private let backend: FontRegistrationBackend

    init(backend: FontRegistrationBackend = .coreText) {
        self.backend = backend
    }

    nonisolated func scope(for url: URL) -> CTFontManagerScope { backend.scope(url) }

    nonisolated func removeSessionAtQuit(_ url: URL) -> Bool {
        guard backend.scope(url) == .session else { return true }
        return backend.unregisterSessionAtQuit?(url) == true
    }

    func synchronize(_ actions: [FontRegistrationAction]) async -> [FontRegistrationOutcome] {
        guard !actions.isEmpty else { return [] }
        var results: [Int: FontRegistrationOutcome] = [:]
        // Core Text removes a registration only from the scope it was made
        // in, so removals are grouped by the font's current scope.
        var unregister: [CTFontManagerScope: [Int]] = [:]
        var register: [CTFontManagerScope: [Int]] = [:]
        var replaced: [Int: CTFontManagerScope] = [:]
        for (index, action) in actions.enumerated() {
            let current = backend.scope(action.url)
            if action.enabled {
                if current == action.scope && action.skipIfAlreadyScoped {
                    results[index] = outcome(action, failures: [])
                } else {
                    // A refresh, or a move between a temporary and a lasting
                    // activation, removes the old registration first.
                    if current.isRegistered {
                        unregister[current, default: []].append(index)
                        replaced[index] = current
                    }
                    register[action.scope, default: []].append(index)
                }
            } else if current.isRegistered {
                unregister[current, default: []].append(index)
            } else {
                results[index] = outcome(action, failures: [])
            }
        }
        for (scope, indices) in unregister.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let failures = await backend.update(indices.map { actions[$0].url }, false, scope)
            for index in indices {
                let result = outcome(actions[index], failures: failures)
                // Failed refresh unregistration must not be reported as a
                // successful registration of the replacement file.
                if !result.succeeded { replaced.removeValue(forKey: index) }
                if !actions[index].enabled || !result.succeeded { results[index] = result }
            }
        }
        for (scope, indices) in register.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let pending = indices.filter { results[$0] == nil }
            guard !pending.isEmpty else { continue }
            let failures = await backend.update(pending.map { actions[$0].url }, true, scope)
            for index in pending { results[index] = outcome(actions[index], failures: failures) }
        }
        // Only restore files that we actually removed. Keep the original error
        // even when the old scope can be restored successfully.
        var rollback: [CTFontManagerScope: [Int]] = [:]
        for index in actions.indices {
            guard let original = replaced[index], let result = results[index],
                  !result.succeeded, !result.scope.isRegistered else { continue }
            rollback[original, default: []].append(index)
        }
        for (scope, indices) in rollback {
            let failures = await backend.update(indices.map { actions[$0].url }, true, scope)
            for index in indices {
                guard let original = results[index] else { continue }
                let restored = outcome(actions[index], failures: failures)
                let detail = restored.errorDescription == original.errorDescription ? nil : restored.errorDescription
                results[index] = FontRegistrationOutcome(
                    url: original.url, names: original.names, succeeded: false,
                    errorDescription: [original.errorDescription, detail]
                        .compactMap { $0 }.joined(separator: "\n"),
                    scope: restored.succeeded ? scope : restored.scope
                )
            }
        }
        return actions.indices.compactMap { results[$0] }
    }

    /// Removes the session registrations of the given files, leaving files
    /// registered in any other scope alone. Used to undo temporary activations
    /// a previous launch could not undo.
    func removeSessionRegistrations(_ urls: [URL]) async -> [FontRegistrationOutcome] {
        let session = urls.filter { backend.scope($0) == .session }
        guard !session.isEmpty else { return [] }
        let failures = await backend.update(session, false, .session)
        return session.map {
            outcome(FontRegistrationAction(url: $0, names: [], enabled: false, skipIfAlreadyScoped: true),
                    failures: failures)
        }
    }

    private func outcome(_ action: FontRegistrationAction, failures: [FontRegistrationFailure]) -> FontRegistrationOutcome {
        let messages = failures.filter {
            $0.urls.isEmpty || $0.urls.contains(action.url.standardizedFileURL)
        }.map(\.message)
        return FontRegistrationOutcome(
            url: action.url, names: action.names,
            succeeded: messages.isEmpty,
            errorDescription: messages.isEmpty ? nil : messages.joined(separator: "\n"),
            scope: messages.isEmpty ? (action.enabled ? action.scope : .none) : backend.scope(action.url)
        )
    }
}
