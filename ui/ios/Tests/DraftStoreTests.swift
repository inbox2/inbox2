import XCTest

@MainActor
final class DraftStoreTests: XCTestCase {
    /// A saved reply comes back as the same reply: its thread, its address and its files.
    func testAReplyKeepsItsThreadAndFiles() throws {
        let store = DraftStore()
        let id = UUID()
        defer { store.delete(id: id) }
        let file = ComposeDraft.Attachment(filename: "label.txt", mimeType: "text/plain", data: Data("orchard".utf8))
        let pending = ComposeDraft.Attachment.pending(filename: "big.pdf", mimeType: nil, download: .init(accountKey: "a", messageKey: "m", attachmentId: "1"))
        store.save(SavedDraft(id: id, to: "pim@orchard.test", conversationId: "c1", fromEmailOverride: "info@orchard.test", replyToMessageKey: "m1"),
                   files: [file, pending])

        let back = DraftStore().resume(try XCTUnwrap(DraftStore().drafts.first { $0.id == id }))
        XCTAssertEqual(back.storeId, id)
        XCTAssertEqual([back.conversationId, back.fromEmailOverride, back.replyToMessageKey], ["c1", "info@orchard.test", "m1"])
        XCTAssertEqual(back.attachments.map(\.data), [Data("orchard".utf8), nil])
        XCTAssertEqual(back.attachments.last?.download?.attachmentId, "1")

        store.delete(id: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: DraftStore.folder(id).path))
    }

    /// Drafts written before these fields existed still open.
    func testAnOldDraftStillDecodes() throws {
        let old = #"{"id":"\#(UUID().uuidString)","to":"","cc":"","bcc":"","subject":"Hi","body":"","savedAt":0}"#
        XCTAssertNil(try JSONDecoder().decode(SavedDraft.self, from: Data(old.utf8)).files)
    }
}
