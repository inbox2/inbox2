import XCTest

/// Which provider gets mail text (Sources/Models/DataUse.swift).
final class DataUseTests: XCTestCase {
    private func openAI(picked: Bool = false, chosen: Bool, key: Bool, ready: Bool) -> Bool {
        AiTextLane.usesOpenAI(pickedOpenAI: picked, chosen: chosen, hasKey: key, onDeviceReady: ready)
    }

    func testAnOnDeviceChoiceNeverGoesToOpenAI() {
        XCTAssertFalse(openAI(chosen: true, key: true, ready: false))
        XCTAssertFalse(openAI(chosen: true, key: true, ready: true))
    }

    func testNoChoiceUsesOpenAIOnlyWithAKeyAndNoWorkingModel() {
        XCTAssertTrue(openAI(chosen: false, key: true, ready: false))
        XCTAssertFalse(openAI(chosen: false, key: true, ready: true))
        XCTAssertFalse(openAI(chosen: false, key: false, ready: false))
    }

    func testAnOpenAIChoiceNeedsAKey() {
        XCTAssertTrue(openAI(picked: true, chosen: true, key: true, ready: true))
        XCTAssertFalse(openAI(picked: true, chosen: true, key: false, ready: true))
    }

    func testRecipientsFollowTheConfiguration() {
        XCTAssertEqual(AiTextLane.recipients(openAI: false, jev: false), ["Nobody. Mail text stays on this phone."])
        XCTAssertEqual(AiTextLane.recipients(openAI: true, jev: true).count, 2)
        XCTAssertTrue(AiTextLane.recipients(openAI: false, jev: true)[0].hasPrefix("TypeSafe"))
    }

    func testGooglesSentenceIsWordForWord() {
        XCTAssertEqual(LegalCopy.googleLimitedUse, "inbox2's use and transfer of information received from Google APIs to any other app will adhere to the Google API Services User Data Policy, including the Limited Use requirements.")
        XCTAssertTrue(LegalCopy.googleLimitedUse.contains(LegalCopy.googlePolicyName))
    }
}
