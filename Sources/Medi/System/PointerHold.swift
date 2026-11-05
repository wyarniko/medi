import CoreGraphics
import Foundation

/// Keeps the pointer exactly where it was when the finger landed on an edge.
///
/// How: after `CGWarpMouseCursorPosition`, macOS ignores local mouse movement for the
/// "local events suppression interval". Warping to the same point on every multitouch
/// frame keeps that window open, so the trackpad never gets to move the cursor — no
/// move-then-snap-back jitter. Releasing sets the interval to 0 and warps once more,
/// so the pointer is free again immediately.
///
/// The hold starts *tentatively* as soon as a finger lands in an edge zone (before we
/// know it is a slide), so the cursor does not drift during the first millimetres.
/// A tentative hold lets go on its own if the finger just rests there.
final class PointerHold {
    static let shared = PointerHold()

    /// Suppression window per warp; must comfortably exceed the frame interval (~8–11 ms).
    private let holdInterval: Double = 0.08
    /// Minimum time between keep-alive warps.
    private let warpSpacing: TimeInterval = 0.012
    /// A tentative hold that has not turned into a slide by then is released.
    private let tentativeLimit: TimeInterval = 0.45

    private typealias SetSuppressionFn = @convention(c) (Double) -> Int32

    /// `CGSetLocalEventsSuppressionInterval` is deprecated but is still the call that
    /// governs the freeze after a warp (its CGEventSource replacement does not).
    private static let setSuppression: SetSuppressionFn? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSetLocalEventsSuppressionInterval") else {
            return nil
        }
        return unsafeBitCast(symbol, to: SetSuppressionFn.self)
    }()

    private struct Hold {
        var point: CGPoint
        var owner: UInt64
        /// nil once committed to a slide.
        var deadline: TimeInterval?
        var lastWarp: TimeInterval
    }

    private let lock = NSLock()
    private var hold: Hold?

    private init() {}

    var isHolding: Bool { lock.locked { hold != nil } }

    /// Finger landed in an edge zone: freeze now, provisionally.
    func beginTentative(device: UInt64, at point: CGPoint) {
        start(Hold(point: point, owner: device, deadline: Clock.now + tentativeLimit, lastWarp: Clock.now))
    }

    /// The touch became a slide or swipe: hold until it ends. If the tentative hold
    /// already lapsed (the finger rested first), freeze where the pointer is now so
    /// nothing jumps.
    func commit(device: UInt64) {
        let committed: Bool = lock.locked {
            guard var current = hold, current.owner == device else { return false }
            current.deadline = nil
            hold = current
            return true
        }
        if !committed, let location = CGEvent(source: nil)?.location {
            start(Hold(point: location, owner: device, deadline: nil, lastWarp: Clock.now))
        }
    }

    /// Called after every multitouch frame, on a multitouch thread.
    func tick() {
        let now = Clock.now
        enum Action { case none, warp(CGPoint), release(CGPoint) }
        let action: Action = lock.locked {
            guard var current = hold else { return .none }
            if let deadline = current.deadline, now > deadline {
                hold = nil
                return .release(current.point)
            }
            guard now - current.lastWarp >= warpSpacing else { return .none }
            current.lastWarp = now
            hold = current
            return .warp(current.point)
        }
        switch action {
        case .none: break
        case .warp(let point): CGWarpMouseCursorPosition(point)
        case .release(let point): unfreeze(at: point)
        }
    }

    func end(device: UInt64) {
        let point: CGPoint? = lock.locked {
            guard let current = hold, current.owner == device else { return nil }
            hold = nil
            return current.point
        }
        if let point { unfreeze(at: point) }
    }

    /// Release no matter which device owns the hold (settings changed, devices rebuilt, quitting).
    func releaseAll() {
        let point: CGPoint? = lock.locked {
            defer { hold = nil }
            return hold?.point
        }
        if let point { unfreeze(at: point) }
    }

    // MARK: - Private

    private func start(_ newHold: Hold) {
        lock.locked { hold = newHold }
        _ = Self.setSuppression?(holdInterval)
        // Belt and braces: honoured at least while we happen to be frontmost.
        CGAssociateMouseAndMouseCursorPosition(0)
        CGWarpMouseCursorPosition(newHold.point)
    }

    private func unfreeze(at point: CGPoint) {
        // A warp with a zero interval ends the suppression window right away.
        _ = Self.setSuppression?(0)
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}
