#if os(visionOS)
import SwiftUI

/// What the iPad shell keeps inside its window, set around the window instead
/// (docs/Vision-Pro.md): the channels as circles above it, the Touch Strip below
/// it and Lore at its right. Each is an ornament, so it moves with the window.
struct VisionShellOrnaments: ViewModifier {
    /// The Mail section is up: channels and Lore belong to it.
    let mail: Bool
    @Binding var lore: Bool
    @EnvironmentObject private var chrome: ChromeModel
    @ObservedObject private var strip = TouchStripModel.shared
    @State private var size = CGSize(width: 1280, height: 720)

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .ornament(visibility: mail && chrome.visionChannels.count > 1 ? .visible : .hidden,
                      attachmentAnchor: .scene(.top), contentAlignment: .bottom) {
                channels.padding(.bottom, Space.s4)
            }
            .ornament(attachmentAnchor: .scene(.bottom), contentAlignment: .top) {
                // Hidden: only its small tab shows, so no glass bar is left behind.
                if strip.mode == .hidden {
                    TouchStripView().frame(width: max(size.width - 160, 480))
                } else {
                    TouchStripView()
                        .frame(width: max(size.width - 160, 480))
                        .clipShape(Capsule())
                        .glassBackgroundEffect(in: Capsule())
                        .padding(.top, Space.s4)
                }
            }
            .ornament(visibility: mail && lore ? .visible : .hidden,
                      attachmentAnchor: .scene(.trailing), contentAlignment: .leading) {
                let shape = RoundedRectangle(cornerRadius: 36, style: .continuous)
                LoreView(onCollapse: { withAnimation { lore = false } })
                    .frame(width: 400, height: max(size.height - 48, 320))
                    .clipShape(shape)
                    .glassBackgroundEffect(in: shape)
                    .padding(.leading, Space.s5)
            }
    }

    /// One glass circle per channel; a tap switches the inbox to it.
    private var channels: some View {
        let unified = chrome.visionChannel == "unified"
        // Many accounts: the row stays as wide as the window and scrolls sideways.
        return ViewThatFits(in: .horizontal) {
            circles(unified)
            // A channel chosen elsewhere (a folder jump, the palette) comes into view.
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) { circles(unified) }
                    .onChange(of: chrome.visionChannel, initial: true) { _, id in
                        withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) { proxy.scrollTo(id, anchor: .center) }
                    }
            }
        }
        .frame(maxWidth: max(size.width, 480))
    }

    private func circles(_ unified: Bool) -> some View {
        HStack(spacing: Space.s4) {
            ForEach(chrome.visionChannels) { ch in
                let active = ch.id == chrome.visionChannel
                Button {
                    // As the channel row does: any tap ends a folder jump's focus.
                    if active { withAnimation(.easeInOut(duration: 0.45)) { chrome.focusChannel = nil } }
                    chrome.pendingChannel = ch.id
                } label: {
                    ChannelAvatar(logoAsset: ch.logoAsset, icon: ch.icon, initials: ch.initials,
                                  avatarURL: ch.avatarURL, size: 52, online: ch.online, selected: active,
                                  focused: active && chrome.focusChannel == ch.id)
                        .padding(Space.s2)
                        .opacity(unified || active ? 1 : 0.6)
                }
                .buttonStyle(.plain)
                .buttonBorderShape(.circle)
                .glassBackgroundEffect(in: Circle())
                .hoverEffect(.lift)
                .help(ch.label)
                .accessibilityLabel(ch.label)
                .accessibilityAddTraits(active ? .isSelected : [])
                .id(ch.id)
            }
        }
        .padding(.horizontal, Space.s2)
    }
}
#endif
