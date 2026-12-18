import Foundation
import os

/// Google Gemini (Antigravity) usage, read entirely through Google's own `agy` CLI (`agy usage --json`,
/// `agy -p "/credits"`, `GeminiUsage`), so UsageBar never touches the login the CLI keeps in the
/// system keyring. Reading never writes under `~/.gemini`; only the opt-in plan status line does.
///
/// ONE ACCOUNT PER MACHINE. The Antigravity CLI holds one Google login per machine (no config-home
/// variable the way `CLAUDE_CONFIG_DIR` / `CODEX_HOME` work), so there is one Gemini account, it has
/// no home to launch or remove, and a second one is not something UsageBar can add.
///
/// OPT-IN. Discovered only after the user added it (Settings, Add account), so a machine that merely
/// has `agy` installed does not grow a card nobody asked for.
///
/// THE CHILD IS FENCED THE WAY CodexBar fences it (docs/antigravity.md in steipete/CodexBar): its
/// own updater is off for the run, it starts in a private empty directory, and a signed-out run
/// cannot open a browser on a sign-in page every refresh, because `open`/`BROWSER` lead to a stub.
struct GeminiProvider: UsageProvider {
    static let providerID = "gemini"
    static let accountID = "gemini:agy"
    static let cliName = "agy"
    let id = GeminiProvider.providerID
    let displayName = "Gemini"

    /// The same defaults key `SettingsStore.enabledProviders` writes, read directly because discovery
    /// runs on a detached task, away from the main-actor store.
    static func isAdded(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.stringArray(forKey: "enabledProviders")?.contains(providerID) == true
    }

    func discoverAccounts() -> [ProviderAccount] {
        guard Self.isAdded(), CLIRunner.resolve(Self.cliName) != nil else { return [] }
        return [Self.account]
    }

    static let account = ProviderAccount(id: accountID, providerID: providerID, label: "Gemini",
                                         locator: [:], launchHome: nil)

    static let usageTimeout: TimeInterval = 90

    func fetchUsage(for account: ProviderAccount, userInitiated: Bool) async -> AccountUsage {
        func failed(_ message: String, detail: String? = nil) -> AccountUsage {
            .failure(account: account, providerID: id, message: message, errorDetail: detail)
        }
        guard let agy = CLIRunner.resolve(Self.cliName) else {
            return failed(L("Antigravity CLI not found"))
        }
        guard let fence = Fence(agy: agy) else { return failed(L("Antigravity CLI read failed")) }
        defer { fence.remove() }
        guard let version = await Self.version(agy, fence: fence) else {
            return failed(L("Antigravity CLI read failed"))
        }
        guard GeminiUsage.supportsUsage(version) else {
            return failed(L("Antigravity CLI outdated, update it"),
                          detail: String(format: L("UsageBar needs Antigravity CLI %@ or later."),
                                         GeminiUsage.minimumVersion.map(String.init).joined(separator: ".")))
        }
        let authMark = await LoginStatusStore.shared.beginUsageAuthentication()
        guard let run = await CLIRunner.run(agy, arguments: ["usage", "--json"], environment: fence.environment,
                                            currentDirectory: fence.directory, timeout: Self.usageTimeout) else {
            return failed(L("Antigravity CLI read failed"))
        }
        if run.timedOut {
            return failed(L("Antigravity CLI read failed"),
                          detail: String(format: L("No reply within %ds"), Int(Self.usageTimeout)))
        }
        switch GeminiUsage.reading(stdout: run.stdout, stderr: run.stderr) {
        case .usage(let metrics, let plan, let email):
            await LoginStatusStore.shared.usageAuthentication(account: account, authenticated: true, since: authMark)
            // Who is signed in: the usage report does not say, `agy login --status` does.
            var identity = email
            if identity == nil, GeminiUsage.atLeast(version, GeminiUsage.accountCommandsVersion),
               let status = await CLIRunner.run(agy, arguments: ["login", "--status"], environment: fence.environment,
                                                currentDirectory: fence.directory, timeout: 20),
               status.exitCode == 0 {
                identity = GeminiUsage.signedInEmail(status.stdout + "\n" + status.stderr)
            }
            var credit: CodexCredit?
            if let run = await CLIRunner.run(agy, arguments: ["-p", "/credits", "--output-format", "json"],
                                             environment: fence.environment, currentDirectory: fence.directory,
                                             timeout: 30), !run.timedOut,
               let balance = GeminiUsage.credits(Data(run.stdout.utf8)) {
                credit = CodexCredit(balance: balance)
            }
            var colabUnits: Double?
            // Colab can be signed into a different Google account.
            if let identity, let colab = CLIRunner.resolve(ColabUsage.cliName),
               let email = await Self.colabEmail(colab, fence: fence),
               email.caseInsensitiveCompare(identity) == .orderedSame,
               let usage = await CLIRunner.run(colab, arguments: ["usage"], environment: fence.environment,
                                               currentDirectory: fence.directory, timeout: 30),
               !usage.timedOut, usage.exitCode == 0 {
                colabUnits = ColabUsage.balance(usage.stdout)
            }
            // The plan's own name, from the status line the user may have installed, only while
            // it belongs to the account signed in now (AntigravityStatusLine.swift).
            let planFile = AntigravityStatusLine.stateFile(home: FileManager.default.homeDirectoryForCurrentUser,
                                                           stateDirName: BrandPaths.stateDirName)
            let planName = plan ?? AntigravityStatusLine.plan(AntigravityStatusLine.read(planFile),
                                                              signedInEmail: identity)
            return AccountUsage(id: account.id, providerID: id, accountLabel: account.label,
                                planName: planName, accountEmail: identity, metrics: metrics,
                                refreshedAt: Date(), error: nil, codexCredit: credit, colabComputeUnits: colabUnits)
        case .signedOut:
            // The same verdict Claude's refused login gives: "Sign-in needed" on the card and in
            // Settings, one notification per outage, and "Sign in again" opens `agy` in Terminal.
            await LoginStatusStore.shared.usageAuthentication(account: account, authenticated: false, since: authMark)
            return failed(L("Signed out of Antigravity"), detail: L("Run agy in Terminal to sign in."))
        case .failed(let why):
            return failed(L("Antigravity CLI read failed"),
                          detail: why.map { String(format: L("Antigravity CLI said: %@"), $0) })
        }
    }

    private static let colabIdentity = OSAllocatedUnfairLock<(email: String?, at: Date)?>(initialState: nil)

    private static func colabEmail(_ colab: String, fence: Fence) async -> String? {
        // whoami mints a token and calls tokeninfo, even on a routine refresh.
        // A signed-out Colab is asked again sooner, so signing in shows up within minutes.
        if let cached = colabIdentity.withLock({ $0 }),
           Date().timeIntervalSince(cached.at) < (cached.email == nil ? 5 : 30) * 60 {
            return cached.email
        }
        let run = await CLIRunner.run(colab, arguments: ["whoami"], environment: fence.environment,
                                      currentDirectory: fence.directory, timeout: 20)
        let email = run.flatMap { !$0.timedOut && $0.exitCode == 0 ? ColabUsage.email($0.stdout) : nil }
        colabIdentity.withLock { $0 = (email, Date()) }
        return email
    }

    // MARK: - The fenced child

    /// A private, empty working directory holding `open` / `xdg-open` stubs that exit 1, and the
    /// environment that puts them first. Removed after the run.
    struct Fence {
        let directory: URL
        let environment: [String: String?]

        init?(agy: String, base: URL = FileManager.default.temporaryDirectory) {
            let fm = FileManager.default
            let dir = base.appendingPathComponent("usagebar-agy-" + UUID().uuidString, isDirectory: true)
            guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: false,
                                           attributes: [.posixPermissions: 0o700])) != nil else { return nil }
            for name in ["open", "xdg-open"] {
                guard fm.createFile(atPath: dir.appendingPathComponent(name).path,
                                    contents: Data("#!/bin/sh\nexit 1\n".utf8),
                                    attributes: [.posixPermissions: 0o700]) else {
                    try? fm.removeItem(at: dir)
                    return nil
                }
            }
            directory = dir
            let path = CLISearchPath.shared.environment(for: agy)["PATH"] ?? "/usr/bin:/bin"
            environment = Self.environment(stubs: dir.path, path: path)
        }

        /// Pure, for tests: the overlay `CLIRunner.run` applies on top of the app's environment.
        static func environment(stubs: String, path: String) -> [String: String?] {
            [
                // agy reads "true", not "1" (CodexBar, AntigravityProviderDescriptor.childEnvironment).
                "AGY_CLI_DISABLE_AUTO_UPDATE": "true",
                "PATH": stubs + ":" + path,
                "BROWSER": stubs + "/open",
                // Credentials handed in through the environment are never the CLI's own login.
                "ANTIGRAVITY_OAUTH_CREDENTIALS_JSON": nil,
                "ANTIGRAVITY_OAUTH_CLIENT_ID": nil,
                "ANTIGRAVITY_OAUTH_CLIENT_SECRET": nil,
            ]
        }

        func remove() { try? FileManager.default.removeItem(at: directory) }
    }

    // MARK: - Version, asked once per binary

    private struct BinaryIdentity: Equatable {
        var path: String
        var modified: Date
        var size: UInt64
    }

    private static let versionCache = OSAllocatedUnfairLock<(BinaryIdentity, [Int])?>(initialState: nil)

    /// The version the last read found, for the Terminal actions (nil before any read).
    static var lastKnownVersion: [Int]? { versionCache.withLock { $0?.1 } }

    /// `agy --version`, remembered until the binary on disk changes (an update replaces it).
    static func version(_ agy: String, fence: Fence) async -> [Int]? {
        let resolved = URL(fileURLWithPath: agy).resolvingSymlinksInPath().path
        let attributes = try? FileManager.default.attributesOfItem(atPath: resolved)
        let identity = (attributes?[.modificationDate] as? Date).flatMap { date in
            (attributes?[.size] as? NSNumber).map { BinaryIdentity(path: resolved, modified: date, size: $0.uint64Value) }
        }
        if let identity, let cached = versionCache.withLock({ $0 }), cached.0 == identity { return cached.1 }
        guard let run = await CLIRunner.run(agy, arguments: ["--version"], environment: fence.environment,
                                            currentDirectory: fence.directory, timeout: 15),
              let version = GeminiUsage.version(run.stdout) else { return nil }
        if let identity { versionCache.withLock { $0 = (identity, version) } }
        return version
    }
}
