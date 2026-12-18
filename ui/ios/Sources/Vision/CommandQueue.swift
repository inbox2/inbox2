#if os(visionOS)
import SwiftUI
import AudioToolbox

/// One incoming message on Apple Vision Pro's command panel (docs/Vision-Pro.md). Built
/// from the engine's `new-message` payload — channel mail, and MX mail since the engine
/// raises it for the mirror too (`set_mx_alerts`). Same fields the desktop card reads.
struct IncomingCard: Identifiable, Equatable {
    /// The conversation: one card per thread, a newer message replaces it.
    let id: String
    let messageKey: String
    /// Channel account; empty for MX mail.
    let accountKey: String
    /// MX org; nil for channel mail.
    let orgId: String?
    /// MX mail: the thread's domain, which is the channel the inbox shows it under.
    let domainId: String?
    /// Raw "Name <email>".
    let from: String
    var senderName: String { let a = MailAddress.parse(from); return a.name.isEmpty ? (a.email.isEmpty ? "New mail" : a.email) : a.name }
    var senderEmail: String { MailAddress.parse(from).email }
    let subject: String
    let snippet: String
    let receivedAt: Date
    let hasAttachment: Bool
    let otpCode: String?
    let otpLink: URL?
    let otpHost: String?
    /// MX invites arrive parsed; a channel invite is looked up after the card shows.
    var invite: ClientInvite?
    var inviteAttachmentId: String?
    var inviteStatus: String?

    var thread: ThreadRef { ThreadRef(key: id, orgId: orgId, accountKey: accountKey) }

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.messageKey == b.messageKey && a.inviteStatus == b.inviteStatus && a.invite == b.invite
    }

    init?(payloadJSON: String) {
        guard let o = try? JSONSerialization.jsonObject(with: Data(payloadJSON.utf8)) as? [String: Any],
              let key = o["key"] as? String, !key.isEmpty else { return nil }
        id = key
        messageKey = o["messageKey"] as? String ?? ""
        accountKey = o["accountKey"] as? String ?? ""
        orgId = (o["orgId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        domainId = (o["domainId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        from = o["from_address"] as? String ?? ""
        subject = (o["subject"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "(No subject)"
        snippet = o["snippet"] as? String ?? ""
        receivedAt = RelativeTime.parse(o["updated_at"] as? String ?? "") ?? Date()
        hasAttachment = o["hasAttachment"] as? Bool ?? false
        let otp = o["otp"] as? [String: Any]
        otpCode = otp?["code"] as? String
        otpLink = (otp?["link"] as? String).flatMap(URL.init(string:))
        otpHost = otp?["host"] as? String
        if let raw = o["invite"], let data = try? JSONSerialization.data(withJSONObject: raw) {
            invite = try? JSONDecoder().decode(ClientInvite.self, from: data)
            inviteStatus = invite?.answeredStatus
        }
    }
}

/// A card the user dealt with, kept briefly so the panel can undo it.
struct HandledCard: Identifiable {
    let card: IncomingCard
    let verb: String
    let at: Date
    var id: String { card.id + "|" + verb }
}

/// The panel's queue. Cards stay until handled — here, or anywhere else (read or filed
/// on another device drops it on the next data change). Desktop cards time out because
/// they float over your work; this panel is somewhere you look, so nothing times out.
@MainActor
final class CommandQueue: ObservableObject {
    static let shared = CommandQueue()

    @Published private(set) var cards: [IncomingCard] = []
    @Published private(set) var handled: [HandledCard] = []
    /// Expanded inline by a single tap.
    @Published var expanded: String?

    private static let soundKey = NotificationManager.soundKey
    private static let handledLimit = 12

    func ingest(payloadJSON: String) {
        guard let card = IncomingCard(payloadJSON: payloadJSON) else { return }
        withAnimation(.spring(duration: 0.35)) {
            cards.removeAll { $0.id == card.id }
            cards.insert(card, at: 0)
        }
        if UserDefaults.standard.object(forKey: Self.soundKey) as? Bool ?? true {
            AudioServicesPlaySystemSound(1007)   // the system "received mail" tone
        }
        if card.invite == nil, card.orgId == nil, card.hasAttachment {
            Task { await resolveChannelInvite(card) }
        }
    }

    // MARK: Actions

    /// Read / Archive / Delete: the same durable queue notification buttons use, so a
    /// tap made while offline still lands.
    func act(_ card: IncomingCard, verb: String) {
        file(card, verb: verb)
        Task {
            await NotificationManager.shared.perform(.init(verb: verb, conversationKey: card.id,
                                                           accountKey: card.orgId == nil ? card.accountKey : nil,
                                                           orgId: card.orgId))
        }
    }

    /// Sign-in code: copy it (grouping spaces and dashes removed), then delete the mail.
    func copyCode(_ card: IncomingCard) {
        guard let code = card.otpCode else { return }
        UIPasteboard.general.string = code.filter { !$0.isWhitespace && $0 != "-" }
        act(card, verb: ConversationAction.trash.verb)
    }

    /// Sign-in link: delete the mail only once the browser has the link.
    func openLink(_ card: IncomingCard, open: OpenURLAction) {
        guard let link = card.otpLink else { return }
        open(link) { [weak self] accepted in
            if accepted { self?.act(card, verb: ConversationAction.trash.verb) }
        }
    }

    func rsvp(_ card: IncomingCard, status: String) async {
        let ok: Bool
        if let org = card.orgId {
            ok = await CloudSession.shared.rsvp(orgId: org, messageId: card.messageKey, status: status)
        } else if let att = card.inviteAttachmentId {
            ok = await EngineModel.shared.respondToInvite(accountKey: card.accountKey, messageKey: card.messageKey,
                                                          attachmentId: att, response: status)
        } else {
            ok = false
        }
        guard ok else { return }
        if let i = cards.firstIndex(where: { $0.id == card.id }) { cards[i].inviteStatus = status }
        // Answered: the invite is handled; the mail itself is read.
        act(card, verb: ConversationAction.markRead.verb)
    }

    /// Put a handled card back and reverse its action.
    func undo(_ h: HandledCard) {
        handled.removeAll { $0.id == h.id }
        withAnimation(.spring(duration: 0.35)) { cards.insert(h.card, at: 0) }
        guard let inverse = Self.inverse(h.verb, mx: h.card.orgId != nil) else { return }
        Task {
            await NotificationManager.shared.perform(.init(verb: inverse, conversationKey: h.card.id,
                                                           accountKey: h.card.orgId == nil ? h.card.accountKey : nil,
                                                           orgId: h.card.orgId))
        }
    }

    func dismiss(_ card: IncomingCard) { file(card, verb: "dismiss") }

    func clearHandled() { handled.removeAll() }

    // MARK: Handled elsewhere

    /// Drop cards whose thread is read or out of the inbox now — handled in the main
    /// window, a thread window, or on another device. Called on every data change.
    func reconcile() async {
        guard !cards.isEmpty else { return }
        var gone: Set<String> = []
        for card in cards {
            if let org = card.orgId {
                // The list row, not the detail: a thread deleted in the main window
                // without being opened has no detail in the mirror.
                if await MxMirror.shared.conversationHandled(orgId: org, id: card.id) { gone.insert(card.id) }
            } else if let c = await EngineModel.shared.store.read({ $0.conversation(key: card.id) }),
                      !c.unread || Self.hidden.contains(c.status) {
                gone.insert(card.id)
            }
        }
        guard !gone.isEmpty else { return }
        withAnimation(.spring(duration: 0.35)) { cards.removeAll { gone.contains($0.id) } }
    }

    #if DEBUG
    /// `-inbox2.panelDemo YES` (simulator checks, screenshots): made-up cards, one of each kind.
    func fillDemo() {
        let now = ISO8601DateFormatter().string(from: Date())
        // The seeded accounts, when they have loaded, so the cards carry real channel pictures.
        let accts = EngineModel.shared.accounts.map(\.id)
        let a0 = accts.first ?? "acct_demo", a1 = accts.dropFirst().first ?? a0
        let rows: [[String: Any]] = [
            ["key": "demo_4", "accountKey": a0, "from_address": "Orchard Studio <hello@orchard.test>",
             "subject": "Revised quote for the spring campaign", "updated_at": now,
             "snippet": "Hi, attached is the revised quote. We moved the photo day to the 14th and dropped the second location."],
            ["key": "demo_3", "orgId": "org_demo", "from_address": "Mira Holt <mira@shipyard.test>",
             "subject": "Planning sync", "updated_at": now, "snippet": "Invitation from Mira Holt.",
             "invite": ["method": "REQUEST", "summary": "Planning sync", "start": now, "end": now]],
            ["key": "demo_2", "accountKey": a1, "from_address": "Ledgerline <no-reply@ledgerline.test>",
             "subject": "Your sign-in code", "updated_at": now, "otp": ["code": "482 910"]],
            ["key": "demo_1", "orgId": "org_demo", "from_address": "Tomas Reyes <tomas@shipyard.test>",
             "subject": "Re: Harbour lease, final draft", "updated_at": now,
             "snippet": "Looks good to me. One change on page 3: the notice period should be 60 days, not 30."],
        ]
        for r in rows.reversed() {
            if let d = try? JSONSerialization.data(withJSONObject: r) { ingest(payloadJSON: String(decoding: d, as: UTF8.self)) }
        }
    }
    #endif

    // MARK: Private

    private static let hidden: Set<String> = ["archived", "trash", "spam"]

    private func file(_ card: IncomingCard, verb: String) {
        withAnimation(.spring(duration: 0.35)) {
            cards.removeAll { $0.id == card.id }
            if expanded == card.id { expanded = nil }
        }
        if verb != "dismiss" {
            handled.insert(HandledCard(card: card, verb: verb, at: Date()), at: 0)
            if handled.count > Self.handledLimit { handled.removeLast(handled.count - Self.handledLimit) }
        }
    }

    /// MX verbs are the mirror's (`open` brings a thread back); channel verbs the engine's.
    static func inverse(_ verb: String, mx: Bool) -> String? {
        switch verb {
        case ConversationAction.archive.verb: return mx ? "open" : ConversationAction.unarchive.verb
        case ConversationAction.trash.verb: return mx ? "open" : ConversationAction.untrash.verb
        case ConversationAction.markRead.verb: return ConversationAction.markUnread.verb
        default: return nil
        }
    }

    /// A channel message's ICS attachment, parsed by the core — the desktop's
    /// `inviteForAlert`, without its time limit: the card is already up and gains its
    /// Accept/Decline row when this lands.
    private func resolveChannelInvite(_ card: IncomingCard) async {
        let engine = EngineModel.shared
        let msg = await engine.fetchMessage(accountKey: card.accountKey, messageKey: card.messageKey)
        guard let att = msg.attachments.first(where: { $0.mimeType == "text/calendar" || $0.filename.lowercased().hasSuffix(".ics") }),
              let inv = await engine.inviteFor(accountKey: card.accountKey, messageKey: card.messageKey, attachmentId: att.attachmentId),
              inv.isRequest,
              let i = cards.firstIndex(where: { $0.id == card.id && $0.messageKey == card.messageKey }) else { return }
        cards[i].invite = inv
        cards[i].inviteAttachmentId = att.attachmentId
        cards[i].inviteStatus = inv.answeredStatus
    }
}
#endif
