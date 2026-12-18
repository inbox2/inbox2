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
    @EnvironmentObject private var chrome: ChromeModel
    @ObservedObject private var queue = CommandQueue.shared
    @ObservedObject private var meetings = MeetingReminders.shared
    @State private var showHandled = false
    /// Height of the cards, so the window ends where they do (see `body`).
    @State private var cardsHeight: CGFloat = 200

    var body: some View {
        VStack(spacing: Space.s3) {
            header
            ScrollView {
                LazyVStack(spacing: Space.s3) {
                    PanelZoneCard()
                    ForEach(meetings.cards) { PanelMeetingCard(card: $0) }
                    if queue.cards.isEmpty, meetings.cards.isEmpty { empty }
                    ForEach(queue.cards) { card in
                        IncomingCardView(card: card)
                            .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                                    removal: .scale(scale: 0.9).combined(with: .opacity)))
                    }
                }
                .padding(.horizontal, Space.s4)
                .padding(.bottom, Space.s4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardsHeight = $0 }
            }
            .scrollIndicators(.hidden)
            // The window hugs the cards (`.windowResizability(.contentSize)`), so its
            // grab bar sits right under the last one. In a fixed tall window the bar
            // hung far below a short list, where nobody found it.
            // The open Handled list (up to 12 rows) takes its share of the height.
            .frame(height: min(max(cardsHeight, 120), showHandled ? 280 : 760))
            if !queue.handled.isEmpty { handledTrail }
        }
        .padding(.top, Space.s4)
        .frame(minWidth: 400, idealWidth: 480, maxWidth: 600)
        .opacity(chrome.visionFoldersOpen ? 0 : 1)
        .allowsHitTesting(!chrome.visionFoldersOpen)
        .accessibilityHidden(chrome.visionFoldersOpen)
        .animation(.easeInOut(duration: 0.25), value: chrome.visionFoldersOpen)
        .persistentSystemOverlays(chrome.visionFoldersOpen ? .hidden : .automatic)
        .modifier(TracksWindow(id: "panel"))
        // Handled elsewhere (main window, a thread window, another device): drop it.
        .onChange(of: engine.dataVersion) { _, _ in Task { await queue.reconcile() } }
        .onChange(of: cloud.revision) { _, _ in Task { await queue.reconcile() } }
        #if DEBUG
        .task { if UserDefaults.standard.bool(forKey: "inbox2.panelDemo"), queue.cards.isEmpty { queue.fillDemo(); ZoneStore.shared.fillDemo(); MeetingReminders.shared.fillDemo() } }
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

/// One card: the desktop notification card (ui/web NotificationCard) on visionOS glass.
/// Same anatomy: channel glyph + event label + time, a divider, the subject, the
/// sender as a mono meta line, the snippet or sign-in code, a divider, a row of
/// equal labelled actions, and the blue rail along the bottom. The rail does not
/// count down here: cards stay until handled.
struct IncomingCardView: View {
    let card: IncomingCard
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var engine: EngineModel
    @EnvironmentObject private var chrome: ChromeModel
    @ObservedObject private var queue = CommandQueue.shared
    @State private var answering = false

    @Environment(\.theme) private var theme
    /// The desktop rail (`RAIL_COLORS.primary` = `--accent-warning`), from the active theme.
    private var railBase: Color { theme.palette.accentWarning }
    private var railHighlight: Color { railBase.mix(with: .white, by: 0.45) }
    /// Text on a solid rail fill: black or white by contrast (black on the gold themes).
    private var onRail: Color { railBase.inkOnTop }

    private var expanded: Bool { queue.expanded == card.id }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            Divider()
            Text(card.subject)
                .font(AppFont.title3)
                .lineLimit(expanded ? 3 : 1)
                .padding(.horizontal, Space.s4)
                .padding(.top, Space.s3)
                .padding(.bottom, Space.s1)
            detail
            if let invite = card.invite, invite.isRequest { inviteRow(invite) }
            actions.padding([.horizontal, .bottom], Space.s3).padding(.top, Space.s1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            // The desktop card's bottom line: one straight bar. It stops where the corners
            // start to curve; drawn edge to edge, the round corners bent its ends upward.
            Capsule()
                .fill(LinearGradient(colors: [railBase, railHighlight], startPoint: .leading, endPoint: .trailing))
                .frame(height: 3)
                .shadow(color: railBase.opacity(0.6), radius: 6)
                .padding(.horizontal, 24)
        }
        .clipShape(shape)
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

    /// Event row: channel glyph, the coloured upper-case label, time, dismiss.
    private var head: some View {
        HStack(spacing: Space.s2) {
            channelGlyph
            // A solid tag, not coloured text: it reads on bright and dark glass alike.
            Text(eventLabel.uppercased())
                .font(AppFont.xs3(.bold))
                .tracking(0.7)
                .foregroundStyle(onRail)
                .lineLimit(1)
                .padding(.horizontal, Space.s2)
                .padding(.vertical, Space.s1 / 2)
                .background(railBase, in: Capsule())
            Spacer(minLength: 8)
            Text(card.receivedAt, style: .relative)
                .font(AppFont.mono(11))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            Button { queue.dismiss(card) } label: {
                Image(systemName: "xmark").font(AppFont.glyph(10, .semibold))
            }
            .buttonStyle(.borderless)
            .buttonBorderShape(.circle)
            .foregroundStyle(.secondary)
            .help("Remove from panel")
        }
        .padding(.leading, Space.s4)
        .padding(.trailing, Space.s3)
        .padding(.vertical, Space.s2)
    }

    private var eventLabel: String {
        if card.otpCode != nil || card.otpLink != nil { return "Sign-in" }
        if card.invite?.isRequest == true { return "Invitation" }
        return "New message"
    }

    /// The channel as the inbox shows it above its window: the account's or the
    /// domain's own picture (`ChromeModel.visionChannels`). Until the inbox has
    /// published its channels, the provider's brand mark (inbox2 cube for MX mail).
    @ViewBuilder private var channelGlyph: some View {
        if let ch = chrome.visionChannels.first(where: { [card.accountKey, card.domainId, card.orgId].contains($0.id) }) {
            ChannelAvatar(logoAsset: ch.logoAsset, icon: ch.icon, initials: ch.initials, avatarURL: ch.avatarURL, size: 22)
        } else {
            let asset = card.orgId != nil ? "ch-unified"
                : ChannelAvatar.brandLogo(for: engine.accounts.first { $0.id == card.accountKey }?.provider ?? "")
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.unifiedLogoTile)
                .frame(width: 20, height: 20)
                .overlay {
                    if let ui = BundledImage.named(asset) {
                        Image(uiImage: ui).resizable().scaledToFit().padding(Space.s1)
                    }
                }
        }
    }

    /// Sender meta line (name • email, mono), then the code, the link host or the snippet.
    private var detail: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(card.senderEmail.isEmpty || card.senderEmail == card.senderName ? card.senderName : "\(card.senderName) • \(card.senderEmail)")
                .font(AppFont.mono(12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let code = card.otpCode {
                Text(code)
                    .font(AppFont.mono(28, .bold))
                    .tracking(3)
                    .textSelection(.enabled)
            } else if let host = card.otpHost, card.otpLink != nil {
                HStack(spacing: Space.s2) {
                    Text("Opens").font(AppFont.xs(.semibold)).foregroundStyle(.secondary)
                    Text(host)
                        .font(AppFont.mono(12, .medium))
                        .padding(.horizontal, Space.s2).padding(.vertical, Space.s1)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            } else if !card.snippet.isEmpty {
                Text(card.snippet)
                    .font(AppFont.xs)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .lineLimit(expanded ? 12 : 2)
            }
        }
        .padding(.horizontal, Space.s4)
        .padding(.bottom, Space.s3)
    }

    /// The desktop InviteActions: when, then Accept (blue) and Decline.
    private func inviteRow(_ invite: ClientInvite) -> some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            // What the meeting is, then when: the mail's subject is often generic.
            Label(invite.summary ?? "Meeting invitation", systemImage: "calendar")
                .font(AppFont.xs(.semibold))
            if let when = invite.whenLabel {
                Text(when).font(AppFont.xs).foregroundStyle(.secondary)
            }
            if let status = card.inviteStatus {
                Text(status == "accepted" ? "You accepted" : status == "declined" ? "You declined" : "You're tentative")
                    .font(AppFont.xs(.semibold))
                    .foregroundStyle(status == "accepted" ? theme.palette.accentSuccess
                                     : status == "declined" ? theme.palette.statusDangerText : theme.palette.accentAmber)
            } else {
                HStack(spacing: Space.s2) {
                    Button { rsvp("accepted") } label: { Label("Accept", systemImage: "checkmark").frame(maxWidth: .infinity).foregroundStyle(onRail) }
                        .buttonStyle(.borderedProminent).tint(railBase)
                    Button { rsvp("declined") } label: { Label("Decline", systemImage: "xmark").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).tint(nil)
                }
                .disabled(answering)
            }
        }
        .padding(.horizontal, Space.s3)
        .padding(.bottom, Space.s3)
    }

    /// The desktop card's actions as visionOS buttons (HIG): icon-only circles on the
    /// thin material, the label shows on look. A sign-in card leads with its labelled
    /// action, the one prominent button.
    private var actions: some View {
        HStack(spacing: Space.s3) {
            if card.otpCode != nil {
                prominent("Copy & delete", "doc.on.doc") { queue.copyCode(card) }
            } else if card.otpLink != nil {
                prominent("Open & delete", "safari") { queue.openLink(card, open: openURL) }
            } else {
                circle("Read", "envelope.open") { queue.act(card, verb: ConversationAction.markRead.verb) }
            }
            circle("Archive", "archivebox") { queue.act(card, verb: ConversationAction.archive.verb) }
            circle("Delete", "trash", role: .destructive) { queue.act(card, verb: ConversationAction.trash.verb) }
            if card.otpCode == nil, card.otpLink == nil {
                circle("Reply", "arrowshape.turn.up.left") { openThread(reply: true) }
            }
            Spacer(minLength: 0)
        }
        .tint(nil)
    }

    private func circle(_ title: String, _ icon: String, role: ButtonRole? = nil, run: @escaping () -> Void) -> some View {
        Button(role: role, action: run) { Image(systemName: icon) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .foregroundStyle(role == .destructive ? AnyShapeStyle(theme.palette.statusDangerText) : AnyShapeStyle(.primary))
            .help(title)
            .accessibilityLabel(title)
    }

    private func prominent(_ title: String, _ icon: String, run: @escaping () -> Void) -> some View {
        Button(action: run) { Label(title, systemImage: icon).padding(.horizontal, Space.s1).foregroundStyle(onRail) }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(railBase)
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
