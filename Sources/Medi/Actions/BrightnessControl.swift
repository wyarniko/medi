import AppKit
import IOKit
import MediCore

/// Brightness of the display under the pointer. The decisions live in MediCore's
/// `BrightnessController` and `ExternalBrightness`; this file supplies the adapters
/// (CoreGraphics, DisplayServices, IOAVService I²C) and the HUD. Main thread.
final class BrightnessControl: LevelControl {
    private let external: ExternalBrightness
    private let controller: BrightnessController
    private var observer: NSObjectProtocol?

    init() {
        external = ExternalBrightness(transport: IOAVTransport(), clock: { Clock.now })
        controller = BrightnessController(probe: CGDisplayProbe(), external: external) { direction, fine in
            MediaKeys.press(direction > 0 ? .brightnessUp : .brightnessDown, fine: fine)
        }
        controller.onLevel = { display, level in Self.showLevel(level, display: display) }
        external.onLevel = { display, level in
            DispatchQueue.main.async { Self.showLevel(level, display: display) }
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                          object: nil, queue: .main) { [external] _ in
            external.forgetDisplays()
        }
    }

    func beginSlide() { controller.beginSlide() }
    func endSlide() { controller.endSlide() }
    func step(_ direction: Int, fine: Bool) { controller.step(direction, fine: fine) }
    var level: Float? { controller.level.map(Float.init) }

    private static func showLevel(_ level: Double?, display: DisplayID) {
        let name = displayName(display)
        if let level {
            HUD.shared.show(symbol: level < 0.5 ? "sun.min.fill" : "sun.max.fill", title: name, level: level)
        } else {
            Log.actions.error("Display \(display) does not answer DDC brightness")
            HUD.shared.show(symbol: "exclamationmark.triangle", title: "\(name): no brightness control", level: nil)
        }
    }

    private static func displayName(_ display: DisplayID) -> String {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let screen = NSScreen.screens.first { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == display }
        return screen?.localizedName ?? "Display"
    }
}

/// CoreGraphics plus the private DisplayServices framework (built-in and Apple displays).
struct CGDisplayProbe: DisplayProbe {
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

    func displayUnderPointer() -> DisplayID {
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        guard let location = CGEvent(source: nil)?.location,
              CGGetDisplaysWithPoint(location, 1, &display, &count) == .success, count > 0 else {
            return CGMainDisplayID()
        }
        return display
    }

    func isBuiltIn(_ display: DisplayID) -> Bool {
        CGDisplayIsBuiltin(display) != 0
    }

    func canChangeBrightness(_ display: DisplayID) -> Bool {
        Self.canChange?(display) ?? false
    }

    func brightness(of display: DisplayID) -> Double? {
        var value: Float = 0
        guard let get = Self.get, get(display, &value) == 0 else { return nil }
        return Double(value)
    }

    func setBrightness(_ level: Double, of display: DisplayID) -> Bool {
        Self.put?(display, Float(level)) == 0
    }
}

/// Finds the DDC/CI link of an external display through its AV service (Apple silicon).
struct IOAVTransport: DDCTransport {
    func link(for display: DisplayID) -> DDCLink? {
        guard let service = DDCService.find(for: display) else {
            Log.actions.error("No DDC service for display \(display)")
            return nil
        }
        return service
    }
}

/// DDC/CI over an external display's AV service.
final class DDCService: DDCLink {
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

    // MARK: - DDCLink

    func readBrightness() -> (current: Int, max: Int)? { read(Self.brightness) }
    func writeBrightness(_ value: Int) -> Bool { write(Self.brightness, value: value) }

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
        Log.actions.error("DDC write of VCP \(code) failed")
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
