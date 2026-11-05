import AppKit
import CMultitouch
import IOKit
import MediCore

struct TrackpadInfo: Identifiable, Equatable, Hashable {
    let id: UInt64
    let name: String
    let isBuiltIn: Bool
    let widthMM: Double
    let heightMM: Double
    let familyID: Int32

    var sizeDescription: String {
        String(format: "%.0f × %.0f mm", widthMM, heightMM)
    }
}

/// Owns every multitouch device (built-in trackpad and Magic Trackpads), feeds their
/// frames into one gesture engine per device, and rebuilds the device list on hot-plug
/// and wake.
final class TouchDeviceManager {
    static let shared = TouchDeviceManager()

    /// Called on a multitouch thread for every batch of gesture events.
    var eventHandler: ((TrackpadInfo, [GestureEvent]) -> Void)?
    /// Called on a multitouch thread after every frame.
    var frameObserver: (() -> Void)?
    /// Called on a multitouch thread when a touch is present, to read modifier keys.
    var modifierProvider: () -> ModifierState = { ModifierState() }
    /// Main thread.
    var onDevicesChanged: (([TrackpadInfo]) -> Void)?
    /// Main thread, before new devices start.
    var onRebuild: (() -> Void)?

    private(set) var isLoaded = false

    private final class Device {
        let ref: UnsafeMutableRawPointer
        let info: TrackpadInfo
        let engine = EdgeGestureEngine()

        init(ref: UnsafeMutableRawPointer, info: TrackpadInfo) {
            self.ref = ref
            self.info = info
        }
    }

    private let lock = NSLock()
    private var devices: [UnsafeMutableRawPointer: Device] = [:]
    private var config = GestureConfig()

    private var notifyPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private var pendingRebuild: DispatchWorkItem?
    private var healthTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    private init() {}

    // MARK: - Lifecycle (main thread)

    func start() {
        isLoaded = CMTLoad()
        guard isLoaded else {
            Log.devices.error("MultitouchSupport.framework could not be loaded")
            return
        }
        CMTSetFrameHandler(mediFrameHandler)
        rebuild()
        installHotPlugNotifications()

        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Log.devices.info("System woke, restarting devices")
            self?.scheduleRebuild(after: 2.0)
        })
        observers.append(center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRebuild(after: 1.0)
        })
        observers.append(center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRebuild(after: 1.0)
        })

        // Belt and braces: if a device silently stopped, bring it back.
        healthTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.checkHealth()
        }
    }

    func updateConfig(_ newConfig: GestureConfig) {
        lock.locked { config = newConfig }
    }

    var currentDevices: [TrackpadInfo] {
        lock.locked { devices.values.map(\.info) }.sorted(by: Self.order)
    }

    func scheduleRebuild(after delay: TimeInterval) {
        pendingRebuild?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rebuild() }
        pendingRebuild = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func rebuild() {
        guard isLoaded else { return }

        let old: [Device] = lock.locked {
            let values = Array(devices.values)
            devices.removeAll()
            return values
        }
        for device in old { CMTDeviceStopAndUnregister(device.ref) }
        if !old.isEmpty {
            // A frame may still be in flight on a multitouch thread; release a bit later.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                for device in old { CMTDeviceRelease(device.ref) }
            }
        }
        onRebuild?()

        var refs = [CMTDeviceRef?](repeating: nil, count: 16)
        let count = Int(CMTCopyDevices(&refs, Int32(refs.count)))
        var fresh: [UnsafeMutableRawPointer: Device] = [:]
        for index in 0..<count {
            guard let ref = refs[index] else { continue }
            guard let info = Self.describe(ref) else {
                CMTDeviceRelease(ref)
                continue
            }
            fresh[ref] = Device(ref: ref, info: info)
        }

        lock.locked { devices = fresh }
        for device in fresh.values {
            let started = CMTDeviceRegisterAndStart(device.ref)
            Log.devices.info("Device \(device.info.name, privacy: .public) [\(device.info.id)] family \(device.info.familyID) \(device.info.sizeDescription, privacy: .public) started=\(started)")
        }

        let list = fresh.values.map(\.info).sorted(by: Self.order)
        onDevicesChanged?(list)
    }

    // MARK: - Frames (multitouch threads)

    fileprivate func handleFrame(ref: UnsafeMutableRawPointer, touches: UnsafePointer<CMTTouch>?, count: Int) {
        let (device, config) = lock.locked { (devices[ref], self.config) }
        guard let device else { return }

        var points: [TouchPoint] = []
        if let touches, count > 0 {
            points.reserveCapacity(count)
            for index in 0..<count {
                let touch = touches[index]
                // 3 = make touch, 4 = touching. Hover, break and linger states are not contact.
                guard touch.state == 3 || touch.state == 4 else { continue }
                let x = Double(touch.normalized.position.x) * device.info.widthMM
                let y = Double(touch.normalized.position.y) * device.info.heightMM
                points.append(TouchPoint(id: touch.identifier, x: x, y: y))
            }
        }

        if points.isEmpty, device.engine.isIdle {
            frameObserver?()
            return
        }

        let modifiers = points.isEmpty ? ModifierState() : modifierProvider()
        let frame = TouchFrame(time: Clock.now, width: device.info.widthMM, height: device.info.heightMM,
                               touches: points, modifiers: modifiers)
        let events = device.engine.process(frame, config: config)
        if !events.isEmpty { eventHandler?(device.info, events) }
        frameObserver?()
    }

    // MARK: - Private

    private static func order(_ a: TrackpadInfo, _ b: TrackpadInfo) -> Bool {
        if a.isBuiltIn != b.isBuiltIn { return a.isBuiltIn }
        return a.name < b.name
    }

    private static func describe(_ ref: UnsafeMutableRawPointer) -> TrackpadInfo? {
        var width: Int32 = 0
        var height: Int32 = 0
        guard CMTDeviceGetSurfaceSize(ref, &width, &height) else { return nil }
        let family = CMTDeviceGetFamilyID(ref)
        let builtIn = CMTDeviceIsBuiltIn(ref)
        let product = productName(of: CMTDeviceGetService(ref))

        // Magic Mouse is a multitouch device too, but not a trackpad.
        let isMouse = family == 112 || family == 113 || (product?.localizedCaseInsensitiveContains("mouse") ?? false)
        // Anything smaller than ~6 cm is not a trackpad (Touch Bar, mouse).
        if isMouse || width < 6000 || height < 3000 {
            Log.devices.info("Skipping multitouch device family \(family) \(product ?? "?", privacy: .public)")
            return nil
        }

        let name: String
        if builtIn {
            name = "Built-in Trackpad"
        } else if let product, !product.isEmpty {
            name = product
        } else {
            name = "Magic Trackpad"
        }
        return TrackpadInfo(id: CMTDeviceGetID(ref), name: name, isBuiltIn: builtIn,
                            widthMM: Double(width) / 100, heightMM: Double(height) / 100, familyID: family)
    }

    /// Walks up the IORegistry until it finds a non-empty "Product" name.
    private static func productName(of service: io_service_t) -> String? {
        guard service != 0 else { return nil }
        var entry = service
        IOObjectRetain(entry)
        defer { IOObjectRelease(entry) }
        for _ in 0..<8 {
            if let value = IORegistryEntryCreateCFProperty(entry, "Product" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String, !value.isEmpty {
                return value
            }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            IOObjectRelease(entry)
            entry = parent
        }
        return nil
    }

    private func installHotPlugNotifications() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { refcon, iterator in
            TouchDeviceManager.drain(iterator)
            guard let refcon else { return }
            let manager = Unmanaged<TouchDeviceManager>.fromOpaque(refcon).takeUnretainedValue()
            Log.devices.info("Multitouch device added or removed")
            manager.scheduleRebuild(after: 0.8)
        }

        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("AppleMultitouchDevice"),
                                         callback, refcon, &addedIterator)
        Self.drain(addedIterator)
        IOServiceAddMatchingNotification(port, kIOTerminatedNotification, IOServiceMatching("AppleMultitouchDevice"),
                                         callback, refcon, &removedIterator)
        Self.drain(removedIterator)
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            IOObjectRelease(service)
        }
    }

    private func checkHealth() {
        let stopped = lock.locked { devices.values.contains { !CMTDeviceIsRunning($0.ref) } }
        if stopped {
            Log.devices.info("A device stopped running, rebuilding")
            rebuild()
        }
    }
}

/// C entry point for MultitouchSupport frames.
private let mediFrameHandler: CMTFrameHandler = { ref, touches, count, _ in
    TouchDeviceManager.shared.handleFrame(ref: ref, touches: touches, count: Int(count))
}
