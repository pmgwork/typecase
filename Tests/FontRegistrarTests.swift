import Foundation
import CoreText

private actor BatchSpy {
    struct Call: Sendable { let urls: [URL]; let enabled: Bool; let scope: CTFontManagerScope }
    var calls: [Call] = []
    func record(_ urls: [URL], enabled: Bool, scope: CTFontManagerScope = .user) {
        calls.append(Call(urls: urls, enabled: enabled, scope: scope))
    }
}

@main
struct FontRegistrarTests {
    nonisolated static func action(_ index: Int, enabled: Bool = true, refresh: Bool = false,
                       scope: CTFontManagerScope = .user) -> FontRegistrationAction {
        FontRegistrationAction(url: URL(fileURLWithPath: "/tmp/typecase-batch-test-\(index).otf"),
                               names: ["test-\(index)"], enabled: enabled, skipIfAlreadyScoped: !refresh,
                               scope: scope)
    }

    static func main() async {
        // A large selection must become one Core Text batch, with stable results
        // and file-specific failures rather than failing unrelated files.
        let actions = (0..<62).map { action($0) }
        let spy = BatchSpy()
        let backend = FontRegistrationBackend(scope: { _ in .none }, update: { urls, enabled, _ in
            await spy.record(urls, enabled: enabled)
            return [FontRegistrationFailure(urls: [actions[12].url], message: "rejected file")]
        })
        let results = await FontRegistrar(backend: backend).synchronize(actions)
        let calls = await spy.calls
        precondition(calls.count == 1 && calls[0].enabled && calls[0].urls.count == 62)
        precondition(results.map(\.url) == actions.map(\.url))
        precondition(results.filter(\.succeeded).count == 61)
        precondition(results[12].errorDescription == "rejected file")

        // Skip unchanged registrations and inactive files; unregister changed
        // active files together before registering their replacements together.
        let spy2 = BatchSpy()
        let backend2 = FontRegistrationBackend(scope: { url in
            url == action(0).url ? .none : .user
        }, update: { urls, enabled, _ in
            await spy2.record(urls, enabled: enabled)
            return []
        })
        let mixed = [action(0, enabled: false), action(1), action(2, refresh: true),
                     action(3, enabled: false), action(4, refresh: true)]
        let refreshed = await FontRegistrar(backend: backend2).synchronize(mixed)
        let refreshCalls = await spy2.calls
        precondition(refreshed.allSatisfy(\.succeeded))
        precondition(refreshCalls.count == 2)
        precondition(!refreshCalls[0].enabled && refreshCalls[0].urls == [mixed[2].url, mixed[3].url, mixed[4].url])
        precondition(refreshCalls[1].enabled && refreshCalls[1].urls == [mixed[2].url, mixed[4].url])

        // An unregistration error must not be concealed by re-registering a
        // replacement. Errors with no attributed URL conservatively fail all.
        let spy3 = BatchSpy()
        let backend3 = FontRegistrationBackend(scope: { _ in .user }, update: { urls, enabled, _ in
            await spy3.record(urls, enabled: enabled)
            return [FontRegistrationFailure(urls: [], message: "batch failed")]
        })
        let failed = await FontRegistrar(backend: backend3).synchronize([action(1, refresh: true), action(2, refresh: true)])
        let failedCalls = await spy3.calls
        precondition(failed.allSatisfy { !$0.succeeded && $0.errorDescription == "batch failed" })
        precondition(failedCalls.count == 1 && !failedCalls[0].enabled)

        // A temporary activation registers for the session; making it lasting
        // moves it to the user scope, and removal uses the scope it is in.
        let spy4 = BatchSpy()
        let backend4 = FontRegistrationBackend(scope: { url in
            url == action(1).url ? .session : .none
        }, update: { urls, enabled, scope in
            await spy4.record(urls, enabled: enabled, scope: scope)
            return []
        })
        let scoped = await FontRegistrar(backend: backend4).synchronize([
            action(0, scope: .session), action(1, scope: .user),
        ])
        let scopedCalls = await spy4.calls
        precondition(scoped.allSatisfy(\.succeeded))
        precondition(scopedCalls.count == 3)
        precondition(!scopedCalls[0].enabled && scopedCalls[0].scope == .session && scopedCalls[0].urls == [action(1).url])
        precondition(scopedCalls[1].enabled && scopedCalls[1].scope == .user && scopedCalls[1].urls == [action(1).url])
        precondition(scopedCalls[2].enabled && scopedCalls[2].scope == .session && scopedCalls[2].urls == [action(0).url])

        let spy5 = BatchSpy()
        let backend5 = FontRegistrationBackend(scope: { url in
            url == action(1).url ? .session : .user
        }, update: { urls, enabled, scope in
            await spy5.record(urls, enabled: enabled, scope: scope)
            return []
        })
        let registrar5 = FontRegistrar(backend: backend5)
        _ = await registrar5.synchronize([action(0, enabled: false), action(1, enabled: false)])
        _ = await registrar5.synchronize([action(1, scope: .session)])
        let cleaned = await registrar5.removeSessionRegistrations([action(0).url, action(1).url])
        let removalCalls = await spy5.calls
        precondition(removalCalls.count == 3)
        precondition(!removalCalls[0].enabled && removalCalls[0].scope == .user && removalCalls[0].urls == [action(0).url])
        precondition(!removalCalls[1].enabled && removalCalls[1].scope == .session && removalCalls[1].urls == [action(1).url])
        // The session font was already registered there, so the second call
        // did nothing; the cleanup leaves the user registration alone.
        precondition(!removalCalls[2].enabled && removalCalls[2].scope == .session && removalCalls[2].urls == [action(1).url])
        precondition(cleaned.count == 1 && cleaned[0].succeeded)

        // Exercise real Core Text completion/error callbacks only with paths
        // that do not exist. No installed font or user registration is changed.
        let missing = (0..<3).map { i in
            FontRegistrationAction(url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString)/missing-\(i).otf"),
                                   names: ["missing-\(i)"], enabled: true, skipIfAlreadyScoped: true)
        }
        let rejected = await FontRegistrar().synchronize(missing)
        precondition(rejected.count == 3 && rejected.allSatisfy { !$0.succeeded && $0.errorDescription != nil })
        print("PASS: batch submission, partial failure, skip, refresh ordering, unattributed failure, session scope, Core Text error callbacks")
    }
}
