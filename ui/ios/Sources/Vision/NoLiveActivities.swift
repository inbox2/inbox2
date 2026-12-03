#if !canImport(ActivityKit)
import Foundation

// Apple Vision Pro has no ActivityKit: no lock screen, no Dynamic Island. The command
// panel (VisionPanel.swift) is where incoming mail is handled there. These keep the
// callers platform-blind.

@MainActor
final class MailActivityManager {
    static let shared = MailActivityManager()
    func note(_ message: String) {}
    func startObserving() {}
    func refresh(excluding: String? = nil) async {}
    func perform(verb: String, conversationKey: String, accountKey: String, orgId: String) async {
        guard !conversationKey.isEmpty else { return }
        await NotificationManager.shared.perform(.init(verb: verb, conversationKey: conversationKey,
                                                       accountKey: accountKey.isEmpty ? nil : accountKey,
                                                       orgId: orgId.isEmpty ? nil : orgId))
    }
}

@MainActor
final class LoreActivityManager {
    static let shared = LoreActivityManager()
    var isEnabled: Bool { get { false } set {} }
    func sync(_ today: LoreToday) {}
}
#endif
