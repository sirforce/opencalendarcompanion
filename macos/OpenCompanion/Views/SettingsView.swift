import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showMenuBarItem") private var showMenuBarItem = true
    @AppStorage("showNextMeetingInMenuBar") private var showNext = true
    @AppStorage("openWindowAtLaunch") private var openWindowAtLaunch = true
    @AppStorage(Launcher.preferAppsKey) private var joinInApps = true
    @AppStorage(MeetingNotifier.enabledKey) private var notifications = true
    @AppStorage(MeetingNotifier.leadMinutesKey) private var leadMinutes = 2

    @AppStorage(MeetingNotifier.atStartKey) private var remindAtStart = false
    @AppStorage(AppModel.autoJoinKey) private var autoJoin = false
    @AppStorage(SpotlightIndex.enabledKey) private var spotlight = true
    @AppStorage(AppModel.lateTemplateKey) private var lateTemplate = ""
    @AppStorage(AppModel.confirmResponsesKey) private var confirmResponses = true
    @AppStorage(GlobalHotKeys.enabledKey) private var globalShortcuts = true
    @AppStorage(MailStore.rememberKey) private var rememberRecipients = true
    @AppStorage(MailStore.signatureKey) private var signature = ""

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        // One tab per subject, so the window stays short instead of one long scrolling form.
        TabView {
            Tab("General", systemImage: "gearshape") { generalTab }
            Tab("Meetings", systemImage: "calendar") { meetingsTab }
            Tab("Mail", systemImage: "envelope") { mailTab }
            Tab("Updates", systemImage: "arrow.triangle.2.circlepath") { updatesTab }
            Tab("Account", systemImage: "person.crop.circle") { accountTab }
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var generalTab: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Toggle("Show the window when the app opens", isOn: $openWindowAtLaunch)
                Toggle("Show in the menu bar", isOn: $showMenuBarItem)
                Toggle("Show the next meeting in the menu bar", isOn: $showNext)
                    .disabled(!showMenuBarItem)
                Toggle("Shortcuts that work in any app", isOn: $globalShortcuts)
                    .onChange(of: globalShortcuts) { model.applyGlobalShortcuts() }
                Text("⌃⌥C opens Open Companion. ⌃⌥J joins your current or next meeting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var meetingsTab: some View {
        Form {
            Section {
                Toggle("Join in the Teams or Zoom app when it's installed", isOn: $joinInApps)
                Toggle("Ask before answering an invitation from a menu or list row", isOn: $confirmResponses)
                LabeledContent("Running late message") {
                    TextField("", text: $lateTemplate, prompt: Text(AppModel.defaultLateTemplate), axis: .vertical)
                        .lineLimit(2...4)
                        .textFieldStyle(.roundedBorder)
                }
                Text("{minutes} is replaced with how late you are. Answers and deletions can be undone for a few seconds.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Reminders") {
                Toggle("Notify me before online meetings", isOn: $notifications)
                Picker("Notify", selection: $leadMinutes) {
                    Text("When the meeting starts").tag(0)
                    Text("1 minute before").tag(1)
                    Text("2 minutes before").tag(2)
                    Text("5 minutes before").tag(5)
                    Text("10 minutes before").tag(10)
                    Text("15 minutes before").tag(15)
                }
                .disabled(!notifications)
                Toggle("Remind me again when the meeting starts", isOn: $remindAtStart)
                    .disabled(!notifications || leadMinutes == 0)
                Toggle("Join online meetings automatically when they start", isOn: $autoJoin)
                Toggle("Show upcoming meetings in Spotlight", isOn: $spotlight)
                Text("A Focus can silence these reminders: add the Open Companion filter under System Settings > Focus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onChange(of: remindAtStart) { model.rescheduleNotifications() }
            .onChange(of: spotlight) { model.rescheduleNotifications() }
            .onChange(of: notifications) { model.rescheduleNotifications() }
            .onChange(of: leadMinutes) { model.rescheduleNotifications() }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var mailTab: some View {
        Form {
            Section {
                Toggle("Remember who I write to", isOn: $rememberRecipients)
                LabeledContent("Remembered") {
                    HStack {
                        Text("\(model.mail.recents.count) people, \(model.mail.lists.count) saved lists")
                            .foregroundStyle(.secondary)
                        Button("Forget People") { model.mail.forget() }
                            .disabled(model.mail.recents.isEmpty)
                    }
                }
                LabeledContent("Signature") {
                    TextEditor(text: $signature)
                        .font(.body)
                        .frame(height: 70)
                        .scrollContentBackground(.hidden)
                        .padding(4)
                        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
                }
                Text("Remembered recipients and saved lists are suggested when you address a message. They are kept on this Mac only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var updatesTab: some View {
        Form {
            Section {
                let updater = model.updater
                LabeledContent("Version", value: updater.versionText)
                if updater.isAvailable {
                    Toggle("Check for updates automatically", isOn: Binding(get: { updater.automaticallyChecks }, set: { updater.automaticallyChecks = $0 }))
                    Toggle("Download and install updates automatically", isOn: Binding(get: { updater.automaticallyDownloads }, set: { updater.automaticallyDownloads = $0 }))
                        .disabled(!updater.automaticallyChecks)
                    HStack {
                        Button("Check Now") { updater.checkForUpdates() }
                            .disabled(!updater.canCheck)
                        if let last = updater.lastCheck {
                            Text("Last checked \(last.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("Updates come from this project's GitHub releases and are checked against its signing key before they are installed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("This copy doesn't update itself (a development or demo build).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var accountTab: some View {
        Form {
            Section {
                if let auth = model.auth {
                    LabeledContent("Signed in as", value: auth.account ?? "Not signed in")
                    HStack {
                        Button("Sign In…") { model.signIn() }
                        Button("Switch Account…") { model.switchAccount() }
                    }
                } else {
                    Text("Showing demo data. Open the app without --demo to sign in.")
                        .foregroundStyle(.secondary)
                }
                Text("Open Companion signs in through Outlook on the web. Access tokens stay in memory and are never saved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("About") {
                LabeledContent("Version", value: model.updater.versionText)
                Button("Open Companion on GitHub") { Launcher.open(AppModel.repositoryURL) }
                    .buttonStyle(.link)
                Text("An independent, open-source project. Not a Microsoft product, and not affiliated with, endorsed by, or supported by Microsoft. Provided as is, without warranty of any kind, express or implied, under the MIT license.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = "Couldn't change the login item. \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
