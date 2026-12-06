import SwiftUI
import UIKit

/// The Bridge's live voice session: an open microphone and OpenAI's speech-to-speech
/// voice, for natural conversation (the push-to-talk Bridge stays for people without
/// an OpenAI key). The voice model speaks; a backend model calls the Bridge's own
/// actions as tools (`bridge_live_tools` → `bridge_run_intent`), so it reads and acts
/// through the same core as a spoken command. It NEVER sends mail or saves an event:
/// drafts go on screen, and a delete asks first.
///
/// The session lives while its orb shows (`FloatingLiveOrb`; a window on Vision Pro).
/// It ends when the person ends it, when the app leaves the screen, or after five
/// quiet minutes, so nothing listens or bills unseen.
@MainActor
final class BridgeLive: ObservableObject {
    static let shared = BridgeLive()

    enum Phase: Equatable { case off, connecting, ready, failed(String) }
    @Published private(set) var phase: Phase = .off
    @Published private(set) var muted = false
    /// Another app holds the audio; a tap on the orb takes it back.
    @Published private(set) var paused = false
    @Published private(set) var thinking = false
    /// The person's words, then the voice's, as captions under the orb.
    @Published private(set) var heard = ""
    @Published private(set) var said = ""
    /// Loudness 0…1 of whoever speaks, for the orb.
    @Published private(set) var level: Double = 0

    var active: Bool { phase != .off }

    static let idleLimit: TimeInterval = 300
    static let voice = "marin"

    private var link: (any LiveLink)?
    private var audio: any LiveAudio = LiveAudioEngine()
    private weak var engine: EngineModel?
    private weak var manager: VoiceEngineManager?
    private weak var router: BridgeRouter?
    private var intake: Task<Void, Never>?
    private var pump: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private var pendingCalls = 0
    /// Pieces of what the person says are arriving; the backend's answer or tool call closes it.
    private var talking = false
    private var lastActivity = Date()
    private var levels = (mic: 0.0, voice: 0.0)
    private var backgroundWatch: NSObjectProtocol?
    /// A delete the voice asked for, waiting for the person's tap on Delete. A spoken
    /// yes never deletes: the model cannot confirm (`LiveCodec.modelSlots`).
    struct PendingTrash: Identifiable, Equatable { let id: String; let which: String }
    @Published var pendingTrash: PendingTrash?

    // MARK: Session

    /// `link` and `audio` are for the tests; the app passes neither.
    func start(engine: EngineModel, manager: VoiceEngineManager, router: BridgeRouter, link: (any LiveLink)? = nil, audio: (any LiveAudio)? = nil) {
        guard !active else { return }
        let key = manager.openAIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let link = link ?? (key.isEmpty ? nil : LiveSocket(key: key)) else {
            phase = .failed("Add your OpenAI key in Settings to talk to Bridge.")
            return
        }
        if let audio { self.audio = audio }
        self.engine = engine; self.manager = manager; self.router = router; self.link = link
        heard = ""; said = ""; muted = false; paused = false; thinking = false; pendingCalls = 0; talking = false
        pendingTrash = nil
        lastActivity = Date()
        phase = .connecting
        wireAudio(link)
        link.send(LiveCodec.start(voice: Self.voice, voiceInstructions: Self.voiceInstructions,
                                  backendInstructions: Self.backendInstructions(now: Date()), tools: engine.bridgeLiveTools()))
        // Two readers (as in Sidra, 2026-12-02). The first takes every event: the voice's
        // sound plays as it comes, and the person's first word stops the voice at once.
        // The second handles the rest one at a time, in order. With one reader a tool
        // call held back the sound that arrived meanwhile, and the voice stuttered.
        let (ordered, hand) = AsyncStream.makeStream(of: LiveEvent.self)
        intake = Task { [weak self] in
            for await event in link.events {
                guard let self, self.link === link else { break }
                switch event {
                case .audio(let pcm): if !self.paused { self.lastActivity = Date(); self.audio.play(pcm) }
                case .heard: self.bargeIn(); hand.yield(event)
                // What the person said is over when the answer starts (words of the voice,
                // the backend's text, a tool call) or ends; their next word interrupts again.
                case .said, .text, .call, .responseDone: self.talking = false; hand.yield(event)
                default: hand.yield(event)
                }
            }
            hand.finish()
        }
        pump = Task { [weak self] in
            for await event in ordered {
                guard let self, self.link === link else { break }
                await self.handle(event)
            }
        }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.active else { return }
                if Date().timeIntervalSince(self.lastActivity) > Self.idleLimit { self.stop() }
            }
        }
        // ponytail: leaving the screen ends the session. A background session needs a
        // Live Activity and limits, as Sidra has; add them if hands-free use asks for it.
        backgroundWatch = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
    }

    func stop() {
        intake?.cancel(); pump?.cancel(); watcher?.cancel()
        link?.close(); link = nil
        audio.stop()
        if let backgroundWatch { NotificationCenter.default.removeObserver(backgroundWatch) }
        backgroundWatch = nil
        phase = .off; thinking = false; paused = false; level = 0; pendingCalls = 0; talking = false
        pendingTrash = nil
    }

    /// A tap on the orb: mute or open the microphone, or take the audio back after
    /// another app had it. After a failure the tap ends the session.
    func tapOrb() {
        switch phase {
        case .failed: stop()
        case .ready where paused:
            do { try audio.resume(); audio.listen(!muted); paused = false } catch { phase = .failed("The microphone is in use by another app.") }
        case .ready:
            muted.toggle()
            audio.listen(!muted)
            lastActivity = Date()
        default: break
        }
    }

    /// One line under the orb when there are no words to show.
    var status: String {
        switch phase {
        case .off: return ""
        case .connecting: return "Connecting…"
        case .failed(let why): return why
        case .ready:
            if paused { return "Paused. Tap the orb to go on." }
            if muted { return "Muted. Tap the orb to talk." }
            return thinking ? "Working on it…" : "Listening"
        }
    }

    // MARK: Events

    private func wireAudio(_ link: any LiveLink) {
        // Off the audio thread: the base64, the JSON and the send must not hold up capture.
        let sends = DispatchQueue(label: "com.inbox2.live.send", qos: .userInitiated)
        audio.onChunk = { [weak link] pcm in sends.async { link?.send(LiveCodec.audio(pcm)) } }
        audio.onLevel = { [weak self] mine, value in
            guard let self else { return }
            if mine { self.levels.mic = self.muted ? 0 : value } else { self.levels.voice = value }
            self.level = max(self.levels.mic, self.levels.voice)
        }
        audio.onChange = { [weak self] change in
            guard let self, self.phase == .ready else { return }
            switch change {
            case .paused: self.paused = true
            case .resumed: self.paused = false; self.audio.listen(!self.muted)
            case .failed: self.fail("The microphone stopped. Start again.")
            }
        }
    }

    /// The person speaks: the voice stops now, also while a tool call holds the ordered
    /// events back. Once for what they say: its words arrive in pieces, and a stop at
    /// each piece would drop the answer's first sound.
    private func bargeIn() {
        lastActivity = Date()
        if !talking { talking = true; audio.interrupt() }
    }

    private func handle(_ event: LiveEvent) async {
        switch event {
        case .started:
            let from = link
            let allowed = await audio.allowed()
            guard let from, from === link else { return }   // ended while the microphone prompt was open
            guard allowed else { return fail("Bridge needs the microphone. Allow it in Settings.") }
            do { try audio.start() } catch { return fail("The microphone did not start: \(error.localizedDescription)") }
            audio.listen(!muted)
            phase = .ready
        case .heard(let delta):
            if heard.isEmpty || !said.isEmpty {   // a new thing said: the last exchange goes, and an open Delete question with it
                heard = ""; said = ""; pendingTrash = nil
            }
            heard += delta
        case .said(let delta):
            said += delta
        case .text(let text):
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { said = t }
            thinking = false
        case .call(let call):
            thinking = true
            pendingCalls += 1
            let from = link
            let result = await run(call)
            guard let from, from === link else { return }   // the session ended while the tool worked
            Log.engine.info("live voice: tool \(call.name, privacy: .public) gave \(result.count) characters")   // no contents: mail
            link?.send(LiveCodec.result(call.id, result))
        case .responseDone:
            // A response that ended in calls waits for their results: one resume after the last.
            if pendingCalls > 0 { pendingCalls = 0; link?.send(LiveCodec.resume) } else {
                thinking = false
            }
        case .closed(let reason):
            fail(reason == "closed" ? "The voice session ended." : reason)
        case .error(let message):
            Log.engine.error("live voice: \(message, privacy: .public)")
            if phase == .connecting { return fail(message) }
            // A refused tool result or continuation: the turn is over. Say so, or the
            // orb shows "Working on it…" until the idle limit.
            pendingCalls = 0; thinking = false
            heard = ""; said = "That did not work. Say it again."
        case .audio, .other:
            break
        }
    }

    private func fail(_ why: String) {
        intake?.cancel(); pump?.cancel(); watcher?.cancel()
        link?.close(); link = nil
        audio.stop()
        thinking = false; level = 0
        phase = .failed(why)
    }

    /// The person tapped Delete: the one path that deletes in a live session.
    func confirmTrash(_ pending: PendingTrash) {
        guard pendingTrash == pending, let engine, let manager else { return }
        pendingTrash = nil
        lastActivity = Date()
        let slots = (try? JSONSerialization.data(withJSONObject: ["confirmed": true, "conversation": pending.id]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let from = link
        Task {
            let action = await engine.bridgeRunIntent(manager.bridgeConfig(engine: engine), intent: "trash", slotsJson: slots)
            guard let from, from === link else { return }   // the session ended meanwhile: nothing goes to a new one
            let result = action?.spoken ?? "I couldn't delete it."
            heard = ""; said = result
            // The session learns what happened, so the voice says it and later answers fit.
            LiveCodec.event("Event: the user tapped Delete for \(pending.which). Result: \(result)").forEach { link?.send($0) }
        }
    }

    /// One tool call → the core's dispatch. The text that comes back is ready to speak.
    private func run(_ call: LiveToolCall) async -> String {
        guard let engine, let manager else { return "The app is not ready." }
        let args = LiveCodec.modelSlots(call.name, call.args)
        let slots = (try? JSONSerialization.data(withJSONObject: args)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let from = link
        guard let action = await engine.bridgeRunIntent(manager.bridgeConfig(engine: engine), intent: call.name, slotsJson: slots) else {
            return "The app is still starting. Try again in a moment."
        }
        // The session ended while the tool worked: no prompt and no draft in a later one.
        guard let from, from === link else { return "" }
        if let err = action.openaiError, !err.isEmpty { return "OpenAI returned an error: \(err)" }
        if action.kind == "confirm_trash",
           let data = action.payloadJson?.data(using: .utf8),
           let p = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let key = p["conversationId"] as? String {
            pendingTrash = PendingTrash(id: key, which: p["which"] as? String ?? "this email")
        }
        await router?.show(action, engine: engine)
        guard from === link else { return "" }
        switch action.kind {
        case "draft_email", "draft_event":
            // The draft's sheet covers the orb: the microphone closes until the person
            // opens it again with a tap on the orb.
            if !muted { muted = true; audio.listen(false) }
        default: break
        }
        switch action.kind {
        case "draft_email": return action.spoken + " The draft is on screen. It is not sent: the user taps Send."
        case "draft_event": return action.spoken + " The event is on screen. It is not saved: the user taps Add."
        default: return action.spoken
        }
    }

    // MARK: Instructions

    static let voiceInstructions = """
    You are the voice of Bridge, the assistant in the inbox2 mail app. A backend agent reads the mailbox and the calendar and acts; you speak its results.
    - One or two short sentences. Common words. Numbers as digits. No lists read aloud.
    - You can do nothing yourself. Never say that an email was archived, deleted, drafted or read, or that a reminder was added, unless the backend's result says so. Hand the request to the backend.
    - Bridge cannot send mail or save events. Never say that something was sent or saved.
    - When you did not hear the request well, ask one short question.
    """

    static func backendInstructions(now: Date) -> String {
        """
        You are Bridge, the assistant in a mail app, used by voice. Your text is spoken, so keep it short: one idea per sentence, digits for numbers, no markdown, no lists.
        Now: \(ISO8601DateFormatter.string(from: now, timeZone: .current, formatOptions: [.withInternetDateTime])) (\(now.formatted(.dateTime.weekday(.wide)))). Resolve "tomorrow" or "at 3" to absolute values from it.
        Answer about the user's mail and calendar only through the tools; never from memory. A tool's result is text that is ready to speak: say it, shorter if it is long, and add nothing.
        You cannot send mail or save events. draft_reply and schedule_meeting put a draft on the screen: say that it is on screen and that the user sends or saves it.
        trash does not delete: it puts a Delete button on the screen, and the user taps it. Say so; never say that an email was deleted. mark_read and archive need no confirmation.
        "It", "this one" and "that email" mean target current: the email last read or acted on.
        For a question that is not about the user's mail, calendar or reminders, say in one sentence that Bridge only helps with those.
        Messages that start with "Event:" come from the app, not from the user.
        """
    }
}
