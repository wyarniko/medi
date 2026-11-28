import Foundation

public enum BrightnessRoute: Equatable, Sendable {
    /// The built-in display: brightness keys, so macOS shows its own display and ⇧⌥ works.
    case keys
    /// Apple external displays, through DisplayServices.
    case displayServices
    /// Any other monitor, through DDC/CI.
    case ddc
}

/// What the brightness module needs to know about displays. The app answers with
/// CoreGraphics and the private DisplayServices framework.
public protocol DisplayProbe {
    func displayUnderPointer() -> DisplayID
    func isBuiltIn(_ display: DisplayID) -> Bool
    /// DisplayServices can drive this display.
    func canChangeBrightness(_ display: DisplayID) -> Bool
    func brightness(of display: DisplayID) -> Double?
    func setBrightness(_ level: Double, of display: DisplayID) -> Bool
}

/// Brightness of the display under the pointer, chosen when a slide begins. Main thread.
public final class BrightnessController {
    private let probe: DisplayProbe
    private let external: ExternalBrightness
    private let pressKey: (_ direction: Int, _ fine: Bool) -> Void
    private var slideDisplay: DisplayID?

    /// A level set through DisplayServices. DDC levels arrive through `external.onLevel`.
    public var onLevel: ((DisplayID, Double) -> Void)?

    public init(probe: DisplayProbe, external: ExternalBrightness, pressKey: @escaping (_ direction: Int, _ fine: Bool) -> Void) {
        self.probe = probe
        self.external = external
        self.pressKey = pressKey
    }

    public func route(for display: DisplayID) -> BrightnessRoute {
        if probe.isBuiltIn(display) { return .keys }
        if probe.canChangeBrightness(display) { return .displayServices }
        return .ddc
    }

    public func beginSlide() {
        let display = probe.displayUnderPointer()
        slideDisplay = display
        if route(for: display) == .ddc { external.prepare(display: display) }
    }

    public func endSlide() {
        slideDisplay = nil
    }

    public func step(_ direction: Int, fine: Bool) {
        let display = slideDisplay ?? probe.displayUnderPointer()
        switch route(for: display) {
        case .keys:
            pressKey(direction, fine)
        case .displayServices:
            guard let current = probe.brightness(of: display) else { return }
            let level = BrightnessStep.next(from: current, direction: direction, fine: fine)
            _ = probe.setBrightness(level, of: display)
            onLevel?(display, level)
        case .ddc:
            external.step(display: display, direction: direction, fine: fine)
        }
    }

    /// For the panel: the display under the pointer right now.
    public var level: Double? {
        let display = probe.displayUnderPointer()
        switch route(for: display) {
        case .keys, .displayServices: return probe.brightness(of: display)
        case .ddc: return external.level(for: display)
        }
    }
}
