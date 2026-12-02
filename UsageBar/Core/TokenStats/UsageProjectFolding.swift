import Foundation

/// Which project a session's working directory belongs to, for the Usage tab's project rows.
///
/// The transcripts record the directory a session ran in, not the project, so the raw paths split
/// one project into many rows: a subfolder (`RPA/rpa360/extension`), a worktree
/// (`Rezervs/worktrees/seo`), a folder that has since moved (`~/Desktop/RPA` and
/// `~/Documents/Projects/RPA`). The rules, in order:
/// 1. Claude Code's own worktrees (`<repo>/.claude/worktrees/<name>`) are their repository.
/// 2. A live git worktree, found by its `.git` file, is the repository it was cut from.
/// 3. Under a projects folder (`~/Documents/Projects`, `~/Developer`, `~/Desktop`...), the project
///    is the folder directly inside it; the deepest projects folder wins.
/// 4. Anywhere else in the home folder, the nearest folder holding `.git` (or a notes vault's
///    `.obsidian`); a hidden folder (`~/.claude/...`) is that folder; otherwise the path itself.
/// 5. Two folders with the same name directly inside projects folders are one project that moved,
///    but only when at most one of them still exists: two folders on disk are two projects.
///
/// Nothing is invented: every key is a directory the user had, and the probe only reads names and
/// `.git` files. Pure apart from `DiskProbe`, so tests/projectfolding runs it on a fixture tree.
struct UsageProjectFolding: Sendable {
    struct DiskProbe: Sendable {
        /// Whether a directory exists.
        var exists: @Sendable (String) -> Bool
        /// The text of `<dir>/.git` when it is a FILE (a worktree's pointer), nil otherwise.
        var gitFile: @Sendable (String) -> String?
        /// Whether `<dir>` is a project root: it holds a `.git` directory or an `.obsidian` vault.
        var isRoot: @Sendable (String) -> Bool
        /// An existing directory's path in the case it has on disk ("MertHeroCareBot" for
        /// "mertherocarebot" on a case-insensitive volume), nil when it does not exist.
        var onDisk: @Sendable (String) -> String? = { $0 }

        static let live = DiskProbe(
            exists: { path in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            },
            gitFile: { dir in
                let url = URL(fileURLWithPath: dir).appendingPathComponent(".git")
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                      !isDirectory.boolValue else { return nil }
                return try? String(contentsOf: url, encoding: .utf8)
            },
            isRoot: { dir in
                var isDirectory: ObjCBool = false
                for marker in [".git", ".obsidian"]
                where FileManager.default.fileExists(atPath: dir + "/" + marker, isDirectory: &isDirectory)
                    && isDirectory.boolValue {
                    return true
                }
                return false
            },
            onDisk: { path in
                var resolved = "/"
                for part in path.split(separator: "/").map(String.init) {
                    guard let names = try? FileManager.default.contentsOfDirectory(atPath: resolved),
                          let name = names.first(where: { $0 == part })
                            ?? names.first(where: { $0.caseInsensitiveCompare(part) == .orderedSame })
                    else { return nil }
                    resolved = (resolved as NSString).appendingPathComponent(name)
                }
                return resolved
            })
    }

    /// Folders whose children are projects, relative to the home folder, most specific first.
    static let containerNames = ["Documents/Projects", "Projects", "Developer", "Code", "code", "src", "dev",
                                 "repos", "workspace", "Workspace", "Sites", "GitHub", "git",
                                 "Documents", "Desktop", "Downloads"]

    let home: String
    let probe: DiskProbe
    let containers: [String]

    init(home: String, probe: DiskProbe) {
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        self.home = home
        self.probe = probe
        containers = Self.containerNames.map { home + "/" + $0 }
    }

    static var live: UsageProjectFolding {
        UsageProjectFolding(home: FileManager.default.homeDirectoryForCurrentUser.path, probe: .live)
    }

    /// Rules 1 to 4 for one directory. "" (the Other row) for a place that is no project: the home
    /// folder, a projects folder itself, the disk's root, anywhere outside the home folder that is
    /// not inside a repository.
    func fold(_ raw: String) -> String {
        var path = raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        guard path.hasPrefix("/") else { return raw }
        if let cut = path.range(of: "/.claude/worktrees/") { path = String(path[..<cut.lowerBound]) }
        if let main = mainRepository(of: path) { path = main }
        if path == home || containers.contains(path) { return "" }
        if let container = container(of: path) {
            let rest = path.dropFirst(container.count + 1)
            return container + "/" + (rest.split(separator: "/").first.map(String.init) ?? String(rest))
        }
        guard path.hasPrefix(home + "/") else {
            var candidate = path
            while candidate.count > 1 {
                if probe.isRoot(candidate) { return candidate }
                candidate = (candidate as NSString).deletingLastPathComponent
            }
            return ""
        }
        var candidate = path
        while candidate.count > home.count {
            if probe.isRoot(candidate) { return candidate }
            candidate = (candidate as NSString).deletingLastPathComponent
        }
        let first = path.dropFirst(home.count + 1).split(separator: "/").first.map(String.init) ?? ""
        return first.hasPrefix(".") ? home + "/" + first : path
    }

    /// The deepest projects folder `path` sits inside (not the folder itself).
    func container(of path: String) -> String? {
        containers.filter { path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }

    /// A live worktree's main repository: the nearest `.git` above `path` is a file reading
    /// `gitdir: <repo>/.git/worktrees/<name>`. A `.git` directory ends the search (a plain repo).
    func mainRepository(of path: String) -> String? {
        var dir = path
        while dir.count > 1 {
            if let text = probe.gitFile(dir) {
                guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
                let target = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                guard let cut = target.range(of: "/.git/worktrees/") else { return nil }
                return String(target[..<cut.lowerBound])
            }
            if probe.isRoot(dir) { return nil }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// Rule 5 over every folded key: a key that moved maps to the one kept, everything else to
    /// itself. The folder that still exists is kept; with none on disk, the one in the most specific
    /// projects folder (Documents/Projects before Desktop).
    func merged(_ keys: Set<String>) -> [String: String] {
        var result = Dictionary(uniqueKeysWithValues: keys.map { ($0, $0) })
        var byName: [String: [String]] = [:]
        for key in keys {
            guard let container = container(of: key),
                  !key.dropFirst(container.count + 1).contains("/") else { continue }
            byName[(key as NSString).lastPathComponent.lowercased(), default: []].append(key)
        }
        for (_, group) in byName where group.count > 1 {
            // On a case-insensitive volume "mertherocarebot" and "MertHeroCareBot" are one folder:
            // count folders, not spellings.
            let onDisk = Set(group.compactMap(probe.onDisk))
            guard onDisk.count <= 1 else { continue }
            let existing = Array(onDisk)
            let rank = { (key: String) -> Int in
                let container = self.container(of: key) ?? ""
                return self.containers.firstIndex(of: container) ?? Int.max
            }
            let kept = existing.first ?? group.min { (rank($0), $0) < (rank($1), $1) }!
            for key in group { result[key] = kept }
        }
        return result
    }
}

extension UsageProjectFolding {
    /// The Usage tab's cells with each project replaced by the project it belongs to. Run once when
    /// the cells are built, not per redraw: it asks the disk about every distinct directory.
    func apply(to cells: [UsageBreakdown.Cell]) -> [UsageBreakdown.Cell] {
        var folded: [String: String] = [:]
        for raw in Set(cells.map(\.project)) {
            let special = UsageBreakdown.projectKey(raw)
            // The Claude app's scratch folders, temporary folders and the unattributed row keep
            // the keys UsageBreakdown gives them.
            folded[raw] = special != raw || raw.isEmpty ? raw : fold(raw)
        }
        let merge = merged(Set(folded.values.filter { !$0.isEmpty && UsageBreakdown.projectKey($0) == $0 }))
        return cells.map { cell in
            var cell = cell
            let key = folded[cell.project] ?? cell.project
            cell.project = merge[key] ?? key
            return cell
        }
    }
}
