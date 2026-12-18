import SwiftUI

extension View {
    /// Opens `item` in compose: a sheet, and on Apple Vision Pro a window of its own, so
    /// the mail you answer stays in view and several messages can be open at once.
    func composer(item: Binding<ComposeDraft?>) -> some View {
        #if os(visionOS)
        modifier(OpensComposeWindow(item: item))
        #else
        sheet(item: item) { ComposeView(draft: $0) }
        #endif
    }
}

#if os(visionOS)
/// Hands a draft to its window: a scene's value must be small and codable, a draft with
/// files is neither.
@MainActor enum ComposeWindows {
    static var drafts: [UUID: ComposeDraft] = [:]
    static var open: Set<UUID> = []
}

private struct OpensComposeWindow: ViewModifier {
    @Binding var item: ComposeDraft?
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onChange(of: item?.id, initial: true) { _, _ in
            guard let draft = item else { return }
            item = nil
            // A saved draft that is already open comes forward as it is: its window has the newer text.
            if !ComposeWindows.open.contains(draft.storeId) { ComposeWindows.drafts[draft.storeId] = draft }
            openWindow(id: "compose", value: draft.storeId)
        }
    }
}

struct ComposeWindow: View {
    let id: UUID
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var draft: ComposeDraft?

    var body: some View {
        // A ZStack, not a Group: an empty Group never appears, so it would stay empty.
        ZStack {
            if let draft { ComposeView(draft: draft, onClose: { dismissWindow(id: "compose", value: id) }) }
        }
        .onDisappear { ComposeWindows.open.remove(id); ComposeWindows.drafts[id] = nil }
        .onAppear {
            ComposeWindows.open.insert(id)
            guard draft == nil else { return }
            draft = ComposeWindows.drafts.removeValue(forKey: id)
            if draft == nil { dismissWindow(id: "compose", value: id) }
        }
    }
}
#endif
