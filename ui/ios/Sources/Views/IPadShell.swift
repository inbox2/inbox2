import SwiftUI

/// The thread open in the iPad reader column, plus the list's handlers for what a
/// destructive action there does (file the row, advance to its neighbour).
@MainActor final class SplitReader: ObservableObject {
    @Published var convo: Conversation?
    /// The inbox's selected channel chip label ("Unified", an email, a domain).
    @Published var channelLabel = "Unified"
    /// The chip itself, so a list that remounts (portrait sidebar pages) keeps it.
    var channel = "unified"
    var folder: MailFolder = .inbox
    /// Published so the reader picks up a remounted list's handlers; nil while no list
    /// is mounted (iPad portrait, sidebar on the folder page).
    @Published var onAdvance: ((Conversation, ConversationAction) -> Void)?
    @Published var onSnooze: ((Conversation, Date) -> Void)?
    /// Which list instance bound the handlers, so a list leaving after its successor
    /// mounted (rotation) doesn't clear the new list's handlers.
    var owner: UUID?
    #if os(visionOS)
    /// Counts the threads the list asked to see: the preview window opens if it is closed.
    @Published var previews = 0
    /// A double-tapped thread, on its way to a window of its own.
    @Published var popOut: ThreadRef?
    var pendingTap: (id: String, task: Task<Void, Never>)?
    #endif
}

/// iPad (regular width) layout, modelled on desktop: a sidebar of sections and
/// folders, the unified inbox list, the reader, and Lore as a toggleable side panel.
/// `selection` is RootTabs' tab index (0 Inbox, 1 Lore, 2 Calendar, 3 Settings), so
/// the shell's routing (notification taps, calendar jumps) works unchanged.
struct IPadShell: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var chrome: ChromeModel
    @Binding var selection: Int
    @Binding var selectedFolder: MailFolder
    @Binding var activeProvider: String?
    var onCompose: () -> Void
    #if os(visionOS)
    @ObservedObject private var split = SplitReader.shared
    #else
    @StateObject private var split = SplitReader()
    #endif
    @ObservedObject private var addressFolders = AddressFolderStore.shared
    // A tapped new-mail notification needs the list mounted (portrait: pushed).
    @ObservedObject private var notifications = NotificationManager.shared
    /// Landscape: the folder column hidden (list + reader only). Remembered.
    @AppStorage("ipad.foldersHidden") private var foldersHidden = false
    /// Sidebar drill-down: empty = sections, then the inbox's folders, then (portrait
    /// only) the message list — one navigation stack, like Mail on an upright iPad.
    @State private var sidebarPath: [String] = []
    private static let listPage = "list"
    @State private var showSettings = false
    /// Portrait Inbox stacks the message list on top of the sidebar.
    private var inboxPath: [String] { wide ? [] : [Self.listPage] }
    private func landingPath(_ tab: Int) -> [String] { tab == 0 ? inboxPath : [] }
    /// Sidebar row / ⌘1–4: switch section (Settings is a sheet, not a section).
    private func go(_ tab: Int) {
        #if os(visionOS)
        // Lore and Calendar have windows of their own.
        if tab == 1 || tab == 2 { openWindow(id: tab == 1 ? "lore" : "calendar"); return }
        #endif
        if tab == 3 { showSettings = true }
        else if selection == tab { sidebarPath = landingPath(tab) }
        else { selection = tab }
    }
    /// The persisted Lore-panel choice applies only where four panes fit (≥1300pt —
    /// 12.9"/13" landscape); narrower layouts start with it closed so the reader keeps room.
    @AppStorage("ipad.lorePanel") private var loreRoomy = true
    @State private var loreTight = false
    /// ≥1100pt: list gets its own column. ≥1300pt: room for Lore beside the reader too.
    @State private var wide = true
    @State private var roomy = true

    private var showLore: Bool { roomy ? loreRoomy : loreTight }
    #if os(visionOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var scenePhase
    #endif
    /// Apple Vision Pro: Lore is a window of its own; asking for it brings it forward.
    private func toggleLore() {
        #if os(visionOS)
        openWindow(id: "lore")
        #else
        withAnimation { loreBinding.wrappedValue.toggle() }
        #endif
    }
    private var loreBinding: Binding<Bool> {
        Binding(get: { showLore }, set: { if roomy { loreRoomy = $0 } else { loreTight = $0 } })
    }

    #if os(visionOS)
    /// All this view draws here is the folder panel, on glass: light ink in every theme.
    private var p: ThemePalette { theme.palette.isDark ? theme.palette : ThemePalette.dark.glass }
    #else
    private var p: ThemePalette { theme.palette }
    #endif

    /// A folder was picked: show its list (iPad portrait), or put the panel away (Vision Pro).
    private func picked() {
        #if os(visionOS)
        withAnimation(.spring(duration: 0.35)) { chrome.visionFoldersOpen = false }
        #else
        if !wide { sidebarPath = inboxPath }
        #endif
    }

    private let sections = [
        (icon: "envelope", label: "Mail"),
        (icon: "checklist", label: "Lore"),
        (icon: "calendar", label: "Calendar"),
        (icon: "gearshape", label: "Settings"),
    ]

    /// Apple Vision Pro: the Touch Strip and the channels float around the window
    /// (VisionShellOrnaments) and Lore has its own window, so it never has to fit inside.
    #if os(visionOS)
    private static let outside = true
    #else
    private static let outside = false
    #endif

    var body: some View {
        #if os(visionOS)
        let framed = shell
            .modifier(VisionShellOrnaments(mail: true))
            .modifier(VisionNavigator(open: $chrome.visionFoldersOpen) { navigator })
            .onChange(of: split.previews) { _, _ in VisionWindows.openIfClosed("preview", openWindow) }
            .onChange(of: split.popOut) { _, ref in
                guard let ref else { return }
                split.popOut = nil
                openWindow(id: "thread", value: ref)
            }
            // Closed with the folders open: Incoming must not stay faded.
            .onDisappear { chrome.visionFoldersOpen = false }
            .onChange(of: scenePhase) { _, now in if now == .background { chrome.visionFoldersOpen = false } }
            // This window is the mail list, always. A jump to another section from elsewhere
            // (an invite banner, a notification) opens that section's window.
            .onChange(of: selection, initial: true) { _, tab in
                guard tab != 0 else { return }
                selection = 0
                if tab == 2 { VisionWindows.openIfClosed("calendar", openWindow) } else { go(tab) }
            }
        #else
        let framed = shell
            // The Touch Strip (TouchStrip/): clocks, weather, markets, news, IP.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TouchStripView()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { chrome.stripHeight = $0 }
            }
        #endif
        return framed
            .sheet(isPresented: $showSettings) { SettingsView(onClose: { showSettings = false }) }
            .overlay {
                if chrome.showPalette {
                    CommandPaletteView(commands: paletteCommands, onClose: { chrome.showPalette = false },
                                       searchMail: { chrome.pendingSearch = $0 },
                                       openConversation: { c in
                                           go(0)
                                           notifications.pendingConversationKey = c.id
                                       })
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: chrome.showPalette)
            // Landscape shows the list as its own column; portrait stacks it in the sidebar.
            // The path moves in the same update as the width, so a rotation never draws
            // the other layout's page first.
            .onGeometryChange(for: Bool.self) { $0.size.width >= 1100 } action: { w in
                wide = w
                if selection == 0 { sidebarPath = inboxPath }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 1300 } action: { roomy = Self.outside || $0 }
            // A jump from elsewhere (notification, zone card → Calendar) must leave the
            // folder page, or the sidebar shows Inbox folders over another section.
            // Shortcuts live here, not on sidebar rows: the root page isn't mounted
            // while the folder page is pushed.
            .background {
                Group {
                    Button("", action: onCompose).keyboardShortcut("n", modifiers: .command)
                    Button("") { chrome.showPalette.toggle() }.keyboardShortcut("k", modifiers: .command)
                    // Mail only: the panel exists nowhere else.
                    if selection == 0 {
                        Button("", action: toggleLore)
                            .keyboardShortcut("l", modifiers: [.command, .shift])
                    }
                    ForEach(sections.indices, id: \.self) { i in
                        Button("") { go(i) }
                            .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                    }
                }
                .hidden()
            }
            // A section switch swaps split views, which rebuilds the sidebar stack:
            // land on its root, then push the section's page once that is up, so the
            // push animates (tap, ⌘-key, or a jump from elsewhere alike).
            .onChange(of: selection) { _, tab in
                sidebarPath = []
                let land = landingPath(tab)
                if !land.isEmpty { DispatchQueue.main.async { sidebarPath = land } }
            }
            .onChange(of: notifications.pendingConversationKey) { _, key in
                if key != nil { sidebarPath = inboxPath }
            }
            // "Search mail" from the reader: the list owns search, so bring it back.
            .onChange(of: chrome.pendingSearch) { _, value in
                // Like the phone, which pops the thread to show the results.
                if value != nil { selection = 0; sidebarPath = inboxPath; split.convo = nil }
            }
    }

    #if os(visionOS)
    /// The window holds the conversation list and nothing else: the folders open from a
    /// button above it (VisionNavigator), the thread in the preview window at its right.
    private var shell: some View {
        inboxList(onBack: nil)
            .onChange(of: selectedFolder) { _, _ in split.convo = nil }
            .onChange(of: addressFolders.selected) { _, _ in split.convo = nil }
    }

    /// The folder panel: the folders, and under them the sections with their own windows.
    private var navigator: some View {
        VStack(spacing: 0) {
            panel.padding(.top, Space.s3)
            HStack(spacing: Space.s4) {
                ForEach(1..<sections.count, id: \.self) { i in
                    Button { go(i); picked() } label: { Image(systemName: sections[i].icon) }
                        .buttonBorderShape(.circle)
                        .help(sections[i].label)
                        .accessibilityLabel(sections[i].label)
                }
            }
            .padding(.vertical, Space.s4)
        }
        .environment(\.theme, Theme(palette: p))
    }
    #else
    @ViewBuilder private var shell: some View {
        // One split view per section, whatever the width: iPadOS re-lays the window out
        // in another orientation for its App Switcher snapshot, and swapping or nesting
        // split views during that pass aborted inside UIKit (TestFlight crash,
        // 2026-11-08). Width only rearranges what is inside the sidebar column.
        if selection == 0 {
            NavigationSplitView(columnVisibility: .constant(.all)) {
                sidebar
            } detail: {
                readerWithLore
            }
            .navigationSplitViewStyle(.balanced)
            // A folder or account switch leaves the open thread behind.
            .onChange(of: selectedFolder) { _, _ in split.convo = nil }
            .onChange(of: addressFolders.selected) { _, _ in split.convo = nil }
        } else {
            NavigationSplitView(columnVisibility: .constant(.all)) {
                sidebar
            } detail: {
                switch selection {
                case 1: LoreView()
                case 2: CalendarView()
                default: SettingsView()
                }
            }
            .navigationSplitViewStyle(.balanced)
        }
    }

    #endif

    private func inboxList(onBack: (() -> Void)?, onShowFolders: (() -> Void)? = nil,
                           underStatusBar: Bool = false) -> some View {
        InboxListView(selectedFolder: $selectedFolder, showFolders: .constant(false),
                      activeProvider: $activeProvider, split: split,
                      splitSelectedId: split.convo?.id, onBack: onBack, onShowFolders: onShowFolders,
                      underStatusBar: underStatusBar)
    }

    /// Lore is a plain view beside the reader, not an `.inspector`: see `shell`.
    private var readerWithLore: some View {
        HStack(spacing: 0) {
            reader.frame(maxWidth: .infinity)
            if showLore && !Self.outside {
                edgeLine.frame(width: 1).ignoresSafeArea()
                LoreView(onCollapse: { withAnimation { loreBinding.wrappedValue = false } })
                    .frame(width: 340).transition(.move(edge: .trailing))
            }
        }
    }

    @ViewBuilder private var reader: some View {
        if let convo = split.convo {
            // The detail column is already a navigation context (title bar + toolbar).
            // With no list mounted (portrait, folder page) the handlers are nil and the
            // reader files the thread itself, then clears the column.
            MessageView(convo: convo, folder: split.folder, onAdvance: split.onAdvance,
                        onSnooze: split.onSnooze, embedded: true,
                        onClose: { split.convo = nil })
                .toolbar { loreToggle }
                .id(convo.id)
        } else {
            EmptyState(systemImage: "envelope.open", title: "No thread selected",
                       message: "Pick a conversation to read it here.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgBase.ignoresSafeArea())
                // In the detail column's (empty) bar, where it sits when a thread is open.
                .toolbar { loreToggle }
        }
    }

    /// On the folder pane (landscape): hide the folders, leaving list + reader. The
    /// list header then shows the button that brings them back.
    @ViewBuilder private var hideFoldersButton: some View {
        if wide && selection == 0 {
            Button { withAnimation { foldersHidden = true } } label: {
                Image(systemName: "sidebar.left")
                    .font(AppFont.glyph(17, .regular))
                    .foregroundStyle(p.textSecondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("s", modifiers: [.command, .control])
            .accessibilityLabel("Hide folders")
        }
    }

    /// Opens Lore; once open, the panel's own corner button closes it.
    @ToolbarContentBuilder private var loreToggle: some ToolbarContent {
        if Self.outside || !showLore {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: toggleLore) {
                    Image(systemName: "sidebar.right").foregroundStyle(p.textSecondary)
                }
                .accessibilityLabel("Show Lore")
            }
        }
    }

    /// Icon rail + panel (Outlook/Teams-style): a thin rail of section icons — Mail,
    /// Lore, Calendar, and Settings (a sheet) at its foot — beside the active section's
    /// panel: Mail's folders, or Calendar's new event / mini month / coming up. Lore
    /// has no panel, so the column shrinks to the rail. In portrait a folder pick
    /// slides the message list over the panel — a plain swap, not a NavigationStack
    /// push: a stack in a split column pushes over the whole column, rail included.
    private var sidebar: some View {
        HStack(spacing: 0) {
            rail
            if selection == 0 && wide {
                if !foldersHidden { panel.frame(width: Self.folderWidth) }
                inboxList(onBack: nil, onShowFolders: foldersHidden ? { withAnimation { foldersHidden = false } } : nil,
                          underStatusBar: !foldersHidden)
            } else if selection != 1 {
                ZStack {
                    if sidebarPath.last == Self.listPage {
                        inboxList(onBack: { sidebarPath.removeAll() })
                            .transition(.move(edge: .trailing))
                    } else {
                        panel.transition(.move(edge: .leading))
                    }
                }
                .clipped()
                .animation(.easeInOut(duration: 0.25), value: sidebarPath)
            }
        }
        .toolbar(removing: .sidebarToggle)
        // In the Inbox this column also carries the message list, so it gets list width.
        .navigationSplitViewColumnWidth(min: columnWidth.min, ideal: columnWidth.ideal, max: columnWidth.max)
    }

    private static let railWidth: CGFloat = 56
    private static let folderWidth: CGFloat = 240
    private var columnWidth: (min: CGFloat, ideal: CGFloat, max: CGFloat) {
        let r = Self.railWidth
        if selection == 1 { return (r, r, r) }
        if selection == 0 {
            let f = wide && !foldersHidden ? Self.folderWidth : 0
            return (r + f + 320, r + f + 380, r + f + 460)
        }
        return (r + 200, r + 240, r + 280)
    }

    private var rail: some View {
        VStack(spacing: Space.s1) {
            ForEach(0..<3, id: \.self) { i in railButton(i) }
            Spacer()
            Button { chrome.showPalette = true } label: {
                Image(systemName: "command")
                    .font(AppFont.glyph(18, .regular)).foregroundStyle(p.textSecondary)
                    .frame(width: Self.railWidth, height: 46).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Commands")
            railButton(3)
        }
        .padding(.top, Space.s2).padding(.bottom, Space.s3)
        .frame(width: Self.railWidth)
        .frame(maxHeight: .infinity)
        .background {
            if p.isDark {
                LinearGradient(colors: [p.bgPanel, p.bgBase], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            } else {
                p.bgSurface.ignoresSafeArea() // one quiet tone: the change of colour is the edge
            }
        }
        .overlay(alignment: .trailing) {
            if p.isDark {
                HStack(spacing: 0) { Color.bevel(0.03).frame(width: 1); edgeLine.frame(width: 1) }
                    .ignoresSafeArea()
            }
        }
    }

    /// A rail icon. The active section is a pill in its own bright tab colour where
    /// the theme has rainbow tabs (Groovebox: Mail coral, Lore amber, Calendar
    /// violet — the phone tab bar's colours), else the dark selection pill.
    private func railButton(_ i: Int) -> some View {
        let active = i == selection && i != 3
        // The phone bar's slots: Inbox 0, Lore 1, (Compose 2), Calendar 3, Settings 4.
        let tint = p.navTabColors.flatMap { c in c.isEmpty ? nil : c[[0, 1, 3, 4][i] % c.count] }
        return Button { withAnimation(.easeOut(duration: 0.2)) { go(i) } } label: {
            Image(systemName: sections[i].icon)
                .font(AppFont.glyph(19, active ? .semibold : .regular))
                .foregroundStyle(active ? (tint != nil ? p.solidChipInk ?? .black : p.textPrimary) : p.textSecondary)
                .frame(width: 42, height: 42)
                .background {
                    if active, let tint {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint)
                    } else if active {
                        selectionPill(radius: 12)
                    }
                }
                .frame(width: Self.railWidth, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(sections[i].label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// Everything the command palette lists (CommandPaletteView). Built when it opens.
    private var paletteCommands: [PaletteCommand] {
        var out: [PaletteCommand] = []
        for i in sections.indices {
            out.append(PaletteCommand(id: "go:\(i)", group: .go, title: sections[i].label, icon: sections[i].icon,
                                      shortcut: "⌘\(i + 1)") { go(i) })
        }
        for f in MailFolder.mailboxes + MailFolder.triage {
            out.append(PaletteCommand(id: "folder:\(f.rawValue)", group: .go, title: f.title, icon: f.icon,
                                      keywords: "folder mail") {
                go(0)
                selectedFolder = f
                addressFolders.selected = nil
            })
        }
        for c in chrome.channelChoices {
            out.append(PaletteCommand(id: "account:\(c.id)", group: .accounts, title: c.label,
                                      icon: c.id == "unified" ? "tray.2" : "person.crop.circle", keywords: "account inbox") {
                go(0)
                chrome.pendingChannel = c.id
            })
        }
        out.append(PaletteCommand(id: "compose", group: .actions, title: "New message", icon: "square.and.pencil",
                                  keywords: "compose write email", shortcut: "⌘N", run: onCompose))
        out.append(PaletteCommand(id: "event", group: .actions, title: "New event", icon: "calendar.badge.plus",
                                  keywords: "meeting calendar") {
            go(2)
            chrome.pendingCalendarCreate = true
        })
        out.append(PaletteCommand(id: "lore", group: .actions, title: showLore && !Self.outside ? "Hide the Lore panel" : "Show the Lore panel",
                                  icon: "sidebar.right", keywords: "lore panel", shortcut: "⇧⌘L") {
            go(0)
            toggleLore()
        })
        #if os(visionOS)
        out.append(PaletteCommand(id: "folders", group: .actions, title: chrome.visionFoldersOpen ? "Hide folders" : "Show folders",
                                  icon: "sidebar.left", keywords: "sidebar") {
            withAnimation(.spring(duration: 0.35)) { chrome.visionFoldersOpen.toggle() }
        })
        #else
        if wide {
            out.append(PaletteCommand(id: "folders", group: .actions, title: foldersHidden ? "Show folders" : "Hide folders",
                                      icon: "sidebar.left", keywords: "sidebar") {
                go(0)
                withAnimation { foldersHidden.toggle() }
            })
        }
        #endif
        out.append(PaletteCommand(id: "strip", group: .actions,
                                  title: TouchStripModel.shared.mode == .hidden ? "Show the touch strip" : "Hide the touch strip",
                                  icon: "rectangle.bottomthird.inset.filled", keywords: "clocks weather stocks news bar") {
            withAnimation { TouchStripModel.shared.toggle() }
        })
        out.append(PaletteCommand(id: "timezone", group: .actions, title: "Change the calendar time zone", icon: "globe",
                                  keywords: "time zone travel city") {
            go(2)
            // Held in CalendarZone: the sidebar picker presents it as soon as it mounts.
            CalendarZone.shared.pickerOpen = true
        })
        return out
    }

    /// The selected-item surface: the same colour as the open thread in the list.
    private func selectionPill(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(p.selectedRowFill ?? p.accentViolet.opacity(0.12))
            .overlay {
                if let outline = p.selectionOutline {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(outline, lineWidth: 1.5)
                }
            }
    }

    /// Light themes get the list's soft line; the dark groove belongs to dark themes.
    private var edgeLine: Color { p.isDark ? .scrim(0.45) : p.borderSubtle }

    @ViewBuilder private var panel: some View {
        if selection == 2 {
            sidebarPage("Calendar") {
                sidebarAction("New event", icon: "calendar.badge.plus") { chrome.calendarCreateTick += 1; picked() }
                    .disabled(!chrome.calendarCanCreate)
                    .opacity(chrome.calendarCanCreate ? 1 : 0.4)
                navGroup("Month", icon: "calendar") { SidebarMiniMonth() }
                navGroup("Time zone", icon: "globe") { CalendarTimeZonePicker() }
                navGroup("Coming up", icon: "clock") { SidebarComingUp() }
            }
        } else {
            sidebarPage("Mail") {
                if let meta = activeProvider.flatMap({ MailFolder.meta(for: $0) }) {
                    navGroup(split.channelLabel, icon: "tray.fill") { ForEach(meta) { folderItem($0) } }
                } else {
                    navGroup(split.channelLabel, icon: "tray.fill") {
                        ForEach(MailFolder.mailboxes) { folder in
                            // An MX domain chip: its Inbox row becomes the address-folder tree.
                            if folder == .inbox && !addressFolders.folders.isEmpty {
                                AddressFolderTree(selection: $selectedFolder, dense: true) { picked() }
                            } else if folder == .inbox && !unifiedDomains.isEmpty {
                                unifiedInboxTree
                            } else {
                                folderItem(folder)
                            }
                        }
                    }
                    navGroup("Triage", icon: "square.grid.2x2.fill") { ForEach(MailFolder.triage) { folderItem($0) } }
                }
            }
        }
    }

    // ── Unified Inbox tree: Inbox ▸ domain ▸ address ▸ +tag ──
    // Only folders whose mail is NOT already in the unified Inbox (Show in Inbox off):
    // your own address is in Inbox, so it isn't listed. Names drop the domain (its row
    // names it once); a plus address sits under its parent when that is listed, else
    // shows in full. A domain with nothing to list is left out. A tap opens that
    // domain's chip with the folder selected.

    @AppStorage("ipad.unifiedInboxOpen") private var inboxTreeOpen = true
    /// Open domain rows, as a comma list of `dom_…` ids.
    @AppStorage("ipad.unifiedDomainsOpen") private var openDomainIds = ""

    private var unifiedDomains: [(id: String, name: String, folders: [AddressFolder])] {
        guard split.channel == "unified", let org = CloudSession.shared.currentOrg else { return [] }
        return (org.domains ?? []).compactMap { d in
            let f = (addressFolders.trees[d.id] ?? []).filter { ($0.kind == .own || $0.kind == .shared || $0.kind == .tag) && !$0.inInbox }
            return f.isEmpty ? nil : (id: d.id, name: d.name, folders: f)
        }
    }

    private func domainOpen(_ id: String) -> Binding<Bool> {
        Binding(get: { openDomainIds.split(separator: ",").contains(Substring(id)) },
                set: { on in
                    var ids = openDomainIds.split(separator: ",").map(String.init).filter { $0 != id }
                    if on { ids.append(id) }
                    openDomainIds = ids.joined(separator: ",")
                })
    }

    @ViewBuilder private var unifiedInboxTree: some View {
        treeRow(MailFolder.inbox.title, icon: MailFolder.inbox.icon, depth: 0,
                active: selectedFolder == .inbox, unread: 0, open: $inboxTreeOpen) {
            selectedFolder = .inbox
            addressFolders.selected = nil
            picked()
        }
        if inboxTreeOpen {
            ForEach(unifiedDomains, id: \.id) { d in
                let open = domainOpen(d.id)
                treeRow(d.name, icon: "at", depth: 1, active: false, unread: 0, open: open) { open.wrappedValue.toggle() }
                if open.wrappedValue {
                    let listed = Set(d.folders.map(\.key))
                    // Tops: addresses, and plus addresses whose parent isn't listed.
                    ForEach(d.folders.filter { $0.kind != .tag || !listed.contains($0.parent ?? "") }) { f in
                        folderLeaf(f, domain: d.id, depth: 2, full: f.kind == .tag)
                        if f.kind != .tag {
                            ForEach(d.folders.filter { $0.kind == .tag && $0.parent == f.key }) { folderLeaf($0, domain: d.id, depth: 3) }
                        }
                    }
                }
            }
        }
    }

    private func folderLeaf(_ f: AddressFolder, domain: String, depth: Int, full: Bool = false) -> some View {
        // "info", and a tag as "+receipts" under its parent (in full when on its own).
        let label = f.kind == .tag && !full ? "+" + (f.key.split(separator: "+", maxSplits: 1).last.map(String.init) ?? f.key) : f.key
        return treeRow(label, icon: f.kind == .tag ? "tag" : f.kind == .own ? "person" : "tray", depth: depth,
                       active: false, unread: f.unread, open: nil) {
            // Opened when that domain's chip is on screen (AddressFolderStore.show).
            addressFolders.pendingSelect = (domain: domain, key: f.key)
            chrome.pendingChannel = domain
            chrome.focusChannel = domain
            selectedFolder = .inbox
            picked()
        }
    }

    /// A sidebar row with indent and an optional disclosure chevron (its own tap target).
    private func treeRow(_ title: String, icon: String, depth: Int, active: Bool, unread: Int,
                         open: Binding<Bool>?, action: @escaping () -> Void) -> some View {
        let ink = active ? p.keycapLabel(.selected, or: p.textPrimary) : Self.outside ? p.textPrimary : p.textSecondary
        return HStack(spacing: 0) {
            Group {
                if let open {
                    Button { withAnimation(.easeOut(duration: 0.15)) { open.wrappedValue.toggle() } } label: {
                        Image(systemName: "chevron.right")
                            .font(AppFont.glyph(10, .semibold)).foregroundStyle(p.textMuted)
                            .rotationEffect(.degrees(open.wrappedValue ? 90 : 0))
                            .frame(width: 22, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(open.wrappedValue ? "Collapse \(title)" : "Expand \(title)")
                } else {
                    Color.clear.frame(width: 22, height: 1)
                }
            }
            Button(action: action) {
                HStack(spacing: Space.s2) {
                    Image(systemName: icon).font(AppFont.glyph(depth == 0 ? 15 : 13, .semibold))
                        .foregroundStyle(ink).opacity(active || Self.outside ? 1 : 0.45).frame(width: 18)
                    Text(title).font(AppFont.sm(active ? .bold : .medium)).foregroundStyle(ink).lineLimit(1)
                    Spacer(minLength: 0)
                    if unread > 0 {
                        Text("\(unread)").font(AppFont.xs3(.semibold)).monospacedDigit().foregroundStyle(p.textTertiary)
                    }
                }
                .padding(.vertical, Space.s2 + 1).padding(.trailing, Space.s3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
        }
        .padding(.leading, CGFloat(depth) * 14)
        .background {
            if active, let key = p.selectKeycap { Color.clear.keycap(key, radius: 10) }
            else if active { selectionPill(radius: 10) }
        }
        .padding(.horizontal, Space.s2).padding(.vertical, 1)
    }

    private func sidebarAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(AppFont.sm(.semibold))
                .foregroundStyle(p.accentViolet)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.s4).padding(.vertical, Space.s3)
        }
        .buttonStyle(.plain)
    }

    /// A sidebar page with its own header row instead of the navigation bar: the
    /// system bar re-animated its glass buttons on every shell update (flicker).
    private func sidebarPage(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s2) {
                Text(title).font(AppFont.lg(.semibold)).foregroundStyle(p.textPrimary)
                    .padding(.leading, Space.s2)
                Spacer()
                if !Self.outside { hideFoldersButton }
            }
            .frame(height: 44)
            .padding(.horizontal, Space.s3)
            ScrollView {
                VStack(spacing: 0) { content() }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        #if !os(visionOS)
        .background(p.bgPanel.ignoresSafeArea())
        // Desktop's sidebar edge: a dark groove with a faint highlight inside it.
        .overlay(alignment: .trailing) {
            HStack(spacing: 0) { Color.bevel(0.03).frame(width: 1); edgeLine.frame(width: 1) }
                .ignoresSafeArea()
        }
        #endif
    }

    /// Desktop `NavGroup`: an uppercase metallic header bar over its rows.
    private func navGroup(_ title: String, icon: String, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s2) {
                Image(systemName: icon).font(AppFont.glyph(11, .semibold)).opacity(0.6)
                Text(title.uppercased()).font(AppFont.glyph(11, .bold)).tracking(1.3).lineLimit(1)
                Spacer()
            }
            .foregroundStyle(Self.outside ? p.textSecondary : p.textTertiary)
            .padding(.vertical, Space.s2).padding(.leading, Space.s4).padding(.trailing, Space.s3)
            #if !os(visionOS)
            .background(LinearGradient(colors: [.bevel(0.06), .bevel(0.02), .scrim(0.04), .scrim(0.08)],
                                       startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .top) { Color.bevel(0.04).frame(height: 1) }
            .overlay(alignment: .bottom) { edgeLine.frame(height: 1) }
            #endif
            VStack(spacing: 0) { rows() }.padding(.vertical, Space.s2)
        }
        .overlay(alignment: .bottom) { if !Self.outside { edgeLine.frame(height: 1) } }
    }

    private func folderItem(_ folder: MailFolder) -> some View {
        navItem(folder.title, icon: folder.icon, active: folder == selectedFolder && addressFolders.openFolder == nil,
                tint: folder.tintHex.map { Color(hex: $0) }) {
            selectedFolder = folder
            addressFolders.selected = nil
            picked()
        }
    }

    /// Desktop `NavItem`: dense row, faint icon; active = warm accent text + fading
    /// wash + a 3pt gradient rail on the leading edge.
    /// Desktop `NavItem` density, no rail line. The active row is the theme's select
    /// keycap where it has one (Groovebox: the cream key, dark ink), else the dark
    /// selection pill with light ink; triage tints stay on their icons.
    private func navItem(_ title: String, icon: String, active: Bool, tint: Color? = nil,
                         chevron: Bool = false, action: @escaping () -> Void) -> some View {
        let ink = active ? p.keycapLabel(.selected, or: p.textPrimary) : Self.outside ? p.textPrimary : p.textSecondary
        return Button(action: action) {
            HStack(spacing: Space.s2 + 2) {
                Image(systemName: icon)
                    .font(AppFont.glyph(15, .semibold))
                    .foregroundStyle(tint ?? ink)
                    .opacity(active || Self.outside ? 1 : tint != nil ? 0.7 : 0.4)
                    .frame(width: 20)
                Text(title)
                    .font(AppFont.sm(active ? .bold : .medium))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if chevron {
                    Image(systemName: "chevron.right").font(AppFont.glyph(11, .semibold)).foregroundStyle(p.textMuted)
                }
            }
            .padding(.vertical, Space.s2 + 1).padding(.horizontal, Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if active, let key = p.selectKeycap { Color.clear.keycap(key, radius: 10) }
                else if active { selectionPill(radius: 10) }
            }
            .visionHover(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, Space.s2).padding(.vertical, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
