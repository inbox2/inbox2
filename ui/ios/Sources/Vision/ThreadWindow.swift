#if os(visionOS)
import SwiftUI

/// A thread in a window of its own on Apple Vision Pro. The window's identity: opening
/// the same thread again brings its window forward instead of stacking a second one.
struct ThreadRef: Codable, Hashable {
    let key: String
    /// MX org; nil for channel mail.
    let orgId: String?
    /// Channel account; empty for MX mail.
    let accountKey: String
}

enum ThreadWindows {
    /// Threads whose window should open straight into a reply (a card's Reply). Read
    /// once by the window as it loads.
    @MainActor static var replyNext: Set<String> = []
}

struct ThreadWindow: View {
    let ref: ThreadRef
    @Environment(\.theme) private var theme
    @Environment(\.dismissWindow) private var dismissWindow
    @EnvironmentObject private var engine: EngineModel
    @EnvironmentObject private var cloud: CloudSession
    @State private var convo: Conversation?
    @State private var missing = false
    @State private var reply = false

    var body: some View {
        NavigationStack {
            Group {
                if let convo {
                    MessageView(convo: convo, embedded: true, onClose: { dismissWindow(id: "thread", value: ref) }, startReply: reply)
                } else if missing {
                    EmptyState(systemImage: "tray", title: "This thread is gone",
                               message: "It was deleted or moved somewhere this device does not hold.")
                } else {
                    ProgressView()
                }
            }
        }
        .background(theme.palette.ground)
        .task(id: ref) {
            reply = ThreadWindows.replyNext.remove(ref.key) != nil
            convo = await resolve()
            missing = convo == nil
        }
    }

    private func resolve() async -> Conversation? {
        guard let org = ref.orgId else {
            return await engine.store.read { $0.conversation(key: ref.key) }
        }
        guard let d = await MxMirror.shared.conversationDetail(orgId: org, id: ref.key) else { return nil }
        let row = CloudConversation(id: d.id, subject: d.subject, status: d.status, snippet: d.snippet, read: d.read,
                                    fromAddress: d.fromAddress, toAddress: d.toAddress, createdAt: d.createdAt,
                                    updatedAt: d.updatedAt, messageCount: d.messages.count, aiSummaryShort: nil,
                                    triageLabel: nil, triagePriority: nil, nextActionDueOn: nil, loreDone: nil)
        return Conversation(cloud: row, orgId: org)
    }
}

/// Opens the command panel next to the main window when the app starts, once.
struct OpensCommandPanel: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var multiple
    @ObservedObject private var meetings = MeetingReminders.shared

    private func openPanel() {
        if multiple { VisionWindows.openIfClosed("panel", openWindow) }
    }

    func body(content: Content) -> some View {
        content
            .task { openPanel() }
            // Meeting reminders for both calendars, while the app runs; a new card
            // brings the panel back.
            .task { await MeetingReminders.shared.run(engine: EngineModel.shared) }
            .onChange(of: meetings.raised) { _, _ in openPanel() }
            // A zone starting brings the panel back: its focus card is the reminder.
            .task {
                var shown: String?
                while !Task.isCancelled {
                    let id = ZoneStore.shared.cardZone(at: .now)?.id
                    if let id, id != shown { openPanel() }
                    shown = id
                    try? await Task.sleep(for: .seconds(15))
                }
            }
            // Above the top right corner: the Touch Strip has the bottom edge.
            .ornament(attachmentAnchor: .scene(.topTrailing), contentAlignment: .bottomTrailing) {
                Button { openWindow(id: "panel") } label: {
                    Image(systemName: "rectangle.stack.badge.person.crop")
                }
                .buttonBorderShape(.circle)
                .help("Incoming")
                .accessibilityLabel("Incoming")
                .glassBackgroundEffect(in: Circle())
                .padding(.bottom, Space.s4)
            }
    }
}
#endif

#if os(visionOS)
/// ThemedRoot's theme resolution without its splash and root tabs.
struct VisionThemed<Content: View>: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var systemScheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        let theme = themeManager.theme(systemScheme: systemScheme)
        content()
            .environment(\.theme, theme)
            .tint(theme.palette.windowTint)
            .preferredColorScheme(themeManager.preferredColorScheme)
    }
}
#endif
