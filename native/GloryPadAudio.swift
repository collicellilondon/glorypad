// Shared native AVAudioEngine mixer for the device and hardware-free PCM QA.
import Foundation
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

private final class PadVoice {
    let id = UUID()
    let node = AVAudioPlayerNode()
    let mixer = AVAudioMixerNode()
    let buffer: AVAudioPCMBuffer
    var envelope: GainEnvelope
    var retiring = false

    init(buffer: AVAudioPCMBuffer, at time: TimeInterval) {
        self.buffer = buffer
        envelope = GainEnvelope(0, at: time)
    }
}

// All graph edits and envelope updates run on one serial control queue. In
// normal use the CoreAudio graph loops sample buffers independently of this
// queue. In QA the SAME nodes and update function render to PCM (no hardware).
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
    private var cache: [(URL, AVAudioPCMBuffer)] = []
    private let maxVoices = 8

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
        guard let buffer = active?.buffer else { return 0 }
        return Double(buffer.frameLength) / buffer.format.sampleRate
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

    private func loadBuffer(_ url: URL) throws -> AVAudioPCMBuffer {
        if let i = cache.firstIndex(where: { $0.0 == url }) {
            let item = cache.remove(at: i)
            cache.append(item)
            return item.1
        }
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard file.length > 0, file.length <= Int64(UInt32.max),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)) else {
            throw audioError("Packaged pad could not be decoded")
        }
        try file.read(into: buffer)
        guard buffer.frameLength > 0 else { throw audioError("Empty decoded pad") }
        cache.append((url, buffer))
        if cache.count > 2 { cache.removeFirst() }
        return buffer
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

    @discardableResult
    func play(url: URL, fade: TimeInterval, at time: TimeInterval) throws -> UUID {
        let buffer = try loadBuffer(url)
        // Reclaim ended voices before attaching a new node.
        let beforeStart = offline ? time : ProcessInfo.processInfo.systemUptime
        advance(at: beforeStart)
        if voices.count >= maxVoices {
            // Extreme tapping: prefer the quietest retiring voice; normal
            // C/E/G switches retain every tail until its original deadline.
            if let quietest = voices.filter({ $0.retiring }).min(by: {
                $0.envelope.value(at: beforeStart) < $1.envelope.value(at: beforeStart)
            }) {
                release(quietest)
            } else { throw audioError("Too many simultaneous pads") }
        }
        let voice = PadVoice(buffer: buffer, at: beforeStart)
        engine.attach(voice.node)
        engine.attach(voice.mixer)
        engine.connect(voice.node, to: voice.mixer, format: buffer.format)
        engine.connect(voice.mixer, to: engine.mainMixerNode, format: buffer.format)
        voice.mixer.outputVolume = 0
        voice.node.scheduleBuffer(buffer, at: nil, options: [.loops], completionHandler: nil)
        do { try ensureRunning() } catch {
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
            // its existing packaged loop rather than letting it play silence.
            voice.node.stop()
            voice.node.scheduleBuffer(voice.buffer, at: nil, options: [.loops], completionHandler: nil)
            voice.node.play()
        }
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

    @objc func playPad(_ call: CAPPluginCall) {
        queue.async {
            guard let request = call.getInt("epoch"), request >= self.epoch else { call.resolve(); return }
            self.epoch = request
            guard let path = call.getString("path"), let url = padURL(path) else {
                call.reject("Packaged pad unavailable")
                return
            }
            do {
                let volume = Float(max(0, min(1, call.getDouble("volume") ?? 0.75)))
                let fade = max(0, min(3, (call.getDouble("fadeMs") ?? 2000) / 1000))
                self.targetVolume = volume
                if self.mixer?.isRunning != true { try self.configurePlaybackSession() }
                if self.mixer == nil {
                    self.mixer = try PadMixer(offline: false, initialVolume: volume, at: self.now)
                }
                guard let mixer = self.mixer else { throw audioError("Mixer unavailable") }
                mixer.setMaster(volume, duration: 0.12, at: self.now)
                // A native worker starts only after a real pad request on the
                // normal UI. The simulator-only offline screen never creates it.
                _ = try mixer.play(url: url, fade: fade, at: self.now)
                self.interrupted = false
                self.startTimer()
                call.resolve()
            } catch {
                call.reject("Native pad audio unavailable", nil, error)
            }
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
        do {
            guard let c = padURL("assets/pads-foundations/C.m4a"),
                  let e = padURL("assets/pads-foundations/E.m4a"),
                  let g = padURL("assets/pads-foundations/G.m4a") else {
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
            _ = try mixer.render(frames: untilBoundary, capture: false)
            let wrap = try mixer.render(frames: frames(0.5))
            let wrapBefore = rms(wrap, 0.02, 0.20)
            let wrapAfter = rms(wrap, 0.30, 0.48)
            let head = rms(reference, 0.05, 0.23)
            measures["loopPCMBefore"] = wrapBefore
            measures["loopPCMAfter"] = wrapAfter
            measures["loopHeadPCM"] = head
            checks["actualLoopPCM"] = wrapBefore > 1e-5 && wrapAfter > 1e-5 &&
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

            measures["entryFadeSeconds"] = 2.0
            measures["crossfadeSeconds"] = 2.2
            measures["stopFadeSeconds"] = 1.5
            measures["controlIntervalSeconds"] = 0.01
        } catch {
            failure = error.localizedDescription
        }
        let required = ["manualOffline","referenceAudible","entryPCM","actualLoopPCM",
                        "crossfadePCM","rapidTailsPreserved","rapidTailsReleased","masterPCM","stopPCM"]
        trace("qa.finalize")
        let passed = failure == nil && required.allSatisfy { checks[$0] == true }
        let report: [String: Any] = [
            "schema": 2, "mode": "offline-manual-rendering", "passed": passed,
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
