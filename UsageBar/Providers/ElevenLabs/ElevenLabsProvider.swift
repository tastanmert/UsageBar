import Foundation

/// ElevenLabs' credits, read with an API key the user pastes in Settings (ElevenLabsKeyEntry). One
/// account, one key, no CLI and no folder: opt-in the way Gemini is, so only adding it lists it.
struct ElevenLabsProvider: UsageProvider {
    static let providerID = "elevenlabs"
    static let accountID = "elevenlabs:key"
    let id = ElevenLabsProvider.providerID
    let displayName = "ElevenLabs"

    static let account = ProviderAccount(id: accountID, providerID: providerID, label: "ElevenLabs",
                                         locator: [:], launchHome: nil)

    /// The defaults key `SettingsStore.enabledProviders` writes (GeminiProvider.isAdded says why it
    /// is read here). The key itself is not asked for: a missing one is an error the card explains.
    func discoverAccounts() -> [ProviderAccount] {
        UserDefaults.standard.stringArray(forKey: "enabledProviders")?.contains(Self.providerID) == true ? [Self.account] : []
    }

    /// ProbeCadence gates automatic reads to the user's chosen refresh interval. A read that is out
    /// while the key changes or goes is dropped by the store (UsageStore.forgetAccount), so the card
    /// never shows the key before it.
    func fetchUsage(for account: ProviderAccount, userInitiated: Bool) async -> AccountUsage {
        func failed(_ problem: (title: String, detail: String?)) -> AccountUsage {
            .failure(account: account, providerID: id, message: problem.title, errorDetail: problem.detail)
        }
        let secret: String
        switch await Task.detached(priority: .utility, operation: { ElevenLabsKeychain().read() }).value {
        case .key(let stored): secret = stored
        case .missing:
            return failed((L("No ElevenLabs API key"), L("Enter the key again in Settings > Accounts.")))
        case .refused:
            return failed((L("The ElevenLabs key could not be read from Keychain"),
                           L("Unlock your login keychain, or enter the key again in Settings > Accounts.")))
        }
        switch await ElevenLabsFetch.read(key: secret) {
        case .success(let reading):
            return Self.usage(reading, at: Date(), account: account)
        case .failure(let problem):
            return failed(Self.explain(problem))
        }
    }

    static func usage(_ reading: ElevenLabsUsage.Reading, at: Date, account: ProviderAccount) -> AccountUsage {
        AccountUsage(id: account.id, providerID: providerID, accountLabel: account.label, planName: reading.plan,
                     metrics: [ElevenLabsUsage.metric(reading)], refreshedAt: at, error: nil,
                     codexCredit: reading.left.map { CodexCredit(balance: $0) }, creditPeriod: reading.period)
    }

    static func explain(_ problem: ElevenLabsUsage.Problem) -> (title: String, detail: String?) {
        switch problem {
        case .refusedKey:
            (L("ElevenLabs refused the API key"), L("Enter the key again in Settings > Accounts."))
        case .missingPermission:
            (L("The API key may not read your credits"), L("At ElevenLabs, give the key read access to User (user_read)."))
        case .denied(let code): (L("ElevenLabs refused the request"), code)
        case .throttled: (L("ElevenLabs is limiting requests, retrying"), nil)
        case .server(let status): (L("ElevenLabs could not be read"), "HTTP \(status)")
        case .unreadable: (L("ElevenLabs could not be read"), L("The answer has an unknown format."))
        case .unreachable(let why): (L("ElevenLabs could not be reached"), why)
        }
    }
}
