#if os(visionOS)
import SwiftUI

/// Apple Vision Pro's command panel (docs/Vision-Pro.md): the desktop notification
/// popup, as a panel you place in the room and leave there. Mail lands on top as it
/// arrives and stays until it is handled. Tap a card to read more of it, double-tap
/// it to open the thread in a window of its own.
struct CommandPanel: View {
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var engine: EngineModel
    @EnvironmentObject private var cloud: CloudSession
    @ObservedObject private var queue = CommandQueue.shared
    @State private var showHandled = false

    var body: some View {
        VStack(spacing: Space.s3) {
            header
            ScrollView {
                LazyVStack(spacing: Space.s3) {
                    if queue.cards.isEmpty { empty }
                    ForEach(queue.cards) { card in
                        IncomingCardView(card: card)
                            .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                                    removal: .scale(scale: 0.9).combined(with: .opacity)))
                    }
                }
                .padding(.horizontal, Space.s4)
                .padding(.bottom, Space.s4)
            }
            .scrollIndicators(.hidden)
            if !queue.handled.isEmpty { handledTrail }
        }
        .padding(.top, Space.s4)
        .frame(minWidth: 380, idealWidth: 440, maxWidth: 560)
        // Handled elsewhere (main window, a thread window, another device): drop it.
        .onChange(of: engine.dataVersion) { _, _ in Task { await queue.reconcile() } }
        .onChange(of: cloud.revision) { _, _ in Task { await queue.reconcile() } }
        #if DEBUG
        .task { if UserDefaults.standard.bool(forKey: "inbox2.panelDemo"), queue.cards.isEmpty { queue.fillDemo() } }
        #endif
    }

    private var header: some View {
        HStack(spacing: Space.s3) {
            Text("Incoming")
                .font(AppFont.title3)
            if !queue.cards.isEmpty {
                Text("\(queue.cards.count)")
                    .font(AppFont.sm(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, Space.s2)
                    .padding(.vertical, 2)
                    .background(.thinMaterial, in: Capsule())
            }
            Spacer()
            Button { openWindow(id: "main") } label: {
                Label("Inbox", systemImage: "tray.full")
            }
            .buttonStyle(.borderless)
            .help("Open the inbox window")
        }
        .padding(.horizontal, Space.s5)
        .padding(.vertical, Space.s3)
        .glassBackgroundEffect(in: Capsule())
        .padding(.horizontal, Space.s4)
    }

    private var empty: some View {
        VStack(spacing: Space.s2) {
            Image(systemName: "tray")
                .font(AppFont.glyph(34, .light))
                .foregroundStyle(.secondary)
            Text("Nothing waiting")
                .font(AppFont.body(.semibold))
            Text("New mail shows here as it arrives. Double-tap a card to open it in a window.")
                .font(AppFont.sm)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(Space.s8)
        .frame(maxWidth: .infinity)
        .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    /// What was just handled, newest first, each with an undo.
    private var handledTrail: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack {
                Button {
                    withAnimation(.spring(duration: 0.3)) { showHandled.toggle() }
                } label: {
                    Label("Handled \(queue.handled.count)", systemImage: showHandled ? "chevron.down" : "chevron.up")
                        .font(AppFont.sm(.semibold))
                }
                .buttonStyle(.borderless)
                Spacer()
                if showHandled {
                    Button("Clear") { queue.clearHandled() }
                        .font(AppFont.sm)
                        .buttonStyle(.borderless)
                }
            }
            if showHandled {
                ForEach(queue.handled) { h in
                    HStack(spacing: Space.s2) {
                        Image(systemName: Self.icon(h.verb))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(h.card.senderName).font(AppFont.sm(.semibold)).lineLimit(1)
                            Text(h.card.subject).font(AppFont.xs).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: Space.s2)
                        if CommandQueue.inverse(h.verb, mx: h.card.orgId != nil) != nil {
                            Button("Undo") { queue.undo(h) }
                                .font(AppFont.sm(.semibold))
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .padding(Space.s4)
        .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, Space.s4)
        .padding(.bottom, Space.s4)
    }

    static func icon(_ verb: String) -> String {
        switch verb {
        case ConversationAction.archive.verb: return "archivebox"
        case ConversationAction.trash.verb: return "trash"
        case ConversationAction.markRead.verb: return "envelope.open"
        default: return "checkmark"
        }
    }
}

/// One card: sender, subject, snippet and the actions that fit it.
struct IncomingCardView: View {
    let card: IncomingCard
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    @ObservedObject private var queue = CommandQueue.shared
    @State private var answering = false

    private var expanded: Bool { queue.expanded == card.id }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 28, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            head
            if let code = card.otpCode {
                Text(code)
                    .font(AppFont.glyph(34, .semibold).monospaced())
                    .textSelection(.enabled)
            } else if let host = card.otpHost, card.otpLink != nil {
                Label("Opens \(host)", systemImage: "link")
                    .font(AppFont.body(.semibold))
            }
            if !card.snippet.isEmpty, card.otpCode == nil {
                Text(card.snippet)
                    .font(AppFont.sm)
                    .foregroundStyle(.secondary)
                    .lineLimit(expanded ? 12 : 2)
            }
            if let invite = card.invite, invite.isRequest { inviteStrip(invite) }
            actions
        }
        .padding(Space.s5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassBackgroundEffect(in: shape)
        .contentShape(.hoverEffect, shape)
        .hoverEffect(.highlight)
        .contentShape(shape)
        // Double first: SwiftUI waits on the double before it fires the single.
        .onTapGesture(count: 2) { openThread() }
        .onTapGesture {
            withAnimation(.spring(duration: 0.3)) { queue.expanded = expanded ? nil : card.id }
        }
        .contextMenu {
            Button { openThread() } label: { Label("Open in window", systemImage: "macwindow") }
            Button { openThread(reply: true) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
            Button { queue.act(card, verb: ConversationAction.archive.verb) } label: { Label("Archive", systemImage: "archivebox") }
            Button(role: .destructive) { queue.act(card, verb: ConversationAction.trash.verb) } label: { Label("Delete", systemImage: "trash") }
            Divider()
            Button { queue.dismiss(card) } label: { Label("Remove from panel", systemImage: "xmark") }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(card.senderName), \(card.subject)")
        .accessibilityAction(named: "Open in window") { openThread() }
    }

    private var head: some View {
        HStack(alignment: .top, spacing: Space.s3) {
            AvatarRing(initials: MailAddress.initials(card.from), size: 44,
                       seed: MailAddress.seed(card.senderEmail.isEmpty ? card.id : card.senderEmail),
                       email: card.senderEmail.isEmpty ? nil : card.senderEmail)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(card.senderName)
                        .font(AppFont.body(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: Space.s2)
                    Text(card.receivedAt, style: .relative)
                        .font(AppFont.xs)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                Text(card.subject)
                    .font(AppFont.md(.medium))
                    .lineLimit(expanded ? 4 : 1)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: Space.s2) {
            if card.otpCode != nil {
                primary("Copy & delete", "doc.on.doc") { queue.copyCode(card) }
            } else if card.otpLink != nil {
                primary("Open & delete", "safari") { queue.openLink(card, open: openURL) }
            } else {
                action("Read", "envelope.open") { queue.act(card, verb: ConversationAction.markRead.verb) }
            }
            action("Archive", "archivebox") { queue.act(card, verb: ConversationAction.archive.verb) }
            action("Delete", "trash", role: .destructive) { queue.act(card, verb: ConversationAction.trash.verb) }
            if card.otpCode == nil, card.otpLink == nil {
                action("Reply", "arrowshape.turn.up.left") { openThread(reply: true) }
            }
        }
        .labelStyle(.iconOnly)
    }

    private func inviteStrip(_ invite: ClientInvite) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Label(invite.summary ?? "Meeting invite", systemImage: "calendar")
                .font(AppFont.sm(.semibold))
                .lineLimit(1)
            if let when = invite.whenLabel {
                Text(when).font(AppFont.xs).foregroundStyle(.secondary)
            }
            if let status = card.inviteStatus {
                Text(status == "accepted" ? "You accepted" : status == "declined" ? "You declined" : "You're tentative")
                    .font(AppFont.xs(.semibold))
                    .foregroundStyle(theme.palette.accentSuccess)
            } else {
                // Tentative stays in the thread's banner, as on the desktop card.
                HStack(spacing: Space.s2) {
                    Button("Accept") { rsvp("accepted") }
                        .buttonStyle(.borderedProminent)
                    Button("Decline") { rsvp("declined") }
                        .buttonStyle(.bordered)
                }
                .disabled(answering)
                .font(AppFont.sm(.semibold))
            }
        }
        .padding(Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func primary(_ title: String, _ icon: String, run: @escaping () -> Void) -> some View {
        Button(action: run) { Label(title, systemImage: icon).labelStyle(.titleAndIcon) }
            .buttonStyle(.borderedProminent)
            .font(AppFont.sm(.semibold))
    }

    private func action(_ title: String, _ icon: String, role: ButtonRole? = nil, run: @escaping () -> Void) -> some View {
        Button(role: role, action: run) { Label(title, systemImage: icon) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .help(title)
            .accessibilityLabel(title)
    }

    private func rsvp(_ status: String) {
        answering = true
        Task {
            await queue.rsvp(card, status: status)
            answering = false
        }
    }

    private func openThread(reply: Bool = false) {
        if reply { ThreadWindows.replyNext.insert(card.id) }
        openWindow(id: "thread", value: card.thread)
    }
}
#endif
