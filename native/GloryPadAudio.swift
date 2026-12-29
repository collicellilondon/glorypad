// App-local Capacitor plugin, appended to the generated SceneDelegate.swift.
import Foundation
import AVFoundation
import Capacitor

final class GloryPadBridgeViewController: CAPBridgeViewController {
    override func capacitorDidLoad() {
        super.capacitorDidLoad()
        bridge?.registerPluginInstance(GloryPadAudioPlugin())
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
    private var current: AVAudioPlayer?
    // Audio session activation and AVAudioPlayer operations may block; never
    // perform them on the UI/main queue. All mutable player state lives here.
    private let audioQueue = DispatchQueue(label: "com.sergiocollicelli.glorypad.audio", qos: .userInitiated)
    private struct Tail {
        let player: AVAudioPlayer
        let deadline: TimeInterval
        let token: UUID
        let stop: DispatchWorkItem
    }
    private var tails: [ObjectIdentifier: Tail] = [:]
    private var latestEpoch = 0
    private var targetVolume: Float = 0.75
    private var fadeDeadline: TimeInterval = 0
    private var wantsPlayback = false
    private var interrupted = false
    private var observer: NSObjectProtocol?

    public override func load() {
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            self?.audioQueue.async { [weak self] in
                self?.handleInterruption(notification)
            }
        }
        #if targetEnvironment(simulator)
        // Compiled out of the device binary; ordinary simulator launches also
        // do not run this test without its dedicated launch argument.
        if ProcessInfo.processInfo.arguments.contains("--glorypad-audio-qa") {
            audioQueue.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.runSimulatorAudioQA()
            }
        }
        #endif
    }

    deinit {
        if let observer = observer { NotificationCenter.default.removeObserver(observer) }
        current?.stop()
        for entry in tails.values {
            entry.stop.cancel()
            entry.player.stop()
        }
    }

    private func activatePlaybackSession(force: Bool = true) throws {
        let session = AVAudioSession.sharedInstance()
        if !force && session.category == .playback { return }
        if session.category != .playback {
            traceQA("session.setCategory.begin")
            try session.setCategory(.playback, mode: .default, options: [])
            traceQA("session.setCategory.end")
        }
        traceQA("session.setActive.begin")
        try session.setActive(true)
        traceQA("session.setActive.end")
    }

    private func removeAllTails() {
        for entry in tails.values {
            entry.stop.cancel()
            entry.player.stop()
        }
        tails.removeAll()
    }

    private func fadeTail(_ player: AVAudioPlayer?, seconds: TimeInterval) {
        guard let player = player else { return }
        let key = ObjectIdentifier(player)
        if let existing = tails.removeValue(forKey: key) {
            existing.stop.cancel()
        }
        if seconds <= 0 || !player.isPlaying {
            player.stop()
            return
        }
        // Keep each already-fading tail until its own deadline. Rapid C/E/G
        // changes must not abruptly stop the older, still audible C.
        player.setVolume(0, fadeDuration: seconds)
        let token = UUID()
        let stop = DispatchWorkItem { [weak self, weak player] in
            guard let self = self, let player = player,
                  self.tails[key]?.token == token else { return }
            player.stop()
            self.tails.removeValue(forKey: key)
        }
        tails[key] = Tail(player: player, deadline: ProcessInfo.processInfo.systemUptime + seconds,
                          token: token, stop: stop)
        audioQueue.asyncAfter(deadline: .now() + seconds + 0.05, execute: stop)
    }

    private func validatePath(_ relative: String) -> URL? {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        let folders: Set<String> = ["pads-foundations", "pads-organic", "pads-studio", "pads-warm"]
        guard parts.count == 3, parts[0] == "assets", folders.contains(String(parts[1])),
              String(parts[2]).range(of: #"^[A-G][#bs]?\.m4a$"#, options: .regularExpression) != nil,
              let root = Bundle.main.resourceURL else { return nil }
        let url = root.appendingPathComponent("public", isDirectory: true)
            .appendingPathComponent(relative, isDirectory: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func resumeCurrent() {
        guard wantsPlayback, !interrupted, let player = current, !player.isPlaying else { return }
        do {
            try activatePlaybackSession()
            // Recovery keeps the current playhead and only repairs a stopped source.
            // A normal AAC loop never enters this path.
            player.volume = targetVolume
            _ = player.play()
        } catch {
            // The foreground watchdog can retry after an audio interruption.
        }
    }

    private func handleInterruption(_ notification: Notification) {
        guard let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        if type == .began {
            interrupted = true
            removeAllTails()
        } else {
            interrupted = false
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume) {
                resumeCurrent()
            }
        }
    }

    // Shared by production plugin methods and the simulator-only QA.
    private func startPlayer(url: URL, volume: Float, fade: TimeInterval) throws -> (player: AVAudioPlayer, initialGain: Float) {
        traceQA("player.init.begin:" + url.lastPathComponent)
        let player = try AVAudioPlayer(contentsOf: url)
        traceQA("player.init.end")
        try activatePlaybackSession(force: current?.isPlaying != true)
        player.numberOfLoops = -1
        player.volume = 0
        let initialGain = player.volume
        traceQA("player.prepare.begin")
        let prepared = player.prepareToPlay()
        traceQA("player.prepare.end:\(prepared)")
        guard prepared else {
            player.stop()
            throw NSError(domain: "GloryPadAudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not prepare native pad"])
        }
        traceQA("player.play.begin")
        let started = player.play()
        traceQA("player.play.end:\(started)")
        guard started else {
            player.stop()
            throw NSError(domain: "GloryPadAudio", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not start native pad"])
        }
        let outgoing = current
        current = player
        targetVolume = volume
        wantsPlayback = true
        interrupted = false
        fadeDeadline = ProcessInfo.processInfo.systemUptime + fade
        traceQA("player.fade.begin")
        player.setVolume(volume, fadeDuration: fade)
        traceQA("player.fade.end")
        fadeTail(outgoing, seconds: fade)
        return (player, initialGain)
    }

    private func stopPlayers(fade: TimeInterval) {
        wantsPlayback = false
        let player = current
        current = nil
        // Explicit stop applies to every currently audible note, including
        // older overlapping tails. Never extend an existing shorter fade.
        if fade <= 0 {
            player?.stop()
            removeAllTails()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        for entry in Array(tails.values) where entry.deadline - now > fade {
            fadeTail(entry.player, seconds: fade)
        }
        fadeTail(player, seconds: fade)
    }

    @objc func playPad(_ call: CAPPluginCall) {
        audioQueue.async {
            guard let epoch = call.getInt("epoch"), epoch >= self.latestEpoch else { call.resolve(); return }
            self.latestEpoch = epoch
            guard let path = call.getString("path"), let url = self.validatePath(path) else {
                call.reject("Packaged pad unavailable")
                return
            }
            do {
                let volume = Float(max(0, min(1, call.getDouble("volume") ?? 0.75)))
                let fade = max(0, min(3, (call.getDouble("fadeMs") ?? 2000) / 1000))
                _ = try self.startPlayer(url: url, volume: volume, fade: fade)
                call.resolve()
            } catch {
                call.reject("Native pad audio unavailable", nil, error)
            }
        }
    }

    @objc func stopPad(_ call: CAPPluginCall) {
        audioQueue.async {
            guard let epoch = call.getInt("epoch"), epoch >= self.latestEpoch else { call.resolve(); return }
            self.latestEpoch = epoch
            let fade = max(0, min(3, (call.getDouble("fadeMs") ?? 1500) / 1000))
            self.stopPlayers(fade: fade)
            call.resolve()
        }
    }

    @objc func setVolume(_ call: CAPPluginCall) {
        audioQueue.async {
            guard call.getInt("epoch") == self.latestEpoch else { call.resolve(); return }
            self.targetVolume = Float(max(0, min(1, call.getDouble("volume") ?? 0.75)))
            let remaining = self.fadeDeadline - ProcessInfo.processInfo.systemUptime
            self.current?.setVolume(self.targetVolume, fadeDuration: max(0.12, remaining))
            call.resolve()
        }
    }

    @objc func recover(_ call: CAPPluginCall) {
        audioQueue.async {
            if call.getInt("epoch") == self.latestEpoch { self.resumeCurrent() }
            call.resolve()
        }
    }
    private func traceQA(_ stage: String) {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.arguments.contains("--glorypad-audio-qa") else { return }
        qaTrace.append(stage)
        NSLog("GloryPadAudioQA: %@", stage)
        if let folder = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true) {
            try? qaTrace.joined(separator: "\n").write(to: folder.appendingPathComponent("GloryPadAudioQA-progress.txt"),
                                                        atomically: true, encoding: .utf8)
        }
        #endif
    }

    #if targetEnvironment(simulator)
    private var qaTrace: [String] = []
    private final class AudioQARun {
        var checks: [String: Bool] = [:]
        var measured: [String: Any] = [:]
        var error: String?
    }

    private func finishAudioQA(_ run: AudioQARun) {
        // Never leave QA audio playing even after a failed check.
        traceQA("qa.finish")
        stopPlayers(fade: 0)
        removeAllTails()
        let names = ["initialGainZero", "firstPlaying", "nativeLoopEnabled",
                     "firstPlayheadAdvanced", "firstTargetReached", "nativeLoopWrapped",
                     "secondInitialGainZero", "overlapPlaying", "secondNativeLoopEnabled",
                     "crossfadeComplete", "rapidTailsPreserved", "rapidTailsReleased", "stopCompleted", "playbackSession"]
        let ok = run.error == nil && names.allSatisfy { run.checks[$0] == true }
        let report: [String: Any] = [
            "schema": 1, "passed": ok,
            "checks": run.checks,
            "measurements": run.measured,
            "volumeNote": "AVAudioPlayer.volume values are API property readings, not measured acoustic amplitude.",
            "error": run.error ?? ""
        ]
        do {
            let folder = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: folder.appendingPathComponent("GloryPadAudioQA.json"), options: .atomic)
            print("GloryPadAudioQA: \(ok ? "PASS" : "FAIL")")
        } catch {
            print("GloryPadAudioQA: could not write report: \(error)")
        }
    }

    private func runSimulatorAudioQA() {
        let run = AudioQARun()
        traceQA("qa.start")
        guard let firstURL = validatePath("assets/pads-foundations/C.m4a"),
              let secondURL = validatePath("assets/pads-foundations/E.m4a"),
              let thirdURL = validatePath("assets/pads-foundations/G.m4a") else {
            run.error = "Packaged C, E or G AAC missing"
            finishAudioQA(run)
            return
        }
        let target: Float = 0.75
        do {
            let start = try startPlayer(url: firstURL, volume: target, fade: 2.0)
            let first = start.player
            run.measured["entryFadeSeconds"] = 2.0
            run.measured["crossfadeSeconds"] = 2.2
            run.measured["stopFadeSeconds"] = 1.5
            run.measured["firstInitialVolumeProperty"] = start.initialGain
            run.measured["firstDurationSeconds"] = first.duration
            run.checks["initialGainZero"] = abs(start.initialGain) < 0.001
            run.checks["firstPlaying"] = first.isPlaying
            run.checks["nativeLoopEnabled"] = first.numberOfLoops == -1
            run.checks["playbackSession"] = AVAudioSession.sharedInstance().category == .playback
            audioQueue.asyncAfter(deadline: .now() + 0.5) {
                run.measured["firstVolumePropertyAtHalfSecond"] = first.volume
                run.measured["firstPlayheadAtHalfSecond"] = first.currentTime
                run.checks["firstPlayheadAdvanced"] = first.isPlaying && first.currentTime > 0.03
                self.audioQueue.asyncAfter(deadline: .now() + 1.75) {
                    run.measured["firstVolumePropertyAfterFade"] = first.volume
                    run.checks["firstTargetReached"] = abs(first.volume - target) < 0.03
                    // Seek close to the loop boundary in QA only. A continuous
                    // native repeat should cross it with the same player.
                    first.currentTime = max(0, first.duration - 0.15)
                    self.audioQueue.asyncAfter(deadline: .now() + 0.65) {
                        run.measured["firstPlayheadAfterLoop"] = first.currentTime
                        run.checks["nativeLoopWrapped"] = self.current === first &&
                            first.isPlaying && first.currentTime < min(first.duration / 2, 3.0)
                        do {
                            let next = try self.startPlayer(url: secondURL, volume: target, fade: 2.2)
                            let second = next.player
                            run.measured["secondInitialVolumeProperty"] = next.initialGain
                            run.checks["secondInitialGainZero"] = abs(next.initialGain) < 0.001
                            run.checks["overlapPlaying"] = self.current === second &&
                                self.tails[ObjectIdentifier(first)] != nil && first.isPlaying && second.isPlaying
                            run.checks["secondNativeLoopEnabled"] = second.numberOfLoops == -1
                            self.audioQueue.asyncAfter(deadline: .now() + 0.5) {
                                run.measured["crossfadeFirstVolumeProperty"] = first.volume
                                run.measured["crossfadeSecondVolumeProperty"] = second.volume
                                self.audioQueue.asyncAfter(deadline: .now() + 1.9) {
                                    run.measured["secondVolumePropertyAfterFade"] = second.volume
                                    run.checks["crossfadeComplete"] = self.current === second &&
                                        self.tails.isEmpty && !first.isPlaying && second.isPlaying &&
                                        abs(second.volume - target) < 0.03
                                    self.runRapidAudioQA(run, firstURL: firstURL, thirdURL: thirdURL, previous: second, target: target)
                                }
                            }
                        } catch {
                            run.error = error.localizedDescription
                            self.finishAudioQA(run)
                        }
                    }
                }
            }
        } catch {
            run.error = error.localizedDescription
            finishAudioQA(run)
        }
    }
    private func runRapidAudioQA(_ run: AudioQARun, firstURL: URL, thirdURL: URL,
                                 previous: AVAudioPlayer, target: Float) {
        do {
            traceQA("qa.rapid.start")
            let middle = try startPlayer(url: firstURL, volume: target, fade: 2.2).player
            audioQueue.asyncAfter(deadline: .now() + 0.35) {
                do {
                    let newest = try self.startPlayer(url: thirdURL, volume: target, fade: 2.2).player
                    run.checks["rapidTailsPreserved"] = self.current === newest && previous.isPlaying &&
                        middle.isPlaying && newest.isPlaying && self.tails[ObjectIdentifier(previous)] != nil &&
                        self.tails[ObjectIdentifier(middle)] != nil
                    self.audioQueue.asyncAfter(deadline: .now() + 2.45) {
                        run.checks["rapidTailsReleased"] = self.tails.isEmpty &&
                            !previous.isPlaying && !middle.isPlaying && newest.isPlaying &&
                            abs(newest.volume - target) < 0.03
                        self.stopPlayers(fade: 1.5)
                        self.audioQueue.asyncAfter(deadline: .now() + 1.7) {
                            run.checks["stopCompleted"] = self.current == nil && self.tails.isEmpty &&
                                !newest.isPlaying
                            self.finishAudioQA(run)
                        }
                    }
                } catch {
                    run.error = error.localizedDescription
                    self.finishAudioQA(run)
                }
            }
        } catch {
            run.error = error.localizedDescription
            finishAudioQA(run)
        }
    }
    #endif
}
