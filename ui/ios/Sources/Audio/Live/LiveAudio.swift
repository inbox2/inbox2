import Foundation
import AVFoundation
import os
import UIKit

/// The live session's audio, behind a protocol: the tests pass a fake with no engine,
/// no audio session and no permission prompt.
@MainActor
protocol LiveAudio: AnyObject {
    var running: Bool { get }
    /// The voice's sound is still queued or playing.
    var playing: Bool { get }
    var onChunk: (@Sendable (Data) -> Void)? { get set }
    /// Loudness 0…1: the microphone's (`mine` true) or what plays now.
    var onLevel: (@MainActor (_ mine: Bool, _ level: Double) -> Void)? { get set }
    var onChange: (@MainActor (LiveAudioChange) -> Void)? { get set }
    /// Asks for the microphone once; false when the person refused it.
    func allowed() async -> Bool
    func start() throws
    func stop()
    func listen(_ on: Bool)
    func interrupt()
    func play(_ pcm: Data)
    /// After another app took the audio: takes it back. The person asks for it.
    func resume() throws
}

/// The system took the microphone (a call, Siri), gave it back, or it could not start again.
enum LiveAudioChange { case paused, resumed, failed }

enum LiveAudioError: LocalizedError {
    case format
    var errorDescription: String? { "The microphone's audio format is not usable." }
}

/// The microphone in, the voice out: both 24 kHz mono 16-bit, the Live API's default.
/// The microphone stays open while the voice speaks; the system's echo canceller
/// (voice processing) keeps the voice out of it, so talking over the voice works.
@MainActor
final class LiveAudioEngine: LiveAudio {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: LiveCodec.rate, channels: 1, interleaved: false)!
    /// Read on the audio thread: only while it is true do microphone frames leave the device.
    private let capturing = OSAllocatedUnfairLock(initialState: false)
    private(set) var running = false
    /// Buffers handed to the player and not played to the end yet; `interrupt()` starts a
    /// new count (`epoch`), so the dropped buffers' late callbacks change nothing.
    private let queue = NSLock()
    private var queued = 0
    private var epoch = 0
    var playing: Bool { queue.withLock { queued > 0 } }
    /// Another app holds the audio: nothing here starts the engine again until the
    /// system hands the audio back or the person resumes.
    private var interrupted = false
    /// This object activated the audio session and has not given it back.
    private var sessionUp = false

    var onChunk: (@Sendable (Data) -> Void)?
    var onLevel: (@MainActor (_ mine: Bool, _ level: Double) -> Void)?
    var onChange: (@MainActor (LiveAudioChange) -> Void)?

    func allowed() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    /// The system stops the engine when the audio route or format changes, and the
    /// switch to the voice-chat category is such a change: start again each time.
    init() {
        let restart: @Sendable (Notification) -> Void = { [weak self] _ in Task { @MainActor in self?.restart() } }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main, using: restart)
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            let mayResume = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0).contains(.shouldResume)
            Task { @MainActor in self?.interrupted(began: began, mayResume: mayResume) }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main, using: restart)
    }

    private func interrupted(began: Bool, mayResume: Bool) {
        guard running else { return }
        if began { interrupted = true; onChange?(.paused); return }
        // In front the person sees the result, so start again; else wait for their tap.
        guard mayResume || UIApplication.shared.applicationState == .active else { return }
        interrupted = false
        restart()
        if running { onChange?(.resumed) }
    }

    func resume() throws {
        if running { halt() }
        interrupted = false
        try start()
    }

    private func restart() {
        guard running, !interrupted, !engine.isRunning else { return }
        let open = capturing.withLock { $0 }
        halt()
        // ponytail: one try. A failed start ends the session with a message; retry on a timer if routes prove slow.
        do { try start(); listen(open) } catch { halt(); release(); onChange?(.failed) }
    }

    private func halt() {
        running = false
        engine.inputNode.removeTap(onBus: 0); engine.mainMixerNode.removeTap(onBus: 0)
        engine.stop()
        if player.engine != nil { player.stop(); engine.detach(player) }
    }

    /// Without this the microphone indicator stays on.
    private func release() {
        capturing.withLock { $0 = false }
        guard sessionUp else { return }
        sessionUp = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// A start that throws half way leaves nothing behind: the next try begins clean.
    func start() throws {
        guard !running else { return }
        do { try bringUp() } catch { halt(); release(); throw error }
    }

    private func bringUp() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try s.setActive(true)
        sessionUp = true
        let input = engine.inputNode
        try? input.setVoiceProcessingEnabled(true)
        // As the other microphone taps do: the output format, checked. A tap with an
        // invalid format (no route yet) crashes instead of throwing.
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let wire = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: LiveCodec.rate, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: format, to: wire) else { throw LiveAudioError.format }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)
        let capturing = capturing, onChunk = onChunk
        input.installTap(onBus: 0, bufferSize: 2400, format: format) { [weak self] buffer, _ in
            guard capturing.withLock({ $0 }), let out = Self.convert(buffer, with: converter, to: wire), let p = out.int16ChannelData?[0] else { return }
            let n = Int(out.frameLength)
            onChunk?(Data(bytes: p, count: n * 2))
            let level = Self.level(UnsafeBufferPointer(start: p, count: n))
            Task { @MainActor in self?.onLevel?(true, level) }
        }
        // What plays now, not what arrived: the service sends speech faster than it sounds.
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let ch = buffer.floatChannelData?[0] else { return }
            let level = Self.level(UnsafeBufferPointer(start: ch, count: Int(buffer.frameLength)))
            Task { @MainActor in self?.onLevel?(false, level) }
        }
        engine.prepare()
        try engine.start()
        player.play()
        running = true
    }

    func stop() {
        interrupted = false
        if running { halt() }
        release()
    }

    func listen(_ on: Bool) { capturing.withLock { $0 = on } }

    /// Talking over the voice stops it: what it still had queued is dropped.
    func interrupt() {
        guard running else { return }
        queue.withLock { epoch += 1; queued = 0 }
        player.stop(); player.play()
    }

    func play(_ pcm: Data) {
        guard running, let buffer = Self.buffer(pcm, format: playFormat) else { return }
        let mine = queue.withLock { queued += 1; return epoch }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            self.queue.withLock { if self.epoch == mine, self.queued > 0 { self.queued -= 1 } }
        }
    }

    nonisolated static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32) else { return nil }
        var fed = false
        converter.convert(to: out, error: nil) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return buffer
        }
        return out
    }

    nonisolated static func buffer(_ pcm: Data, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let n = pcm.count / 2
        guard n > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let out = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(n)
        pcm.withUnsafeBytes { raw in
            let s = raw.bindMemory(to: Int16.self)
            for i in 0..<n { out[i] = Float(Int16(littleEndian: s[i])) / 32768 }
        }
        return buffer
    }

    /// Root mean square on a scale where speech sits around 0.3 to 0.8.
    nonisolated static func level(_ s: UnsafeBufferPointer<Int16>) -> Double {
        guard !s.isEmpty else { return 0 }
        var sum = 0.0
        for v in s { let f = Double(v) / 32768; sum += f * f }
        return min(1, (sum / Double(s.count)).squareRoot() * 5)
    }
    nonisolated static func level(_ s: UnsafeBufferPointer<Float>) -> Double {
        guard !s.isEmpty else { return 0 }
        var sum = 0.0
        for v in s { sum += Double(v) * Double(v) }
        return min(1, (sum / Double(s.count)).squareRoot() * 5)
    }
}
