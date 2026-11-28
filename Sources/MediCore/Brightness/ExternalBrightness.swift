import Foundation

public typealias DisplayID = UInt32

/// A DDC/CI link to one monitor. The app's adapter talks I²C; tests script the answers.
public protocol DDCLink: AnyObject {
    /// VCP "Get Feature" for brightness. nil when the monitor doesn't answer.
    func readBrightness() -> (current: Int, max: Int)?
    /// VCP "Set Feature" for brightness.
    func writeBrightness(_ value: Int) -> Bool
}

public protocol DDCTransport {
    /// nil when the display has no DDC service (built-in, or not matched in the registry).
    func link(for display: DisplayID) -> DDCLink?
}

/// Brightness for monitors macOS can't dim itself.
///
/// All link traffic runs on one serial queue: a transaction takes tens of milliseconds and
/// must not block the caller. Steps that arrive while a write is in flight are applied
/// together in the next write. Levels are cached for the panel and re-read when stale, since
/// the monitor's own buttons can change them.
public final class ExternalBrightness {
    public struct Timing: Sendable {
        /// A cached level older than this is re-read before stepping.
        public var resyncAge: TimeInterval = 10
        /// A monitor that didn't answer is left alone this long before trying again.
        public var unsupportedRetry: TimeInterval = 10
        /// The panel's `level(for:)` triggers a background read at most this often.
        public var panelRefresh: TimeInterval = 5

        public init() {}
    }

    private struct Step {
        var direction: Int
        var fine: Bool
    }

    private final class Monitor {
        let link: DDCLink
        var level: Double?
        var maxValue = 100
        var lastSync = -Double.infinity

        init(link: DDCLink) { self.link = link }
    }

    private let transport: DDCTransport
    private let clock: () -> TimeInterval
    private let queue: DispatchQueue
    private let timing: Timing

    /// Called on the queue after every read or write: the new level, or nil when the
    /// monitor does not answer.
    public var onLevel: ((DisplayID, Double?) -> Void)?

    // Queue only.
    private var monitors: [DisplayID: Monitor] = [:]
    private var unsupportedSince: [DisplayID: TimeInterval] = [:]

    // Any thread, under lock.
    private let lock = NSLock()
    private var pending: [DisplayID: [Step]] = [:]
    private var flushScheduled = false
    private var knownLevels: [DisplayID: Double] = [:]
    private var lastRefresh: [DisplayID: TimeInterval] = [:]

    public init(transport: DDCTransport,
                clock: @escaping () -> TimeInterval,
                timing: Timing = Timing(),
                queue: DispatchQueue = DispatchQueue(label: "com.yarniko.medi.ddc", qos: .userInitiated)) {
        self.transport = transport
        self.clock = clock
        self.timing = timing
        self.queue = queue
    }

    /// Reads the level ahead of the first step, unless it is fresh.
    public func prepare(display: DisplayID) {
        queue.async {
            guard let monitor = self.monitor(for: display) else { return }
            self.sync(monitor, display: display)
        }
    }

    public func step(display: DisplayID, direction: Int, fine: Bool) {
        let schedule: Bool = lock.withLock {
            pending[display, default: []].append(Step(direction: direction, fine: fine))
            defer { flushScheduled = true }
            return !flushScheduled
        }
        if schedule { queue.async { self.flush() } }
    }

    /// Last known level; refreshed in the background at most every few seconds.
    public func level(for display: DisplayID) -> Double? {
        let (level, refresh) = lock.withLock { () -> (Double?, Bool) in
            let due = clock() - (lastRefresh[display] ?? -.infinity) > timing.panelRefresh
            if due { lastRefresh[display] = clock() }
            return (knownLevels[display], due)
        }
        if refresh { prepare(display: display) }
        return level
    }

    /// Display IDs and links change when monitors are connected or rearranged.
    public func forgetDisplays() {
        lock.withLock {
            knownLevels.removeAll()
            lastRefresh.removeAll()
        }
        queue.async {
            self.monitors.removeAll()
            self.unsupportedSince.removeAll()
        }
    }

    // MARK: - Queue

    private func flush() {
        let work: [DisplayID: [Step]] = lock.withLock {
            defer {
                pending.removeAll()
                flushScheduled = false
            }
            return pending
        }
        for (display, steps) in work {
            guard let monitor = monitor(for: display), sync(monitor, display: display), var level = monitor.level else {
                onLevel?(display, nil)
                continue
            }
            for step in steps {
                level = BrightnessStep.next(from: level, direction: step.direction, fine: step.fine)
            }
            monitor.level = level
            publish(level, display: display)
            onLevel?(display, level)

            let value = Int((level * Double(monitor.maxValue)).rounded())
            monitor.lastSync = monitor.link.writeBrightness(value) ? clock() : -.infinity
        }
    }

    /// Re-reads the monitor's level unless it is fresh. False when it never answered.
    @discardableResult
    private func sync(_ monitor: Monitor, display: DisplayID) -> Bool {
        if monitor.level != nil, clock() - monitor.lastSync < timing.resyncAge { return true }
        if let reading = monitor.link.readBrightness(), reading.max > 0 {
            monitor.maxValue = reading.max
            monitor.level = Double(min(reading.current, reading.max)) / Double(reading.max)
            monitor.lastSync = clock()
            publish(monitor.level, display: display)
            onLevel?(display, monitor.level)
            return true
        }
        if monitor.level == nil {
            monitors[display] = nil
            unsupportedSince[display] = clock()
            return false
        }
        return true
    }

    private func monitor(for display: DisplayID) -> Monitor? {
        if let monitor = monitors[display] { return monitor }
        if let since = unsupportedSince[display], clock() - since < timing.unsupportedRetry { return nil }
        guard let link = transport.link(for: display) else {
            unsupportedSince[display] = clock()
            return nil
        }
        let monitor = Monitor(link: link)
        monitors[display] = monitor
        return monitor
    }

    private func publish(_ level: Double?, display: DisplayID) {
        lock.withLock { knownLevels[display] = level }
    }
}
