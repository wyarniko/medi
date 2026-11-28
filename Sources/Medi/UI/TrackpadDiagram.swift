import MediCore
import SwiftUI

/// Live picture of the trackpad: levels on the edges that set them, corner actions in
/// the corners, and the edge being slid lit up.
struct TrackpadDiagram: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: SettingsStore

    private var leftControl: EdgeControl { settings.values.swapSides ? .volume : .brightness }
    private var rightControl: EdgeControl { settings.values.swapSides ? .brightness : .volume }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.045))
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)

            HStack {
                VerticalMeter(control: leftControl, level: level(leftControl), muted: isMuted(leftControl),
                              enabled: isEnabled(leftControl), active: state.activeControl == leftControl)
                Spacer()
                VerticalMeter(control: rightControl, level: level(rightControl), muted: isMuted(rightControl),
                              enabled: isEnabled(rightControl), active: state.activeControl == rightControl)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 34)

            VStack {
                HorizontalMeter(level: state.levels.keyLight, enabled: settings.values.keyLightEnabled,
                                active: state.activeControl == .keyLight)
                    .frame(width: 118)
                    .padding(.top, 11)
                Spacer()
                MediaStrip(mode: settings.values.bottomMode, enabled: settings.values.mediaStripEnabled,
                           playPause: settings.values.bottomDoubleTap, active: state.activeControl == .seek)
                    .padding(.bottom, 11)
            }

            ForEach(Corner.allCases, id: \.self) { corner in
                CornerBadge(action: settings.values.action(for: corner), appPath: settings.values.cornerApps[corner])
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment(for: corner))
                    .padding(8)
            }

            centerLabel
        }
        .opacity(settings.values.enabled ? 1 : 0.55)
        .animation(.easeOut(duration: 0.15), value: state.activeControl)
    }

    @ViewBuilder
    private var centerLabel: some View {
        if let active = state.activeControl, let value = level(active) {
            VStack(spacing: 2) {
                Text(active.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(Int((value * 100).rounded()))%")
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
            }
        } else if let active = state.activeControl {
            // No level to read back (seeking): just say what is happening.
            VStack(spacing: 4) {
                Image(systemName: active.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(active.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if !settings.values.enabled {
            Text("Paused")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Text("Slide an edge")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private func alignment(for corner: Corner) -> Alignment {
        switch corner {
        case .topLeft: return .topLeading
        case .topRight: return .topTrailing
        case .bottomLeft: return .bottomLeading
        case .bottomRight: return .bottomTrailing
        }
    }

    private func level(_ control: EdgeControl) -> Double? {
        switch control {
        case .volume:
            guard let volume = state.levels.volume else { return nil }
            return state.levels.muted ? 0 : Double(volume)
        case .brightness:
            return state.levels.brightness.map(Double.init)
        case .keyLight:
            return state.levels.keyLight.map(Double.init)
        case .seek:
            return nil
        }
    }

    private func isMuted(_ control: EdgeControl) -> Bool {
        control == .volume && state.levels.muted
    }

    private func isEnabled(_ control: EdgeControl) -> Bool {
        switch control {
        case .volume: return settings.values.volumeEnabled
        case .brightness: return settings.values.brightnessEnabled
        case .keyLight: return settings.values.keyLightEnabled
        case .seek: return settings.values.mediaStripEnabled && settings.values.bottomMode == .seek
        }
    }
}

extension EdgeControl {
    var title: String {
        switch self {
        case .volume: return "Volume"
        case .brightness: return "Brightness"
        case .keyLight: return "Key Light"
        case .seek: return "Seeking"
        }
    }

    var symbol: String {
        switch self {
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .keyLight: return "light.max"
        case .seek: return "arrow.left.and.right"
        }
    }
}

private struct VerticalMeter: View {
    let control: EdgeControl
    let level: Double?
    let muted: Bool
    let enabled: Bool
    let active: Bool

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: muted ? "speaker.slash.fill" : control.symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(height: 12)
            GeometryReader { geometry in
                ZStack(alignment: .bottom) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule()
                        .fill(active ? Color.accentColor : Color.primary.opacity(0.45))
                        .frame(height: max(6, geometry.size.height * (level ?? 0)))
                        .opacity(level == nil ? 0 : 1)
                }
            }
            .frame(width: active ? 8 : 6)
            Text(level.map { "\(Int(($0 * 100).rounded()))" } ?? "–")
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 26)
        }
        .foregroundStyle(active ? Color.accentColor : Color.primary)
        .opacity(enabled ? 1 : 0.3)
        .help(enabled ? "\(control.title) — slide this edge" : "\(control.title) is off")
    }
}

private struct HorizontalMeter: View {
    let level: Float?
    let enabled: Bool
    let active: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "light.min").font(.system(size: 9, weight: .semibold))
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule()
                        .fill(active ? Color.accentColor : Color.primary.opacity(0.45))
                        .frame(width: max(6, geometry.size.width * Double(level ?? 0)))
                        .opacity(level == nil ? 0 : 1)
                }
            }
            .frame(height: active ? 8 : 6)
            Image(systemName: "light.max").font(.system(size: 9, weight: .semibold))
        }
        .frame(height: 12)
        .foregroundStyle(active ? Color.accentColor : Color.primary)
        .opacity(enabled ? 1 : 0.3)
        .help("Key light — slide the top edge sideways")
    }
}

private struct MediaStrip: View {
    let mode: BottomEdgeMode
    let enabled: Bool
    let playPause: Bool
    let active: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: mode == .seek ? "gobackward" : "backward.fill")
            switch (mode, playPause) {
            case (_, true):
                Image(systemName: "playpause.fill")
            case (.seek, false):
                // A scrubber track: this edge is a slider here.
                Capsule()
                    .fill(active ? Color.accentColor : Color.primary.opacity(0.3))
                    .frame(width: 72, height: active ? 5 : 3)
            case (.skipTracks, false):
                Capsule().fill(Color.primary.opacity(0.2)).frame(width: 44, height: 3)
            }
            Image(systemName: mode == .seek ? "goforward" : "forward.fill")
        }
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(active ? Color.accentColor : Color.primary)
        .opacity(enabled ? (active ? 1 : 0.8) : 0.3)
        .help(mode == .seek ? "Slide along the bottom edge to scrub the playing video" : "Swipe the bottom edge to skip tracks")
    }
}

private struct CornerBadge: View {
    let action: CornerAction
    let appPath: String?

    var body: some View {
        let title: String = {
            if action == .openApp, let appPath {
                return FileManager.default.displayName(atPath: appPath).replacingOccurrences(of: ".app", with: "")
            }
            return action == .none ? "—" : action.title
        }()
        Text(title)
            .font(.system(size: 9, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.primary.opacity(action == .none ? 0.03 : 0.08)))
            .foregroundStyle(action == .none ? .tertiary : .secondary)
            .frame(maxWidth: 92)
    }
}
