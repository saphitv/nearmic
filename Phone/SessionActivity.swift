import ActivityKit
import UIKit

extension MicSession.ContentState {
    init?(status: Status) {
        guard status.connected else { return nil }
        let connected = status.macs.filter { $0.status?.needsMicrophone == true }.count
        let live = status.macs.filter { $0.status == .live }.count
        guard connected > 0 else { return nil }
        guard status.available else {
            self.init(mode: .interrupted, count: connected)
            return
        }
        self.init(mode: status.muted ? .muted : live > 0 ? .live : .paused,
                  count: status.muted || live == 0 ? connected : live)
    }
}

@MainActor
final class SessionActivity {
    static let shared = SessionActivity()
    private typealias Session = Activity<MicSession>
    private var activity: Session?
    private weak var sender: Sender?
    private var last: MicSession.ContentState?
    private var pending: Task<Void, Never>?
    private var cleaned = false
    private var suppressed = false

    private func end(_ old: Session) {
        let previous = pending
        pending = Task {
            await previous?.value
            let final = MicSession.ContentState(mode: .ended, count: 0)
            await old.end(ActivityContent(state: final, staleDate: nil), dismissalPolicy: .immediate)
        }
    }

    func refresh(_ status: Status, sender: Sender) {
        self.sender = sender
        if !cleaned {
            cleaned = true
            // Remove any stale card left behind by an interrupted process.
            for old in Session.activities { end(old) }
        }
        let allowed = UserDefaults.standard.object(forKey: "showSession") as? Bool != false
        guard allowed, ActivityAuthorizationInfo().areActivitiesEnabled,
              let value = MicSession.ContentState(status: status) else {
            if let activity { end(activity) }
            activity = nil
            last = nil
            suppressed = false
            return
        }
        if let activity {
            // Respect a swipe to dismiss and the system's maximum lifetime.
            guard activity.activityState == .active || activity.activityState == .stale else {
                suppressed = true
                self.activity = nil
                return
            }
            guard value != last else { return }
            last = value
            let previous = pending
            pending = Task {
                await previous?.value
                await activity.update(ActivityContent(state: value, staleDate: nil))
            }
        } else if !suppressed && status.available && UIApplication.shared.applicationState == .active {
            do {
                activity = try Session.request(attributes: MicSession(sessionID: UUID().uuidString),
                    content: ActivityContent(state: value, staleDate: nil), pushType: nil)
                last = value
            } catch {
                // A denied or unavailable Live Activity must never interrupt capture.
                last = nil
            }
        }
    }

    func apply(mute: Bool, session: String) async {
        guard let activity, activity.attributes.sessionID == session, activity.activityState == .active,
              let sender else { return }
        await withCheckedContinuation { continuation in
            let action = DispatchWorkItem {
                sender.setMuted(mute)
                // Wait until the sender's status notification reaches the main queue.
                DispatchQueue.main.async { continuation.resume() }
            }
            Transport.queue.async(execute: action)
        }
        await pending?.value
    }
}
