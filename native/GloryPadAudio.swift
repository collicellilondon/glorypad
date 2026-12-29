// Shared native AVAudioEngine mixer for the device and hardware-free PCM QA.
import Foundation
import Darwin
import UIKit
import AVFoundation
import Capacitor

@MainActor func gloryPadRootViewController() -> UIViewController {
    #if targetEnvironment(simulator)
    if ProcessInfo.processInfo.arguments.contains("--glorypad-audio-offline-qa") {
        return GloryPadOfflineQAViewController()
    }
    #endif
    return GloryPadBridgeViewController()
}

final class GloryPadBridgeViewController: CAPBridgeViewController {
    override func capacitorDidLoad() {
        super.capacitorDidLoad()
        bridge?.registerPluginInstance(GloryPadAudioPlugin())
    }
}

private func audioError(_ message: String) -> NSError {
    NSError(domain: "GloryPadAudioEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

private func padURL(_ relative: String) -> URL? {
    let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
    let folders: Set<String> = ["pads-foundations", "pads-organic", "pads-studio", "pads-warm"]
    guard parts.count == 3, parts[0] == "assets", folders.contains(String(parts[1])),
          String(parts[2]).range(of: #"^[A-G][#bs]?\.m4a$"#, options: .regularExpression) != nil,
          let root = Bundle.main.resourceURL else { return nil }
    let url = root.appendingPathComponent("public", isDirectory: true)
        .appendingPathComponent(relative, isDirectory: false)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
}

private struct GainEnvelope {
    var from: Float
    var target: Float
    var start: TimeInterval
    var end: TimeInterval

    init(_ value: Float, at time: TimeInterval) {
        from = value; target = value; start = time; end = time
    }

    func value(at time: TimeInterval) -> Float {
        if time >= end || end <= start { return target }
        if time <= start { return from }
        let t = Float((time - start) / (end - start))
        let smooth = t * t * t * (t * (t * 6 - 15) + 10)
        return from + (target - from) * smooth
    }

    mutating func retarget(_ value: Float, duration: TimeInterval, at time: TimeInterval) {
        from = self.value(at: time)
        target = value
        start = time
        end = time + max(0, duration)
    }
}

// A fixed-size native PCM ring. Only the local AAC reader decodes chunks;
// the entire file is never loaded into memory. Queue replenishment uses
// the actual native player timeline, on the same serial worker in both modes.
private final class PadVoice {
    static let chunkFrames: AVAudioFrameCount = 32768
    static let slotCount = 12
    static let seamSeconds: Double = 0.015
    let id = UUID()
    let node = AVAudioPlayerNode()
    let mixer = AVAudioMixerNode()
    let url: URL
    private var file: AVAudioFile
    let slots: [AVAudioPCMBuffer]
    private var free: [AVAudioPCMBuffer]
    private var queued: [(buffer: AVAudioPCMBuffer, endFrame: AVAudioFramePosition)] = []
    private var scheduledFrames: AVAudioFramePosition = 0
    private var lastRendered: AVAudioFramePosition = 0
    var envelope: GainEnvelope
    var retiring = false
    private(set) var loopReads = 0
    private(set) var refillCount = 0
    private let audit: Bool
    private var firstDigest: UInt64?
    private var seamHead: [[Float]] = []
    private var lastLoopStart: AVAudioFramePosition = 0
    private(set) var exactHeadMatches = 0
    private(set) var exactBoundaryMatches = 0
    private(set) var mismatches = 0

    // Diagnostics only: hash all channels, bit for bit, of the exact
    // first scheduled PCM block, and verify it after each decoder reopen.
    private func digest(_ buffer: AVAudioPCMBuffer) -> UInt64 {
        guard let channels = buffer.floatChannelData else { return 0 }
        var hash: UInt64 = 14695981039346656037
        for c in 0..<Int(buffer.format.channelCount) {
            for i in 0..<Int(buffer.frameLength) {
                hash = (hash ^ UInt64(channels[c][i].bitPattern)) &* 1099511628211
            }
        }
        return (hash ^ UInt64(buffer.frameLength)) &* 1099511628211
    }

    init(url: URL, at time: TimeInterval, audit: Bool) throws {
        self.audit = audit
        let reader = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard reader.length > 0, reader.processingFormat.channelCount > 0,
              reader.processingFormat.channelCount <= 2 else { throw audioError("Invalid packaged PCM format") }
        self.url = url
        file = reader
        var pool: [AVAudioPCMBuffer] = []
        pool.reserveCapacity(Self.slotCount)
        for _ in 0..<Self.slotCount {
            guard let b = AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: Self.chunkFrames) else {
                throw audioError("Cannot allocate streaming PCM slot")
            }
            pool.append(b)
        }
        slots = pool
        free = pool
        envelope = GainEnvelope(0, at: time)
    }

    var format: AVAudioFormat { file.processingFormat }
    var duration: TimeInterval { Double(file.length) / format.sampleRate }
    var pcmBytes: Int { slots.count * Int(Self.chunkFrames) * Int(format.channelCount) * MemoryLayout<Float>.size }
    var queuedSeconds: TimeInterval { Double(max(0, scheduledFrames-lastRendered)) / format.sampleRate }

    private func renderedFramePosition() -> AVAudioFramePosition {
        guard let nodeTime = node.lastRenderTime,
              nodeTime.isSampleTimeValid || nodeTime.isHostTimeValid,
              let playerTime = node.playerTime(forNodeTime: nodeTime),
              playerTime.isSampleTimeValid, playerTime.sampleRate > 0 else { return lastRendered }
        let position = max(0, AVAudioFramePosition(Double(playerTime.sampleTime) * format.sampleRate / playerTime.sampleRate))
        return max(lastRendered, position)
    }

    // Preserve the original loop duration and every sample outside the
    // final 15 ms. Blend only the tail with the reversed opening edge so
    // its last frame equals the first frame exactly, without a silence
    // dip, gain restart, extra sample, or trimming. Source assets stay
    // untouched. A cosine envelope is C1-continuous at both ends.
    private func smoothSeam(_ buffer: AVAudioPCMBuffer, sourceStart: AVAudioFramePosition) {
        guard let channels = buffer.floatChannelData else { return }
        let edge = max(2, Int(format.sampleRate * Self.seamSeconds))
        let n = Int(buffer.frameLength)
        let channelCount = Int(format.channelCount)
        if sourceStart == 0 && seamHead.isEmpty && n >= edge {
            seamHead = (0..<channelCount).map { channel in
                Array(UnsafeBufferPointer(start: channels[channel], count: edge))
            }
        }
        guard seamHead.count == channelCount, sourceStart + AVAudioFramePosition(n) > file.length-AVAudioFramePosition(edge) else { return }
        let firstIndex = max(0, Int(file.length-AVAudioFramePosition(edge)-sourceStart))
        for i in firstIndex..<n {
            let remaining = Int(file.length - 1 - sourceStart - AVAudioFramePosition(i))
            guard remaining >= 0 && remaining < edge else { continue }
            let t = Double(edge-1-remaining)/Double(edge-1)
            let weight = Float(0.5-0.5*cos(Double.pi*t))
            for c in 0..<channelCount {
                channels[c][i] = channels[c][i]*(1-weight) + seamHead[c][remaining]*weight
            }
        }
    }

    var seamCacheBytes: Int { seamHead.reduce(0) { $0 + $1.count * MemoryLayout<Float>.size } }

    private func reopenAtHead() throws {
        // A fresh AAC decoder starts with the exact same packet/priming
        // state as first playback. Opening it while seconds of PCM are
        // already queued avoids seek-state artifacts at a loop boundary.
        let next = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard next.length == file.length, next.processingFormat.sampleRate == file.processingFormat.sampleRate,
              next.processingFormat.channelCount == file.processingFormat.channelCount,
              next.processingFormat.commonFormat == file.processingFormat.commonFormat else {
            throw audioError("Packaged loop format changed during reopen")
        }
        file = next
    }

    func refill() throws {
        lastRendered = renderedFramePosition()
        // A buffer is reused only once native rendering is past its final
        // sample, with a small conservative guard. This avoids changing data
        // still referenced by the audio render thread.
        while let first = queued.first, first.endFrame + 256 <= lastRendered {
            free.append(queued.removeFirst().buffer)
        }
        while let buffer = free.popLast() {
            if file.framePosition >= file.length {
                if audit {
                    if scheduledFrames - lastLoopStart == file.length { exactBoundaryMatches += 1 } else { mismatches += 1 }
                    lastLoopStart = scheduledFrames
                }
                try reopenAtHead()
                loopReads += 1
            }
            var sourceStart = file.framePosition
            var atHead = sourceStart == 0
            let available = file.length - file.framePosition
            let count = AVAudioFrameCount(min(AVAudioFramePosition(Self.chunkFrames), available))
            guard count > 0 else { throw audioError("Unexpected empty packaged loop") }
            buffer.frameLength = 0
            try file.read(into: buffer, frameCount: count)
            if buffer.frameLength == 0 {
                if audit { mismatches += 1 }
                atHead = true
                sourceStart = 0
                // Some decoders report EOF slightly before their estimated
                // length. A wrapped read is safe; never queue empty PCM.
                try reopenAtHead()
                loopReads += 1
                try file.read(into: buffer, frameCount: AVAudioFrameCount(min(AVAudioFramePosition(Self.chunkFrames), file.length)))
            }
            guard buffer.frameLength > 0 else { throw audioError("AAC stream returned no frames") }
            if audit && atHead {
                let value = digest(buffer)
                if let original = firstDigest {
                    if value == original { exactHeadMatches += 1 } else { mismatches += 1 }
                } else { firstDigest = value }
            }
            smoothSeam(buffer, sourceStart: sourceStart)
            // Queue exact actual frameLength: the last partial chunk is not
            // padded, and the next queued chunk starts at PCM frame zero.
            // No gain reset or new player at the loop boundary.
            node.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            scheduledFrames += AVAudioFramePosition(buffer.frameLength)
            queued.append((buffer, scheduledFrames))
            refillCount += 1
        }
    }

    func restart() throws {
        node.stop()
        scheduledFrames = 0
        lastRendered = 0
        firstDigest = nil
        lastLoopStart = 0
        queued.removeAll(keepingCapacity: true)
        free = slots
        try reopenAtHead()
        try refill()
        node.play()
    }
}

// All graph edits and envelope updates run on one serial control queue. In
// normal use the native CoreAudio graph plays a fixed ring of PCM already
// queued several seconds ahead; the native worker replenishes it from the
// packaged AAC at actual player time. QA uses the identical ring and graph
// in offline manual rendering mode (no physical output hardware).
private final class PadMixer {
    static let outputRate: Double = 44100
    static let maxRenderFrames: AVAudioFrameCount = 441 // 10 ms
    let engine = AVAudioEngine()
    private let offline: Bool
    private let format: AVAudioFormat
    private var voices: [PadVoice] = []
    private var active: PadVoice?
    private var master: GainEnvelope
    private var frameCursor: Int64 = 0
    private let maxVoices = 8
    private(set) var peakPCMBytes = 0
    private(set) var peakSeamCacheBytes = 0
    private(set) var peakVoices = 0
    private(set) var peakQueuedSeconds: TimeInterval = 0
    var currentPCMBytes: Int { voices.reduce(0) { $0 + $1.pcmBytes } }
    var streamRefills: Int { active?.refillCount ?? 0 }
    var sourceLoopReads: Int { active?.loopReads ?? 0 }
    var exactLoopHeadMatches: Int { active?.exactHeadMatches ?? 0 }
    var exactLoopBoundaryMatches: Int { active?.exactBoundaryMatches ?? 0 }
    var decoderAuditMismatches: Int { active?.mismatches ?? 0 }
    var activeSourceRate: Double { active?.format.sampleRate ?? 0 }

    init(offline: Bool, initialVolume: Float, at time: TimeInterval) throws {
        self.offline = offline
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.outputRate, channels: 2) else {
            throw audioError("Cannot create mixer format")
        }
        self.format = format
        master = GainEnvelope(initialVolume, at: time)
        if offline {
            // Important: configure manual rendering *before* starting engine,
            // accessing output hardware or activating any AVAudioSession.
            try engine.enableManualRenderingMode(.offline, format: format,
                                                  maximumFrameCount: Self.maxRenderFrames)
            guard engine.isInManualRenderingMode, engine.manualRenderingMode == .offline else {
                throw audioError("Offline engine mode not established")
            }
        }
        engine.mainMixerNode.outputVolume = initialVolume
    }

    deinit {
        for voice in voices { voice.node.stop() }
        engine.stop()
    }

    var time: TimeInterval { Double(frameCursor) / Self.outputRate }
    var isManual: Bool { engine.isInManualRenderingMode }
    var currentDuration: TimeInterval {
        return active?.duration ?? 0
    }
    var voiceCount: Int { voices.count }
    var hasNotes: Bool { !voices.isEmpty }
    var isRunning: Bool { engine.isRunning }
    var activeID: UUID? { active?.id }
    func masterGain(at time: TimeInterval) -> Float { master.value(at: time) }
    func hasVoice(_ id: UUID) -> Bool { voices.contains { $0.id == id } }
    func gain(for id: UUID, at time: TimeInterval) -> Float {
        voices.first { $0.id == id }?.envelope.value(at: time) ?? 0
    }

    private func ensureRunning() throws {
        if offline {
            guard engine.isInManualRenderingMode, engine.manualRenderingMode == .offline else {
                throw audioError("Refusing non-offline audio output during PCM QA")
            }
        } else if engine.isInManualRenderingMode {
            throw audioError("Device engine is unexpectedly offline")
        }
        if !engine.isRunning { try engine.start() }
    }

    // If exaggerated tapping exhausts the fixed pool, accelerate only the
    // quietest already-fading tail over 120 ms. The next note waits for
    // that slot instead of cutting any currently sounding tail abruptly.
    func reserveSlot(at time: TimeInterval) -> TimeInterval {
        advance(at: time)
        guard voices.count >= maxVoices,
              let quietest = voices.filter({ $0.retiring }).min(by: {
                  $0.envelope.value(at: time) < $1.envelope.value(at: time)
              }) else { return 0 }
        if quietest.envelope.end > time + 0.12 {
            quietest.envelope.retarget(0, duration: 0.12, at: time)
        }
        return max(0.01, quietest.envelope.end - time + 0.015)
    }

    @discardableResult
    func play(url: URL, fade: TimeInterval, at time: TimeInterval) throws -> UUID {
        // Reclaim ended voices before attaching a new node.
        let beforeStart = offline ? time : ProcessInfo.processInfo.systemUptime
        advance(at: beforeStart)
        guard voices.count < maxVoices else {
            throw audioError("PCM voice pool awaits a fading slot")
        }
        let voice = try PadVoice(url: url, at: beforeStart, audit: offline)
        engine.attach(voice.node)
        engine.attach(voice.mixer)
        engine.connect(voice.node, to: voice.mixer, format: voice.format)
        engine.connect(voice.mixer, to: engine.mainMixerNode, format: voice.format)
        voice.mixer.outputVolume = 0
        do {
            try voice.refill() // queue the fixed PCM ring before starting.
            try ensureRunning()
        } catch {
            engine.detach(voice.node)
            engine.detach(voice.mixer)
            throw error
        }
        // Decoding and engine startup can be slow; begin the fade only when
        // the new native node is actually ready. Never skip its initial ramp.
        let startedAt = offline ? time : ProcessInfo.processInfo.systemUptime
        if let previous = active {
            previous.retiring = true
            previous.envelope.retarget(0, duration: fade, at: startedAt)
        }
        active = voice
        voices.append(voice)
        peakVoices = max(peakVoices, voices.count)
        peakPCMBytes = max(peakPCMBytes, currentPCMBytes)
        peakSeamCacheBytes = max(peakSeamCacheBytes, voices.reduce(0) { $0 + $1.seamCacheBytes })
        peakQueuedSeconds = max(peakQueuedSeconds, voice.queuedSeconds)
        voice.envelope.retarget(1, duration: fade, at: startedAt)
        advance(at: startedAt)
        voice.node.play()
        return voice.id
    }

    private func release(_ voice: PadVoice) {
        voice.node.stop()
        engine.disconnectNodeOutput(voice.node)
        engine.disconnectNodeOutput(voice.mixer)
        engine.detach(voice.node)
        engine.detach(voice.mixer)
        voices.removeAll { $0 === voice }
        if active === voice { active = nil }
    }

    func advance(at time: TimeInterval) {
        // Complementary, smooth envelopes; normalize only excess total gain
        // from several quick changes so simultaneous notes cannot clip.
        let total = voices.reduce(Float(0)) { $0 + max(0, $1.envelope.value(at: time)) }
        let scale = max(1, total)
        for voice in voices {
            voice.mixer.outputVolume = max(0, min(1, voice.envelope.value(at: time) / scale))
        }
        engine.mainMixerNode.outputVolume = max(0, min(1, master.value(at: time)))
        let complete = voices.filter { $0.retiring && time >= $0.envelope.end }
        for voice in complete { release(voice) }
    }

    // This identical refill path is called by both the realtime control
    // worker and the manual-rendering sample clock.
    func serviceStreams() throws {
        for voice in voices {
            try voice.refill()
            peakQueuedSeconds = max(peakQueuedSeconds, voice.queuedSeconds)
        }
    }

    func setMaster(_ volume: Float, duration: TimeInterval, at time: TimeInterval) {
        let value = max(0, min(1, volume))
        if master.target != value { master.retarget(value, duration: duration, at: time) }
        advance(at: time)
    }

    func stop(fade: TimeInterval, at time: TimeInterval) {
        active = nil
        for voice in voices {
            if !voice.retiring || voice.envelope.end > time + fade {
                voice.retiring = true
                voice.envelope.retarget(0, duration: fade, at: time)
            }
        }
        advance(at: time)
    }

    func stopEngineIfIdle() {
        if voices.isEmpty && engine.isRunning && !offline { engine.stop() }
    }

    func recover() throws {
        if active == nil { return }
        try ensureRunning()
        for voice in voices where !voice.node.isPlaying {
            // A media-services interruption may unschedule the node; restore
            // its streaming ring using only the same packaged AAC.
            try voice.restart()
        }
        try serviceStreams()
    }

    // Read actual PCM from the shared graph. No AVAudioSession call and
    // no hardware output is made on this path. The sample clock advances
    // exactly 10ms per envelope update, like the realtime native worker.
    func render(frames: Int, capture: Bool = true) throws -> [Float] {
        guard offline, engine.isInManualRenderingMode, engine.manualRenderingMode == .offline else {
            throw audioError("PCM QA requires manual offline rendering")
        }
        try ensureRunning()
        guard let output = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                            frameCapacity: Self.maxRenderFrames) else {
            throw audioError("Cannot allocate offline output")
        }
        var samples: [Float] = []
        if capture { samples.reserveCapacity(frames * 2) }
        var remaining = frames
        var retry = 0
        while remaining > 0 {
            advance(at: time)
            try serviceStreams()
            let requested = AVAudioFrameCount(min(remaining, Int(Self.maxRenderFrames)))
            let status = try engine.renderOffline(requested, to: output)
            if status == .cannotDoInCurrentContext {
                retry += 1
                if retry > 20 { throw audioError("Offline render repeatedly unavailable") }
                continue
            }
            guard status == .success, output.frameLength > 0,
                  let channels = output.floatChannelData else {
                throw audioError("Offline render failed: \(status.rawValue)")
            }
            retry = 0
            let n = Int(output.frameLength)
            if capture {
                for i in 0..<n {
                    samples.append(channels[0][i])
                    samples.append(channels[1][i])
                }
            }
            frameCursor += Int64(n)
            remaining -= n
        }
        advance(at: time)
        try serviceStreams()
        return samples
    }
}

@objc(GloryPadAudioPlugin)
public final class GloryPadAudioPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "GloryPadAudioPlugin"
    public let jsName = "GloryPadAudio"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "playPad", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stopPad", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setVolume", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "recover", returnType: CAPPluginReturnPromise)
    ]
    private let queue = DispatchQueue(label: "com.sergiocollicelli.glorypad.engine", qos: .userInitiated)
    private var mixer: PadMixer?
    private var timer: DispatchSourceTimer?
    private var epoch = 0
    private var targetVolume: Float = 0.75
    private var interrupted = false
    private var observer: NSObjectProtocol?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    public override func load() {
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { [weak self] notification in
            self?.queue.async { [weak self] in
                self?.interruption(notification)
            }
        }
    }

    deinit {
        timer?.cancel()
        if let observer = observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func configurePlaybackSession() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback {
            try session.setCategory(.playback, mode: .default, options: [])
        }
        try session.setActive(true)
    }

    private func startTimer() {
        if timer != nil { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.mixer?.advance(at: self.now)
            do { try self.mixer?.serviceStreams() } catch {
                // A damaged source never causes an infinite queue or duplicate
                // voice; stop it, and let the existing recovery request retry.
                NSLog("GloryPad audio stream failure: %@", error.localizedDescription)
                self.mixer?.stop(fade: 0.15, at: self.now)
            }
            if self.mixer?.hasNotes != true {
                self.mixer?.stopEngineIfIdle()
                self.timer?.cancel()
                self.timer = nil
            }
        }
        self.timer = timer
        timer.resume()
    }

    private func interruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            interrupted = true
        } else {
            interrupted = false
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume),
               mixer?.activeID != nil {
                try? configurePlaybackSession()
                try? recoverMixer()
            }
        }
    }

    private func recoverMixer() throws {
        guard !interrupted, let mixer = mixer, mixer.activeID != nil else { return }
        if !mixer.isRunning { try configurePlaybackSession() }
        try mixer.recover()
        startTimer()
    }

    private func startRequest(_ call: CAPPluginCall, request: Int, url: URL, fade: TimeInterval) {
        guard request == epoch else { call.resolve(); return }
        do {
            if mixer?.isRunning != true { try configurePlaybackSession() }
            if mixer == nil {
                mixer = try PadMixer(offline: false, initialVolume: targetVolume, at: now)
            }
            guard let mixer = mixer else { throw audioError("Mixer unavailable") }
            let delay = mixer.reserveSlot(at: now)
            if delay > 0 {
                queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self = self else { call.resolve(); return }
                    self.startRequest(call, request: request, url: url, fade: fade)
                }
                return
            }
            mixer.setMaster(targetVolume, duration: 0.12, at: now)
            _ = try mixer.play(url: url, fade: fade, at: now)
            interrupted = false
            startTimer()
            call.resolve()
        } catch {
            call.reject("Native pad audio unavailable", nil, error)
        }
    }

    @objc func playPad(_ call: CAPPluginCall) {
        queue.async {
            guard let request = call.getInt("epoch"), request >= self.epoch else { call.resolve(); return }
            self.epoch = request
            guard let path = call.getString("path"), let url = padURL(path) else {
                call.reject("Packaged pad unavailable")
                return
            }
            self.targetVolume = Float(max(0, min(1, call.getDouble("volume") ?? 0.75)))
            let fade = max(0, min(3, (call.getDouble("fadeMs") ?? 2000) / 1000))
            self.startRequest(call, request: request, url: url, fade: fade)
        }
    }

    @objc func stopPad(_ call: CAPPluginCall) {
        queue.async {
            guard let request = call.getInt("epoch"), request >= self.epoch else { call.resolve(); return }
            self.epoch = request
            let fade = max(0, min(3, (call.getDouble("fadeMs") ?? 1500) / 1000))
            self.mixer?.stop(fade: fade, at: self.now)
            self.mixer?.stopEngineIfIdle()
            self.startTimer()
            call.resolve()
        }
    }

    @objc func setVolume(_ call: CAPPluginCall) {
        queue.async {
            guard call.getInt("epoch") == self.epoch else { call.resolve(); return }
            self.targetVolume = Float(max(0, min(1, call.getDouble("volume") ?? 0.75)))
            self.mixer?.setMaster(self.targetVolume, duration: 0.12, at: self.now)
            call.resolve()
        }
    }

    @objc func recover(_ call: CAPPluginCall) {
        queue.async {
            if call.getInt("epoch") == self.epoch { try? self.recoverMixer() }
            call.resolve()
        }
    }
}

#if targetEnvironment(simulator)
// This screen is compiled OUT of the device app. Its dedicated launch
// argument creates no WKWebView, no native plugin and no AVAudioSession.
// The ordinary launch/screenshot smoke test is run separately by CI.
final class GloryPadOfflineQAViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let label = UILabel()
        label.text = "GloryPad offline PCM validation"
        label.textColor = .label
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        DispatchQueue(label: "com.sergiocollicelli.glorypad.offline-qa", qos: .userInitiated).async {
            PadOfflineQA.run()
        }
    }
}

private enum PadOfflineQA {
    static let sampleRate = PadMixer.outputRate
    static func frames(_ seconds: Double) -> Int { Int((seconds * sampleRate).rounded()) }

    static func rms(_ samples: [Float], _ start: Double, _ end: Double) -> Double {
        let a = min(samples.count, frames(start) * 2)
        let b = min(samples.count, frames(end) * 2)
        guard b > a else { return 0 }
        var sum: Double = 0
        for x in samples[a..<b] { sum += Double(x) * Double(x) }
        return sqrt(sum / Double(b-a))
    }

    static func ratio(_ actual: [Float], _ reference: [Float], _ start: Double, _ end: Double) -> Double {
        rms(actual, start, end) / max(rms(reference, start, end), 1e-9)
    }

    static func relativePCMError(_ actual: [Float], at actualTime: Double,
                                 _ reference: [Float], at referenceTime: Double,
                                 duration: Double) -> Double {
        let a = frames(actualTime) * 2
        let b = frames(referenceTime) * 2
        let count = min(frames(duration)*2, min(actual.count-a, reference.count-b))
        guard count > 0 else { return 999 }
        var error: Double = 0
        var signal: Double = 0
        for i in 0..<count {
            let ref = Double(reference[b+i])
            let delta = Double(actual[a+i]) - ref
            error += delta * delta
            signal += ref * ref
        }
        return sqrt(error / max(signal, 1e-18))
    }

    // Startup volume automation can ramp the node from zero for a short
    // period even with a zero-duration requested envelope. Compare the
    // fully settled reference separately from the sample-exact decoder
    // audit, and measure the actual output discontinuity at the seam.
    static func seamMetric(_ pcm: [Float], at seconds: Double) -> (jump: Double, neighborhood: Double) {
        let boundary = frames(seconds)
        var jump = 0.0
        var neighbors = 0.0
        for i in max(1,boundary-frames(0.004))..<min(pcm.count/2,boundary+frames(0.004)) {
            for channel in 0..<2 {
                let delta = abs(Double(pcm[2*i+channel])-Double(pcm[2*(i-1)+channel]))
                if i == boundary { jump = max(jump,delta) } else { neighbors = max(neighbors,delta) }
            }
        }
        return (jump,neighbors)
    }

    static func residentBytes() -> UInt64? {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.resident_size) : nil
    }

    static func renderSustained(_ graph: PadMixer, frames count: Int) throws -> Double {
        var remaining = count
        var minimum: Double = 1
        while remaining > 0 {
            let block = min(remaining, frames(0.25))
            let pcm = try graph.render(frames: block)
            let duration = Double(block) / sampleRate
            // Short final fragment is intentionally excluded from window RMS.
            if duration >= 0.1 { minimum = min(minimum, rms(pcm,0,duration)) }
            remaining -= block
        }
        return minimum
    }

    static func longBankLoop(_ url: URL) throws -> (passed: Bool, metrics: [String: Any]) {
        let graph = try PadMixer(offline: true, initialVolume: 0.75, at: 0)
        let id = try graph.play(url: url, fade: 0, at: graph.time)
        let duration = graph.currentDuration
        guard duration > 3 && duration < 600 else { throw audioError("Unexpected packaged loop duration") }
        let head = try graph.render(frames: frames(0.5))
        let sustainedMin = try renderSustained(graph, frames: max(0,frames(duration-0.25)-frames(graph.time)))
        let wrap = try graph.render(frames: frames(0.5))
        let fullError = relativePCMError(wrap, at: 0.25, head, at: 0, duration: 0.2)
        let err = relativePCMError(wrap, at: 0.30, head, at: 0.05, duration: 0.18)
        let seam = seamMetric(wrap, at: 0.25)
        let before = rms(wrap,0.03,0.22), after = rms(wrap,0.28,0.47)
        let initial = rms(head,0.03,0.22)
        let refills = graph.streamRefills
        let loops = graph.sourceLoopReads
        let bytes = graph.peakPCMBytes
        let payload: [String: Any] = [
            "durationSeconds": duration, "sampleRate": graph.activeSourceRate,
            "headRMS": initial, "beforeWrapRMS": before, "afterWrapRMS": after,
            "normalizedSampleError": err, "includingStartupError": fullError,
            "exactDecoderHeadMatches": graph.exactLoopHeadMatches, "exactDecoderBoundaryMatches": graph.exactLoopBoundaryMatches,
            "decoderAuditMismatches": graph.decoderAuditMismatches, "seamJump": seam.jump, "nearbyMaxSampleDelta": seam.neighborhood,
            "minimumQuarterSecondRMS": sustainedMin, "refilledChunks": refills,
            "sourceWrapsQueued": loops, "peakPCMBufferBytes": bytes, "peakSeamCacheBytes": graph.peakSeamCacheBytes,
            "peakSecondsQueued": graph.peakQueuedSeconds,
            "residentBytes": residentBytes() ?? 0
        ]
        let passed = graph.isManual && graph.activeID == id && graph.voiceCount == 1 &&
            before > 1e-5 && after > 1e-5 && abs(after/max(initial,1e-9)-1) < 0.03 &&
            err < (graph.activeSourceRate == sampleRate ? 1e-5 : 0.015) && graph.exactLoopHeadMatches >= 1 && graph.exactLoopBoundaryMatches >= 1 && graph.decoderAuditMismatches == 0 && seam.jump <= max(0.005, seam.neighborhood*1.5) && sustainedMin > 1e-5 && refills > PadVoice.slotCount && loops >= 1 && bytes <= 3*1024*1024
        graph.stop(fade: 0, at: graph.time)
        graph.engine.stop()
        return (passed,payload)
    }

    static func trace(_ stage: String) {
        NSLog("GloryPad offline QA: %@", stage)
        if let folder = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true) {
            let url = folder.appendingPathComponent("GloryPadOfflineAudioQA-progress.txt")
            let previous = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            try? (previous + stage + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func run() {
        trace("qa.start")
        var checks: [String: Bool] = [:]
        var measures: [String: Any] = [:]
        var failure: String?
        if let start = residentBytes() { measures["residentBytesAtStart"] = start }
        do {
            guard let c = padURL("assets/pads-foundations/C.m4a"),
                  let e = padURL("assets/pads-foundations/E.m4a"),
                  let g = padURL("assets/pads-foundations/G.m4a"),
                  let warmC = padURL("assets/pads-warm/C.m4a"),
                  let warmE = padURL("assets/pads-warm/E.m4a"),
                  let studioC = padURL("assets/pads-studio/C.m4a"),
                  let studioG = padURL("assets/pads-studio/G.m4a") else {
                throw audioError("Packaged C/E/G AAC files unavailable")
            }
            // Reference is the original packaged C loop rendered by the SAME
            // graph with zero entry fade, not a synthesized substitute.
            trace("manual.reference.init")
            let baseline = try PadMixer(offline: true, initialVolume: 0.75, at: 0)
            _ = try baseline.play(url: c, fade: 0, at: baseline.time)
            let reference = try baseline.render(frames: frames(2.5))
            checks["referenceAudible"] = rms(reference, 0.2, 2.4) > 1e-5
            baseline.stop(fade: 0, at: baseline.time)
            baseline.engine.stop()

            trace("manual.entry")
            let mixer = try PadMixer(offline: true, initialVolume: 0.75, at: 0)
            checks["manualOffline"] = mixer.isManual && baseline.isManual
            let first = try mixer.play(url: c, fade: 2.0, at: mixer.time)
            let duration = mixer.currentDuration
            measures["loopSeconds"] = duration
            guard duration > 3 && duration < 600 else { throw audioError("Unexpected C loop duration") }
            let entry = try mixer.render(frames: frames(2.5))
            let r0 = ratio(entry, reference, 0.0, 0.1)
            let r1 = ratio(entry, reference, 0.45, 0.55)
            let r2 = ratio(entry, reference, 0.95, 1.05)
            let r3 = ratio(entry, reference, 2.15, 2.45)
            measures["entryGainRatios"] = [r0,r1,r2,r3]
            checks["entryPCM"] = r0 < 0.04 && r1 > 0.045 && r1 < 0.22 &&
                r2 > 0.35 && r2 < 0.65 && r3 > 0.92 && r3 < 1.08

            // Render through the first actual file boundary. Capture PCM on
            // both sides; compare post-wrap level to original C head.
            trace("manual.loop")
            let untilBoundary = max(0, frames(duration - 0.25) - frames(mixer.time))
            let foundationMin = try renderSustained(mixer, frames: untilBoundary)
            measures["foundationMinimumQuarterSecondRMS"] = foundationMin
            let wrap = try mixer.render(frames: frames(0.5))
            let wrapBefore = rms(wrap, 0.02, 0.20)
            let wrapAfter = rms(wrap, 0.30, 0.48)
            let head = rms(reference, 0.05, 0.23)
            measures["loopPCMBefore"] = wrapBefore
            measures["loopPCMAfter"] = wrapAfter
            measures["loopHeadPCM"] = head
            let fullSampleError = relativePCMError(wrap, at: 0.25, reference, at: 0, duration: 0.2)
            let sampleError = relativePCMError(wrap, at: 0.30, reference, at: 0.05, duration: 0.18)
            let seam = seamMetric(wrap, at: 0.25)
            measures["foundationIncludingStartupError"] = fullSampleError
            measures["foundationExactDecoderHeadMatches"] = mixer.exactLoopHeadMatches
            measures["foundationExactDecoderBoundaryMatches"] = mixer.exactLoopBoundaryMatches
            measures["foundationDecoderAuditMismatches"] = mixer.decoderAuditMismatches
            measures["foundationSeamJump"] = seam.jump
            measures["foundationNearbyMaxSampleDelta"] = seam.neighborhood
            measures["foundationLoopNormalizedSampleError"] = sampleError
            measures["foundationRefilledChunks"] = mixer.streamRefills
            measures["foundationSourceWrapsQueued"] = mixer.sourceLoopReads
            checks["actualLoopPCM"] = sampleError < (mixer.activeSourceRate == sampleRate ? 1e-5 : 0.015) && mixer.exactLoopHeadMatches >= 1 && mixer.exactLoopBoundaryMatches >= 1 && mixer.decoderAuditMismatches == 0 && seam.jump <= max(0.005, seam.neighborhood*1.5) && foundationMin > 1e-5 && mixer.streamRefills > PadVoice.slotCount &&
                mixer.sourceLoopReads >= 1 && wrapBefore > 1e-5 && wrapAfter > 1e-5 &&
                wrapAfter / max(head, 1e-9) > 0.55 && wrapAfter / max(head, 1e-9) < 1.6 &&
                mixer.activeID == first && mixer.voiceCount == 1 && mixer.gain(for: first, at: mixer.time) > 0.99

            // Normal crossfade and its actual rendered samples.
            trace("manual.crossfade")
            let second = try mixer.play(url: e, fade: 2.2, at: mixer.time)
            let firstHalf = try mixer.render(frames: frames(1.1))
            let oldMid = mixer.gain(for: first, at: mixer.time)
            let newMid = mixer.gain(for: second, at: mixer.time)
            let secondHalf = try mixer.render(frames: frames(1.25))
            measures["crossfadeMidGains"] = [oldMid, newMid]
            measures["crossfadePCM"] = [rms(firstHalf,0.1,0.4),rms(firstHalf,0.8,1.08),rms(secondHalf,0.9,1.2)]
            checks["crossfadePCM"] = abs(oldMid - 0.5) < 0.03 && abs(newMid - 0.5) < 0.03 &&
                rms(firstHalf,0.1,0.4) > 1e-5 && rms(firstHalf,0.8,1.08) > 1e-5 &&
                rms(secondHalf,0.9,1.2) > 1e-5 && mixer.voiceCount == 1 && mixer.activeID == second

            // Rapid E/C/G: both fading voices are retained, then released.
            trace("manual.rapid")
            let middle = try mixer.play(url: c, fade: 2.2, at: mixer.time)
            _ = try mixer.render(frames: frames(0.35))
            let newest = try mixer.play(url: g, fade: 2.2, at: mixer.time)
            let rapidStart = try mixer.render(frames: frames(0.15))
            checks["rapidTailsPreserved"] = mixer.hasVoice(second) && mixer.hasVoice(middle) &&
                mixer.activeID == newest && mixer.voiceCount == 3 && rms(rapidStart,0.02,0.14) > 1e-5
            let rapidEnd = try mixer.render(frames: frames(2.3))
            checks["rapidTailsReleased"] = mixer.voiceCount == 1 && mixer.activeID == newest &&
                rms(rapidEnd,2.0,2.28) > 1e-5

            mixer.setMaster(0.32, duration: 0.12, at: mixer.time)
            let volumePCM = try mixer.render(frames: frames(0.3))
            checks["masterPCM"] = rms(volumePCM,0.15,0.28) > 1e-5 &&
                abs(mixer.masterGain(at: mixer.time) - 0.32) < 0.001
            // Independent G reference at the same loop position isolates
            // the acoustic stop envelope from the source's own loudness.
            trace("manual.stop")
            let stopReference = try PadMixer(offline: true, initialVolume: 0.32, at: 0)
            _ = try stopReference.play(url: g, fade: 0, at: stopReference.time)
            _ = try stopReference.render(frames: frames(2.75), capture: false)
            let gReference = try stopReference.render(frames: frames(1.8))
            stopReference.stop(fade: 0, at: stopReference.time)
            stopReference.engine.stop()
            mixer.stop(fade: 1.5, at: mixer.time)
            let stopPCM = try mixer.render(frames: frames(1.8))
            let stopStart = ratio(stopPCM,gReference,0.02,0.12)
            let stopMiddle = ratio(stopPCM,gReference,0.7,0.8)
            let stopEnd = rms(stopPCM,1.6,1.78)
            measures["stopGainRatiosAndSilence"] = [stopStart,stopMiddle,stopEnd]
            checks["stopPCM"] = stopStart > 0.7 && stopStart < 1.3 &&
                stopMiddle > 0.25 && stopMiddle < 0.75 &&
                stopEnd < 1e-6 && mixer.voiceCount == 0

            trace("manual.studio.fullLoop")
            let studio = try longBankLoop(studioC)
            measures["studioLoop"] = studio.metrics
            checks["studioStreamLoop"] = studio.passed
            trace("manual.warm.fullLoop")
            let warm = try longBankLoop(warmC)
            measures["warmLoop"] = warm.metrics
            checks["warmStreamLoop"] = warm.passed

            // Three large-source tails use fixed small rings, not whole-file PCM.
            trace("manual.long-bank.rapid")
            let large = try PadMixer(offline: true, initialVolume: 0.75, at: 0)
            let l1 = try large.play(url: warmC, fade: 2, at: large.time)
            _ = try large.render(frames: frames(2.1), capture: false)
            let l2 = try large.play(url: warmE, fade: 2.2, at: large.time)
            _ = try large.render(frames: frames(0.35), capture: false)
            let l3 = try large.play(url: studioG, fade: 2.2, at: large.time)
            let longRapid = try large.render(frames: frames(0.2))
            checks["longBankRapid"] = large.voiceCount == 3 && large.activeID == l3 &&
                large.hasVoice(l1) && large.hasVoice(l2) && rms(longRapid,0.02,0.18) > 1e-5
            let longRapidEnd = try large.render(frames: frames(2.3))
            checks["longBankTailsReleased"] = large.voiceCount == 1 && large.activeID == l3 &&
                rms(longRapidEnd,2.0,2.28) > 1e-5
            measures["threeLongVoicePCMBytes"] = large.peakPCMBytes
            measures["threeLongVoiceResidentBytes"] = residentBytes() ?? 0
            large.stop(fade: 0, at: large.time)
            large.engine.stop()

            trace("manual.pool-pressure")
            let pressure = try PadMixer(offline: true, initialVolume: 0.75, at: 0)
            var deferred = 0
            for i in 0..<12 {
                let wait = pressure.reserveSlot(at: pressure.time)
                if wait > 0 {
                    deferred += 1
                    _ = try pressure.render(frames: frames(wait + 0.01), capture: false)
                }
                let source = [c,e,g][i % 3]
                _ = try pressure.play(url: source, fade: 2.2, at: pressure.time)
                _ = try pressure.render(frames: frames(0.04), capture: false)
            }
            let pressurePCM = try pressure.render(frames: frames(2.45))
            measures["poolDeferrals"] = deferred
            measures["peakVoiceCount"] = pressure.peakVoices
            measures["peakPCMBufferBytes"] = max(mixer.peakPCMBytes, max(large.peakPCMBytes, pressure.peakPCMBytes))
            measures["pcmPoolHardLimitBytes"] = 8*PadVoice.slotCount*Int(PadVoice.chunkFrames)*2*MemoryLayout<Float>.size
            measures["peakQueuedAudioSeconds"] = max(mixer.peakQueuedSeconds, max(large.peakQueuedSeconds,pressure.peakQueuedSeconds))
            measures["residentBytesAfterPressure"] = residentBytes() ?? 0
            checks["poolBound"] = pressure.peakVoices <= 8 && deferred > 0 &&
                pressure.peakQueuedSeconds > 5 && pressure.peakQueuedSeconds < 13 &&
                pressure.peakPCMBytes <= 24*1024*1024 && large.peakPCMBytes <= 9*1024*1024 &&
                pressure.voiceCount == 1 && rms(pressurePCM,2.1,2.4) > 1e-5
            pressure.stop(fade: 0, at: pressure.time)
            pressure.engine.stop()

            // Same production graph, every packaged note through its entire
            // native sample timeline. No test substitutes or seek shortcuts.
            trace("manual.all-48.fullLoops")
            let bankNames = ["pads-foundations","pads-organic","pads-studio","pads-warm"]
            var allMetrics: [String: Any] = [:]
            var allPassed = true
            var count = 0
            guard let root = Bundle.main.resourceURL else { throw audioError("No bundle resource root") }
            for bank in bankNames {
                let folder = root.appendingPathComponent("public/assets/\(bank)", isDirectory: true)
                let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension.lowercased() == "m4a" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                if urls.count != 12 { allPassed = false }
                for url in urls {
                    let key = "\(bank)/\(url.lastPathComponent)"
                    trace("manual.all-48.\(key)")
                    let result = try longBankLoop(url)
                    var metrics = result.metrics
                    metrics["passed"] = result.passed
                    allMetrics[key] = metrics
                    count += 1
                    if !result.passed { allPassed = false }
                }
            }
            measures["all48Count"] = count
            measures["all48Loops"] = allMetrics
            measures["peakSeamCacheBytes"] = max(mixer.peakSeamCacheBytes, max(large.peakSeamCacheBytes, pressure.peakSeamCacheBytes))
            measures["seamConditioningSeconds"] = PadVoice.seamSeconds
            checks["all48StreamedLoops"] = allPassed && count == 48
            checks["seamCacheBound"] = pressure.peakSeamCacheBytes <= 8*2*Int(48000*PadVoice.seamSeconds)*MemoryLayout<Float>.size &&
                large.peakSeamCacheBytes <= 3*2*Int(48000*PadVoice.seamSeconds)*MemoryLayout<Float>.size
            measures["entryFadeSeconds"] = 2.0
            measures["crossfadeSeconds"] = 2.2
            measures["stopFadeSeconds"] = 1.5
            measures["controlIntervalSeconds"] = 0.01
        } catch {
            failure = error.localizedDescription
        }
        let required = ["manualOffline","referenceAudible","entryPCM","actualLoopPCM",
                        "crossfadePCM","rapidTailsPreserved","rapidTailsReleased","masterPCM","stopPCM",
                        "studioStreamLoop","warmStreamLoop","longBankRapid","longBankTailsReleased","poolBound","all48StreamedLoops","seamCacheBound"]
        trace("qa.finalize")
        let passed = failure == nil && required.allSatisfy { checks[$0] == true }
        let report: [String: Any] = [
            "schema": 3, "mode": "offline-manual-rendering-streamed", "passed": passed,
            "checks": checks, "measurements": measures,
            "note": "Measured PCM is from the production mixer graph in manual mode; no output device or AVAudioSession was activated. Physical audio/background is not verified.",
            "error": failure ?? ""
        ]
        do {
            let folder = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: folder.appendingPathComponent("GloryPadOfflineAudioQA.json"), options: .atomic)
            NSLog("GloryPad offline PCM QA: %@", passed ? "PASS" : "FAIL")
        } catch {
            NSLog("GloryPad offline PCM QA report: %@", error.localizedDescription)
        }
    }
}
#endif
