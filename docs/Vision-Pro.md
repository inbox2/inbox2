# Apple Vision Pro

inbox2 on Apple Vision Pro is the iOS app (`ui/ios/`), built for visionOS from the same
target. It adds what the iPhone does not have: a **command panel** for incoming mail, the
conversation list as the **main window**, a **preview window** for the selected thread, a
**window per thread**, and windows for the calendar and Lore. Decided on
2026-12-03: one target, `#if os(visionOS)` for what differs, one window per item.

## Windows

| Scene | id | What it is |
|---|---|---|
| `Window` | `main` | The conversation list and nothing else (600 pt wide). One only, so Inbox brings it forward; reopened, it goes back to the right of the panel. The folders, channels and Touch Strip float around it: see **Around the main window**. |
| `Window` | `preview` | The thread selected in the list, at the list's right. A tap on a row opens it, another tap changes its thread, and it closes when nothing is selected. Never there at launch. |
| `Window` | `panel` | The command panel. Plain style (each card is its own glass), placed to the left of the main window (Lore opens at its right), and only as tall as its cards (`.windowResizability(.contentSize)`), so the grab bar sits right under the last card; one only. Opens with the app. |
| `Window` | `lore` | Lore, the panel that sits beside the reader on an iPad, as a window of its own: you move and resize it apart from the inbox. The reader's toolbar button (or ⇧⌘L, or the palette) opens it at the right of the main window; one only. |
| `voice` | The Bridge's live voice orb (docs/iOS-App.md "Bridge live voice"): a plain window with the orb, the captions, Mute and End. Lore's mic opens it; closing it ends the session; never there at launch. |
| `Window` | `calendar` | The calendar. Its round button opens the month, the time zone and what is coming up at its left (`CalendarWindow`). |
| `WindowGroup(for: ThreadRef)` | `thread` | One thread, until you close it. A double tap on a row, the preview's window button, or a card opens it. Opening the same thread again brings its window forward. |
| `WindowGroup(for: UUID)` | `compose` | One message being written. New message, Reply and Forward all open it (`composer(item:)` in `Views/ComposeOpener.swift`, a sheet on iPhone and iPad). It stands at the list's right, or at the left of the open mail, so you read it while you answer. The value is the draft's id: opening a saved draft that is already open brings its window forward. Not brought back at launch; an unsent message is in Drafts. |

**Tap or double tap.** `SplitReader.tapped` waits 280 ms before it shows the preview, so a
double tap never flashes it open first.

**An open window is not opened again.** `openWindow` on a window that is up moves it in
front of the person, on top of the list, whatever its placement says. Code that opens a
window by itself goes through `VisionWindows.openIfClosed`; each one-only window reports
itself with `TracksWindow`. Only a button that asks for the window calls `openWindow`.

**Glass.** Dark themes have no ground of their own here: `ThemePalette.glass` derives white
ink, see-through cards and lighter accents, and `ground` is a light smoke on the window's
glass. Light themes keep their solid ground, because dark ink does not read on glass.

**No window tint.** `windowTint` is nil here. A plain button or menu stands on a platter
filled with the tint, so the accent hid accent-coloured icons, and a menu paints its own
icons with the tint: `.tint(.clear)` on a `Menu` removes them.

Code: `Sources/Vision/` (`VisionShell.swift`, `CommandQueue.swift`, `CommandPanel.swift`, `ThreadWindow.swift`)
and the `#if os(visionOS)` scenes in `Inbox2App.swift`.

## Around the main window

Nothing but the list is inside the window. Its ornaments sit around it and move with it
(`VisionShell.swift` and `ShellOrnaments.swift`, applied in `IPadShell.body`; the Incoming
button is in `OpensCommandPanel`):

| Where | What |
|---|---|
| Above, centre | The channels, one glass circle each. A tap switches the inbox (`ChromeModel.pendingChannel`); `InboxListView` publishes the list and the selection (`visionChannels`, `visionChannel`) and leaves its own channel row out. Mail section only. |
| Above, left corner | The folder button. It opens a glass panel at the window's left with the folders, and Lore, Calendar and Settings under them; a pick closes it (`VisionNavigator`). Incoming stands at that side and an ornament cannot go in front of another window, so Incoming fades while the panel is open. |
| Above, right corner | The Incoming button: brings the command panel back. |
| Below | The Touch Strip, as a capsule. The window's grab bar sits under it. |

## The command panel

The desktop notification popup ([Notifications.md](Notifications.md)), rethought for a
room. On the desktop, cards time out after 8 to 14 seconds because the popup floats over
your work. On Vision Pro you place the panel and look at it when you choose, so **cards
stay until they are handled**:

- New mail goes on top, one card per thread (a newer message replaces the card).
- Handled here: the card goes to the **Handled** list at the bottom, which has **Undo** (archive and delete
  bring the thread back, read makes it unread again). It keeps the last 12.
- Handled anywhere else (main window, thread window, another device): the card goes on
  the next data change (`CommandQueue.reconcile`, read or out of the inbox).
- **Tap** a card to see more of it. **Double-tap** opens the thread in its own window.
  Long-press gives the same actions plus "Remove from panel".

Each card is the desktop card (`NotificationCard`) on visionOS glass: channel logo, the
event as a solid accent tag, time, a ×; the subject, "Name • email" in mono, the snippet
or sign-in code; the theme's accent (`accentWarning`, the desktop rail colour) as a rail
along the bottom. The actions follow Apple's visionOS button rules: icon-only circles on
the thin material (the label shows on look), Delete in the theme's danger red, and only the sign-in
action as a labelled prominent capsule. Labelled bevels, a primary-plus-More row, a
toolbar strip and tap-to-reveal were tried in the simulator on 2026-12-03; the circles won.

Card actions are the desktop card's:

| Mail | Actions |
|---|---|
| Ordinary | Read · Archive · Delete · Reply (opens the thread window with the reply composer up, `MessageView.startReply`) |
| Sign-in code | Copy & delete · Archive · Delete. The code is shown large. |
| Sign-in link | Open & delete (deletes only once the link opened) · Archive · Delete |
| Meeting invite | An Accept / Decline strip above the actions. MX invites arrive parsed; a channel invite is read from its ICS attachment after the card shows. |

**Focus (zones).** While a notify-zone runs, the panel's top card is the desktop
zone-start card on glass (`Sources/Vision/PanelZoneCard.swift`): "You're in the zone" as a
solid tag in the category colour, the zone's name and note, the voxel focus art, a live
countdown with "left · start – end", a progress bar and the category rail, then quiet
**Done** and **Open calendar** links. It stays as "Zone ended" until Done (`ZoneStore.cardZone`,
the same rule as the iPhone's `ZoneBanner`, which the main window does not show on visionOS).
A zone starting reopens the panel if it was closed, and the zone notification is list-only.

**Meetings.** The desktop's meeting reminder (`useMeetingReminders`) as a panel card
(`Sources/Vision/MeetingReminders.swift`). Every 30 s while the app runs it reads both
calendars two hours ahead: the channel calendar from SQLite and the MX calendar from
`GET orgs/:id/events`. A card goes up at each lead time: the event's own popup reminders
(MX), else 10 minutes before and at the start. The card shows the call's logo, "Meeting in
9 minutes" as an amber tag (red once it starts), the title, a live countdown with "to start ·
time · provider", place · organizer · who is coming, and **Join** (only when there is a
link) · **Snooze 5m** · **Ignore**. A tap opens the calendar. It goes by itself 5 minutes into
the meeting; declined channel meetings get no card. The rules are the desktop's
`meetingAlerts.js`, ported to `Models/MeetingReminderPlan.swift` and tested in
`MeetingReminderPlanTests`; what fired is kept in `inbox2_meeting_alerts_fired` so a relaunch
does not replay it. A new card reopens the panel. The iPhone's opt-in meeting alarm still
rings as before, at its own lead time and with its own sound.

Actions go through `NotificationManager.perform`, the same durable queue as the iPhone's
notification buttons, so an action taken offline still lands.

The system banners are turned off on visionOS while the app runs (`willPresent` returns
list-only for `MAIL`/`OTP_*` and the zone thread): the panel already shows
them.

## Where incoming mail comes from

- **Channel mail** (Gmail, Microsoft, IMAP): the engine's `new-message` event, as on the
  iPhone. On visionOS `EngineModel` sends it to `CommandQueue.ingest` instead of
  posting a notification.
- **MX mail**: the desktop gets MX alerts from Rails over ActionCable; the iOS app has no
  cable client. Instead the engine raises `new-message` from the MX mirror
  (`SyncEngine.mx_alerts`, turned on by the FFI `set_mx_alerts(true)`, which only visionOS
  calls). In each delta pull, a message the mirror has not held before rings when it is
  inbound, not a draft, its thread is not archived, trash or spam, and it is less than
  15 minutes old (`mx_alert_from` in `core/src/sync/store/mx.rs`, tested there). Sealed
  mail rings after the device opens it, with no sign-in detection.
  - Folder bells: sync stamps each thread with `rings` for this member (`AddressFolders#ringing_ids`,
    the rule a phone push uses), and a thread in a folder they do not watch raises no card.
    A bell change re-stamps the threads it covers (docs/MX-Sync.md, "Address folders and bells"); a server without the flag rings as before.

## What does not come along

| Feature | Why |
|---|---|
| Kokoro TTS, on-device LLM (sherpa-onnx, MediaPipe) | No visionOS slices. Bridge falls back to the system voice and OpenAI lanes. |
| Live Activities, widgets, share extension | No ActivityKit on visionOS. `Sources/Vision/NoLiveActivities.swift` keeps the callers unchanged. |
| CarPlay | Not on visionOS. |
| Haptics | No haptic engine; `NoHaptics.swift` makes the calls no-ops. |
| Camera attach | No camera picker; Files and Photos remain. |
| Calendar long-press-drag range select | No long-press on look-and-pinch. Tap a slot instead. |

## Build

- Rust core: `ui/desktop/core/build-ios-xcframework.sh` builds the `xros` and
  `xros-simulator` slices too. visionOS is a tier-3 Rust target, so it uses nightly with
  `-Zbuild-std` (the script installs nightly and `rust-src`). Set `INBOX2_NO_VISIONOS=1` to skip it.
- `project.yml`: the `Inbox2` target lists `xros xrsimulator` and device family `7`. The
  iOS-only dependencies have `destinationFilters: [iOS]`. visionOS uses its own bridging header
  (`Vendor/swift/Vision-Bridging-Header.h`, only the exception catcher). A post-build
  script sets `UIApplicationSupportsMultipleScenes` to true in the built plist for xros only.
  The iPhone/iPad keep one scene.
- Simulator: `xcodebuild -scheme Inbox2 -sdk xrsimulator -destination 'generic/platform=visionOS Simulator' -derivedDataPath build-xr`,
  then `simctl install` and launch. `-inbox2.panelDemo YES` (Debug) fills the panel with invented cards.
- TestFlight: `bin/ios-release --platform visionOS --upload`. CI (`.github/workflows/ios.yml`) runs it after
  the iOS upload on every push that changes `ui/ios` or the core.
  - One-time: the app record in App Store Connect needs the visionOS platform added
    (App → Add Platform → visionOS) before the first upload is accepted.
