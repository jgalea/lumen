import Foundation

/// When to ask for an App Store rating: after real use, never on the first launch and never during a recording.
/// Real use is a few launches that each kept a capture card's picture live for a few minutes. It asks once per version.
@MainActor
final class ReviewPrompt {
    static let shared = ReviewPrompt()
    static let launchesNeeded = 3
    static let liveTime: Duration = .seconds(180)

    private let defaults: UserDefaults
    private let version: String
    private var countedThisLaunch = false

    init(defaults: UserDefaults = .standard,
         version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") {
        self.defaults = defaults
        self.version = version
    }

    private var liveLaunches: Int { defaults.integer(forKey: "ReviewLiveLaunches") }

    /// The card's picture has been live for `liveTime`. Counts once per launch.
    func noteLiveUse() {
        guard !countedThisLaunch else { return }
        countedThisLaunch = true
        defaults.set(liveLaunches + 1, forKey: "ReviewLiveLaunches")
    }

    /// Whether to ask now. A yes uses up this version's ask and starts the count again.
    func shouldAsk(isRecording: Bool) -> Bool {
        guard !isRecording, liveLaunches >= Self.launchesNeeded,
              defaults.string(forKey: "ReviewAskedVersion") != version else { return false }
        defaults.set(version, forKey: "ReviewAskedVersion")
        defaults.set(0, forKey: "ReviewLiveLaunches")
        return true
    }
}
