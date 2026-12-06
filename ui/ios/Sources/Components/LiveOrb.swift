import SwiftUI

/// The live voice session's orb (`BridgeLive`), over the whole app while a session
/// runs. Tap it to mute or open the microphone; touch and hold, then drag, to move it
/// (`MovableSpot`); the ✕ ends the session. The words under it are the person's, then
/// the voice's. On Apple Vision Pro the orb has a window of its own (`LiveOrbWindow`).
struct FloatingLiveOrb: View {
    @ObservedObject private var live = BridgeLive.shared
    @AppStorage("voiceOrbFractionY") private var fractionY = 0.27

    var body: some View {
        MovableSpot(shown: live.active) {
            LiveOrb(size: 88)
                .overlay(alignment: .topTrailing) { LiveEndButton().offset(x: 14, y: -14) }
                // Words under the orb, or over it when the orb sits low on the screen.
                .overlay(alignment: fractionY > 0.6 ? .top : .bottom) {
                    LiveCaption()
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 250)
                        .alignmentGuide(fractionY > 0.6 ? .top : .bottom) { fractionY > 0.6 ? $0[.bottom] + 12 : $0[.top] - 12 }
                }
        }
        .liveTrashConfirm()
    }
}

/// The orb alone: it moves with whoever speaks, spins while it connects or works, and
/// is grey while muted or paused. Grey means the microphone is closed, nothing else.
struct LiveOrb: View {
    @ObservedObject private var live = BridgeLive.shared
    var size: CGFloat

    private var closed: Bool { live.muted || live.paused || live.phase != .ready && live.phase != .connecting }
    private var label: String {
        if case .failed = live.phase { return "End the voice session" }
        return live.paused ? "Resume Bridge" : live.muted ? "Unmute Bridge" : "Mute Bridge"
    }

    var body: some View {
        VoiceOrb(size: size, level: live.phase == .ready ? live.level : nil,
                 spinning: live.phase == .connecting || live.thinking,
                 colors: closed ? [Color(white: 0.42), Color(white: 0.3), Color(white: 0.5)] : nil)
            .contentShape(Circle())
            .onTapGesture { live.tapOrb() }
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
    }
}

/// The words of the exchange, or one status line when there are none.
struct LiveCaption: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var live = BridgeLive.shared

    /// What the voice says wins; then what the person says; then the status. A failure
    /// and a closed microphone always show, over any words.
    private var line: (text: String, own: Bool) {
        if case .failed(let why) = live.phase { return (why, false) }
        if live.phase != .ready || live.muted || live.paused { return (live.status, false) }
        if !live.said.isEmpty { return (String(live.said.suffix(220)), false) }
        if !live.heard.isEmpty { return (String(live.heard.suffix(160)), true) }
        return (live.status, false)
    }

    var body: some View {
        let p = theme.palette
        let shape = RoundedRectangle(cornerRadius: p.panelRadius ?? Radius.xl, style: .continuous)
        Text(line.text)
            .font(AppFont.sm)
            .foregroundStyle(line.own ? p.textSecondary : p.textPrimary)
            .multilineTextAlignment(.center)
            .lineLimit(5)
            .padding(.horizontal, Space.s3).padding(.vertical, Space.s2)
            #if os(visionOS)
            .glassBackgroundEffect(in: shape)
            #else
            .background(p.bgPanel, in: shape)
            .overlay(shape.stroke(p.borderSubtle, lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            #endif
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Ends the session.
struct LiveEndButton: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var live = BridgeLive.shared

    var body: some View {
        let p = theme.palette
        Button { live.stop() } label: {
            Image(systemName: "xmark")
                .font(AppFont.glyph(11, .bold))
                .foregroundStyle(p.textPrimary)
                .frame(width: 28, height: 28)
                .background(p.bgPanel, in: Circle())
                .overlay(Circle().stroke(p.borderSubtle, lineWidth: 1))
                .frame(width: 44, height: 44)   // the touch area
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("End the voice session")
    }
}

#if os(visionOS)
/// Apple Vision Pro: the orb in a plain window that the person places in the room.
/// The eyes need things to land on, so mute and end are buttons here, not gestures.
/// Closing the window ends the session, and the session's end closes the window.
struct LiveOrbWindow: View {
    @ObservedObject private var live = BridgeLive.shared
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: Space.s5) {
            LiveOrb(size: 150)
                .frame(width: 260, height: 260)
            LiveCaption()
                .frame(maxWidth: 360)
            HStack(spacing: Space.s4) {
                Button { live.tapOrb() } label: {
                    Label(live.paused ? "Resume" : live.muted ? "Unmute" : "Mute",
                          systemImage: live.muted || live.paused ? "mic.slash.fill" : "mic.fill")
                }
                .disabled(live.phase != .ready)
                Button(role: .destructive) { live.stop() } label: { Label("End", systemImage: "xmark") }
            }
        }
        .padding(Space.s5)
        .onChange(of: live.active) { _, on in if !on { dismissWindow(id: "voice") } }
        .onDisappear { live.stop() }
        .liveTrashConfirm()
    }
}
#endif

extension View {
    /// The Delete question of a live voice session (`BridgeLive.pendingTrash`): a delete
    /// asked by voice happens only on this tap.
    func liveTrashConfirm() -> some View { modifier(LiveTrashConfirm()) }
}

private struct LiveTrashConfirm: ViewModifier {
    @ObservedObject private var live = BridgeLive.shared

    func body(content: Content) -> some View {
        content.alert("Delete this email?", isPresented: Binding(get: { live.pendingTrash != nil }, set: { if !$0 { live.pendingTrash = nil } }),
                      presenting: live.pendingTrash) { pending in
            Button("Delete", role: .destructive) { live.confirmTrash(pending) }
            Button("Keep", role: .cancel) { live.pendingTrash = nil }
        } message: { pending in
            Text(pending.which.prefix(1).uppercased() + pending.which.dropFirst() + ".")
        }
    }
}
