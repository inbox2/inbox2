import XCTest

/// The Vision Pro panel's meeting-card rules (the desktop's meetingAlerts.js).
final class MeetingReminderPlanTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_770_000_000)

    private func due(at minutesBefore: Double, leads: [Int] = [10, 0], fired: [String: Date] = [:],
                     snoozedUntil: Date? = nil) -> (lead: Int, keys: [String])? {
        MeetingReminderPlan.due(eventId: "e", start: start, leads: leads,
                                now: start.addingTimeInterval(-minutesBefore * 60),
                                fired: fired, snoozedUntil: snoozedUntil)
    }

    func testNothingBeforeTheFirstLead() { XCTAssertNil(due(at: 11)) }

    func testTenMinuteCardThenStartCard() {
        XCTAssertEqual(due(at: 9)?.lead, 10)
        XCTAssertEqual(due(at: 0, fired: ["e:10": start])?.lead, 0)
    }

    /// Opening the app mid-meeting shows the at-start card once and marks both leads.
    func testPassedLeadsCollapseToTheSmallest() {
        let d = due(at: -1)
        XCTAssertEqual(d?.lead, 0)
        XCTAssertEqual(Set(d?.keys ?? []), ["e:10", "e:0"])
    }

    func testNothingPastTheGrace() { XCTAssertNil(due(at: -6)) }

    /// Fired for an earlier start: the meeting moved, so it reminds again.
    func testMovedMeetingRemindsAgain() {
        XCTAssertEqual(due(at: 5, fired: ["e:10": start.addingTimeInterval(-3600)])?.lead, 10)
        XCTAssertNotNil(due(at: 5, fired: ["e:ignored": start.addingTimeInterval(3600)]))
    }

    func testIgnoredAndSnoozed() {
        XCTAssertNil(due(at: 5, fired: ["e:ignored": start]))
        XCTAssertNil(due(at: 5, snoozedUntil: start))
    }

    func testSnoozeRefiresButKeepsIgnore() {
        var fired = ["e:10": start, "e:ignored": start, "f:10": start]
        MeetingReminderPlan.unfire("e", in: &fired)
        XCTAssertEqual(Set(fired.keys), ["e:ignored", "f:10"])
    }

    func testLeadsFromRemindersElseDefault() {
        XCTAssertEqual(MeetingReminderPlan.leads([]), [10, 0])
        XCTAssertEqual(MeetingReminderPlan.leads([("popup", 15), ("email", 60), (nil, 500)]), [15])
    }

    func testLabelAndSummary() {
        XCTAssertEqual(MeetingReminderPlan.label(start: start, now: start.addingTimeInterval(-540)), "Meeting in 9 minutes")
        XCTAssertEqual(MeetingReminderPlan.label(start: start, now: start), "Starting now")
        XCTAssertEqual(MeetingReminderPlan.rsvpSummary(["accepted", "needsAction", "tentative", "accepted"]), "2 accepted · 1 tentative")
        XCTAssertEqual(MeetingReminderPlan.rsvpSummary(["needs_action"]), "1 attendee")
    }
}
