/// Brightness stepping for displays macOS doesn't step itself (external monitors).
/// Mirrors the brightness keys: 16 steps over the full range, or 64 with fine control,
/// snapped to that grid so a level set elsewhere (monitor buttons) lines up after one step.
public enum BrightnessStep {
    public static func next(from level: Double, direction: Int, fine: Bool) -> Double {
        guard direction != 0 else { return level }
        let step = fine ? 1.0 / 64 : 1.0 / 16
        let position = level / step
        let snapped = direction > 0
            ? (position + 1e-6).rounded(.down) + 1
            : (position - 1e-6).rounded(.up) - 1
        return min(1, max(0, snapped * step))
    }
}
