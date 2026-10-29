import Combine
import Foundation
import Sparkle

/// One updater for the lifetime of the app, shared by all library windows.
@MainActor
final class AppUpdater: ObservableObject {
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyChecksForUpdates = false
    @Published var receivesBetaUpdates: Bool {
        didSet {
            UserDefaults.standard.set(receivesBetaUpdates, forKey: "receivesBetaUpdates")
            controller.updater.resetUpdateCycle()
        }
    }
    private let feedDelegate: UpdateFeedDelegate
    private let controller: SPUStandardUpdaterController

    init() {
        let defaults = UserDefaults.standard
        let receivesBeta = defaults.object(forKey: "receivesBetaUpdates") as? Bool ?? true
        receivesBetaUpdates = receivesBeta
        feedDelegate = UpdateFeedDelegate()
        controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: feedDelegate,
            userDriverDelegate: nil
        )

        // Local builds remain usable before a distribution feed and key exist.
        guard let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let url = URL(string: feed), url.scheme == "https", url.host != nil,
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return }

        controller.updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .assign(to: &$automaticallyChecksForUpdates)
        controller.startUpdater()
    }

    var lastUpdateCheckDate: Date? { controller.updater.lastUpdateCheckDate }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }

    func checkForUpdates() {
        guard canCheckForUpdates else { return }
        controller.checkForUpdates(nil)
    }
}

private final class UpdateFeedDelegate: NSObject, SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? {
        let receivesBeta = UserDefaults.standard.object(forKey: "receivesBetaUpdates") as? Bool ?? true
        return receivesBeta ? nil : "https://github.com/pmgwork/typecase/releases/download/stable/appcast.xml"
    }
}
