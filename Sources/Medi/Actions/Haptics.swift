import AppKit
import CMultitouch

enum HapticLevel: String, CaseIterable, Identifiable, Codable {
    case off, light, medium, strong

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .light: return "Light"
        case .medium: return "Medium"
        case .strong: return "Strong"
        }
    }

    /// MTActuator waveform IDs (weak, medium, strong clicks).
    var actuationID: Int32 {
        switch self {
        case .off: return 0
        case .light: return 3
        case .medium: return 4
        case .strong: return 6
        }
    }
}

/// Taps the Taptic Engine of the trackpad that is being touched.
final class Haptics {
    static let shared = Haptics()

    private let lock = NSLock()
    private var actuators: [UInt64: CFTypeRef] = [:]
    private var failures: [UInt64: Int] = [:]

    private init() {}

    /// Safe to call from any thread.
    func tick(device: UInt64, level: HapticLevel) {
        guard level != .off else { return }
        let fired: Bool = lock.locked {
            guard failures[device, default: 0] < 3 else { return false }
            if actuators[device] == nil, let actuator = CMTActuatorCreate(device) {
                if CMTActuatorOpen(actuator) {
                    actuators[device] = actuator
                } else {
                    failures[device, default: 0] += 1
                }
            }
            guard let actuator = actuators[device] else { return false }
            if CMTActuatorActuate(actuator, level.actuationID, 0, 0, 2) == 0 { return true }
            CMTActuatorClose(actuator)
            actuators[device] = nil
            failures[device, default: 0] += 1
            return false
        }
        if !fired {
            DispatchQueue.main.async {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
    }

    /// Devices were rebuilt: actuators may point at stale hardware.
    func reset() {
        lock.locked {
            for actuator in actuators.values { CMTActuatorClose(actuator) }
            actuators.removeAll()
            failures.removeAll()
        }
    }
}
