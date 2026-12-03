#if os(visionOS)
import SwiftUI
import AudioToolbox

/// A meeting about to start, as a card on Apple Vision Pro's command panel: the
/// desktop's meeting reminder (`useMeetingReminders`) for both calendars, the
/// channel calendar in SQLite and the MX calendar from Rails.
struct MeetingCard: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    /// Place · organizer · who is coming.
    let line: String?
    let meeting: EventMeeting?
    /// The MX org it came from; nil for the channel calendar. Reconciled only when
    /// that org's fetch worked.
    let orgId: String?
}

/// Reads both calendars every 30 seconds while the app runs and raises a card at
/// each lead time (`MeetingReminderPlan`: the event's own reminders, else 10 minutes
/// and at the start). A card stays until Join, Snooze, Ignore or ×, and goes by
/// itself five minutes into the meeting.
@MainActor
final class MeetingReminders: ObservableObject {
    static let shared = MeetingReminders()

    @Published private(set) var cards: [MeetingCard] = []
    /// Bumps on every new card, so the main window can bring the panel back.
    @Published private(set) var raised = 0

    private static let firedKey = "inbox2_meeting_alerts_fired"
    private static let horizon: TimeInterval = 2 * 3600
    private var fired: [String: Date]
    private var snoozedUntil: [String: Date] = [:]

    private init() {
        let raw = UserDefaults.standard.dictionary(forKey: Self.firedKey) as? [String: Double] ?? [:]
        fired = raw.mapValues(Date.init(timeIntervalSince1970:))
    }

    func run(engine: EngineModel) async {
        while !Task.isCancelled {
            await tick(engine: engine)
            try? await Task.sleep(for: .seconds(30))
        }
    }

    func tick(engine: EngineModel, now: Date = Date()) async {
        let from = now.addingTimeInterval(-MeetingReminderPlan.startGrace), to = now.addingTimeInterval(Self.horizon)
        var events: [(event: CalendarEvent, leads: [Int], orgId: String?)] = []

        let local = await engine.store.read { $0.upcomingEvents(fromISO: isoLocalInternet.string(from: from)) }
        let mine = Set(engine.accounts.map { $0.email.lowercased() })
        for e in local where !e.allDay {
            guard let s = e.start, s >= from, s <= to else { continue }
            // A meeting you declined does not get a card (as the iPhone's alarm).
            if let me = e.attendees.first(where: { mine.contains(($0.email ?? "").lowercased()) }),
               me.responseStatus == "declined" { continue }
            events.append((e, MeetingReminderPlan.defaultLeads, nil))
        }
        let mx = await CloudSession.shared.calendarEvents(from: from, to: to)
        for m in mx.events where m.allDay != true && m.status != CalendarStatusValue.eventCancelled
            && m.myResponseStatus != "declined" {
            let e = Self.event(m)
            guard let s = e.start, s >= from, s <= to else { continue }
            events.append((e, MeetingReminderPlan.leads((m.reminders ?? []).map { ($0.method, $0.minutesBefore) }), m.orgId))
        }

        // Shown cards follow the calendar: a meeting cancelled, declined or moved since
        // its card went up loses it (a moved one gets a fresh card at its new leads).
        // An MX card is left alone when its org could not be read this time.
        let starts = Dictionary(events.map { ($0.event.id, $0.event.start) }, uniquingKeysWith: { a, _ in a })
        let stale = cards.filter { c in
            if let org = c.orgId, mx.failed.contains(org) { return false }
            guard let s = starts[c.id] ?? nil else { return true }
            return abs(s.timeIntervalSince(c.start)) >= 1
        }.map(\.id)
        if !stale.isEmpty { withAnimation(.spring(duration: 0.35)) { cards.removeAll { stale.contains($0.id) } } }

        var changed = MeetingReminderPlan.sweep(&fired, now: now)
        for (e, leads, orgId) in events {
            guard let s = e.start,
                  let due = MeetingReminderPlan.due(eventId: e.id, start: s, leads: leads, now: now,
                                                    fired: fired, snoozedUntil: snoozedUntil[e.id]) else { continue }
            due.keys.forEach { fired[$0] = s }
            changed = true
            show(Self.card(e, start: s, orgId: orgId))
        }
        if changed { save() }
        let over = cards.filter { now >= $0.start.addingTimeInterval(MeetingReminderPlan.startGrace) }.map(\.id)
        if !over.isEmpty { withAnimation(.spring(duration: 0.35)) { cards.removeAll { over.contains($0.id) } } }
    }

    // MARK: Actions

    func join(_ card: MeetingCard, open: OpenURLAction) {
        guard let url = card.meeting?.url else { return }
        open(url)
        remove(card)
    }

    /// "Remind me again in 5 minutes": the next scan after that re-raises it.
    func snooze(_ card: MeetingCard) {
        snoozedUntil[card.id] = Date().addingTimeInterval(MeetingReminderPlan.snooze)
        MeetingReminderPlan.unfire(card.id, in: &fired)
        save()
        remove(card)
    }

    /// No more cards for this meeting, the at-start one included.
    func ignore(_ card: MeetingCard) {
        fired["\(card.id):ignored"] = card.start
        save()
        remove(card)
    }

    func remove(_ card: MeetingCard) {
        withAnimation(.spring(duration: 0.35)) { cards.removeAll { $0.id == card.id } }
    }

    #if DEBUG
    /// `-inbox2.panelDemo YES`: one made-up meeting eight minutes out.
    func fillDemo() {
        let start = Date().addingTimeInterval(8 * 60 + 20)
        let f = ISO8601DateFormatter()
        let e = CalendarEvent(id: "evt_demo", accountKey: "", title: "Weekly sync: Shipyard launch",
                              startAt: f.string(from: start), endAt: f.string(from: start.addingTimeInterval(1800)),
                              allDay: false, location: "https://meet.google.com/abc-defg-hij", organizerName: "Mira Holt",
                              detail: nil, calendarColorHex: nil, calendarName: nil,
                              metadataJSON: #"{"attendees":[{"responseStatus":"accepted"},{"responseStatus":"accepted"},{"responseStatus":"tentative"}]}"#)
        show(Self.card(e, start: start, orgId: nil), sound: false)
    }
    #endif

    // MARK: Private

    private func show(_ card: MeetingCard, sound: Bool = true) {
        withAnimation(.spring(duration: 0.35)) {
            cards.removeAll { $0.id == card.id }
            cards.insert(card, at: 0)
        }
        raised += 1
        if sound, UserDefaults.standard.object(forKey: NotificationManager.soundKey) as? Bool ?? true {
            AudioServicesPlaySystemSound(1005)   // the system "alarm" tone, not the mail one
        }
    }

    private func save() {
        UserDefaults.standard.set(fired.mapValues(\.timeIntervalSince1970), forKey: Self.firedKey)
    }

    private static func card(_ e: CalendarEvent, start: Date, orgId: String?) -> MeetingCard {
        let meeting = e.meeting
        // A conference link as the location is noise: Join already opens it.
        let place = (e.location == meeting?.url.absoluteString) ? nil : e.location
        let who = MeetingReminderPlan.rsvpSummary(e.attendees.map(\.responseStatus))
        let line = [place, e.organizerName, who].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return MeetingCard(id: e.id, title: e.title, start: start, end: e.end ?? start,
                           line: line.isEmpty ? nil : line, meeting: meeting, orgId: orgId)
    }

    /// An MX event as a `CalendarEvent`, so the join-link detection and attendee
    /// parsing are the channel calendar's.
    private static func event(_ m: CloudCalendarEvent) -> CalendarEvent {
        let attendees = (m.attendees ?? []).map { ["email": $0.email ?? "", "name": $0.name ?? "", "responseStatus": $0.responseStatus ?? ""] }
        let meta = (try? JSONSerialization.data(withJSONObject: ["attendees": attendees])).map { String(decoding: $0, as: UTF8.self) }
        return CalendarEvent(id: m.id, accountKey: "", title: m.title ?? "(No title)", startAt: m.startAt,
                             endAt: m.endAt ?? m.startAt, allDay: false, location: m.location,
                             organizerName: m.organizerName, detail: m.description,
                             calendarColorHex: nil, calendarName: nil, metadataJSON: meta)
    }
}

/// The desktop meeting card (MeetingAlert's MeetingDetail/MeetingActions) on visionOS
/// glass: the call's logo, "Meeting in 9 minutes" as a tag (amber, red at the start),
/// the title, a live countdown with "to start · time · provider", who is coming,
/// then Join (when there is a link), Snooze 5m and Ignore.
struct PanelMeetingCard: View {
    let card: MeetingCard
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var chrome: ChromeModel
    @ObservedObject private var reminders = MeetingReminders.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in content(now: ctx.date) }
    }

    private func content(now: Date) -> some View {
        let started = now >= card.start
        let tone = started ? theme.palette.statusDangerText : theme.palette.accentAmber
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let clock = "\(card.start.formatted(date: .omitted, time: .shortened)) – \(card.end.formatted(date: .omitted, time: .shortened))"
        let when = card.meeting.map { "\(clock) · \($0.label)" } ?? clock
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s2) {
                glyph
                Text(MeetingReminderPlan.label(start: card.start, now: now).uppercased())
                    .font(AppFont.xs3(.bold))
                    .tracking(0.7)
                    .foregroundStyle(tone.inkOnTop)
                    .padding(.horizontal, Space.s2)
                    .padding(.vertical, Space.s1 / 2)
                    .background(tone, in: Capsule())
                Spacer(minLength: Space.s2)
                Button { reminders.remove(card) } label: {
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
            Divider()
            Text(card.title)
                .font(AppFont.title3)
                .lineLimit(2)
                .padding(.horizontal, Space.s4)
                .padding(.top, Space.s3)
            VStack(alignment: .leading, spacing: Space.s1) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Group {
                        if started { Text("Started") } else { Text(timerInterval: now...card.start, countsDown: true) }
                    }
                    .font(AppFont.xl)
                    .monospacedDigit()
                    Text(started ? when : "to start · \(when)").font(AppFont.xs2).foregroundStyle(.secondary).lineLimit(1)
                }
                if let line = card.line {
                    Text(line).font(AppFont.xs).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(.horizontal, Space.s4)
            .padding(.top, Space.s1)
            .padding(.bottom, Space.s3)
            HStack(spacing: Space.s2) {
                if card.meeting != nil {
                    Button { reminders.join(card, open: openURL) } label: { joinLabel }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .tint(theme.palette.accentWarning)
                }
                // Once it has started a snooze would land past the cutoff and never
                // come back, so the started card offers only Join and Ignore.
                if !started {
                    Button { reminders.snooze(card) } label: { Label("Snooze 5m", systemImage: "clock.arrow.circlepath") }
                }
                Button { reminders.ignore(card) } label: { Label("Ignore", systemImage: "nosign") }
                Button { openCalendar() } label: { Image(systemName: "calendar") }
                    .buttonBorderShape(.circle)
                    .help("Open calendar")
                    .accessibilityLabel("Open calendar")
                Spacer(minLength: 0)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(nil)
            .padding([.horizontal, .bottom], Space.s3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [tone, tone.mix(with: .white, by: 0.45)], startPoint: .leading, endPoint: .trailing)
                .frame(height: 3)
                .shadow(color: tone.opacity(0.6), radius: 6)
        }
        .clipShape(shape)
        .glassBackgroundEffect(in: shape)
        .contentShape(.hoverEffect, shape)
        .hoverEffect(.highlight)
        .contentShape(shape)
        // The card itself opens the calendar, as clicking the desktop card opens the event.
        .onTapGesture { openCalendar() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(MeetingReminderPlan.label(start: card.start, now: now)): \(card.title)")
        .accessibilityAction(named: "Open calendar") { openCalendar() }
    }

    private func openCalendar() {
        chrome.showCalendar = true
        openWindow(id: "main")
    }

    /// The call's brand mark on a light tile, else a calendar glyph.
    private var glyph: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Color.unifiedLogoTile)
            .frame(width: 20, height: 20)
            .overlay {
                if let logo = card.meeting?.logo, let ui = BundledImage.named(logo) {
                    Image(uiImage: ui).resizable().scaledToFit().padding(3)
                } else {
                    Image(systemName: "calendar").font(AppFont.xs3(.semibold)).foregroundStyle(.black)
                }
            }
    }

    private var joinLabel: some View {
        HStack(spacing: Space.s1) {
            if let logo = card.meeting?.logo, let ui = BundledImage.named(logo) {
                Image(uiImage: ui).resizable().scaledToFit().frame(width: 16, height: 16)
            } else {
                Image(systemName: "video")
            }
            Text("Join")
        }
        .foregroundStyle(theme.palette.accentWarning.inkOnTop)
    }
}
#endif
