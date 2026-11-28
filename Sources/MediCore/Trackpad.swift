import Foundation

public struct TrackpadInfo: Identifiable, Equatable, Hashable, Sendable {
    public let id: UInt64
    public let name: String
    public let isBuiltIn: Bool
    public let widthMM: Double
    public let heightMM: Double
    public let familyID: Int32

    public init(id: UInt64, name: String, isBuiltIn: Bool, widthMM: Double, heightMM: Double, familyID: Int32) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.widthMM = widthMM
        self.heightMM = heightMM
        self.familyID = familyID
    }

    public var sizeDescription: String {
        String(format: "%.0f × %.0f mm", widthMM, heightMM)
    }

    /// Built-in trackpad first, then by name.
    public static func sorted(_ trackpads: [TrackpadInfo]) -> [TrackpadInfo] {
        trackpads.sorted { a, b in
            if a.isBuiltIn != b.isBuiltIn { return a.isBuiltIn }
            return a.name < b.name
        }
    }
}

/// What MultitouchSupport reports about a device, before Medi decides whether it is a trackpad.
public struct RawMultitouchDevice: Equatable, Sendable {
    public var id: UInt64
    /// Sensor surface in hundredths of a millimetre.
    public var surfaceWidth: Int32
    public var surfaceHeight: Int32
    public var familyID: Int32
    public var isBuiltIn: Bool
    /// "Product" from the IORegistry, if any.
    public var productName: String?

    public init(id: UInt64, surfaceWidth: Int32, surfaceHeight: Int32, familyID: Int32, isBuiltIn: Bool, productName: String?) {
        self.id = id
        self.surfaceWidth = surfaceWidth
        self.surfaceHeight = surfaceHeight
        self.familyID = familyID
        self.isBuiltIn = isBuiltIn
        self.productName = productName
    }
}

extension TrackpadInfo {
    /// nil for multitouch devices that are not trackpads: Magic Mouse, Touch Bar.
    public init?(identifying raw: RawMultitouchDevice) {
        let isMouse = raw.familyID == 112 || raw.familyID == 113
            || (raw.productName?.localizedCaseInsensitiveContains("mouse") ?? false)
        // Anything smaller than ~6 cm is not a trackpad.
        guard !isMouse, raw.surfaceWidth >= 6000, raw.surfaceHeight >= 3000 else { return nil }

        let name: String
        if raw.isBuiltIn {
            name = "Built-in Trackpad"
        } else if let product = raw.productName, !product.isEmpty {
            name = product
        } else {
            name = "Magic Trackpad"
        }
        self.init(id: raw.id, name: name, isBuiltIn: raw.isBuiltIn,
                  widthMM: Double(raw.surfaceWidth) / 100, heightMM: Double(raw.surfaceHeight) / 100,
                  familyID: raw.familyID)
    }
}

/// One MultitouchSupport contact record, before conversion.
public struct RawTouch: Equatable, Sendable {
    public var id: Int32
    /// 1..2 hover, 3 make touch, 4 touching, 5 break touch, 6 linger, 7 out of range.
    public var state: Int32
    /// 0..1 from the bottom-left corner of the surface.
    public var x: Double
    public var y: Double

    public init(id: Int32, state: Int32, x: Double, y: Double) {
        self.id = id
        self.state = state
        self.x = x
        self.y = y
    }
}

extension TouchPoint {
    /// Fingers actually on the surface, in millimetres. Hover, break and linger are not contact.
    public static func contacts(in raw: [RawTouch], on trackpad: TrackpadInfo) -> [TouchPoint] {
        raw.compactMap { touch in
            guard touch.state == 3 || touch.state == 4 else { return nil }
            return TouchPoint(id: touch.id, x: touch.x * trackpad.widthMM, y: touch.y * trackpad.heightMM)
        }
    }
}
