import SwiftUI

/// One unsubscribe from a thread's menu, shared by the inbox row and the reader:
/// finds the newsletter in the thread, runs the engine, then says how it ended,
/// with Delete beside OK.
@MainActor final class UnsubscribeFlow: ObservableObject {
    @Published var running = false
    @Published var note: String?
    @Published var steps: [String] = []
    @Published var link: BrowserLink?
    /// The thread the note is about: what Delete deletes.
    private(set) var convo: Conversation?

    /// The newest mail from someone else that carries an unsubscribe footer (same
    /// words as the engine's scan): the engine reads the sender's route from it.
    static func newsletter(in messages: [Message]) -> Message? {
        messages.last { m in
            m.isInbound && !m.isDraft && ((m.bodyHTML ?? "") + (m.bodyPlain ?? ""))
                .range(of: "unsubscribe|uitschrijven|afmelden|opt[- ]out|abmelden|sabonner",
                       options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// `message` when the caller has the thread loaded (the reader); the row menu
    /// leaves it out and the thread is read from the store.
    func start(_ convo: Conversation, message: Message? = nil, engine: EngineModel, openURL: OpenURLAction) {
        guard !running else { return }
        running = true
        self.convo = convo
        Task {
            var message = message
            if message == nil {
                let all = await engine.store.read { $0.messages(conversationKey: convo.id) }
                message = Self.newsletter(in: all)
            }
            guard let message else {
                running = false
                steps = []
                note = "No unsubscribe link in this email"
                return
            }
            let out = await engine.unsubscribe(accountKey: convo.accountKey, messageKey: message.id)
            running = false
            steps = out.steps
            if out.status == "done" {
                note = "Unsubscribed"
            } else if let raw = out.link, let url = URL(string: raw) {
                // A web page opens in the in-app browser; a mailto: goes to Mail.
                if url.scheme?.hasPrefix("http") == true { link = BrowserLink(url: url) } else { openURL(url) }
            } else {
                note = out.detail
            }
        }
    }
}

extension View {
    /// The flow's result alert (OK, Delete) and the sender's page for the by-hand case.
    func unsubscribeFlow(_ flow: UnsubscribeFlow, onDelete: @escaping (Conversation) -> Void) -> some View {
        modifier(UnsubscribeFlowPresenter(flow: flow, onDelete: onDelete))
    }
}

private struct UnsubscribeFlowPresenter: ViewModifier {
    @ObservedObject var flow: UnsubscribeFlow
    let onDelete: (Conversation) -> Void

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $flow.link) { InAppBrowser(url: $0.url) }
            .alert(flow.note ?? "", isPresented: .init(
                get: { flow.note != nil },
                set: { if !$0 { flow.note = nil } }
            )) {
                Button("Delete", role: .destructive) { if let convo = flow.convo { onDelete(convo) } }
                Button("OK", role: .cancel) {}
            } message: {
                Text(flow.steps.joined(separator: "\n"))
            }
    }
}
