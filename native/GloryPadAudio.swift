// App-local Capacitor plugin, appended to the generated SceneDelegate.swift.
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
    private var tail: AVAudioPlayer?
    private var tailStop: DispatchWorkItem?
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
            self?.handleInterruption(notification)
        }
    }

    deinit {
        if let observer = observer { NotificationCenter.default.removeObserver(observer) }
        tailStop?.cancel()
        current?.stop()
        tail?.stop()
    }

    private func activatePlaybackSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [])
        try session.setActive(true)
    }

    private func removeTail() {
        tailStop?.cancel()
        tailStop = nil
        tail?.stop()
        tail = nil
    }

    private func fadeTail(_ player: AVAudioPlayer?, seconds: TimeInterval) {
        removeTail()
        guard let player = player else { return }
        if seconds <= 0 || !player.isPlaying {
            player.stop()
            return
        }
        tail = player
        player.setVolume(0, fadeDuration: seconds)
        let stop = DispatchWorkItem { [weak self, weak player] in
            guard let self = self, let player = player, self.tail === player else { return }
            player.stop()
            self.tail = nil
            self.tailStop = nil
        }
        tailStop = stop
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.05, execute: stop)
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
            removeTail()
        } else {
            interrupted = false
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume) {
                resumeCurrent()
            }
        }
    }

    @objc func playPad(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard let epoch = call.getInt("epoch"), epoch >= self.latestEpoch else { call.resolve(); return }
            self.latestEpoch = epoch
            guard let path = call.getString("path"), let url = self.validatePath(path) else {
                call.reject("Packaged pad unavailable")
                return
            }
            do {
                let player = try AVAudioPlayer(contentsOf: url)
                try self.activatePlaybackSession()
                let volume = Float(max(0, min(1, call.getDouble("volume") ?? 0.75)))
                let fade = max(0, min(3, (call.getDouble("fadeMs") ?? 2000) / 1000))
                player.numberOfLoops = -1
                player.volume = 0
                guard player.prepareToPlay(), player.play() else {
                    player.stop()
                    call.reject("Could not start native pad")
                    return
                }
                let outgoing = self.current
                self.current = player
                self.targetVolume = volume
                self.wantsPlayback = true
                self.interrupted = false
                self.fadeDeadline = ProcessInfo.processInfo.systemUptime + fade
                player.setVolume(volume, fadeDuration: fade)
                self.fadeTail(outgoing, seconds: fade)
                call.resolve()
            } catch {
                call.reject("Native pad audio unavailable", nil, error)
            }
        }
    }

    @objc func stopPad(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard let epoch = call.getInt("epoch"), epoch >= self.latestEpoch else { call.resolve(); return }
            self.latestEpoch = epoch
            self.wantsPlayback = false
            let player = self.current
            self.current = nil
            let fade = max(0, min(3, (call.getDouble("fadeMs") ?? 1500) / 1000))
            self.fadeTail(player, seconds: fade)
            call.resolve()
        }
    }

    @objc func setVolume(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard call.getInt("epoch") == self.latestEpoch else { call.resolve(); return }
            self.targetVolume = Float(max(0, min(1, call.getDouble("volume") ?? 0.75)))
            let remaining = self.fadeDeadline - ProcessInfo.processInfo.systemUptime
            self.current?.setVolume(self.targetVolume, fadeDuration: max(0.12, remaining))
            call.resolve()
        }
    }

    @objc func recover(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            if call.getInt("epoch") == self.latestEpoch { self.resumeCurrent() }
            call.resolve()
        }
    }
}
