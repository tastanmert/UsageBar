import Foundation

/// `usagebar agy-statusline`: Antigravity's custom status line command (AntigravityStatusLine.swift).
/// Reads the session JSON the CLI pipes in, keeps the plan's name and its account under
/// `~/.usagebar`, and prints nothing, so Antigravity's own status line above it stays as it was.
/// It runs on every state change of an interactive `agy`, so it is quick and silent, and it writes
/// only when the plan or its account changed. Any failure exits 1 without a word on stdout.
func runAntigravityStatusLine() -> Int32 {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard input.count <= 1_048_576,
          let fresh = AntigravityStatusLine.record(statusLine: input, now: Date()) else { return 0 }
    let file = AntigravityStatusLine.stateFile(home: FileManager.default.homeDirectoryForCurrentUser,
                                               stateDirName: BrandPaths.stateDirName)
    guard AntigravityStatusLine.changes(fresh, from: AntigravityStatusLine.read(file)) else { return 0 }
    do {
        try AntigravityStatusLine.write(fresh, to: file)
        return 0
    } catch {
        return 1
    }
}
