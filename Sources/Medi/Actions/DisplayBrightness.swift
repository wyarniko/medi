import AppKit
import IOKit
import MediCore

/// Brightness of the display under the pointer, chosen when a slide begins:
/// - built-in display: the brightness keys, so macOS shows its own display and ⇧⌥ works;
/// - Apple external displays: DisplayServices;
/// - other monitors: DDC/CI.
/// Main thread.
enum DisplayBrightness {
    private enum Route { case keys, displayServices, ddc }

    private static var slideDisplay: CGDirectDisplayID?

    static func beginSlide() {
        let display = displayUnderPointer()
        slideDisplay = display
        if route(for: display) == .ddc { ExternalBrightness.shared.prepare(display: display) }
    }

    static func endSlide() {
        slideDisplay = nil
    }

    static func step(_ direction: Int, fine: Bool) {
        let display = slideDisplay ?? displayUnderPointer()
        switch route(for: display) {
        case .keys:
            MediaKeys.press(direction > 0 ? .brightnessUp : .brightnessDown, fine: fine)
        case .displayServices:
            guard let current = DisplayServices.brightness(of: display) else { return }
            let level = BrightnessStep.next(from: Double(current), direction: direction, fine: fine)
            _ = DisplayServices.setBrightness(Float(level), of: display)
            showLevel(level, display: display)
        case .ddc:
            ExternalBrightness.shared.step(display: display, direction: direction, fine: fine)
        }
    }

    /// For the panel. External monitors report their last known level and refresh it
    /// in the background.
    static func currentLevel() -> Float? {
        let display = displayUnderPointer()
        switch route(for: display) {
        case .keys, .displayServices:
            return DisplayServices.brightness(of: display)
        case .ddc:
            return ExternalBrightness.shared.level(for: display).map(Float.init)
        }
    }

    static func showLevel(_ level: Double?, display: CGDirectDisplayID) {
        let name = displayName(display)
        if let level {
            HUD.shared.show(symbol: level < 0.5 ? "sun.min.fill" : "sun.max.fill", title: name, level: level)
        } else {
            HUD.shared.show(symbol: "exclamationmark.triangle", title: "\(name): no brightness control", level: nil)
        }
    }

    private static func route(for display: CGDirectDisplayID) -> Route {
        if CGDisplayIsBuiltin(display) != 0 { return .keys }
        if DisplayServices.canChangeBrightness(display) { return .displayServices }
        return .ddc
    }

    private static func displayUnderPointer() -> CGDirectDisplayID {
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        guard let location = CGEvent(source: nil)?.location,
              CGGetDisplaysWithPoint(location, 1, &display, &count) == .success, count > 0 else {
            return CGMainDisplayID()
        }
        return display
    }

    private static func displayName(_ display: CGDirectDisplayID) -> String {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let screen = NSScreen.screens.first { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == display }
        return screen?.localizedName ?? "Display"
    }
}

/// Private DisplayServices: brightness of the built-in display and Apple displays.
enum DisplayServices {
    private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Put = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let canChange: CanChange? = symbol("DisplayServicesCanChangeBrightness")
    private static let get: Get? = symbol("DisplayServicesGetBrightness")
    private static let put: Put? = symbol("DisplayServicesSetBrightness")

    private static func symbol<T>(_ name: String) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    static func canChangeBrightness(_ display: CGDirectDisplayID) -> Bool {
        canChange?(display) ?? false
    }

    static func brightness(of display: CGDirectDisplayID) -> Float? {
        var value: Float = 0
        guard let get, get(display, &value) == 0 else { return nil }
        return value
    }

    static func setBrightness(_ value: Float, of display: CGDirectDisplayID) -> Bool {
        put?(display, value) == 0
    }
}

/// DDC/CI brightness for monitors macOS can't dim itself. All I²C traffic runs on one
/// serial queue: a transaction takes tens of milliseconds and must not block the main
/// thread. Steps that arrive while a write is in flight are applied together.
final class ExternalBrightness {
    static let shared = ExternalBrightness()

    private final class Monitor {
        let service: DDCService
        var level: Double?
        var maxValue = 100
        var lastSync = -Double.infinity

        init(service: DDCService) { self.service = service }
    }

    private let queue = DispatchQueue(label: "com.yarniko.medi.ddc", qos: .userInitiated)

    // Queue only.
    private var monitors: [CGDirectDisplayID: Monitor] = [:]
    private var unsupportedSince: [CGDirectDisplayID: TimeInterval] = [:]
    private var pending: [CGDirectDisplayID: [(direction: Int, fine: Bool)]] = [:]
    private var flushScheduled = false

    // Any thread, under lock: what the panel shows.
    private let lock = NSLock()
    private var knownLevels: [CGDirectDisplayID: Double] = [:]
    private var lastRefresh: [CGDirectDisplayID: TimeInterval] = [:]

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.forgetDisplays()
        }
    }

    /// Reads the level ahead of the first step, unless it is fresh.
    func prepare(display: CGDirectDisplayID) {
        queue.async {
            guard let monitor = self.monitor(for: display) else { return }
            self.sync(monitor, display: display, maxAge: 10)
        }
    }

    func step(display: CGDirectDisplayID, direction: Int, fine: Bool) {
        queue.async {
            self.pending[display, default: []].append((direction, fine))
            guard !self.flushScheduled else { return }
            self.flushScheduled = true
            self.queue.async { self.flush() }
        }
    }

    /// Last known level; refreshed in the background at most every few seconds.
    func level(for display: CGDirectDisplayID) -> Double? {
        let (level, refresh) = lock.locked { () -> (Double?, Bool) in
            let due = Clock.now - (lastRefresh[display] ?? -.infinity) > 5
            if due { lastRefresh[display] = Clock.now }
            return (knownLevels[display], due)
        }
        if refresh { prepare(display: display) }
        return level
    }

    private func flush() {
        flushScheduled = false
        let work = pending
        pending.removeAll()
        for (display, steps) in work {
            guard let monitor = monitor(for: display), sync(monitor, display: display, maxAge: 10),
                  var level = monitor.level else {
                DispatchQueue.main.async { DisplayBrightness.showLevel(nil, display: display) }
                continue
            }
            for step in steps {
                level = BrightnessStep.next(from: level, direction: step.direction, fine: step.fine)
            }
            let newLevel = level
            monitor.level = newLevel
            publish(newLevel, display: display)
            DispatchQueue.main.async { DisplayBrightness.showLevel(newLevel, display: display) }

            let value = Int((newLevel * Double(monitor.maxValue)).rounded())
            if monitor.service.write(DDCService.brightness, value: value) {
                monitor.lastSync = Clock.now
            } else {
                monitor.lastSync = -.infinity
                Log.actions.error("DDC brightness write failed on display \(display)")
            }
        }
    }

    /// Re-reads the monitor's level unless it is fresh: its own buttons can change it.
    @discardableResult
    private func sync(_ monitor: Monitor, display: CGDirectDisplayID, maxAge: TimeInterval) -> Bool {
        if monitor.level != nil, Clock.now - monitor.lastSync < maxAge { return true }
        if let reading = monitor.service.read(DDCService.brightness) {
            monitor.maxValue = reading.max
            monitor.level = Double(reading.current) / Double(reading.max)
            monitor.lastSync = Clock.now
            publish(monitor.level, display: display)
            return true
        }
        if monitor.level == nil {
            Log.actions.error("Display \(display) does not answer DDC brightness reads")
            monitors[display] = nil
            unsupportedSince[display] = Clock.now
            return false
        }
        return true
    }

    private func monitor(for display: CGDirectDisplayID) -> Monitor? {
        if let monitor = monitors[display] { return monitor }
        if let since = unsupportedSince[display], Clock.now - since < 10 { return nil }
        guard let service = DDCService.find(for: display) else {
            Log.actions.error("No DDC service for display \(display)")
            unsupportedSince[display] = Clock.now
            return nil
        }
        let monitor = Monitor(service: service)
        monitors[display] = monitor
        return monitor
    }

    private func publish(_ level: Double?, display: CGDirectDisplayID) {
        lock.locked { knownLevels[display] = level }
    }

    /// Display IDs and services change when monitors are connected or rearranged.
    private func forgetDisplays() {
        lock.locked {
            knownLevels.removeAll()
            lastRefresh.removeAll()
        }
        queue.async {
            self.monitors.removeAll()
            self.unsupportedSince.removeAll()
        }
    }
}

/// DDC/CI over an external display's AV service (Apple silicon).
final class DDCService {
    static let brightness: UInt8 = 0x10

    private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let api: (create: Create, read: Transfer, write: Transfer)? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let create = dlsym(handle, "IOAVServiceCreateWithService"),
              let read = dlsym(handle, "IOAVServiceReadI2C"),
              let write = dlsym(handle, "IOAVServiceWriteI2C") else { return nil }
        return (unsafeBitCast(create, to: Create.self),
                unsafeBitCast(read, to: Transfer.self),
                unsafeBitCast(write, to: Transfer.self))
    }()

    private static let deviceAddress: UInt32 = 0x37 // 7-bit; 0x6E on the wire
    private static let hostAddress: UInt32 = 0x51

    private let entry: io_service_t
    private let service: CFTypeRef

    private init(entry: io_service_t, service: CFTypeRef) {
        self.entry = entry
        self.service = service
    }

    deinit {
        IOObjectRelease(entry)
    }

    /// The registry lists each framebuffer (AppleCLCD2 / IOMobileFramebufferShim) right
    /// before its DCPAVServiceProxy. Pair them in order and match the framebuffer's
    /// EDID IDs against the display's.
    static func find(for display: CGDirectDisplayID) -> DDCService? {
        guard let api else { return nil }
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        var iterator = io_iterator_t()
        guard IORegistryEntryCreateIterator(root, "IOService", IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        let vendor = CGDisplayVendorNumber(display)
        let model = CGDisplayModelNumber(display)
        let serial = CGDisplaySerialNumber(display)

        var framebufferScore = 0
        var best: (score: Int, service: DDCService)?
        var externals: [DDCService] = []

        while case let entry = IOIteratorNext(iterator), entry != 0 {
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &name)
            let entryName = String(cString: name)

            if entryName.contains("AppleCLCD2") || entryName.contains("IOMobileFramebufferShim") {
                let attributes = IORegistryEntryCreateCFProperty(entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any]
                let product = attributes?["ProductAttributes"] as? [String: Any]
                func number(_ key: String) -> UInt32? { (product?[key] as? NSNumber)?.uint32Value }
                framebufferScore = 0
                if number("LegacyManufacturerID") == vendor, number("ProductID") == model {
                    framebufferScore = 2 + (serial != 0 && number("SerialNumber") == serial ? 1 : 0)
                }
                IOObjectRelease(entry)
                continue
            }

            guard entryName == "DCPAVServiceProxy",
                  IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?
                      .takeRetainedValue() as? String == "External",
                  let created = api.create(kCFAllocatorDefault, entry)?.takeRetainedValue() else {
                IOObjectRelease(entry)
                continue
            }
            let service = DDCService(entry: entry, service: created)
            externals.append(service)
            if framebufferScore > (best?.score ?? 0) { best = (framebufferScore, service) }
        }

        if let best { return best.service }
        // No EDID match: still fine when this is the only external display.
        return externals.count == 1 && externalDisplayCount() == 1 ? externals[0] : nil
    }

    private static func externalDisplayCount() -> Int {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return 0 }
        return ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }.count
    }

    /// VCP "Get Feature". Returns nil when the monitor doesn't answer.
    func read(_ code: UInt8) -> (current: Int, max: Int)? {
        guard let api = Self.api else { return nil }
        var request = packet([0x01, code])
        for _ in 0..<4 {
            send(&request)
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 11)
            if api.read(service, Self.deviceAddress, 0, &reply, UInt32(reply.count)) == 0,
               reply[0..<10].reduce(0x50, ^) == reply[10], // checksum seeded with the host's read address
               reply[2] == 0x02, reply[3] == 0x00, reply[4] == code {
                let maximum = Int(reply[6]) << 8 | Int(reply[7])
                let current = Int(reply[8]) << 8 | Int(reply[9])
                if maximum > 0 { return (min(current, maximum), maximum) }
            }
            usleep(20_000)
        }
        return nil
    }

    /// VCP "Set Feature".
    func write(_ code: UInt8, value: Int) -> Bool {
        var request = packet([0x03, code, UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
        for _ in 0..<3 {
            if send(&request) { return true }
            usleep(20_000)
        }
        return false
    }

    /// Length byte, payload, checksum (XOR of every byte on the wire, addresses included).
    private func packet(_ payload: [UInt8]) -> [UInt8] {
        var bytes = [0x80 | UInt8(payload.count)] + payload
        bytes.append(bytes.reduce(UInt8(Self.deviceAddress << 1) ^ UInt8(Self.hostAddress), ^))
        return bytes
    }

    /// Sent twice: some monitors miss the first packet.
    @discardableResult
    private func send(_ bytes: inout [UInt8]) -> Bool {
        guard let api = Self.api else { return false }
        var sent = false
        for _ in 0..<2 {
            usleep(10_000)
            if api.write(service, Self.deviceAddress, Self.hostAddress, &bytes, UInt32(bytes.count)) == 0 { sent = true }
        }
        return sent
    }
}
