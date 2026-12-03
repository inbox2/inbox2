import Foundation

/// When a meeting reminder card goes up, and when it goes up again: the Swift port
/// of the desktop's `ui/web/src/lib/meetingAlerts.js`, used by Apple Vision Pro's
/// command panel (docs/Vision-Pro.md). Pure, so the rules have a test
/// (`MeetingReminderPlanTests`); `MeetingReminders` is the wiring around it.
///
/// `fired` maps "<eventId>:<lead>" (and "<eventId>:ignored") to the event's start,
/// persisted so a relaunch at 10:29 does not replay the 10:20 card. A key only counts
/// for the start it was fired at: a meeting that moves gets its reminders again.
enum MeetingReminderPlan {
    /// Lead times in minutes when an event has no reminders of its own (every
    /// channel event: the providers do not sync their reminder rows).
    static let defaultLeads = [10, 0]
    /// Past this much after the start nothing fires, and a shown card goes.
    static let startGrace: TimeInterval = 5 * 60
    static let snooze: TimeInterval = 5 * 60
    /// The scan reads two hours ahead, so a longer lead cannot fire on time.
    static let maxLead = 120
    /// Keys for meetings older than this are swept.
    static let keep: TimeInterval = 6 * 3600

    /// The event's own popup reminders, else the defaults.
    static func leads(_ reminders: [(method: String?, minutesBefore: Int?)]) -> [Int] {
        let mins = reminders
            .filter { ($0.method ?? "popup") == "popup" }
            .compactMap(\.minutesBefore)
            .filter { (0...maxLead).contains($0) }
        return mins.isEmpty ? defaultLeads : Array(Set(mins)).sorted()
    }

    /// Which lead is due now, if any. Every passed lead counts as spent; the smallest
    /// is the one shown (closest to the start), the others are marked fired.
    static func due(eventId: String, start: Date, leads: [Int], now: Date,
                    fired: [String: Date], snoozedUntil: Date?) -> (lead: Int, keys: [String])? {
        if now >= start.addingTimeInterval(startGrace) { return nil }
        func spent(_ key: String) -> Bool { fired[key].map { abs($0.timeIntervalSince(start)) < 1 } ?? false }
        if spent("\(eventId):ignored") { return nil }
        if let until = snoozedUntil, now < until { return nil }
        let passed = leads.filter { now >= start.addingTimeInterval(-Double($0) * 60) && !spent("\(eventId):\($0)") }
        guard let lead = passed.min() else { return nil }
        return (lead, passed.map { "\(eventId):\($0)" })
    }

    /// Drop keys for meetings that are well over. Returns whether anything changed.
    static func sweep(_ fired: inout [String: Date], now: Date) -> Bool {
        let old = fired.filter { now.timeIntervalSince($0.value) > keep }.map(\.key)
        old.forEach { fired.removeValue(forKey: $0) }
        return !old.isEmpty
    }

    /// Snooze: un-fire the event's leads so the next scan after the snooze re-fires it.
    static func unfire(_ eventId: String, in fired: inout [String: Date]) {
        fired.keys.filter { $0.hasPrefix("\(eventId):") && !$0.hasSuffix(":ignored") }
            .forEach { fired.removeValue(forKey: $0) }
    }

    /// "Meeting in 9 minutes" → "Starting now".
    static func label(start: Date, now: Date) -> String {
        let mins = Int((start.timeIntervalSince(now) / 60).rounded())
        if mins <= 0 { return "Starting now" }
        if mins == 1 { return "Meeting in 1 minute" }
        if mins < 60 { return "Meeting in \(mins) minutes" }
        let hours = Int((Double(mins) / 60).rounded())
        return "Meeting in \(hours) hour\(hours == 1 ? "" : "s")"
    }

    /// Who is coming: "5 accepted · 1 tentative", else a head count.
    static func rsvpSummary(_ statuses: [String?]) -> String? {
        guard !statuses.isEmpty else { return nil }
        var counts: [String: Int] = [:]
        for raw in statuses {
            // Providers say "needsAction"/"accepted"; Rails says "needs_action".
            let s = (raw ?? "").replacingOccurrences(of: "([a-z])([A-Z])", with: "$1_$2", options: .regularExpression).lowercased()
            if ["accepted", "tentative", "declined"].contains(s) { counts[s, default: 0] += 1 }
        }
        let parts = ["accepted", "tentative", "declined"].compactMap { k in counts[k].map { "\($0) \(k)" } }
        return parts.isEmpty ? "\(statuses.count) attendee\(statuses.count == 1 ? "" : "s")" : parts.joined(separator: " · ")
    }
}
