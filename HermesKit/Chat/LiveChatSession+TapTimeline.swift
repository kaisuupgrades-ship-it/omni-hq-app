// [tap-ready] A chat's own steps on a tapped alert's timeline (TapTimeline): drawn from the phone, rows read, settled.
// Logged only when this chat is the one the tap named.

import Foundation

extension LiveChatSession {
    func noteTapStep(_ step: String, _ detail: String = "") {
        guard let id = storedSessionId ?? resolvedStoredId else { return }
        TapTimeline.shared.mark(step, chat: id, detail: detail)
    }
}
