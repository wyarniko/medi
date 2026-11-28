import AppKit
import MediCore

/// One player Medi can read and move over Apple events.
struct PlayerBackend: Equatable {
    enum Kind: Equatable {
        /// Chrome's scripting suite: Chrome, Arc, Brave, Edge, Vivaldi, Yandex.
        case chromium
        case safari
        case quickTime
        case vlc
        case music
        case spotify
    }

    let kind: Kind
    let bundleID: String
    let name: String
    /// Background music apps are only taken while they are actually playing.
    var requirePlaying = false

    private static let kinds: [String: Kind] = [
        "com.google.Chrome": .chromium,
        "com.google.Chrome.beta": .chromium,
        "com.google.Chrome.dev": .chromium,
        "com.google.Chrome.canary": .chromium,
        "company.thebrowser.Browser": .chromium,
        "com.brave.Browser": .chromium,
        "com.microsoft.edgemac": .chromium,
        "com.vivaldi.Vivaldi": .chromium,
        "ru.yandex.desktop.yandex-browser": .chromium,
        "org.chromium.Chromium": .chromium,
        "com.apple.Safari": .safari,
        "com.apple.SafariTechnologyPreview": .safari,
        "com.apple.QuickTimePlayerX": .quickTime,
        "org.videolan.vlc": .vlc,
        "com.apple.Music": .music,
        "com.spotify.client": .spotify,
    ]

    /// Background players worth trying when the app in front has nothing to scrub.
    static let musicBundleIDs = ["com.spotify.client", "com.apple.Music"]

    init?(app: NSRunningApplication, requirePlaying: Bool = false) {
        guard let id = app.bundleIdentifier, let kind = Self.kinds[id] else { return nil }
        self.kind = kind
        bundleID = id
        name = app.localizedName ?? id
        self.requirePlaying = requirePlaying
    }

    var isBrowser: Bool { kind == .chromium || kind == .safari }

    /// What actually goes over the wire for `target`: VLC only takes whole seconds, the
    /// rest get milliseconds. Equal values need not be sent twice.
    func wireValue(_ target: Double) -> Double {
        kind == .vlc ? target.rounded() : (target * 1000).rounded() / 1000
    }

    /// Seeks to `target` (just reads when nil) and returns where the player is.
    func script(seekTo target: Double?) -> String {
        let seconds = target.map { String(format: "%.3f", wireValue($0)) }
        let app = "application id \"\(bundleID)\""
        switch kind {
        case .chromium:
            return wrap("tell \(app) to execute active tab of front window javascript \"\(Self.pageScript(seconds))\"")
        case .safari:
            return wrap("tell \(app) to do JavaScript \"\(Self.pageScript(seconds))\" in current tab of front window")
        case .quickTime:
            return wrap("""
            tell \(app) to tell front document
                \(seconds.map { "set current time to \($0)" } ?? "")
                return {current time, duration}
            end tell
            """)
        case .vlc:
            return wrap("""
            tell \(app)
                \(target.map { "set current time to \(Int(wireValue($0)))" } ?? "")
                return {current time, duration of current item}
            end tell
            """)
        case .music, .spotify:
            let gate = requirePlaying ? "if player state is not playing then return {}" : "if player state is stopped then return {}"
            return wrap("""
            tell \(app)
                \(gate)
                \(seconds.map { "set player position to \($0)" } ?? "")
                return {player position, duration of current track}
            end tell
            """)
        }
    }

    enum Reply: Equatable {
        case position(PlaybackPosition)
        /// Nothing to scrub here (no video on the page, player stopped).
        case nothing
        /// Media is here but must not be moved directly; use arrow keys.
        case keysOnly
    }

    func parse(_ reply: NSAppleEventDescriptor) -> Reply {
        if isBrowser {
            guard let text = reply.stringValue else { return .nothing }
            if text == "keys" { return .keysOnly }
            return PlaybackPosition(scriptReply: text).map(Reply.position) ?? .nothing
        }
        guard reply.numberOfItems >= 2, let time = reply.atIndex(1), let duration = reply.atIndex(2) else { return .nothing }
        var length = duration.doubleValue
        // Spotify reports milliseconds, although its dictionary says seconds.
        if kind == .spotify { length /= 1000 }
        return .position(PlaybackPosition(time: time.doubleValue, duration: length))
    }

    /// Never wait on a hung app for long: the next slide would queue behind it.
    private func wrap(_ body: String) -> String {
        "with timeout of 2 seconds\n\(body)\nend timeout"
    }

    /// The biggest video on the page, preferring one that is playing. Single quotes only:
    /// it is pasted into an AppleScript string. Replies "time,duration", "" for no video,
    /// or "keys" where writing the position would break the player.
    ///
    /// - Netflix stops with error M7375 when anything but its own player seeks.
    /// - Live streams can claim an endless (or 2^30 s) duration: stay inside the seekable
    ///   window and report no duration.
    static func pageScript(_ seconds: String?) -> String {
        "(function(s){if(/(^|[.])netflix[.]com$/.test(location.hostname))return 'keys';"
            + "var b=null,bs=-1,vs=document.querySelectorAll('video');"
            + "for(var i=0;i<vs.length;i++){var v=vs[i];if(!(v.duration>0))continue;"
            + "var r=v.getBoundingClientRect(),sc=r.width*r.height+(v.paused?0:1e12);if(sc>bs){bs=sc;b=v}}"
            + "if(!b)return '';var n=b.seekable.length,e=n?b.seekable.end(n-1):b.duration;"
            + "var live=!isFinite(b.duration)||b.duration>e+60;"
            + "if(s>=0)b.currentTime=live?Math.min(s,Math.max(0,e-1)):s;"
            + "return b.currentTime+','+(live?-1:b.duration)})(\(seconds ?? "-1"))"
    }

    /// Something to tell the user when the player refused, or nil if it just had nothing.
    func hint(for failure: ScriptFailure) -> String? {
        if failure.number == -1743 {
            return "Allow Medi to control \(name): Privacy › Automation"
        }
        if isBrowser, failure.message.localizedCaseInsensitiveContains("javascript") {
            return kind == .safari
                ? "Safari: Develop › Allow JavaScript from Apple Events"
                : "\(name): View › Developer › Allow JavaScript from Apple Events"
        }
        return nil
    }
}

struct ScriptFailure: Error {
    let number: Int
    let message: String
}


/// Smooth seeking: sets the player's position directly, as the finger moves, instead of
/// pressing ← → (which every player turns into fixed 5–10 s jumps). Players it can't
/// drive (Firefox, Zen, IINA, Netflix…) still get arrow keys on every coarse step.
///
/// Entry points are called from multitouch threads; Apple events run on one serial queue
/// (NSAppleScript is not safe to use concurrently).
final class Scrubber {
    static let shared = Scrubber()

    private enum Mode {
        case idle
        /// Waiting to hear where the player is; steps are held in case it can't be driven.
        case resolving
        case scrubbing(PlayerBackend)
        case keys
    }

    private let queue = DispatchQueue(label: "com.yarniko.medi.scrub", qos: .userInteractive)
    private let lock = NSLock()

    // Guarded by `lock`.
    private var generation = 0
    private var mode: Mode = .idle
    private var offset: Double = 0
    private var sentOffset: Double?
    private var acceleration = ScrubAcceleration(secondsPerMM: 1)
    private var heldSteps: [Int] = []
    private var flushScheduled = false

    // Queue only: where the current session's player is.
    private var timeline: ScrubTimeline?
    private var timelineSession = -1
    private var lastWire: Double?
    private var lastSend: TimeInterval = 0
    private var lastHint: TimeInterval = -100

    private init() {}

    /// True when this slide falls back to arrow keys (and so wants a haptic tick per step).
    var usesKeys: Bool {
        lock.locked { if case .keys = mode { return true } else { return false } }
    }

    func begin(secondsPerMM: Double) {
        let session = lock.locked { () -> Int in
            generation += 1
            mode = .resolving
            offset = 0
            sentOffset = nil
            acceleration = ScrubAcceleration(secondsPerMM: secondsPerMM)
            heldSteps = []
            return generation
        }
        DispatchQueue.main.async {
            let candidates = Self.candidates()
            self.queue.async { self.resolve(candidates, session: session) }
        }
    }

    func move(deltaMM: Double, dt: Double) {
        let scrubbing = lock.locked { () -> Bool in
            switch mode {
            case .resolving:
                offset += acceleration.seconds(forDeltaMM: deltaMM, dt: dt)
                return false
            case .scrubbing:
                offset += acceleration.seconds(forDeltaMM: deltaMM, dt: dt)
                return true
            case .idle, .keys:
                return false
            }
        }
        if scrubbing { scheduleFlush() }
    }

    /// A coarse step: an arrow key if this player can't be scrubbed.
    func step(_ direction: Int) {
        let post = lock.locked { () -> Bool in
            switch mode {
            case .resolving: heldSteps.append(direction); return false
            case .keys: return true
            case .idle, .scrubbing: return false
            }
        }
        if post { DispatchQueue.main.async { Self.postArrow(direction) } }
    }

    /// The last offset still has to land; the session stays until the next `begin`.
    func end() {
        let scrubbing = lock.locked { () -> Bool in
            if case .scrubbing = mode { return true }
            if case .keys = mode { mode = .idle }
            return false
        }
        if scrubbing { scheduleFlush() }
    }

    // MARK: - Resolving the player

    /// Main thread. The app in front first, then music playing in the background.
    private static func candidates() -> [PlayerBackend] {
        var list: [PlayerBackend] = []
        if let front = PlayerApp.current, let backend = PlayerBackend(app: front) {
            list.append(backend)
        }
        for id in PlayerBackend.musicBundleIDs where !list.contains(where: { $0.bundleID == id }) {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
               let backend = PlayerBackend(app: app, requirePlaying: true) {
                list.append(backend)
            }
        }
        return list
    }

    /// Queue.
    private func resolve(_ candidates: [PlayerBackend], session: Int) {
        var hint: String?
        search: for backend in candidates {
            guard isCurrent(session) else { return }
            // Never pop an Automation prompt (or nag) for a background app the user didn't
            // point at: only ask music apps Medi has already been allowed to control.
            if backend.requirePlaying, !Self.mayControlWithoutAsking(backend.bundleID) { continue }
            switch run(backend, seekTo: nil) {
            case .success(.position(let position)):
                Log.gestures.info("Scrubbing \(backend.name, privacy: .public)")
                let started = lock.locked { () -> Bool in
                    guard generation == session else { return false }
                    mode = .scrubbing(backend)
                    heldSteps = []
                    return true
                }
                guard started else { return }
                timeline = ScrubTimeline(start: position, at: Clock.now)
                timelineSession = session
                lastWire = nil
                flushNow()
                return
            case .success(.nothing):
                continue
            case .success(.keysOnly):
                break search
            case .failure(let failure):
                Log.actions.error("Scrub \(backend.name, privacy: .public) failed: \(failure.number) \(failure.message, privacy: .public)")
                if hint == nil, !backend.requirePlaying { hint = backend.hint(for: failure) }
            }
        }
        fallBackToKeys(session: session, hint: hint, onlyWhileResolving: true)
    }

    /// Queue. The rest of this slide uses arrow keys.
    private func fallBackToKeys(session: Int, hint: String?, onlyWhileResolving: Bool) {
        let held = lock.locked { () -> [Int]? in
            guard generation == session else { return nil }
            if onlyWhileResolving {
                guard case .resolving = mode else { return nil }
            }
            mode = .keys
            defer { heldSteps = [] }
            return heldSteps
        }
        guard let held else { return }
        let now = Clock.now
        let showHint = hint != nil && now - lastHint > 20
        if showHint { lastHint = now }
        DispatchQueue.main.async {
            held.forEach(Self.postArrow)
            if showHint, let hint {
                HUD.shared.show(symbol: "exclamationmark.triangle", title: hint, level: nil)
            }
        }
    }

    // MARK: - Seeking

    private func scheduleFlush() {
        let schedule = lock.locked { () -> Bool in
            if flushScheduled { return false }
            flushScheduled = true
            return true
        }
        if schedule { queue.async { self.flushNow() } }
    }

    /// Queue. Sends the latest offset until it stops changing; slow players simply get
    /// fewer, larger seeks.
    private func flushNow() {
        while true {
            let next = lock.locked { () -> (PlayerBackend, Double, Int)? in
                guard case let .scrubbing(backend) = mode, offset != sentOffset, timelineSession == generation else {
                    flushScheduled = false
                    return nil
                }
                sentOffset = offset
                return (backend, offset, generation)
            }
            guard let (backend, offset, session) = next, var timeline else { return }

            // A resting finger lets the player run on: re-read so the next nudge moves on
            // from where it is, instead of snapping back.
            if timeline.isStale(at: Clock.now), case .success(.position(let now)) = run(backend, seekTo: nil) {
                timeline.refresh(now, at: Clock.now)
                lastWire = nil
            }

            let wire = backend.wireValue(timeline.target(for: offset))
            if wire == lastWire {
                self.timeline = timeline
                continue
            }

            // ~60 seeks a second is plenty, and kinder to the page.
            let wait = lastSend + 1.0 / 60 - Clock.now
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            lastSend = Clock.now

            switch run(backend, seekTo: wire) {
            case .success(let reply):
                var position = PlaybackPosition(time: wire, duration: timeline.base.duration)
                if case .position(let reported) = reply { position = reported }
                timeline.confirm(position, offset: offset, at: Clock.now)
                self.timeline = timeline
                lastWire = wire
                DispatchQueue.main.async { Self.showPosition(position, forward: offset >= 0) }
            case .failure(let failure):
                Log.actions.error("Seek \(backend.name, privacy: .public) failed: \(failure.number) \(failure.message, privacy: .public)")
                self.timeline = nil
                lock.locked { flushScheduled = false }
                fallBackToKeys(session: session, hint: backend.hint(for: failure), onlyWhileResolving: false)
                return
            }
        }
    }

    // MARK: - Helpers

    private func isCurrent(_ session: Int) -> Bool {
        lock.locked { generation == session }
    }

    private func run(_ backend: PlayerBackend, seekTo target: Double?) -> Result<PlayerBackend.Reply, ScriptFailure> {
        guard let script = NSAppleScript(source: backend.script(seekTo: target)) else {
            return .failure(ScriptFailure(number: 0, message: "Could not build the script"))
        }
        var error: NSDictionary?
        let reply = script.executeAndReturnError(&error)
        if let error {
            return .failure(ScriptFailure(number: error[NSAppleScript.errorNumber] as? Int ?? 0,
                                          message: error[NSAppleScript.errorMessage] as? String ?? ""))
        }
        return .success(backend.parse(reply))
    }

    /// Whether Apple events to `bundleID` are already allowed (never shows a prompt).
    private static func mayControlWithoutAsking(_ bundleID: String) -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return false }
        return AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, false) == noErr
    }

    /// Main thread.
    private static func showPosition(_ position: PlaybackPosition, forward: Bool) {
        var title = formatPlaybackTime(position.time)
        if let duration = position.duration { title += " / " + formatPlaybackTime(duration) }
        HUD.shared.show(symbol: forward ? "goforward" : "gobackward", title: title, level: position.fraction)
    }

    /// Main thread. ← / → is the seek shortcut nearly every player shares. While Medi's own
    /// panel has the keyboard, the arrows wait until it is handed back to the player.
    private static func postArrow(_ direction: Int) {
        PlayerApp.whenKeyboardFree {
            Keystroke.post(direction > 0 ? Keystroke.rightArrow : Keystroke.leftArrow, flags: Keystroke.arrowFlags)
        }
    }
}
