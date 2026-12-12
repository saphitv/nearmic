import ActivityKit
import AppIntents
import Foundation

struct MicSession: ActivityAttributes {
    let sessionID: String

    struct ContentState: Codable, Hashable {
        enum Mode: String, Codable { case live, muted, paused, interrupted, ended }
        let mode: Mode
        let count: Int
        var symbol: String { mode == .live ? "mic.fill" : "mic.slash.fill" }
        var countLabel: String { count == 1 ? "1 Mac" : "\(count) Macs" }
        var summary: String {
            switch mode {
            case .live: return "Live · " + countLabel
            case .muted: return "Muted · " + countLabel
            case .paused: return "Paused · " + countLabel
            case .interrupted: return "Mic unavailable"
            case .ended: return "Disconnected"
            }
        }
    }
}

// A stale action must never toggle a different session or invert a newer mute.
struct SetNearMicMute: LiveActivityIntent {
    static let title: LocalizedStringResource = "Set NearMic mute"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Session") var session: String
    @Parameter(title: "Mute") var mute: Bool

    init() {}
    init(session: String, mute: Bool) {
        self.session = session
        self.mute = mute
    }

    func perform() async throws -> some IntentResult {
        #if !NEARMIC_WIDGET
        await SessionActivity.shared.apply(mute: mute, session: session)
        #endif
        return .result()
    }
}
