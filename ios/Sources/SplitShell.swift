import SwiftUI

/// The large-screen shell: on iPad and Mac (regular horizontal size class)
/// Scarlet Talk becomes an Outlook-sibling — a dark-scarlet sidebar of
/// sections on the left and a big always-open working pane on the right.
/// iPhone keeps RootView's TabView; RootView renders THIS instead when
/// `horizontalSizeClass == .regular`. One codebase, presentation switches
/// by size class.
///
/// Column anatomy: a `NavigationSplitView` with a custom sidebar plus a
/// detail column. Inbox, Chats and Library are ALREADY self-contained
/// `NavigationStack`s with their own pushed details, so they render
/// full-width in the detail column — their internal list→reader push IS the
/// list-pane→reading-pane flow, and at iPad width the pushed reader is the
/// big pane. Talk gets centered (max ~700pt); Calendar and Settings manage
/// their own layouts.
///
/// IMPORTANT — this view is rendered INSIDE RootView's body, so RootView's
/// onReceive listeners (ask-about-email delivery, voice-draft sheet, draft
/// recovery, desk-mode polling) still run above it. This shell must NOT
/// duplicate that work; it only mirrors the *visual* "go to Talk" switch,
/// because RootView's `tab` state drives the compact TabView, not this
/// shell's selection.
struct SplitShell: View {
    /// TalkView reads it from the environment; declared here so the
    /// dependency is explicit (RootView already has it injected app-wide).
    @EnvironmentObject var session: AppSession
    /// Owned by RootView — the live conversation survives pane switches
    /// exactly as it survives tab switches on the phone.
    @ObservedObject var convo: Conversation

    /// Kept as a name for the Mac menu bar (MacCatalyst.swift), which lists
    /// the places in this same order with the same ⌘ keys.
    typealias ShellSection = ScarletSection

    @State private var section: ScarletSection = .now
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// Unified-inbox badge counts — same shared store as the phone's tab
    /// badges (RootView's backstop loop refreshes it above this shell), so
    /// the sidebar and the tab bar always tell one story.
    @ObservedObject private var counts = InboxCounts.shared

    /// Byte-identical to RootView's Talk-screen ambient focus line, so the
    /// server sees the same focus regardless of which shell is presenting.
    private static let talkFocus =
        "[FOCUS] Ido is on the Talk screen, in live conversation. No item focused."

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 290)
                .toolbar(.hidden, for: .navigationBar)
        } detail: {
            detailColumn
        }
        .navigationSplitViewStyle(.balanced)
        .tint(ScarletTheme.gold)
        // Visual mirrors of RootView's cross-screen wiring. RootView still
        // OWNS the behavior behind these notifications; this shell only
        // brings the right pane forward.
        .onReceive(NotificationCenter.default.publisher(for: .scarletGoToTalk)) { _ in
            section = .talk
        }
        .onReceive(NotificationCenter.default.publisher(for: .scarletAskAboutEmail)) { _ in
            section = .talk
        }
        .onReceive(NotificationCenter.default.publisher(for: .scarletStartFromIntent)) { _ in
            section = .talk
        }
        .onReceive(NotificationCenter.default.publisher(for: .scarletOpenSection)) { note in
            if let raw = note.object as? String, let s = ScarletSection(rawValue: raw) {
                section = s
            }
        }
        #if targetEnvironment(macCatalyst)
        .onReceive(NotificationCenter.default.publisher(for: .scarletMenuSelectSection)) { note in
            if let raw = note.userInfo?["section"] as? String, let s = ScarletSection(rawValue: raw) {
                section = s
            }
        }
        #endif
        .onChange(of: section) { _, newSection in
            if newSection == .talk { convo.setFocus(Self.talkFocus) }
            // Tell RootView what is frontmost: its desk-focus poll must not
            // clobber a non-Talk pane's own [FOCUS].
            NotificationCenter.default.post(name: .scarletShellSection,
                                            object: newSection.shellName)
        }
        .onAppear {
            NotificationCenter.default.post(name: .scarletShellSection,
                                            object: section.shellName)
        }
    }

    // MARK: - Sidebar (the Mac Home app's aside: black, gold selection)

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("SCARLET")
                .font(.system(size: 14, weight: .semibold))
                .tracking(3.4)
                .foregroundStyle(ScarletTheme.gold)
                .padding(.horizontal, 24)
                .padding(.top, 22)
                .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ScarletSection.primary) { s in sidebarRow(s) }
                    Text("EVERYTHING")
                        .font(ScarletTheme.eyebrow)
                        .tracking(2)
                        .foregroundStyle(ScarletTheme.faint)
                        .padding(.horizontal, 14)
                        .padding(.top, 18)
                        .padding(.bottom, 6)
                    ForEach(ScarletSection.rest) { s in sidebarRow(s) }
                }
                .padding(.horizontal, 10)
            }

            Spacer(minLength: 0)

            VStack(spacing: 12) {
                sidebarRow(.settings)
                    .padding(.horizontal, 10)
                // She stays reachable from every pane: the presence capsule.
                if section != .talk {
                    ScarletPresenceView(convo: convo)
                        .padding(.bottom, 12)
                }
            }
            .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(hex: 0x0B0B0A).ignoresSafeArea())
        .overlay(alignment: .trailing) {
            Rectangle().fill(ScarletTheme.line).frame(width: 1).ignoresSafeArea()
        }
    }

    /// One sidebar row: line icon + label, gold selection pill, ⌘ shortcut.
    private func sidebarRow(_ s: ScarletSection) -> some View {
        let on = section == s
        return Button {
            section = s
        } label: {
            HStack(spacing: 12) {
                Image(systemName: s.icon)
                    .font(.system(size: 17, weight: .light))
                    .frame(width: 26)
                Text(s.title)
                    .font(.system(size: 17, weight: on ? .semibold : .regular))
                Spacer(minLength: 0)
                let n = scarletBadge(s, counts: counts)
                if n > 0 {
                    Text(n > 99 ? "99+" : "\(n)")
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(on ? ScarletTheme.gold2 : ScarletTheme.dim)
                }
            }
            .foregroundStyle(on ? ScarletTheme.gold2 : ScarletTheme.dim)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(on ? ScarletTheme.goldDim : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .keyboardShortcut(s.shortcutKey, modifiers: .command)
    }

    // MARK: - Detail column

    /// Section hosting through the one shared builder. A plain switch is
    /// deliberate: section views re-`.task` on appear by design, and the
    /// Conversation lives above this shell so nothing that matters is torn
    /// down by switching.
    @ViewBuilder
    private var detailColumn: some View {
        switch section {
        case .talk:
            // The one-pager, centered like a sheet of paper on the desk.
            TalkView(convo: convo)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scarletScreen()
                .toolbar(.hidden, for: .navigationBar)
        case .calendar:
            SectionContent(section: section, convo: convo)
                .toolbar(.hidden, for: .navigationBar)
        case .now, .people, .needs, .home:
            SectionContent(section: section, convo: convo)
                .scarletScreen()
                .toolbar(.hidden, for: .navigationBar)
        case .settings:
            SectionContent(section: section, convo: convo)
                .scarletScreen()
        default:
            SectionContent(section: section, convo: convo)
        }
    }
}
