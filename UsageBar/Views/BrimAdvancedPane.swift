import SwiftUI

/// Settings > Advanced: how often usage is read, when a running session moves to another account,
/// UsageBar's own updates, and the pieces it installs into the command line tools.
struct BrimAdvancedPane: View {
    let data: BrimSettingsData
    let bindings: BrimSettingsBindings
    var actions = BrimSettingsActions()
    private var policy: LaunchPolicyStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // A build-tree copy never publishes state.json (LaunchPolicyStore.persist).
            if !BuildVariant.ownsSharedChoices {
                BrimLiveModeNote(text: L("This build does not save these settings; the installed app does."))
            }
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 20) {
                    BrimSettingsGroup(L("Data")) {
                        BrimSettingsRow(title: L("Refresh frequency")) {
                            BrimSegmented(options: [(1, L("1 min")), (2, L("2 min")),
                                                    (5, L("5 min")), (15, L("15 min"))],
                                          selection: bindings.refreshIntervalMinutes)
                        }
                        BrimSettingsDivider()
                        BrimSettingsRow(title: L("Last refresh"), subtitle: L("Reading pauses while the Mac sleeps or is offline.")) {
                            Text(data.panel.updated ?? L("Not yet")).font(.system(size: 12)).monospacedDigit()
                            Button(L("Refresh now"), action: actions.refresh).buttonStyle(BrimSettingsButtonStyle())
                        }
                    }
                    BrimUpdatesGroup(version: data.version)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                BrimSettingsGroup(L("Running sessions")) {
                    BrimPercentSlider(title: L("Move a session when left drops below"),
                                      subtitle: L("When the account runs this low, the Claude session continues on another account."),
                                      format: data.format, range: LaunchPolicyStore.Routing.defaultSwitchBelow...50,
                                      value: policy.switchBelow) { policy.setSwitchBelow($0) }
                    BrimSettingsDivider()
                    BrimPercentSlider(title: L("Skip accounts with weekly left under"),
                                      subtitle: L("New sessions do not start on an account whose weekly quota is nearly used up. Off skips none."),
                                      format: data.format, range: 0...50,
                                      value: policy.skipWeeklyBelow) { policy.setSkipWeeklyBelow($0) }
                    BrimSettingsDivider()
                    BrimSettingsRow(title: String(format: L("At most %d handoffs per %d min"), policy.maxHandoffs, 10),
                                    subtitle: L("Keeps a Claude session from jumping between accounts again and again.")) {
                        Stepper("", value: Binding(get: { policy.maxHandoffs }, set: { policy.setMaxHandoffs($0) }),
                                in: 1...9).labelsHidden()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            BrimIntegrationsGroup(report: data.integrations)
        }
        .brimSettingsPage()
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
                            subtitle: L("Installed while you are not using UsageBar.")) {
                BrimSwitch(isOn: Binding(get: { automatic }, set: { set($0) }))
                    .disabled(!availability.updaterActive)
            }
            BrimSettingsDivider()
            BrimSettingsRow(title: String(format: L("Version %@"), version), subtitle: status) {
                Button(L("Check Now")) { UpdaterController.shared.checkForUpdates() }
                    .buttonStyle(BrimSettingsButtonStyle())
                    .disabled(!availability.updaterActive || availability.busy != nil)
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
