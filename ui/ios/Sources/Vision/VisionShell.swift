#if os(visionOS)
import SwiftUI

/// The windows around the conversation list on Apple Vision Pro (docs/Vision-Pro.md):
/// the list is the main window, one tap shows the thread in the preview window at its
/// right, a double tap gives the thread a window of its own.
extension SplitReader {
    /// One list, one preview: the preview window reads the same object.
    static let shared = SplitReader()

    /// A tap on a row. The preview waits for the double-tap time, so a double tap
    /// never flashes it open first.
    func tapped(_ convo: Conversation, preview: @escaping () -> Void) {
        pendingTap?.task.cancel()
        if pendingTap?.id == convo.id {
            pendingTap = nil
            popOut = ThreadRef(convo)
            return
        }
        pendingTap = (convo.id, Task {
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            pendingTap = nil
            preview()
        })
    }
}

extension ThreadRef {
    init(_ convo: Conversation) {
        self.init(key: convo.id, orgId: convo.isDomain ? convo.accountKey : nil, accountKey: convo.isDomain ? "" : convo.accountKey)
    }
}

/// The preview window: the thread selected in the list, and gone when none is.
struct PreviewWindow: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var split = SplitReader.shared

    var body: some View {
        NavigationStack {
            if let convo = split.convo {
                MessageView(convo: convo, folder: split.folder, onAdvance: split.onAdvance,
                            onSnooze: split.onSnooze, embedded: true, onClose: { split.convo = nil })
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                openWindow(id: "thread", value: ThreadRef(convo))
                                split.convo = nil
                            } label: { Image(systemName: "macwindow.badge.plus") }
                            .help("Open in new window")
                            .accessibilityLabel("Open in new window")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { openWindow(id: "lore") } label: { Image(systemName: "sidebar.right") }
                                .help("Show Lore")
                                .accessibilityLabel("Show Lore")
                        }
                    }
                    .id(convo.id)
            }
        }
        .onChange(of: split.convo?.id) { _, id in if id == nil { dismissWindow(id: "preview") } }
        // Closed with the window's own button: the row loses its highlight too.
        .onDisappear { split.convo = nil }
        .modifier(TracksWindow(id: "preview"))
    }
}

/// The folder navigation: a round button above the window's top left corner, and the
/// glass panel it opens at the window's left. The panel closes on a pick.
struct VisionNavigator<Panel: View>: ViewModifier {
    @Binding var open: Bool
    var show = "Show folders"
    var hide = "Hide folders"
    var icon = "sidebar.left"
    @ViewBuilder let panel: () -> Panel
    @State private var height: CGFloat = 800

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .ornament(attachmentAnchor: .scene(.topLeading), contentAlignment: .bottomLeading) {
                Button { withAnimation(.spring(duration: 0.35)) { open.toggle() } } label: {
                    Image(systemName: open ? "xmark" : icon)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonBorderShape(.circle)
                .help(open ? hide : show)
                .accessibilityLabel(open ? hide : show)
                .glassBackgroundEffect(in: Circle())
                .padding(.bottom, Space.s4)
            }
            // Hidden, not empty: an ornament that is there moves the windows placed at that side.
            .ornament(visibility: open ? .visible : .hidden, attachmentAnchor: .scene(.leading), contentAlignment: .trailing) {
                panel()
                    .frame(width: 300, height: max(height - 40, 420))
                    .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .padding(.trailing, Space.s5)
            }
    }
}

/// Calendar in a window of its own, with what the iPad keeps in its sidebar (new event,
/// the month, the time zone, coming up) in a panel at its left.
struct CalendarWindow: View {
    @EnvironmentObject private var chrome: ChromeModel
    @State private var toolsOpen = false

    var body: some View {
        CalendarView()
            .modifier(WindowGround())
            .modifier(VisionNavigator(open: $toolsOpen, show: "Show month", hide: "Hide month", icon: "calendar") {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.s4) {
                        Button { chrome.calendarCreateTick += 1; toolsOpen = false } label: {
                            Label("New event", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity)
                        }
                        .disabled(!chrome.calendarCanCreate)
                        SidebarMiniMonth()
                        Text("Time zone").font(AppFont.sm(.semibold))
                        CalendarTimeZonePicker()
                        Text("Coming up").font(AppFont.sm(.semibold))
                        SidebarComingUp()
                    }
                    .padding(Space.s4)
                }
            })
            .modifier(TracksWindow(id: "calendar"))
    }
}

/// The theme's ground behind a window's content (RootTabs paints the main window's).
struct WindowGround: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View { content.background(theme.palette.ground.ignoresSafeArea()) }
}

/// Which windows are up. Opening an open window brings it in front of the person, on top
/// of whatever is there, so everything but a button made for that asks first.
@MainActor enum VisionWindows {
    static var up: Set<String> = []
    static func openIfClosed(_ id: String, _ openWindow: OpenWindowAction) {
        guard up.insert(id).inserted else { return }
        openWindow(id: id)
    }
}

/// Goes inside a one-only window. A window closed with its own button goes to the
/// background first and may be torn down later, so both count as closed.
struct TracksWindow: ViewModifier {
    let id: String
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        content
            .onAppear { VisionWindows.up.insert(id) }
            .onDisappear { VisionWindows.up.remove(id) }
            .onChange(of: phase) { _, now in
                if now == .background { VisionWindows.up.remove(id) } else { VisionWindows.up.insert(id) }
            }
    }
}
#endif
