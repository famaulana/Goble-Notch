import os

/// Unified logging. Free in Release unless a log level is enabled with `log config`.
enum Log {
    static let notch = Logger(subsystem: "app.goble", category: "notch")
    static let feature = Logger(subsystem: "app.goble", category: "feature")
    static let compression = Logger(subsystem: "app.goble", category: "compression")
    static let perf = Logger(subsystem: "app.goble", category: "perf")
}

/// Signposts show up in Instruments → Points of Interest; wrap anything you want to profile.
enum Signpost {
    static let log = OSLog(subsystem: "app.goble", category: .pointsOfInterest)
}
