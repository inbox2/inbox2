import SwiftUI
import Combine

/// The person's order of channel icons, the same on every device
/// (`account/channel-order`; the web twin is `lib/accountOrderPref.js`).
///
/// The list holds stable ids (`Channel.orderId`): a domain's public id, or a connected
/// mailbox's provider and address, because its account key differs per device. Channels not in
/// the list (new ones) keep their natural order at the end. Unified is always first.
/// ponytail: pulled at sign-in and launch only; a change made on another device
/// shows at the next launch. Pull on foreground if that is too late.
@MainActor
final class ChannelOrder: ObservableObject {
    static let shared = ChannelOrder()
    private static let key = "channel.order"
    /// The user id whose order this device holds: another account starts empty.
    private static let ownerKey = "channel.order.owner"

    @Published private(set) var ids: [String] = UserDefaults.standard.stringArray(forKey: key) ?? []
    /// True once the account's copy loaded: only then do saves go up.
    private var remote = false
    private var sessionWatch: AnyCancellable?
    private var saveTask: Task<Void, Never>?
    /// Counts local changes, so a load knows one happened meanwhile.
    private var edits = 0

    private init() {
        #if DEBUG
        Self.selfCheck()
        #endif
        sessionWatch = CloudSession.shared.$state.removeDuplicates().sink { [weak self] state in
            if state == .signedIn { Task { await self?.load() } } else if state != .loading { self?.remote = false }
        }
    }

    /// `channels` in the saved order; unsaved ones keep their place at the end.
    nonisolated static func sorted(_ channels: [Channel], by ids: [String]) -> [Channel] {
        guard !ids.isEmpty else { return channels }
        let at = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return channels.enumerated()
            .sorted { (at[$0.element.orderId] ?? .max, $0.offset) < (at[$1.element.orderId] ?? .max, $1.offset) }
            .map(\.element)
    }

    /// The list to save once this device's channels are arranged as `arranged`:
    /// channels only another device has keep their place after them.
    nonisolated static func merged(_ arranged: [String], into ids: [String]) -> [String] {
        arranged + ids.filter { !arranged.contains($0) }
    }

    /// The person arranged this device's channels.
    func save(_ channels: [Channel]) {
        edits += 1
        keep(Self.merged(channels.map(\.orderId), into: ids))
        if remote { push() }
    }

    /// One save at a time, each sending the order as it is then: the last move wins.
    private func push() {
        let uid = CloudSession.shared.user?.id
        saveTask = Task { [previous = saveTask] in
            await previous?.value
            guard remote, uid != nil, CloudSession.shared.user?.id == uid else { return }
            try? await CloudSession.shared.mailClient()
                .requestVoid("PUT", "/account/channel-order", body: ["channel_order": ids], authed: true)
        }
    }

    private struct Saved: Decodable { let channel_order: [String] }

    private func load() async {
        guard let uid = CloudSession.shared.user?.id else { return }
        // Another account's order goes at once, before the answer (which may not come).
        remote = false
        if let owner = UserDefaults.standard.string(forKey: Self.ownerKey), owner != uid { keep([]) }
        UserDefaults.standard.set(uid, forKey: Self.ownerKey)
        let startedAt = edits
        guard let saved: Saved = try? await CloudSession.shared.mailClient().request("GET", "/account/channel-order", authed: true),
              CloudSession.shared.user?.id == uid else { return }
        remote = true
        if edits != startedAt {
            push()              // arranged while loading: that wins
        } else if !saved.channel_order.isEmpty {
            keep(saved.channel_order)
        } else if !ids.isEmpty {
            push()              // first save: the account adopts this device's order
        }
    }

    private func keep(_ new: [String]) {
        ids = new
        UserDefaults.standard.set(new, forKey: Self.key)
    }

    #if DEBUG
    /// The one check: order applied by stable id, new channels last, other devices' ids kept.
    static func selfCheck() {
        func ch(_ id: String, _ order: String? = nil) -> Channel { Channel(id: id, label: id, initials: "", orderKey: order, seed: 0) }
        let list = [ch("dom_a"), ch("dom_b"), ch("acc_1", "gmail:mira@orchard.test")]
        assert(sorted(list, by: ["gmail:mira@orchard.test", "dom_b"]).map(\.id) == ["acc_1", "dom_b", "dom_a"])
        assert(sorted(list, by: []).map(\.id) == ["dom_a", "dom_b", "acc_1"])
        assert(merged(["dom_b", "dom_a"], into: ["dom_a", "imap:tom@shipyard.test", "dom_b"]) == ["dom_b", "dom_a", "imap:tom@shipyard.test"])
    }
    #endif
}

/// Drag the channels into order. Unified stays first and is not listed.
struct ChannelOrderSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State var channels: [Channel]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(channels) { ch in
                        HStack(spacing: Space.s3) {
                            ChannelAvatar(logoAsset: ch.logoAsset, icon: ch.icon, initials: ch.initials, avatarURL: ch.avatarURL, size: 30)
                            Text(ch.label).font(AppFont.base).foregroundStyle(theme.palette.textPrimary).lineLimit(1)
                        }
                    }
                    .onMove { from, to in
                        channels.move(fromOffsets: from, toOffset: to)
                        ChannelOrder.shared.save(channels)
                    }
                } footer: {
                    Text(CloudSession.shared.isSignedIn
                         ? "Drag to reorder. Your other devices follow this order."
                         : "Drag to reorder. Sign in to inbox2 to use the same order on your other devices.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder channels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
