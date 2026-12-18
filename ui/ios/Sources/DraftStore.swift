import SwiftUI

/// A locally-saved compose draft. External-channel drafts are local on the desktop
/// too (the core has no mail save-draft path), so iOS persists them on-device and
/// they survive app restarts.
struct SavedDraft: Identifiable, Codable, Hashable {
    var id = UUID()
    var fromAccountKey: String?
    var to = ""
    var cc = ""
    var bcc = ""
    var subject = ""
    var body = ""
    var savedAt = Date()
    // Optional: drafts saved by older versions have none of these.
    /// The thread a reply belongs to, the message it answers and the address it goes from.
    var conversationId: String? = nil
    var fromEmailOverride: String? = nil
    var replyToMessageKey: String? = nil
    var files: [File]? = nil

    /// A file on the draft. Its bytes are on disk (`DraftStore.folder`), or still to download.
    struct File: Codable, Hashable {
        var id: UUID
        var filename: String
        var mimeType: String?
        var download: ComposeDraft.Attachment.Download?
    }

    var titleLine: String { subject.isEmpty ? "(No subject)" : subject }
    var previewLine: String {
        let recip = to.isEmpty ? "No recipient" : "To: \(to)"
        let snippet = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return snippet.isEmpty ? recip : "\(recip) · \(snippet.prefix(60))"
    }
}

/// Persists local drafts to UserDefaults (JSON). Injected via the environment;
/// ComposeView writes, the Drafts folder lists.
@MainActor
final class DraftStore: ObservableObject {
    @Published private(set) var drafts: [SavedDraft] = []
    private static let key = "inbox2_drafts"

    init() { load() }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.key),
              let arr = try? JSONDecoder().decode([SavedDraft].self, from: data) else { return }
        drafts = arr.sorted { $0.savedAt > $1.savedAt }
    }

    /// Where a draft's files are kept.
    nonisolated static func folder(_ id: UUID) -> URL {
        URL.applicationSupportDirectory.appending(path: "drafts/\(id.uuidString)")
    }

    /// Insert or update a draft (stamped with the current time), newest first.
    func save(_ draft: SavedDraft, files: [ComposeDraft.Attachment] = []) {
        var copy = draft
        let dir = Self.folder(draft.id)
        copy.files = files.compactMap { f in
            let url = dir.appending(path: f.id.uuidString)
            if let data = f.data, !FileManager.default.fileExists(atPath: url.path) {
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try data.write(to: url, options: .atomic)
                } catch {
                    Log.action.error("draft file not saved: \(error.localizedDescription, privacy: .public)")
                    return nil
                }
            }
            return .init(id: f.id, filename: f.filename, mimeType: f.mimeType, download: f.data == nil ? f.download : nil)
        }
        copy.savedAt = Date()
        if let i = drafts.firstIndex(where: { $0.id == draft.id }) {
            drafts[i] = copy
        } else {
            drafts.append(copy)
        }
        persist()
        Log.action.info("saved draft \(copy.id.uuidString, privacy: .public)")
    }

    /// The saved draft, ready for compose.
    func resume(_ d: SavedDraft) -> ComposeDraft {
        ComposeDraft(savedDraftId: d.id, fromAccountKey: d.fromAccountKey, conversationId: d.conversationId,
                     fromEmailOverride: d.fromEmailOverride, to: d.to, cc: d.cc, bcc: d.bcc, subject: d.subject, body: d.body,
                     replyToMessageKey: d.replyToMessageKey,
                     attachments: (d.files ?? []).compactMap { f in
                         let data = try? Data(contentsOf: Self.folder(d.id).appending(path: f.id.uuidString))
                         guard data != nil || f.download != nil else { return nil }
                         return .init(id: f.id, filename: f.filename, mimeType: f.mimeType, data: data, download: data == nil ? f.download : nil)
                     })
    }

    func delete(id: UUID) {
        try? FileManager.default.removeItem(at: Self.folder(id))
        drafts.removeAll { $0.id == id }
        persist()
        Log.action.info("deleted draft \(id.uuidString, privacy: .public)")
    }

    private func persist() {
        drafts.sort { $0.savedAt > $1.savedAt }
        if let data = try? JSONEncoder().encode(drafts) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
