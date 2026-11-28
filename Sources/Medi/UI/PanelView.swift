import AppKit
import MediCore
import SwiftUI
import UniformTypeIdentifiers

private enum PanelTab: String, CaseIterable, Identifiable {
    case controls = "Controls"
    case settings = "Settings"

    var id: String { rawValue }
}

struct PanelView: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: SettingsStore
    @State private var tab: PanelTab = .controls

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if !state.multitouchAvailable {
                Banner(symbol: "exclamationmark.triangle.fill", tint: .orange,
                       text: "The multitouch driver could not be loaded.")
            } else if !state.accessibilityTrusted {
                Banner(symbol: "lock.shield.fill", tint: .orange,
                       text: "Allow Accessibility so Medi can change volume and brightness.",
                       actionTitle: "Open Settings", action: Permissions.openAccessibilitySettings)
            }

            Picker("", selection: $tab) {
                ForEach(PanelTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch tab {
            case .controls: ControlsTab(state: state, settings: settings)
            case .settings: SettingsTab(state: state, settings: settings)
            }

            Divider()
            footer
        }
        .padding(16)
        .frame(width: 360)
        .onAppear { state.panelDidAppear() }
        .onDisappear { state.panelDidDisappear() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.7)],
                                         startPoint: .top, endPoint: .bottom))
                Image(nsImage: MenuBarIcon.image)
                    .renderingMode(.template)
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text("Medi").font(.system(size: 15, weight: .semibold))
                Text(statusText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: $settings.values.enabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .help(settings.values.enabled ? "Pause edge gestures" : "Resume edge gestures")
        }
    }

    private var statusText: String {
        if !settings.values.enabled { return "Paused" }
        switch state.trackpads.count {
        case 0: return "No trackpad found"
        case 1: return "Listening on \(state.trackpads[0].name)"
        default: return "Listening on \(state.trackpads.count) trackpads"
        }
    }

    private var footer: some View {
        HStack {
            Text("Medi 1.0")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Quit Medi") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
                .keyboardShortcut("q")
        }
    }
}

// MARK: - Controls

private struct ControlsTab: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TrackpadDiagram(state: state, settings: settings)
                .frame(height: 176)

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Corners", detail: "double-tap")
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        CornerPicker(corner: .topLeft, settings: settings)
                        CornerPicker(corner: .topRight, settings: settings)
                    }
                    GridRow {
                        CornerPicker(corner: .bottomLeft, settings: settings)
                        CornerPicker(corner: .bottomRight, settings: settings)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Edges")
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        FeatureTile(title: "Volume", symbol: "speaker.wave.2.fill", isOn: $settings.values.volumeEnabled)
                        FeatureTile(title: "Brightness", symbol: "sun.max.fill", isOn: $settings.values.brightnessEnabled)
                    }
                    GridRow {
                        FeatureTile(title: "Key Light", symbol: "light.max", isOn: $settings.values.keyLightEnabled)
                        FeatureTile(title: settings.values.bottomMode.tileTitle, symbol: settings.values.bottomMode.symbol,
                                    isOn: $settings.values.mediaStripEnabled)
                    }
                }
                SettingRow(title: "Bottom edge", subtitle: settings.values.bottomMode.subtitle) {
                    Picker("", selection: $settings.values.bottomMode) {
                        ForEach(BottomEdgeMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 150)
                    .disabled(!settings.values.mediaStripEnabled)
                }
                SettingRow(title: "Double-tap bottom to play/pause") {
                    Toggle("", isOn: $settings.values.bottomDoubleTap).toggleStyle(.switch).labelsHidden().controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Feel")
                SettingRow(title: "Haptics") {
                    Picker("", selection: $settings.values.hapticLevel) {
                        ForEach(HapticLevel.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    // The four segments need a bit more than 210; trailing alignment keeps
                    // the overflow on the left instead of spilling past the right margin.
                    .frame(width: 210, alignment: .trailing)
                }
                SettingRow(title: "Speed") {
                    HStack(spacing: 6) {
                        Image(systemName: "tortoise.fill").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $settings.values.sensitivity, in: 0...1)
                        Image(systemName: "hare.fill").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(width: 210)
                }
                SettingRow(title: "Edge width") {
                    HStack(spacing: 6) {
                        Slider(value: $settings.values.edgeWidthMM, in: 3...12, step: 0.5)
                        Text(String(format: "%.1f mm", settings.values.edgeWidthMM))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                    .frame(width: 210)
                }
            }
        }
    }
}

/// A full-width tile that drops down the list of corner actions. SwiftUI's `Menu` sizes
/// itself to its title and won't stretch, so the four pickers never lined up.
private struct CornerPicker: View {
    let corner: Corner
    @ObservedObject var settings: SettingsStore
    @State private var anchor = MenuAnchor()

    var body: some View {
        let action = settings.values.action(for: corner)
        VStack(alignment: .leading, spacing: 4) {
            Text(corner.title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(action: showMenu) {
                HStack(spacing: 6) {
                    Image(systemName: action.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 18)
                    Text(currentTitle)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(action == .none ? Color.secondary : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(MenuAnchorView(anchor: anchor))
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(corner.title) corner, double-tap")
            .accessibilityValue(currentTitle)
            .accessibilityHint("Opens a list of actions")
            .help("Double-tap the \(corner.title.lowercased()) corner: \(currentTitle)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func showMenu() {
        let current = settings.values.action(for: corner)
        let menu = NSMenu()
        menu.autoenablesItems = false
        for action in CornerAction.allCases {
            if action.startsGroup { menu.addItem(.separator()) }
            let item = ClosureMenuItem(title: action.title) { choose(action) }
            item.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
            item.state = action == current ? .on : .off
            menu.addItem(item)
        }
        anchor.popUp(menu)
    }

    private var currentTitle: String {
        let action = settings.values.action(for: corner)
        if action == .openApp, let path = settings.values.cornerApps[corner] {
            return FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
        }
        return action.title
    }

    private func choose(_ action: CornerAction) {
        guard action == .openApp else {
            settings.values.cornerActions[corner] = action
            return
        }
        DispatchQueue.main.async {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.prompt = "Choose"
            panel.message = "Pick the app to open with a double-tap on the \(corner.title.lowercased()) corner."
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK, let url = panel.url {
                settings.values.cornerApps[corner] = url.path
                settings.values.cornerActions[corner] = .openApp
            }
        }
    }
}

/// Remembers the AppKit view behind a SwiftUI control so a menu can drop down from it.
private final class MenuAnchor {
    weak var view: NSView?

    /// Synchronous: tracking ends and the chosen item fires before this returns, so the
    /// caller's reference keeps the menu alive long enough. Storing it would form a cycle
    /// (menu → item handler → view → anchor → menu).
    func popUp(_ menu: NSMenu) {
        guard let view, view.window != nil else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            return
        }
        menu.minimumWidth = view.bounds.width
        let below = NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : view.bounds.minY - 4)
        menu.popUp(positioning: nil, at: below, in: view)
    }
}

private struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func fire() { handler() }
}

// MARK: - Settings

private struct SettingsTab: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingRow(title: "Swap sides", subtitle: "Brightness on the right, volume on the left") {
                switchToggle($settings.values.swapSides)
            }
            SettingRow(title: "Active area", subtitle: "Part of a side edge, from the bottom") {
                Picker("", selection: $settings.values.activeArea) {
                    ForEach(ActiveArea.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
            }
            SettingRow(title: "Require key", subtitle: "Slide only while it is held") {
                Picker("", selection: $settings.values.requiredKey) {
                    ForEach(RequiredKey.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
            }
            SettingRow(title: "Hold pointer", subtitle: "The cursor waits while you slide") {
                switchToggle($settings.values.holdPointer)
            }
            SettingRow(title: "Precise sliding", subtitle: "Quarter steps, as if ⇧⌥ were held") {
                switchToggle($settings.values.preciseSliding)
            }
            SettingRow(title: "Ignore corner clicks", subtitle: "Tapping an active corner won't click") {
                switchToggle($settings.values.ignoreCornerClicks)
            }
            SettingRow(title: "Appearance") {
                Picker("", selection: $settings.values.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
            }
            SettingRow(title: "Open at login") {
                switchToggle(Binding(get: { state.openAtLogin }, set: { state.setOpenAtLogin($0) }))
            }
            if let error = state.loginItemError {
                Text(error).font(.caption).foregroundStyle(.red)
            }

            Divider()

            SettingRow(title: state.accessibilityTrusted ? "Accessibility allowed" : "Accessibility needed",
                       subtitle: "Used to post volume and brightness keys") {
                if state.accessibilityTrusted {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Open Settings", action: Permissions.openAccessibilitySettings).controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SectionTitle("Trackpads")
                    Spacer()
                    Button("Rescan") { state.rescanDevices() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
                if state.trackpads.isEmpty {
                    Text("No trackpad found. Connect a Magic Trackpad and it will appear here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(state.trackpads) { trackpad in
                    HStack(spacing: 8) {
                        Image(systemName: trackpad.isBuiltIn ? "laptopcomputer" : "rectangle.and.hand.point.up.left")
                            .frame(width: 18)
                            .foregroundStyle(.secondary)
                        Text(trackpad.name).font(.callout)
                        Spacer()
                        Text(trackpad.sizeDescription)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                    }
                }
            }
        }
    }

    private func switchToggle(_ binding: Binding<Bool>) -> some View {
        Toggle("", isOn: binding)
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
    }
}

// MARK: - Building blocks

private struct SectionTitle: View {
    let title: String
    let detail: String?

    init(_ title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}

private struct SettingRow<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .medium))
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            content
        }
    }
}

private struct FeatureTile: View {
    let title: String
    let symbol: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 18)
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct Banner: View {
    let symbol: String
    let tint: Color
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(actionTitle, action: action).controlSize(.small)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.12)))
    }
}
