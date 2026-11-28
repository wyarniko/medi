import AppKit
import CMultitouch
import IOKit
import MediCore

protocol TrackpadRosterDelegate: AnyObject {
    /// Multitouch thread: one trackpad recognised gestures in its latest frame.
    func roster(_ roster: TrackpadRoster, didRecognize events: [GestureEvent], on trackpad: TrackpadInfo)
    /// Multitouch thread, after every frame of every trackpad.
    func rosterDidProcessFrame(_ roster: TrackpadRoster)
    /// Multitouch thread, while a finger is on a trackpad.
    func rosterModifiers(_ roster: TrackpadRoster) -> ModifierState
    /// Main thread, before the trackpads restart.
    func rosterWillRebuild(_ roster: TrackpadRoster)
    /// Main thread.
    func roster(_ roster: TrackpadRoster, didChange trackpads: [TrackpadInfo])
}

/// The adapter over MultitouchSupport and IOKit: owns every trackpad (built-in and Magic
/// Trackpads), feeds each one's frames into its own gesture engine, and rebuilds the list on
/// hot-plug and wake. Deciding what is a trackpad and which touches count is MediCore's.
final class TrackpadRoster {
    /// MultitouchSupport delivers frames to one C function, hence one roster per process.
    static let shared = TrackpadRoster()

    weak var delegate: TrackpadRosterDelegate?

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
        lock.withLock { config = newConfig }
    }

    var trackpads: [TrackpadInfo] {
        TrackpadInfo.sorted(lock.withLock { devices.values.map(\.info) })
    }

    func scheduleRebuild(after delay: TimeInterval) {
        pendingRebuild?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rebuild() }
        pendingRebuild = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func rebuild() {
        guard isLoaded else { return }

        let old: [Device] = lock.withLock {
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
        delegate?.rosterWillRebuild(self)

        var refs = [CMTDeviceRef?](repeating: nil, count: 16)
        let count = Int(CMTCopyDevices(&refs, Int32(refs.count)))
        var fresh: [UnsafeMutableRawPointer: Device] = [:]
        for index in 0..<count {
            guard let ref = refs[index] else { continue }
            let raw = Self.describe(ref)
            guard let info = TrackpadInfo(identifying: raw) else {
                Log.devices.info("Skipping multitouch device family \(raw.familyID) \(raw.productName ?? "?", privacy: .public)")
                CMTDeviceRelease(ref)
                continue
            }
            fresh[ref] = Device(ref: ref, info: info)
        }

        lock.withLock { devices = fresh }
        for device in fresh.values {
            let started = CMTDeviceRegisterAndStart(device.ref)
            Log.devices.info("Device \(device.info.name, privacy: .public) [\(device.info.id)] family \(device.info.familyID) \(device.info.sizeDescription, privacy: .public) started=\(started)")
        }

        delegate?.roster(self, didChange: TrackpadInfo.sorted(fresh.values.map(\.info)))
    }

    // MARK: - Frames (multitouch threads)

    fileprivate func handleFrame(ref: UnsafeMutableRawPointer, touches: UnsafePointer<CMTTouch>?, count: Int) {
        let (device, config) = lock.withLock { (devices[ref], self.config) }
        guard let device else { return }

        var raw: [RawTouch] = []
        if let touches, count > 0 {
            raw.reserveCapacity(count)
            for index in 0..<count {
                let touch = touches[index]
                raw.append(RawTouch(id: touch.identifier, state: touch.state,
                                    x: Double(touch.normalized.position.x), y: Double(touch.normalized.position.y)))
            }
        }
        let points = TouchPoint.contacts(in: raw, on: device.info)

        if points.isEmpty, device.engine.isIdle {
            delegate?.rosterDidProcessFrame(self)
            return
        }

        let modifiers = points.isEmpty ? ModifierState() : (delegate?.rosterModifiers(self) ?? ModifierState())
        let frame = TouchFrame(time: Clock.now, width: device.info.widthMM, height: device.info.heightMM,
                               touches: points, modifiers: modifiers)
        let events = device.engine.process(frame, config: config)
        if !events.isEmpty { delegate?.roster(self, didRecognize: events, on: device.info) }
        delegate?.rosterDidProcessFrame(self)
    }

    // MARK: - Private

    private static func describe(_ ref: UnsafeMutableRawPointer) -> RawMultitouchDevice {
        var width: Int32 = 0
        var height: Int32 = 0
        if !CMTDeviceGetSurfaceSize(ref, &width, &height) {
            width = 0
            height = 0
        }
        return RawMultitouchDevice(id: CMTDeviceGetID(ref), surfaceWidth: width, surfaceHeight: height,
                                   familyID: CMTDeviceGetFamilyID(ref), isBuiltIn: CMTDeviceIsBuiltIn(ref),
                                   productName: productName(of: CMTDeviceGetService(ref)))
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
            TrackpadRoster.drain(iterator)
            guard let refcon else { return }
            let roster = Unmanaged<TrackpadRoster>.fromOpaque(refcon).takeUnretainedValue()
            Log.devices.info("Multitouch device added or removed")
            roster.scheduleRebuild(after: 0.8)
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
        let stopped = lock.withLock { devices.values.contains { !CMTDeviceIsRunning($0.ref) } }
        if stopped {
            Log.devices.info("A device stopped running, rebuilding")
            rebuild()
        }
    }
}

/// C entry point for MultitouchSupport frames.
private let mediFrameHandler: CMTFrameHandler = { ref, touches, count, _ in
    TrackpadRoster.shared.handleFrame(ref: ref, touches: touches, count: Int(count))
}
