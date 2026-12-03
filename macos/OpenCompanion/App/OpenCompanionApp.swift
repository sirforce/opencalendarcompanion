import SwiftUI

/// Keeps the app alive in the menu bar when its windows are closed. Without this, SwiftUI quits
/// an app whose main scene is a single window as soon as the last window (including the
/// sign-in window) goes away.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct OpenCompanionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared
    @AppStorage("showMenuBarItem") private var showMenuBarItem = true
    @AppStorage("openWindowAtLaunch") private var openWindowAtLaunch = true

    var body: some Scene {
        Window("Open Companion", id: "main") {
            MainWindow()
                .environment(model)
                .frame(minWidth: 860, minHeight: 540)
        }
        .defaultSize(width: 1180, height: 760)
        .defaultLaunchBehavior(openWindowAtLaunch ? .presented : .suppressed)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { model.updater.checkForUpdates() }
                    .disabled(!model.updater.canCheck)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Message") { model.compose() }
                    .keyboardShortcut("n")
                Button("New Meeting") { model.newMeeting() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandGroup(after: .sidebar) {
                Button("Refresh") { model.refresh() }
                    .keyboardShortcut("r")
                Divider()
                ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { index, item in
                    Button(item.isCalendar ? "\(item.title) View" : item.isMail || item == .org ? item.title : "\(item.title) People") { model.section = item }
                        .keyboardShortcut(KeyEquivalent(Character(String((index + 1) % 10))), modifiers: index < 9 ? .command : [.command, .option])
                }
                Divider()
            }
            CommandMenu("Go") {
                Button("Today") { model.goToToday() }
                    .keyboardShortcut("t")
                Button("Previous") { model.step(-1) }
                    .keyboardShortcut("[")
                Button("Next") { model.step(1) }
                    .keyboardShortcut("]")
                Button("Previous Week") { model.calendar.selectedDay = model.calendar.selectedDay.adding(days: -7) }
                    .keyboardShortcut("[", modifiers: [.command, .option])
                Button("Next Week") { model.calendar.selectedDay = model.calendar.selectedDay.adding(days: 7) }
                    .keyboardShortcut("]", modifiers: [.command, .option])
                Divider()
                Button("Join Next Meeting") { Launcher.join(model.calendar.upNext?.joinURL) }
                    .keyboardShortcut("j")
                    .disabled(model.calendar.upNext?.joinURL == nil)
            }
            CommandGroup(replacing: .help) {
                Button("Open Companion on GitHub") { Launcher.open(AppModel.repositoryURL) }
                Button("Open Outlook on the Web") { Launcher.open(model.outlookWebURL) }
            }
        }

        WindowGroup("New Message", id: "compose", for: ComposeSeed.self) { $seed in
            ComposeView(seed: seed ?? ComposeSeed())
                .environment(model)
        }
        .defaultSize(width: 720, height: 640)
        .restorationBehavior(.disabled)

        MenuBarExtra(isInserted: $showMenuBarItem) {
            MenuBarPanel()
                .environment(model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
