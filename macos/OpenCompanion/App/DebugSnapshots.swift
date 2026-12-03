#if DEBUG
import AppKit
import os
import SwiftUI

/// Development aid: `--demo --snapshot` walks the main screens and writes a PNG of each to the
/// app's temporary folder, so the UI can be reviewed without screen-recording permission.
enum DebugSnapshots {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("--snapshot") }

    /// `--probe-freebusy` checks, against the signed-in account, that free/busy can be read:
    /// it asks for your own availability today and logs whether that worked, not what it said.
    static var isProbeRequested: Bool { ProcessInfo.processInfo.arguments.contains("--probe-freebusy") }

    static func probeFreeBusy(_ model: AppModel) async {
        let log = Logger(subsystem: "io.github.opencalendarcompanion.OpenCompanion", category: "probe")
        for _ in 0..<60 where !model.calendar.hasLoaded { try? await Task.sleep(for: .seconds(1)) }
        guard let me = model.auth?.account else { return log.error("Probe: not signed in") }
        let today = Date().startOfDay
        do {
            let result = try await model.calendar.freeBusy(for: [me], from: today, to: today.adding(days: 1), ignoring: nil)
            let slots = result.people[me.lowercased()] ?? []
            if let client = model.client {
                // Status codes only, to learn which optional services this sign-in can reach.
                let today = OutlookCalendarService.utc(Date()), later = OutlookCalendarService.utc(Date().adding(days: 1))
                let checks: [(String, TokenResource, String)] = [
                    ("graph presence", .graph, "https://graph.microsoft.com/v1.0/me/presence"),
                    ("graph presence beta", .graph, "https://graph.microsoft.com/beta/me/presence"),
                    ("inbox", .outlook, "\(client.host)/api/v2.0/me/mailfolders/inbox/messages?$top=1&$select=Subject"),
                    ("own calendar by address", .outlook, "\(client.host)/api/v2.0/users/\(me)/calendarview?startDateTime=\(today)&endDateTime=\(later)&$top=1&$select=Subject"),
                    ("mail search", .outlook, "\(client.host)/api/v2.0/me/messages?$search=%22participants:\(me)%22&$top=1&$select=Subject"),
                    ("working hours", .outlook, "\(client.host)/api/v2.0/me/mailboxsettings"),
                ]
                for (name, resource, url) in checks {
                    let status = (try? await client.send(resource, url: url))?.1.statusCode ?? -1
                    log.info("Probe: \(name, privacy: .public) -> \(status, privacy: .public)")
                }
            }
            if let mine = try? await model.people.me().person {
                model.people.needPresence(of: mine)
                try? await Task.sleep(for: .seconds(25))
                log.info("Probe: presence \(model.people.presence(of: mine) == nil ? "not returned" : "returned", privacy: .public), available \(model.people.presenceAvailable, privacy: .public)")
            }
            await model.mail.loadMessages()
            log.info("Probe: inbox parsed \(model.mail.messages.count, privacy: .public) messages, \(model.mail.invitations.count, privacy: .public) invitations, error \(model.mail.messagesError ?? "none", privacy: .public)")
            if let first = model.mail.messages.first {
                let body = try? await model.mail.body(of: first)
                log.info("Probe: message body \(body == nil ? "failed" : "loaded", privacy: .public)")
            }
            let hours = model.calendar.workingHours
            log.info("Probe: working hours \(hours.start / 60, privacy: .public)-\(hours.end / 60, privacy: .public), \(hours.days.count, privacy: .public) days")
            let rooms = try? await model.calendar.rooms()
            log.info("Probe: rooms \(rooms.map { "returned \($0.count)" } ?? "failed", privacy: .public)")
            log.info("Probe: free/busy returned \(slots.count, privacy: .public) slots, \(slots.filter { $0 == .unknown }.count, privacy: .public) unknown")
        } catch {
            log.error("Probe: free/busy failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A picture of one of the app's own windows, as it looks on screen (materials and all).
    /// An app may capture its own windows without screen-recording permission.
    private static func picture(of window: NSWindow) -> NSBitmapImageRep? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage") else { return nil }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // 8: just this window. 1 | 8: without its shadow, at full resolution.
        guard let image = capture(.null, 8, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue(), image.width > 8 else { return nil }
        return NSBitmapImageRep(cgImage: image)
    }

    static func run(_ model: AppModel) async {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func pause(_ seconds: Double = 1.2) async { try? await Task.sleep(for: .seconds(seconds)) }
        func save(_ window: NSWindow, as name: String) {
            var rep = picture(of: window)
            if rep == nil, let view = window.contentView?.superview ?? window.contentView, let cached = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: cached)
                rep = cached
            }
            try? rep?.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func window(_ id: String) -> NSWindow? {
            NSApp.windows.first { $0.identifier?.rawValue.contains(id) == true && $0.isVisible }
        }
        func shoot(_ name: String, window id: String = "main") {
            guard let found = window(id) else { return }
            NSApp.activate(ignoringOtherApps: true)
            found.makeKeyAndOrderFront(nil)
            save(found, as: name)
        }
        /// Shows a view in a window of its own, as a dialog would appear, and pictures it.
        func dialog(_ name: String, _ size: NSSize, _ view: some View) async {
            let host = NSHostingView(rootView: view.environment(model).ignoresSafeArea())
            let panel = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            panel.titlebarAppearsTransparent = true
            panel.titleVisibility = .hidden
            panel.contentView = host
            // A height of zero means "as tall as the content wants".
            panel.setContentSize(size.height > 0 ? size : NSSize(width: size.width, height: host.fittingSize.height))
            panel.center()
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            await pause(2.5)
            save(panel, as: name)
            panel.orderOut(nil)
        }

        // Stage the day at 10:10 in the morning, when a meeting is on and others are still to come.
        // `--real-time` keeps the actual time instead, to see the app as it is right now.
        if !ProcessInfo.processInfo.arguments.contains("--real-time") {
            let morning = Calendar.current.date(bySettingHour: 10, minute: 10, second: 0, of: Date()) ?? Date()
            model.calendar.clockOffset = morning.timeIntervalSinceNow
        }
        await pause(2.5)
        NSApp.activate(ignoringOtherApps: true)

        // The real menu bar item: click it and picture the panel it opens.
        if let button = NSApp.windows.compactMap({ $0.contentView?.firstDescendant(NSStatusBarButton.self) }).first {
            let before = Set(NSApp.windows.map(\.windowNumber))
            button.performClick(nil)
            await pause(2)
            for (index, opened) in NSApp.windows.filter({ !before.contains($0.windowNumber) && $0.isVisible }).enumerated() {
                save(opened, as: "menu-bar-real-\(index)")
            }
            try? Data("status item title: \(button.title) | windows opened: \(NSApp.windows.filter { !before.contains($0.windowNumber) }.map { "\($0.className) \($0.frame.size)" })".utf8)
                .write(to: folder.appendingPathComponent("menu-bar-real.txt"))
            button.performClick(nil)
            await pause(1)
        } else {
            try? Data("no status item found".utf8).write(to: folder.appendingPathComponent("menu-bar-real.txt"))
        }
        if ProcessInfo.processInfo.arguments.contains("--menu-only") { NSApp.terminate(nil) }
        if let main = window("main") {
            main.setFrame(NSRect(x: 80, y: 80, width: 1320, height: 840), display: true)
            main.makeKeyAndOrderFront(nil)
        }
        let today = model.calendar.events(on: Date())
        let invited = today.first { $0.joinURL != nil && !$0.isOrganizer } ?? today.first
        let mine = today.first { $0.isOrganizer }

        // Calendar
        model.section = .day
        model.calendar.selectedDay = Date().startOfDay
        model.selectedEvent = invited
        await pause(2.5)
        shoot("day")
        model.selectedEvent = today.first { $0.isTentative }
        await pause(1.5)
        shoot("day-invitation")
        model.selectedEvent = nil
        model.section = .week
        await pause(2.5)
        shoot("week")
        model.section = .month
        await pause(2.5)
        shoot("month")
        model.selectedEvent = invited
        model.section = .agenda
        await pause(2)
        shoot("agenda")
        model.calendar.query = "sync"
        await pause(2)
        shoot("search")
        model.calendar.query = ""

        // Appointments list
        model.section = .list
        model.appointments.filter = .needsResponse
        await pause(2.5)
        model.appointments.selection = Set(model.appointments.rows(matching: "").prefix(1).map(\.id))
        await pause(2)
        shoot("list")
        model.appointments.filter = .all
        await pause(1)
        model.appointments.selection = Set(model.appointments.rows(matching: "").filter(\.needsResponse).prefix(4).map(\.id))
        await pause(1.5)
        shoot("list-bulk")
        model.appointments.selection = []

        // Mail
        model.section = .inbox
        await pause(2)
        model.mail.selectedMessageID = model.mail.messages.first?.id
        await pause(3)
        shoot("inbox")
        model.section = .invitations
        model.mail.selectedMessageID = model.mail.invitations.first?.id
        await pause(2.5)
        shoot("invitations")

        // People
        model.section = .top
        await pause(1.5)
        if let someone = try? await model.people.top().first(where: { $0.directoryID == "chris" }) { model.show(someone, replacingPath: true) }
        await pause(3)
        shoot("people")
        model.section = .org
        await pause(2.5)
        shoot("org")

        // The undo banner
        if let message = model.mail.messages.last {
            model.section = .inbox
            await pause(1)
            model.announce("Moved “\(message.subject)” to Deleted Items.") {}
            await pause(1.2)
            shoot("undo")
            model.performUndo()
        }

        // Compose
        model.mail.remember(RecipientSet(to: [Recipient(name: "Morgan Diaz", email: "morgan@example.com")]))
        model.openCompose?(ComposeSeed(recipients: RecipientSet(to: [Recipient(name: "Chris Park", email: "chris@example.com"), Recipient(name: "Avery Lee", email: "avery@example.com")],
                                                                 cc: [Recipient(name: "Riley Chen", email: "riley@example.com")]),
                                       subject: "Notes from the design review",
                                       body: "Hi both,\n\nThanks for today. Here is what we agreed:\n\nOnboarding ships in the next release.\nRiley will share the updated flows by Friday.\n\nShout if I missed anything."))
        await pause(3)
        if let compose = window("compose") {
            compose.setContentSize(NSSize(width: 760, height: 620))
            await pause(1.5)
            save(compose, as: "compose")
            compose.close()
        }

        // Dialogs
        await dialog("new-meeting", NSSize(width: 1180, height: 680),
                     ScheduleSheet(newMeetingWith: [Recipient(name: "Chris Park", email: "chris@example.com"), Recipient(name: "Sam Rivera", email: "sam@example.com")],
                                   optional: [Recipient(name: "Riley Chen", email: "riley@example.com")], subject: "Roadmap follow-up"))
        if let mine, let invited, let detail = try? await model.calendar.detail(for: invited) {
            var organized = mine
            organized.isOrganizer = true
            await dialog("reschedule", NSSize(width: 900, height: 480), ScheduleSheet(event: organized, attendees: detail.attendees))
            await dialog("edit", NSSize(width: 1180, height: 680), ScheduleSheet(editing: organized, attendees: detail.attendees, notes: "Agenda\n1. Catch up\n2. Plans for next week"))
            await dialog("propose", NSSize(width: 900, height: 480), ScheduleSheet(event: invited, attendees: detail.attendees))
            var series = organized
            series.isRecurring = true
            series.seriesMasterID = "series"
            await dialog("cancel", NSSize(width: 460, height: 420), CancelMeetingSheet(event: series, attendeeCount: 5))
            await dialog("forward", NSSize(width: 500, height: 380), ForwardSheet(event: invited, model: model))
            await dialog("running-late", NSSize(width: 460, height: 400), RunningLateSheet(event: invited))
            await dialog("meeting-menu", NSSize(width: 300, height: 0),
                         VStack(alignment: .leading, spacing: 7) { EventMenu(model: model, event: invited) }
                            .buttonStyle(.plain).padding(16).frame(maxWidth: .infinity, alignment: .leading))
        }
        await dialog("menu-bar", NSSize(width: 380, height: 0), MenuBarPanel())
        await dialog("settings", NSSize(width: 520, height: 0), SettingsView())
        NSApp.terminate(nil)
    }
}
#endif

#if DEBUG
private extension NSView {
    func firstDescendant<T: NSView>(_ type: T.Type) -> T? {
        if let match = self as? T { return match }
        for child in subviews { if let match = child.firstDescendant(type) { return match } }
        return nil
    }
}
#endif
