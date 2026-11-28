import Foundation

/// Turns finger travel along the bottom edge into seconds of playback, with pointer-like
/// acceleration: a slow finger moves frame by frame, a quick flick crosses minutes.
public struct ScrubAcceleration: Sendable {
    /// Seconds per millimetre for a slow finger.
    public var secondsPerMM: Double
    /// Gain multiplier reached at `fastSpeed`.
    public var maxBoost: Double = 8
    /// Finger speeds (mm/s) between which the gain ramps from 1× to `maxBoost`.
    public var slowSpeed: Double = 20
    public var fastSpeed: Double = 220
    /// Time constant of the speed smoothing, in seconds.
    public var smoothingTime: Double = 0.04

    private var speed: Double?

    public init(secondsPerMM: Double) {
        self.secondsPerMM = secondsPerMM
    }

    /// Seconds to move for one movement of the finger. `dt` is the time since the previous
    /// movement, pauses included, so a finger that rests after a flick starts slow again.
    /// Call it for every movement of one slide, in order.
    public mutating func seconds(forDeltaMM delta: Double, dt: Double) -> Double {
        // A missing or bogus interval must not explode the speed.
        let elapsed = max(dt, 0.004)
        let instant = abs(delta) / elapsed
        // Smoothing by time, not by sample: a long pause forgets the old speed entirely.
        let weight = 1 - exp(-elapsed / smoothingTime)
        let smoothed = speed.map { $0 + (instant - $0) * weight } ?? instant
        speed = smoothed
        return delta * secondsPerMM * boost(atSpeed: smoothed)
    }

    public func boost(atSpeed speed: Double) -> Double {
        let t = min(max((speed - slowSpeed) / (fastSpeed - slowSpeed), 0), 1)
        let eased = t * t * (3 - 2 * t)
        return 1 + (maxBoost - 1) * eased
    }
}

/// Where a player is, as reported back after reading or seeking it.
public struct PlaybackPosition: Equatable, Sendable {
    public var time: Double
    /// Nil for live streams or when the player doesn't say.
    public var duration: Double?

    public init(time: Double, duration: Double?) {
        self.time = time
        self.duration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    /// `"12.5,600"` as returned by the page script; an empty string means no video.
    public init?(scriptReply reply: String) {
        let parts = reply.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2, let time = parts[0], time.isFinite else { return nil }
        self.init(time: time, duration: parts[1])
    }

    /// Fraction played, for a progress bar.
    public var fraction: Double? {
        guard let duration else { return nil }
        return min(max(time / duration, 0), 1)
    }

    /// `start + offset`, kept inside the media. Stops a hair short of the end so a
    /// scrub to the end doesn't finish the video and jump to the next one.
    public static func target(from start: PlaybackPosition, offset: Double) -> Double {
        var target = max(0, start.time + offset)
        if let duration = start.duration { target = min(target, max(0, duration - 0.5)) }
        return target
    }
}

/// Where to send the player for a given finger offset. Seeks are relative to the last
/// position the player confirmed, so playback that ran while the finger rested is kept
/// instead of being undone by the next nudge.
public struct ScrubTimeline: Sendable {
    public private(set) var base: PlaybackPosition
    /// Finger offset (seconds) at which `base` was confirmed.
    public private(set) var baseOffset: Double
    public private(set) var confirmedAt: Double

    public init(start: PlaybackPosition, at time: Double) {
        base = start
        baseOffset = 0
        confirmedAt = time
    }

    public func target(for offset: Double) -> Double {
        PlaybackPosition.target(from: base, offset: offset - baseOffset)
    }

    /// The player was sent to `position` for finger offset `offset`.
    public mutating func confirm(_ position: PlaybackPosition, offset: Double, at time: Double) {
        base = PlaybackPosition(time: position.time, duration: position.duration ?? base.duration)
        baseOffset = offset
        confirmedAt = time
    }

    /// The player was read again without moving it (it may have played on meanwhile).
    public mutating func refresh(_ position: PlaybackPosition, at time: Double) {
        confirm(position, offset: baseOffset, at: time)
    }

    /// Long enough since the player last reported that it may have played on noticeably.
    public func isStale(at time: Double, after interval: Double = 0.25) -> Bool {
        time - confirmedAt > interval
    }
}

/// `m:ss`, or `h:mm:ss` from an hour.
public func formatPlaybackTime(_ seconds: Double) -> String {
    let total = Int(max(0, seconds.isFinite ? seconds : 0).rounded(.down))
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}
