# Open Companion for macOS

A native macOS app for your Microsoft 365 calendar, people, meetings and mail. It lives in the menu bar and in a regular window, and lets you see your day, join meetings in one click, answer and manage invitations, schedule with free/busy, look people up, and read and send mail, without opening Outlook.

It is a Mac port of, and an expansion on, [Open Calendar Companion and Open People Companion](https://github.com/shanselman/opencalendarcompanion) for Windows by Scott Hanselman. The Windows apps are read-only; the Mac app adds responding, scheduling and mail. See [Relationship to the Windows apps](#relationship-to-the-windows-apps).

**This is an independent project. It is not a Microsoft product and is not affiliated with, endorsed by, or supported by Microsoft.** It is provided **as is, without warranty of any kind, express or implied**; see the [license](../LICENSE).

<img src="../docs/macos/day.png" alt="The main window: sidebar, a day of meetings, and the selected meeting's details">

All screenshots use fictional demo data. For the Mac app beside the Windows original, see the [project README](../README.md#windows-and-macos-side-by-side).

## Contents

- [Features](#features)
- [Install](#install)
- [Build and run](#build-and-run)
- [How it works](#how-it-works)
- [What is verified](#what-is-verified)
- [Caveats](#caveats)
- [Follow-on work](#follow-on-work)
- [Relationship to the Windows apps](#relationship-to-the-windows-apps)

## Features

### Menu bar

<img src="../docs/macos/menu-bar.png" alt="The menu bar panel: the meeting on now with a large Join button, then the rest of the day" width="380">


- A menu bar item showing your next meeting and how soon it starts (for example "Standup · 5 min"), or just a calendar icon.
- Click it for a panel with the current or next meeting, a large Join button, and the rest of the day. Step to other days with the arrows.
- From the panel: open the main window, start a new message or meeting, refresh, sign in, switch account, Settings and Quit.
- The app stays in the menu bar when its windows are closed.

### Calendar views

<img src="../docs/macos/week.png" alt="Week view: seven days as a timeline with the selected day's agenda alongside">

<img src="../docs/macos/month.png" alt="Month view: a grid of days with each day's first meetings">


- **Week** and **Month**: the whole week as a timeline, or the month as a grid, with the selected day's events alongside and a meeting's details opening beside the calendar.
- **Day**: a colour-coded 24-hour timeline using your Outlook category colours, with all-day events on top, overlapping meetings side by side, a now line, tentative meetings outlined, and Join buttons on online meetings. It opens scrolled to the current time.
- **Agenda**: the next 14 days grouped by day.
- **List**: every appointment in a sortable table (see [Appointments list](#appointments-list)).
- **Week strip** with dots on busy days, and a **month picker** in the sidebar where days with something scheduled are bold with a dot.
- **Search** across subject, location, organizer and preview text, from 30 days back to 90 days ahead.
- **Conflict flags**: a meeting that overlaps another is marked with a warning in lists and in its details, naming what it clashes with.
- The calendar refreshes every five minutes and on demand.

### Meeting details

The first screenshot on this page shows a meeting's details: Join, your response, the organizer and attendees with their answers, and notes.

- Title, date, time and length, location, category, show-as status, and whether it repeats or is cancelled.
- **Join** opens Teams and Zoom meetings straight in their Mac apps when installed, and other providers (Webex, Google Meet, GoTo, Chime, and any link Outlook marks as the online meeting) in the browser. **Copy Link** and **Open in Browser** sit beside it. Dial-in number and conference ID are shown when present.
- The organizer and every attendee, grouped into required, optional and rooms, with photos and each person's response. Click anyone to open their contact card.
- Notes, with web and mail addresses made clickable.
- **Open in Outlook**, **Email Organizer** and **Email Everyone**.

### Responding to invitations

- **Accept, Tentative or Decline** from the meeting details, from any meeting's right-click menu, from a row in the list, or for many invitations at once. Answers from a menu or a list row ask for confirmation first; that can be turned off in Settings.
- **Undo**: an answer from a menu or list row is held for six seconds with an Undo button (also `⌘Z`) before it is sent, because an answer can't be taken back once the organizer has it.
- Choose whether the organizer is notified, and add a message.
- For repeating meetings, answer just the one or the whole series.

### Scheduling

<img src="../docs/macos/new-meeting.png" alt="New Meeting: title, attendees, location and notes on the left; time controls and the free/busy grid on the right">


- **Free/busy grid** for everyone on a meeting: half-hour slots coloured free, tentative, busy, out of office, working elsewhere or no information. It covers 7 AM to 7 PM or the whole day, scrolls sideways, and steps day by day.
- **Suggested times** when everyone is free, and a summary of who can't make the chosen time.
- **New Meeting**: title, required and optional attendees from the people picker, location, an optional Teams link, formatted notes, and the free/busy grid for picking a time. Sending it creates the meeting and Outlook sends the invitations.
- **All-day and repeating meetings**: every day, every weekday, weekly, every two weeks or monthly, ending never, after a number of times, or on a date.
- **Rooms**: search your organization's rooms and tick the ones to book; a chosen room is invited and appears in the free/busy grid.
- **Working hours** from your Outlook settings set the hours the grid shows and the times it suggests.
- **Block Focus Time**: 30 minutes to 2 hours in the next free stretch of your working hours, from the toolbar's New menu.
- **Reschedule** a meeting you organize by clicking the grid or a suggested time.

  <img src="../docs/macos/reschedule.png" alt="Reschedule: the free/busy grid for everyone invited, with the meeting's current time marked" width="640">
- **Edit** a meeting you organize: title, attendees, location, time, and notes. Only what you changed is sent. Rooms stay on the meeting. Notes on an online meeting are shown but not editable, because they hold the join details.

  <img src="../docs/macos/edit.png" alt="Edit Meeting: the same form as New Meeting, filled in with the meeting as it is" width="760">
- **Cancel** a meeting you organize, with a message to everyone invited, for one meeting or the whole series. An event with nobody else on it is simply deleted.

  <img src="../docs/macos/cancel.png" alt="Cancel Meeting: this meeting or the whole series, and a message to the people invited" width="340">
- **Forward** an invitation to more people, with a note.
- **Running late**: a dialog where you choose how late, who to tell (the organizer or everyone) and how (email or a Teams message), and can reword the message. It shows who will receive it before anything is sent. **Save as My Wording** keeps your version for next time; it can also be set in Settings, with `{minutes}` standing for the delay.

  <img src="../docs/macos/running-late.png" alt="Running Late: how late, who to tell, email or Teams, and the message" width="340">
- **Propose a new time** for a meeting you were invited to: pick a time on the grid and send it to the organizer with a tentative answer or a decline, and an optional message.

  <img src="../docs/macos/propose.png" alt="Propose a New Time: the free/busy grid for a meeting you were invited to" width="640">
- The dialogs are resizable, close on Esc, and ask before discarding a new or edited meeting.

### Right-click a meeting

<img src="../docs/macos/meeting-menu.png" alt="The actions available on any meeting, from Join to Open in Outlook" width="230">


Anywhere a meeting appears (timeline, week, month, agenda, search, list, menu bar panel): Join, Copy Meeting Link, Show Details, Respond, Reschedule or Propose New Time, Edit, Cancel Meeting, Forward, Running Late, New Meeting with Participants, Email Participants, Email Organizer, Chat with Participants in Teams, Show Organizer, Copy Details, and Open in Outlook.

### Appointments list

<img src="../docs/macos/list.png" alt="The appointments list filtered to Not Responded, with one invitation selected and its details below">

<img src="../docs/macos/list-bulk.png" alt="Several invitations selected, ready to answer together">


- Columns: subject, when, response, respond buttons, length, organizer and location. Click a header to sort.
- Period: next 7, 30 or 90 days, or the past 30.
- Filters with counts: All, Not Responded, Accepted, Tentative, Declined, Organized by Me, Cancelled.
- Select several rows and answer them together, with a confirmation and a progress bar.
- The selected appointment's details open below the table.
- The sort order, filter, period and response options are remembered between launches.

### People

<img src="../docs/macos/people.png" alt="Top people with Teams presence dots, and a contact card with presence, free/busy and a shared calendar">


- **Top**: the people you work with most, as ranked by Outlook.
- **Recent**: people from your meetings over the last three weeks.
- **Favorites**: star anyone; kept on this Mac.
- **Search** your organization's directory and your contacts.
- **My Org** and every contact card: the reporting chain to the top, direct reports, and peers. Click anyone to keep exploring, with a Back trail.
- **Contact cards**: photo, title, department, email, phones, office, location and company, with copy buttons.
- **Teams presence**: a status dot on people's photos and their status on the contact card (Available, In a meeting, Do not disturb, Away...), refreshed about once a minute. It is shown for people the directory identifies, which covers search results, top people and the org chart, but not attendees known only by email address.
- **Availability**: whether they are free or busy now and until when, and a free/busy strip for today. If they share their calendar with you, what's on it today and tomorrow.
- **Chat** and **Call** open Teams; **Email** opens the in-app compose window; **Meet** opens New Meeting with that person.

### Mail

<img src="../docs/macos/inbox.png" alt="The inbox with a message open and a formatted reply box beneath it">

<img src="../docs/macos/compose.png" alt="A new message with the people picker suggesting someone written to before" width="620">


- **Inbox**: your newest 60 messages with unread, attachment, importance and invitation markers, and an unread count in the sidebar. Search looks across the whole mailbox.
- **Invitations**: just the meeting requests and updates in your inbox, with Accept, Tentative and Decline on each.

  <img src="../docs/macos/invitations.png" alt="The Invitations list with a meeting request open and Accept, Tentative and Decline above it" width="760">
- **Reading**: sender, recipients, attachments' names and the message itself. Scripts never run, and pictures hosted on the web are not fetched until you tick Load pictures, so opening a message doesn't tell its sender.
- **Reply** and **Reply All** from a box under the message, with the same formatting tools as a new message; the original is quoted beneath your reply. **Forward** with a note, mark unread, and delete (to Deleted Items).
- **Undo**: after deleting a message, the confirmation offers Undo for a few seconds and puts it back in the inbox.

  <img src="../docs/macos/undo.png" alt="The Undo banner after deleting a message" width="760">
- **Related mail** on a meeting's details: recent messages about the same subject, for preparing.
- **New Message** in the app, used by every Email button: To, Cc and Bcc with the people picker, subject, priority, read and delivery receipts, a save-to-Sent-Items option, and attachments up to about 2.8 MB in total.
- **Rich text**: bold, italic, underline, strikethrough, size, colour, bulleted and numbered lists, alignment, links and clear formatting. Text colour is only sent when you choose one, so mail written in dark mode doesn't arrive white.
- **Signature**, set in Settings.
- **Save Draft** to Outlook, and a prompt before closing an unsent message.
- **Remembered recipients**: people you write to are offered first next time. Save a set of To, Cc and Bcc recipients as a named list and reuse it, or reuse the last message's recipients.

### People picker

Used for mail recipients and meeting attendees. It is a dropdown under the field showing each person's name, title and department. People you've written to come first, then the directory, with names that start with what you typed ahead of looser matches. Arrow keys choose, Return or Tab adds, and a comma or semicolon ends a typed address.

### Widgets

- **Next Meeting** (small): the meeting that is on now or next today, with a live countdown.
- **Today** (medium and large): what's left of the day, with Join buttons.
- They update whenever the app refreshes the calendar, and by themselves as meetings start and end. Add them from the desktop or Notification Center's Edit Widgets.
- Widgets need the app to be signed with a developer team (see [Signing and distribution](#signing-and-distribution)); in a locally signed build they have nothing to show.

### Updates

- **Check for Updates…** in the app menu, the menu bar item's menu, and Settings.
- **Automatic checks** once a day. The first time, the app asks whether you want them; Settings has the switch, and another to download and install updates without asking.
- An update shows its version and release notes, downloads in the background, installs, and relaunches the app.
- Updates come from this project's GitHub releases. Each one is signed with the project's update key, and the app refuses anything that isn't, so a tampered download can't be installed.
- Development and demo builds don't update themselves.

### Automation

- **Global shortcuts** that work in any app: `⌃⌥C` opens Open Companion and `⌃⌥J` joins your current or next meeting.
- **Shortcuts and Siri**: Join Next Meeting, What's Next, and Block Focus Time.
- **Spotlight**: upcoming meetings are searchable, on this Mac only; choosing one opens it in the app.
- **Focus filter**: under System Settings > Focus, a Focus can silence meeting reminders.

### Notifications and settings

<img src="../docs/macos/settings.png" alt="Settings, organised into General, Meetings, Mail, Updates and Account tabs" width="420">

- **Settings** are in five tabs: General, Meetings, Mail, Updates and Account.
- A notification with a Join button before online meetings, from 0 to 15 minutes ahead (2 by default), with **Remind Me in 5 Minutes**.
- Optionally a second reminder when the meeting starts, and joining online meetings automatically at their start time.
- Open at login, open the window at launch, show or hide the menu bar item and the next meeting in it.
- Join in desktop apps or the browser.
- Remember recipients on or off, forget remembered people, signature.
- Sign in and switch account.

### Keyboard shortcuts

| Shortcut | Action |
|---|---|
| `⌘1` to `⌘9` | Day, Week, Month, Agenda, List, Inbox, Invitations, Top, Favorites |
| `⌘0`, `⌥⌘1` | Recent, My Org |
| `⌃⌥C`, `⌃⌥J` | From any app: open Open Companion, join the current or next meeting |
| `⌘N` | New message |
| `⇧⌘N` | New meeting |
| `⌘T` | Today |
| `⌘[` and `⌘]` | Previous and next day, week or month |
| `⌥⌘[` and `⌥⌘]` | Previous and next week |
| `⌘J` | Join the next meeting |
| `⌘R` | Refresh |
| `⌘↩` | Send a message, or send/save a meeting |

## Install

Download `OpenCompanion-<version>-macos.zip` from the [latest release](https://github.com/sirforce/opencalendarcompanion/releases/latest), unzip it, and move **OpenCompanion** to your Applications folder. It is signed with a Developer ID and notarized by Apple, so it opens without a Gatekeeper warning. It needs macOS 26 or later.

Or with [Homebrew](https://brew.sh):

```sh
brew install --cask sirforce/tap/open-companion
```

If Homebrew answers "Refusing to load ... from untrusted tap", run `brew trust sirforce/tap` once and try again; recent versions ask before using a third-party tap.

The first launch opens a **Sign in to Microsoft 365** window. After that the app keeps itself up to date (see [Updates](#updates)). `brew uninstall --zap --cask open-companion` removes the app and its data.

## Build and run

Requirements: macOS 26 or later, and Xcode 26 or later to build.

```sh
open macos/OpenCompanion.xcodeproj        # then Run
# or from the command line:
xcodebuild -project macos/OpenCompanion.xcodeproj -scheme OpenCompanion -derivedDataPath macos/build build
open macos/build/Build/Products/Release/OpenCompanion.app
xcodebuild -project macos/OpenCompanion.xcodeproj -scheme OpenCompanion -derivedDataPath macos/build test
```

The first launch opens a **Sign in to Microsoft 365** window. After that, sign-in is silent until the session expires.

The app is sandboxed, with outgoing network access and read access to files you pick as attachments. With no other setup the build is signed to run on your Mac only (ad hoc); such a build runs but has no widgets data and doesn't update itself.

### Signing and distribution

To sign with your own Apple Developer team, which the widgets need and which lets you share the app:

1. Copy `macos/Config/Signing.local.xcconfig.example` to `macos/Config/Signing.local.xcconfig` and put in your team ID. Git ignores that file, so your team stays out of the repository.
2. Have a **Developer ID Application** certificate for that team in your keychain.
3. Save notarization credentials once: `xcrun notarytool store-credentials <profile> --apple-id <you> --team-id <team>`.
4. Make an update-signing key once (see below).

Moving from a locally signed build to a team-signed one keeps your sign-in and settings. macOS protects a team-signed app's data folder from other tools, so `macos/scripts/snapshots.sh` builds a separate locally signed copy with demo data to capture a PNG of every screen into `macos/build/snapshots`.

### Releasing

A release is two steps, with a commit between them so the published release points at a commit that already contains everything the build changed.

1. **Prepare.** Set the new version (`MARKETING_VERSION`, in both the app and widget targets of the Xcode project) and write what changed in `macos/RELEASE_NOTES.md`.
2. **Build.** `macos/scripts/release.sh build <notary-profile> <version>` builds with your Developer ID, notarizes and staples the app, zips it into `macos/dist`, writes the signed update feed `appcast.xml` beside it, and puts the new version and checksum into the Homebrew cask's source, `macos/packaging/open-companion.rb`.
3. **Commit and push**, including the changed cask source.
4. **Publish.** `macos/scripts/release.sh publish` creates the GitHub release, tagged `macos-v<version>` at the current commit, with the zip and the feed attached, and pushes the cask to [sirforce/homebrew-tap](https://github.com/sirforce/homebrew-tap). It refuses to run with uncommitted or unpushed changes, or if the zip no longer matches the cask.

After step 4, installed copies find the update at their next check, and `brew` offers the new version. Tags starting with `v` belong to the Windows release workflow, which is why Mac releases use `macos-v`.

To install the build on your own Mac before publishing: `ditto -x -k macos/dist/OpenCompanion-<version>-macos.zip /Applications`.

How updating works:

- The app's feed address is `https://github.com/<owner>/<repo>/releases/latest/download/appcast.xml`, set in `macos/Config/App-Info.plist`. It always resolves to the newest release, so publishing a release is all it takes for installed copies to see it.
- Every release gets a build number from the date and time, which is what installed copies compare; a release must be newer than the one installed, not merely have a different version name.
- The feed carries a signature of the zip made with the **update-signing key**. The private half lives only in your keychain (account `opencompanion`); the public half is `SUPublicEDKey` in `App-Info.plist`. Make a key once with Sparkle's `generate_keys --account opencompanion`, found under `macos/build/SourcePackages/artifacts/sparkle/Sparkle/bin` after a build, and put the public key it prints into `App-Info.plist`.
- **Keep that key.** If it is lost, existing installs can't be updated and people have to download a new copy by hand. `generate_keys --account opencompanion -x <file>` exports it for safekeeping.
- A fork that publishes its own builds needs its own key, its own feed address in `App-Info.plist`, and its own team.

The updater is [Sparkle](https://sparkle-project.org), added as a Swift package. The release script also signs Sparkle's helper tools with your Developer ID, which notarization requires.

### Demo mode

`open OpenCompanion.app --args --demo` runs with fictional data and no sign-in. Demo runs keep what they save (favorites, remembered recipients, list settings) in a store of their own, separate from real use.

Debug builds also accept `--snapshot` (with `--demo`), which walks every screen and dialog and writes a PNG of each (this is how the screenshots here were made; `macos/scripts/snapshots.sh` runs it), and `--probe-freebusy`, which checks that free/busy can be read for the signed-in account and logs only whether it worked.

### Troubleshooting sign-in

```sh
log stream --info --predicate 'subsystem == "io.github.opencalendarcompanion.OpenCompanion"'
```

This shows sign-in progress and how many events loaded. Tokens, addresses and calendar contents are never logged.

## How it works

There is no app registration and no admin consent. Like the Windows apps, it uses the sign-in you would use for Outlook on the web.

1. A WebKit view loads one Outlook on the web page (People, because it talks to every service the app needs). If it can't sign in silently, the sign-in window appears.
2. A script in that page reports the access tokens Outlook attaches to its own requests. Tokens are kept **in memory only**: never written to disk, never logged. The web view's cookies (your session) live in the app's sandbox container.
3. There are three tokens, one per service, because a token only works for the service it was issued for: Outlook (calendar, mail, people search, photos, free/busy), Microsoft Graph (the org chart) and Teams presence. All three come from that single page load and one sign-in.

The code is SwiftUI with the Observation framework, Swift 6 concurrency, and AppKit where SwiftUI has no equivalent (the rich text editor, the sign-in window). The one dependency is Sparkle, for updates. Sources are under `macos/OpenCompanion`: `Auth` (sign-in), `Services` (Outlook and Graph calls), `Stores` (state), `Views`, and `Support`. `macos/OpenCompanionWidgets` holds the widgets, `macos/Shared` what they share with the app, `macos/Config` signing and Info.plist settings, `macos/packaging` the Homebrew cask, and `macos/scripts` the release and screenshot scripts. Unit tests are in `macos/OpenCompanionTests`.

## What is verified

The app was developed against one Microsoft 365 tenant. This is what has and has not been exercised there.

| Area | Status |
|---|---|
| Sign-in, silent re-sign-in, token capture (Outlook and Graph) | Verified live |
| Loading the calendar and category colours | Verified live |
| Free/busy (your own address) | Verified live. Microsoft Graph refuses this call with the web sign-in; Outlook's equivalent endpoint works, so it is tried first |
| Room list, working hours | Verified live |
| Inbox, invitations and reading a message | Verified live (read only) |
| Mail search, another calendar by address | The endpoints answer; results not inspected |
| People search, org chart, photos, meeting details | Used live through the app; not separately confirmed |
| Teams presence | Verified live (your own status). Microsoft Graph refuses it for this sign-in; the Teams presence service Outlook on the web itself uses works |
| Developer ID signing, notarization, stapling | Verified: Apple accepted the build and Gatekeeper reports it as notarized |
| Widgets | Built, registered with the system, and the app shares its schedule with them; not looked at on the desktop |
| Updates | Verified end to end: an installed 0.3.0 found 0.3.1 through Check for Updates, installed it and relaunched, first time |
| Homebrew | The cask is in `sirforce/homebrew-tap` and its checksum matches the published zip; an install through `brew` has not been run |
| Responding to invitations, single and bulk | Unit-tested request; not sent live |
| Sending mail, saving a draft, formatted reply, forward, delete and undo, mark unread | Unit-tested request; not sent live |
| Creating a meeting: Teams link, all-day, repeating, rooms, focus time | Unit-tested request; not sent live |
| Rescheduling, editing, cancelling, proposing a new time, forwarding an invitation | Unit-tested request; not sent live |
| "Running late" email and Teams message, Teams group-chat link | Not verified |
| Full room list across room lists | Built; the first page (100 rooms) was verified live |
| Global shortcuts, Shortcuts actions, Spotlight, Focus filter, auto-join, snooze | Built; not exercised by hand |
| CI job (`macos-26` runner) | Added; has not run |

The write actions were deliberately not tried on a real mailbox during development, because they send real mail and invitations. Try them first on a throwaway meeting.

## Caveats

- **Unofficial.** It depends on how Outlook on the web behaves today. If Microsoft changes that, the app may stop working until it is updated.
- **Beta endpoints.** Free/busy, creating a meeting with a Teams link, cancelling with a message and proposing a new time use the beta version of the Outlook REST API, which is the most likely part to change.
- **Your organization's policies still apply.** A policy that requires a managed or compliant device may not be satisfied by the app's embedded sign-in window.
- **It writes to your mailbox** when you respond to, create, change or cancel a meeting, or send mail. Everything else is read-only.
- **Repeating meetings**: rescheduling and editing change only the meeting you opened, not the series.
- **All-day events** can be viewed and cancelled but not moved or edited here.
- **Attachments** are limited to about 2.8 MB in total by Outlook's request size limit.

## Follow-on work

The first round of follow-on work is done; see [Features](#features). What remains:

### Would deepen what exists

- **Mail**: folders other than the inbox, conversation threading, opening and saving attachments, flags and categories, and paging past the newest 60.
- **Calendar**: editing or cancelling a whole series' details, moving all-day events, drag to move or resize in the day and week views, and time zones for meetings in another zone.
- **Shared calendars**: a full view of a colleague's calendar, and overlaying several.
- **Room finder**: filter rooms by building or capacity.
- **Meeting prep**: files attached to the meeting and shared documents, beyond related mail.
- **Presence** for meeting attendees, who are known only by email address until the directory is asked about each.
- **Widgets**: a week view, and choosing which calendar categories they show.

### Before sharing the app

- Try the write actions listed under [What is verified](#what-is-verified) on a real account and fix what doesn't hold.
- Get the CI job running: on a fork, GitHub needs workflows enabled once from the Actions tab.

## Relationship to the Windows apps

This began as a clone of [shanselman/opencalendarcompanion](https://github.com/shanselman/opencalendarcompanion). The Windows apps in `src/` are Scott Hanselman's work and are unchanged here. The Mac app in `macos/` is a new Swift implementation: no Windows code is compiled into it, but it follows the Windows apps' design closely.

Taken from the Windows apps:

- The sign-in approach: load Outlook on the web and reuse its tokens, kept in memory only.
- The Outlook and Graph requests for the calendar, categories, people search, recent people, org chart and photos.
- The join-link detection, the Outlook category colour table, and the day timeline's layout rules.
- The demo data and the overall look of the calendar and people views.

Added in the Mac app: the menu bar item and combined window, week and month views, meeting details, responding to invitations, the appointments list with bulk responses, free/busy, creating, rescheduling, editing, cancelling and forwarding meetings, proposing new times, reading and sending mail, the people picker, notifications, and Shortcuts, Spotlight and Focus support.

The Windows apps update themselves from GitHub releases with their own updater; the Mac app does the same job with Sparkle.

Both are under the [MIT license](../LICENSE), which provides the software as is, without warranty of any kind, express or implied, and carries Scott Hanselman's copyright for the original work and Brent Ferree's for the macOS port and additions.
