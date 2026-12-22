import Foundation
import os

/// How long the surfaces keep the main thread, on one channel: a signpost interval for Instruments
/// and one log line per measured step.
/// `log show --predicate 'subsystem == "app.usagebar.UsageBar" AND category == "ui"'` lists them.
/// Names and numbers only; never an account, an address or a path.
enum UIPerf {
    private static let log = Logger(subsystem: BrandPaths.appBundleID, category: "ui")
    private static let signposter = OSSignposter(subsystem: BrandPaths.appBundleID, category: "ui")

    /// Kept in the log store by the dev build; the installed app's lines stay in memory only.
    private static let level: OSLogType = BuildVariant.isDev ? .default : .debug

    /// Runs `body` and records how long it held the caller.
    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let interval = signposter.beginInterval(name)
        let start = DispatchTime.now().uptimeNanoseconds
        defer {
            signposter.endInterval(name, interval)
            let micros = (DispatchTime.now().uptimeNanoseconds - start) / 1_000
            log.log(level: level, "ui step=\(String(describing: name), privacy: .public) us=\(micros, privacy: .public)")
        }
        return try body()
    }

    /// A thing that happened, counted from the log ("panel resize").
    static func event(_ name: StaticString) {
        signposter.emitEvent(name)
        log.log(level: level, "ui event=\(String(describing: name), privacy: .public)")
    }
}
