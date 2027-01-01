import Foundation

/// The suite name of a throwaway UserDefaults domain that leaves nothing in ~/Library/Preferences.
///
/// A plain name does not do that: after `removePersistentDomain` cfprefsd still keeps an empty
/// `<name>.plist` there, and it writes the file again when a test deletes it. These suites left
/// 2,246 of them behind (2026-12-26). An absolute path puts the file in a temporary directory
/// instead, and that directory is removed when the process exits.
func scratchSuite(_ label: String) -> String {
    scratchSuiteDirectory.appendingPathComponent("\(label)-\(UUID().uuidString)").path
}

private let scratchSuiteDirectory: URL = {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("usagebar-test-defaults-\(UUID().uuidString)", isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    } catch {
        fatalError("no temporary directory for test defaults: \(error)")
    }
    atexit { try? FileManager.default.removeItem(at: scratchSuiteDirectory) }
    return directory
}()
