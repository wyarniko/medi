import Foundation
import os

enum Log {
    static let subsystem = "com.yarniko.medi"
    static let devices = Logger(subsystem: subsystem, category: "devices")
    static let gestures = Logger(subsystem: subsystem, category: "gestures")
    static let actions = Logger(subsystem: subsystem, category: "actions")
    static let system = Logger(subsystem: subsystem, category: "system")
}

extension NSLock {
    @inline(__always)
    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

enum Clock {
    /// Monotonic seconds, shared by the multitouch thread and the event tap.
    @inline(__always) static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
}
