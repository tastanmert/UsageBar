import SwiftUI

/// Settings > Advanced: UsageBar's own updates, the sessions it starts, and the pieces it installs
/// into the command line tools.
struct BrimAdvancedPane: View {
    let data: BrimSettingsData
    var actions = BrimSettingsActions()
    private var policy: LaunchPolicyStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // A build-tree copy never publishes state.json (LaunchPolicyStore.persist).
            if !BuildVariant.ownsSharedChoices {
                BrimLiveModeNote(text: L("This build does not save these settings; the installed app does."))
            }
            BrimUpdatesGroup(version: data.version)
            BrimSettingsGroup(L("Sessions started through UsageBar")) {
                BrimKeepAwakeRow()
                // Only a second Claude account gives a session somewhere to go.
                if (data.panel.groups.first { $0.id == "claude" }?.rows.count ?? 0) > 1 {
                    BrimSettingsDivider()
                    BrimSettingsRow(title: L("Switch accounts when little is left"),
                                    subtitle: L("At this much left, the Claude session continues on the account with the most.")) {
                        BrimSegmented(options: switchPoints.map { ($0, data.format.percent(Double($0))) },
                                      selection: Binding(get: { policy.switchBelow }, set: { policy.setSwitchBelow($0) }))
                    }
                }
            }
            BrimIntegrationsGroup(report: data.integrations, onChange: actions.integrationsChanged)
        }
    }

    /// The offered points, and one chosen on an earlier version's slider.
    private var switchPoints: [Int] { Set([5, 10, 20, policy.switchBelow]).sorted() }
}

/// Hold off idle sleep while a session works.
private struct BrimKeepAwakeRow: View {
    @Bindable var prefs = AlertPrefs.shared

    var body: some View {
        BrimSettingsRow(title: L("Keep the Mac awake while a session works"),
                        subtitle: L("The display can still sleep.")) {
            BrimSwitch(L("Keep the Mac awake while a session works"), isOn: $prefs.keepAwake)
        }
    }
}

/// UsageBar's own updates: one switch for "find and install them", a check by hand, and the version.
private struct BrimUpdatesGroup: View {
    let version: String
    private var availability: UpdateAvailability { .shared }
    /// The updater is an NSObject, not observable: the switch redraws from this copy.
    @State private var automatic = false

    var body: some View {
        BrimSettingsGroup(L("Updates")) {
            BrimSettingsRow(title: L("Install updates automatically"),
                            subtitle: String(format: L("Version %@"), version) + " · " + status) {
                HStack(spacing: 12) {
                    Button(L("Check Now")) { UpdaterController.shared.checkForUpdates() }
                        .buttonStyle(BrimSettingsButtonStyle())
                        .disabled(!availability.updaterActive || availability.busy != nil)
                    BrimSwitch(L("Install updates automatically"), isOn: Binding(get: { automatic }, set: { set($0) }))
                        .disabled(!availability.updaterActive)
                }
            }
        }
        .onAppear { read() }
        .onChange(of: availability.updaterActive) { _, _ in read() }
    }

    private var status: String {
        guard availability.updaterActive else { return L("Development builds don't check for updates.") }
        if let waiting = availability.version { return String(format: L("%@ is available"), waiting) }
        guard let checked = UpdaterController.shared.lastUpdateCheckDate else { return L("Not checked yet") }
        return String(format: L("Last checked %@"), BrimPanelHost.format.reading(checked, now: Date()))
    }

    private func read() {
        let updater = UpdaterController.shared
        automatic = updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
    }

    private func set(_ on: Bool) {
        UpdaterController.shared.automaticallyChecksForUpdates = on
        UpdaterController.shared.automaticallyDownloadsUpdates = on
        read()
    }
}
