import Foundation

// Assertion harness for UsageProjectFolding over a fixture tree described in memory: no disk.

var failures = 0
func expect(_ condition: Bool, _ name: String) {
    if condition { print("PASS \(name)") } else { failures += 1; print("FAIL \(name)") }
}

let home = "/Users/u"
// Directories that exist, `.git` files (worktree pointers) and project roots (.git dir or .obsidian).
let existing: Set<String> = [
    "\(home)/Documents/Projects/RPA", "\(home)/Documents/Projects/RPA/rpa360",
    "\(home)/Documents/Projects/Rezervs", "\(home)/Documents/Projects/Rezervs/rezervs",
    "\(home)/Documents/Projects/CleanMac", "\(home)/Desktop/Notes", "\(home)/Documents/Projects/Notes",
    "\(home)/vault", "\(home)/tools/cli", "\(home)/elsewhere-wt",
]
let gitFiles: [String: String] = [
    "\(home)/elsewhere-wt": "gitdir: \(home)/tools/cli/.git/worktrees/elsewhere-wt\n",
    "\(home)/odd": "something else\n",
]
let roots: Set<String> = ["\(home)/tools/cli", "\(home)/vault", "\(home)/Documents/Projects/Rezervs/rezervs",
                          "/Volumes/Disk/app"]
// A case-insensitive volume: any spelling of an existing folder resolves to the one on disk.
let onDiskNames = Dictionary(uniqueKeysWithValues: (existing + ["\(home)/Documents/Projects/MertBot"]).map { ($0.lowercased(), $0) })
let folding = UsageProjectFolding(home: home, probe: .init(
    exists: { existing.contains($0) }, gitFile: { gitFiles[$0] }, isRoot: { roots.contains($0) },
    onDisk: { onDiskNames[$0.lowercased()] }))

// Rule 3: the folder directly inside a projects folder, the deepest projects folder winning.
expect(folding.fold("\(home)/Documents/Projects/RPA/rpa360/extension") == "\(home)/Documents/Projects/RPA",
       "a subfolder is its project")
expect(folding.fold("\(home)/Documents/Projects/Rezervs/worktrees/seo") == "\(home)/Documents/Projects/Rezervs",
       "a worktree folder under the project is the project")
expect(folding.fold("\(home)/Documents/Projects/RPA") == "\(home)/Documents/Projects/RPA", "the project itself")
expect(folding.fold("\(home)/Documents/marketing101/site") == "\(home)/Documents/marketing101",
       "Documents is a projects folder too, below Documents/Projects")
expect(folding.fold("\(home)/Documents/Projects") == "", "the projects folder itself is no project")
expect(folding.fold("\(home)/Documents/Projects/CleanMac/") == "\(home)/Documents/Projects/CleanMac",
       "a trailing slash is the same folder")

// Rule 1: Claude Code's own worktrees.
expect(folding.fold("\(home)/tools/cli/.claude/worktrees/agent-1") == "\(home)/tools/cli",
       "a Claude Code worktree is its repository")

// Rule 2: a live git worktree anywhere is its main repository.
expect(folding.fold("\(home)/elsewhere-wt/src") == "\(home)/tools/cli", "a git worktree folds into its repository")
expect(folding.mainRepository(of: "\(home)/odd/x") == nil, "a .git file that is not a worktree pointer is ignored")

// Rule 4: outside projects folders.
expect(folding.fold("\(home)/vault/Projects/Wobbo") == "\(home)/vault", "the nearest vault or repo root")
expect(folding.fold("\(home)/tools/cli/sub/dir") == "\(home)/tools/cli", "the nearest git root")
expect(folding.fold("\(home)/.claude/plugins/x") == "\(home)/.claude", "a hidden folder is that folder")
expect(folding.fold("\(home)/misc/deep/one") == "\(home)/misc/deep/one", "no root and not hidden: the path as it was")
expect(folding.fold(home) == "" && folding.fold("/") == "" && folding.fold("/Users") == "",
       "home, the root and /Users are no project")
expect(folding.fold("/opt/other") == "", "outside the home folder and outside a repository: no project")
expect(folding.fold("/Volumes/Disk/app/src") == "/Volumes/Disk/app", "outside the home folder, a repository still is one")

// Rule 5: a moved folder is one project, two folders on disk are two.
do {
    let keys: Set<String> = ["\(home)/Desktop/RPA", "\(home)/Documents/Projects/RPA",
                             "\(home)/Desktop/CleanMac", "\(home)/Documents/Projects/CleanMac",
                             "\(home)/Desktop/Notes", "\(home)/Documents/Projects/Notes",
                             "\(home)/Desktop/Gone", "\(home)/Documents/Gone",
                             "\(home)/Documents/Projects/rezervs", "\(home)/Documents/Projects/Rezervs"]
    let map = folding.merged(keys)
    expect(map["\(home)/Desktop/RPA"] == "\(home)/Documents/Projects/RPA", "a moved project joins the folder on disk")
    expect(map["\(home)/Documents/Projects/RPA"] == "\(home)/Documents/Projects/RPA", "the kept one maps to itself")
    expect(map["\(home)/Desktop/CleanMac"] == "\(home)/Documents/Projects/CleanMac", "same for CleanMac")
    expect(map["\(home)/Desktop/Notes"] == "\(home)/Desktop/Notes"
           && map["\(home)/Documents/Projects/Notes"] == "\(home)/Documents/Projects/Notes",
           "two folders that both exist stay two projects")
    expect(map["\(home)/Desktop/Gone"] == "\(home)/Documents/Gone" && map["\(home)/Documents/Gone"] == "\(home)/Documents/Gone",
           "with none on disk, the more specific projects folder is kept (Documents before Desktop)")
    expect(map["\(home)/Documents/Projects/rezervs"] == "\(home)/Documents/Projects/Rezervs", "names match regardless of case")
    let spellings = folding.merged(["\(home)/Desktop/mertbot", "\(home)/Documents/Projects/mertbot",
                                    "\(home)/Documents/Projects/MertBot"])
    expect(Set(spellings.values) == ["\(home)/Documents/Projects/MertBot"],
           "two spellings of one folder on a case-insensitive disk are one folder, kept as spelled on disk")
}

// The whole pass over cells: specials untouched, the rest folded and merged.
do {
    func cell(_ project: String) -> UsageBreakdown.Cell {
        UsageBreakdown.Cell(day: 1, project: project, providerID: "claude", model: "m", cost: 1, tokens: 10, output: 1)
    }
    let cells = [cell("\(home)/Desktop/RPA/rpa360"), cell("\(home)/Documents/Projects/RPA/rpa360/extension"),
                 cell("\(home)/Library/Application Support/Claude/scratch/1"), cell("/private/tmp/x"), cell("")]
    let out = folding.apply(to: cells).map(\.project)
    expect(out[0] == "\(home)/Documents/Projects/RPA" && out[1] == "\(home)/Documents/Projects/RPA",
           "an old Desktop copy and a subfolder land on one row")
    expect(out[2] == cells[2].project && out[3] == "/private/tmp/x" && out[4] == "",
           "Claude app, temporary and unattributed cells keep their own keys")
    let rows = UsageBreakdown.make(cells: folding.apply(to: cells), group: .project, dayCount: nil, today: 1).rows
    expect(rows.first { $0.key == "\(home)/Documents/Projects/RPA" }?.totals.tokens == 20, "the row adds both up")
}

if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("ALL PASS")
