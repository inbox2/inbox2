import Foundation

/// Routes a Bridge voice command's DRAFT result onto the screen. The voice agent never
/// sends or saves — when it produces a draft, it sets one of these and `RootTabs`
/// presents the matching sheet (Compose / New Event) above whatever tab is showing, so
/// the user reviews and commits with Send / Add.
@MainActor
final class BridgeRouter: ObservableObject {
    /// Set to open a prefilled email compose sheet (a drafted reply).
    @Published var pendingCompose: ComposeDraft?
    /// Set to open a prefilled new-event sheet (a drafted meeting).
    @Published var pendingEvent: EventDraftSeed?

    /// Put a command's draft on screen, if it made one (`draft_email` / `draft_event`).
    /// Shared by the push-to-talk Bridge and the live voice session.
    func show(_ action: FfiBridgeAction, engine: EngineModel) async {
        guard let json = action.payloadJson, let data = json.data(using: .utf8),
              let p = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        switch action.kind {
        case "draft_email":
            pendingCompose = ComposeDraft(
                fromAccountKey: p["accountKey"] as? String,
                to: p["to"] as? String ?? "",
                subject: p["subject"] as? String ?? "",
                body: p["body"] as? String ?? "",
                unsaved: true)
        case "draft_event":
            let start = Self.isoDate(p["startISO"] as? String) ?? Date().addingTimeInterval(3600)
            pendingEvent = EventDraftSeed(
                title: p["title"] as? String ?? "Meeting",
                start: start,
                end: Self.isoDate(p["endISO"] as? String) ?? start.addingTimeInterval(1800),
                location: p["location"] as? String ?? "",
                attendees: await Self.resolveAttendees(p["attendeeNames"] as? [String] ?? [], engine: engine))
        default: break
        }
    }

    private static func isoDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    /// Fuzzy-match spoken attendee names to known contacts (by name/email), falling back
    /// to the raw name when there's no match. `contacts()` already comes back ranked by
    /// recency-weighted frequency, so the first match is the one you actually mail.
    private static func resolveAttendees(_ names: [String], engine: EngineModel) async -> [String] {
        guard !names.isEmpty else { return [] }
        let contacts = await engine.store.read { $0.contacts() }
        return names.map { name in
            let lower = name.lowercased()
            return contacts.first { $0.name.lowercased().contains(lower) || $0.email.lowercased().contains(lower) }?.email ?? name
        }
    }
}

/// Seed values for a drafted calendar event surfaced by the Bridge. Attendees are
/// resolved email addresses (with any unresolved names left as-is for the user to fix).
struct EventDraftSeed: Identifiable {
    let id = UUID()
    var title: String
    var start: Date
    var end: Date
    var location: String
    var attendees: [String]
}
