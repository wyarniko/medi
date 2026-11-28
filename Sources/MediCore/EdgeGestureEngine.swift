import Foundation

/// Recognises edge slides, bottom swipes (or seek slides) and corner double-taps for ONE trackpad.
///
/// Feed it every multitouch frame of the device. It is not thread safe; frames of a
/// single device arrive serially, so keep one engine per device.
public final class EdgeGestureEngine {
    private struct Candidate {
        var touchID: Int32
        var startX: Double
        var startY: Double
        var startTime: Double
        var edges: [Edge]
        var tapZone: TapZone?
        var maxDistance: Double = 0
    }

    private struct Slide {
        var touchID: Int32
        var control: EdgeControl
        var vertical: Bool
        var anchor: Double
        /// Where the finger was on the previous frame, for continuous (seek) slides.
        var lastPosition: Double
        var lastTime: Double
    }

    private struct Swipe {
        var touchID: Int32
        var startX: Double
        var fired = false
    }

    private struct LastTap {
        var zone: TapZone
        var liftTime: Double
    }

    private enum Phase {
        case idle
        /// Touch that is not ours; wait until every finger lifts.
        case ignored
        case candidate(Candidate)
        case sliding(Slide)
        case swiping(Swipe)
    }

    private var phase: Phase = .idle
    private var lastTap: LastTap?

    public init() {}

    public var isIdle: Bool {
        if case .idle = phase { return true }
        return false
    }

    /// The control being slid right now, if any.
    public var activeControl: EdgeControl? {
        if case .sliding(let slide) = phase { return slide.control }
        return nil
    }

    public func reset() {
        phase = .idle
        lastTap = nil
    }

    public func process(_ frame: TouchFrame, config: GestureConfig) -> [GestureEvent] {
        let touches = frame.touches

        guard config.enabled else {
            let events = endCurrent()
            phase = touches.isEmpty ? .idle : .ignored
            return events
        }

        switch phase {
        case .idle:
            guard !touches.isEmpty else { return [] }
            guard touches.count == 1, let candidate = makeCandidate(touches[0], frame: frame, config: config) else {
                phase = .ignored
                return []
            }
            phase = .candidate(candidate)
            return [.candidateBegan(tapZone: candidate.tapZone)]

        case .ignored:
            if touches.isEmpty { phase = .idle }
            return []

        case .candidate(let candidate):
            return updateCandidate(candidate, frame: frame, config: config)

        case .sliding(var slide):
            guard touches.count == 1, let touch = touches.first, touch.id == slide.touchID else {
                phase = touches.isEmpty ? .idle : .ignored
                return [.slideEnded(slide.control)]
            }
            let events = advance(&slide, touch: touch, frame: frame, config: config)
            phase = .sliding(slide)
            return events

        case .swiping(var swipe):
            guard touches.count == 1, let touch = touches.first, touch.id == swipe.touchID else {
                phase = touches.isEmpty ? .idle : .ignored
                return [.swipeEnded]
            }
            var events: [GestureEvent] = []
            let dx = touch.x - swipe.startX
            if !swipe.fired, abs(dx) >= config.swipeMM {
                swipe.fired = true
                events.append(.skipTrack(forward: dx > 0))
            }
            phase = .swiping(swipe)
            return events
        }
    }

    // MARK: - Private

    private func endCurrent() -> [GestureEvent] {
        switch phase {
        case .candidate: return [.candidateEnded(tapped: false)]
        case .sliding(let slide): return [.slideEnded(slide.control)]
        case .swiping: return [.swipeEnded]
        case .idle, .ignored: return []
        }
    }

    private func makeCandidate(_ touch: TouchPoint, frame: TouchFrame, config: GestureConfig) -> Candidate? {
        if frame.modifiers.typingRecently { return nil }

        let width = frame.width
        let height = frame.height
        let strip = config.edgeWidthMM

        let keyHeld: Bool
        switch config.requiredKey {
        case .none: keyHeld = true
        case .fn: keyHeld = frame.modifiers.fn
        case .option: keyHeld = frame.modifiers.option
        }

        var edges: [Edge] = []
        if keyHeld {
            let sideAllowed = touch.y <= height * config.activeArea.fraction + 0.001
            func sideEnabled(_ edge: Edge) -> Bool {
                guard sideAllowed, let control = config.control(for: edge) else { return false }
                return config.isEnabled(control)
            }
            if touch.x <= strip, sideEnabled(.left) { edges.append(.left) }
            if touch.x >= width - strip, sideEnabled(.right) { edges.append(.right) }
            if touch.y >= height - strip, config.keyLightEnabled { edges.append(.top) }
            if touch.y <= strip, config.mediaStripEnabled { edges.append(.bottom) }
        }

        var tapZone: TapZone?
        let cornerSize = max(config.cornerSizeMM, strip)
        let horizontal: Bool? = touch.x <= cornerSize ? false : (touch.x >= width - cornerSize ? true : nil) // true = right
        let vertical: Bool? = touch.y <= cornerSize ? false : (touch.y >= height - cornerSize ? true : nil)  // true = top
        if let isRight = horizontal, let isTop = vertical {
            let corner: Corner = isTop ? (isRight ? .topRight : .topLeft) : (isRight ? .bottomRight : .bottomLeft)
            if config.activeCorners.contains(corner) { tapZone = .corner(corner) }
        } else if config.bottomDoubleTapEnabled, touch.y <= strip {
            tapZone = .bottomCenter
        }

        guard !edges.isEmpty || tapZone != nil else { return nil }
        return Candidate(touchID: touch.id, startX: touch.x, startY: touch.y, startTime: frame.time,
                         edges: edges, tapZone: tapZone)
    }

    private func updateCandidate(_ candidate: Candidate, frame: TouchFrame, config: GestureConfig) -> [GestureEvent] {
        var c = candidate
        let touches = frame.touches

        if touches.isEmpty {
            phase = .idle
            let duration = frame.time - c.startTime
            let isTap = c.tapZone != nil && duration <= config.tapMaxDuration && c.maxDistance <= config.tapMaxMoveMM
            var events: [GestureEvent] = [.candidateEnded(tapped: isTap)]
            if isTap, let zone = c.tapZone {
                if let last = lastTap, last.zone == zone, c.startTime - last.liftTime <= config.doubleTapInterval {
                    lastTap = nil
                    switch zone {
                    case .corner(let corner): events.append(.cornerDoubleTap(corner))
                    case .bottomCenter: events.append(.bottomDoubleTap)
                    }
                } else {
                    lastTap = LastTap(zone: zone, liftTime: frame.time)
                }
            } else {
                lastTap = nil
            }
            return events
        }

        guard touches.count == 1, let touch = touches.first, touch.id == c.touchID else {
            phase = .ignored
            return [.candidateEnded(tapped: false)]
        }

        let dx = touch.x - c.startX
        let dy = touch.y - c.startY
        let distance = (dx * dx + dy * dy).squareRoot()
        c.maxDistance = max(c.maxDistance, distance)

        for edge in c.edges {
            let along = edge.slidesVertically ? dy : dx
            let across = edge.slidesVertically ? dx : dy
            guard abs(along) >= config.activationMM, abs(along) >= config.dominanceRatio * abs(across) else { continue }

            if edge == .bottom, config.bottomMode == .skipTracks {
                phase = .swiping(Swipe(touchID: touch.id, startX: c.startX))
                return [.candidateEnded(tapped: false), .swipeBegan]
            }
            guard let control = config.control(for: edge) else { continue }
            let start = edge.slidesVertically ? c.startY : c.startX
            var slide = Slide(touchID: touch.id, control: control, vertical: edge.slidesVertically,
                              anchor: start, lastPosition: start, lastTime: c.startTime)
            var events: [GestureEvent] = [.candidateEnded(tapped: false), .slideBegan(control)]
            events += advance(&slide, touch: touch, frame: frame, config: config)
            phase = .sliding(slide)
            return events
        }

        let movingAlongSomeEdge = c.edges.contains { edge in
            let along = edge.slidesVertically ? dy : dx
            let across = edge.slidesVertically ? dx : dy
            return abs(along) > abs(across)
        }
        if distance >= config.cancelMM || (distance >= config.earlyCancelMM && !movingAlongSomeEdge) {
            phase = .ignored
            return [.candidateEnded(tapped: false)]
        }

        phase = .candidate(c)
        return []
    }

    private func advance(_ slide: inout Slide, touch: TouchPoint, frame: TouchFrame, config: GestureConfig) -> [GestureEvent] {
        let position = slide.vertical ? touch.y : touch.x
        let fine = slide.control.hasFineSteps && (config.preciseSliding || (frame.modifiers.shift && frame.modifiers.option))
        let stepLength = max(0.5, fine ? config.stepDistanceMM / max(config.fineDivisor, 1) : config.stepDistanceMM)

        var events: [GestureEvent] = []
        if slide.control == .seek, position != slide.lastPosition {
            // `dt` spans any frames the finger rested, so the speed it implies is honest.
            events.append(.seekMoved(deltaMM: position - slide.lastPosition, dt: frame.time - slide.lastTime))
            slide.lastPosition = position
            slide.lastTime = frame.time
        }

        var delta = position - slide.anchor
        let maxStepsPerFrame = 16
        while delta >= stepLength, events.count < maxStepsPerFrame {
            events.append(.step(slide.control, direction: 1, fine: fine))
            slide.anchor += stepLength
            delta -= stepLength
        }
        while delta <= -stepLength, events.count < maxStepsPerFrame {
            events.append(.step(slide.control, direction: -1, fine: fine))
            slide.anchor -= stepLength
            delta += stepLength
        }
        if events.count == maxStepsPerFrame { slide.anchor = position }
        return events
    }
}
