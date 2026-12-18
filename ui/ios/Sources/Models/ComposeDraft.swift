import Foundation

/// A reply/forward/new-message prefill. Reply and Forward seed this from the open
/// conversation; a blank one is a fresh compose.
struct ComposeDraft: Identifiable {
    let id = UUID()
    /// Set when resuming a locally-saved draft, so save/send can update/remove it.
    var savedDraftId: UUID? = nil
    var fromAccountKey: String? = nil
    /// Set for a reply: the thread being answered — marked read once the reply is
    /// accepted. For an inbox2-domain reply it's also the thread the cloud send
    /// attaches to (routing itself keys off the from identity, not this).
    var conversationId: String? = nil
    var fromEmailOverride: String? = nil
    var to = ""
    var cc = ""
    var bcc = ""
    var subject = ""
    var body = ""
    /// Set for a reply: the local key of the message being replied to. The engine
    /// hydrates In-Reply-To/References (+ Gmail threadId) from it at send time so
    /// the reply threads for us and for every recipient.
    var replyToMessageKey: String? = nil
    /// Attachments to seed the composer with. Forward seeds *pending* ones (a
    /// `download` ref, no bytes) so the sheet opens instantly and ComposeView
    /// downloads them in-screen, showing a spinner and blocking Send until done.
    var attachments: [Attachment] = []
    /// Text nobody has seen yet (the voice agent wrote it): closing asks, even untouched.
    var unsaved = false
    /// What this message is saved under in Drafts.
    var storeId: UUID { savedDraftId ?? id }

    /// A seeded file: either resolved bytes, or a `download` ref to fetch
    /// in-screen. `forward(...)` builds the pending variant.
    struct Attachment: Identifiable {
        var id = UUID()
        let filename: String
        let mimeType: String?
        var data: Data? = nil
        var download: Download? = nil

        struct Download: Codable, Hashable {
            let accountKey: String
            let messageKey: String
            let attachmentId: String
        }

        /// A pending forward whose bytes haven't been downloaded yet.
        static func pending(filename: String, mimeType: String?, download: Download) -> Attachment {
            Attachment(filename: filename, mimeType: mimeType, data: nil, download: download)
        }
    }
}
