import SwiftUI

/// "Needs me" — the second place (redesign of 2026-12-13). Everything that
/// waits on Ido, most important first: the draft open right now, the drafts
/// he parked, what Scarlet is working on for him, and how much is unread.
/// It reads only what the app already reads (`op=draft_active`,
/// `op=drafts_saved`, `op=work_now`, `op=inbox_counts`); it adds no server
/// call and changes nothing on the server except through the existing draft
/// window, where nothing sends without him.
@MainActor
final class NeedsMeModel: ObservableObject {
    static let shared = NeedsMeModel()

    @Published private(set) var waiting: DraftFlowAPI.WaitingDraft?
    @Published private(set) var saved: [DraftFlowAPI.SavedDraftLite] = []
    @Published private(set) var loadedOnce = false
    private var lastLoad = Date.distantPast

    /// The tab badge: drafts that wait on him.
    var waitingCount: Int { (waiting == nil ? 0 : 1) + saved.count }

    func refresh(force: Bool = false) async {
        // The tab badge refreshes on every foreground; 20 s is plenty.
        guard force || Date().timeIntervalSince(lastLoad) > 20 else { return }
        lastLoad = Date()
        async let w = DraftFlowAPI.fetchWaiting()
        async let s = DraftFlowAPI.fetchSaved()
        let (wv, sv) = await (w, s)
        waiting = wv
        saved = sv
        loadedOnce = true
    }
}

struct NeedsMeView: View {
    @ObservedObject var convo: Conversation
    @ObservedObject private var model = NeedsMeModel.shared
    @ObservedObject private var counts = InboxCounts.shared
    @ObservedObject private var work = WorkNowModel.shared

    /// One sheet slot (the Catalyst one-sheet rule): the draft window.
    enum Sheet: Identifiable {
        case active, saved(String)
        var id: String {
            switch self {
            case .active: return "active"
            case .saved(let d): return "saved-\(d)"
            }
        }
    }
    @State private var sheet: Sheet?

    private var nothingWaits: Bool {
        model.loadedOnce && model.waiting == nil && model.saved.isEmpty
            && work.rows.isEmpty && counts.inboxBadge == 0 && counts.chatsBadge == 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header

                if let w = model.waiting {
                    VStack(alignment: .leading, spacing: 10) {
                        ScarletSectionHeader(title: "Open now")
                        Button { sheet = .active } label: {
                            draftCard(icon: w.status == "writing" ? "pencil.line" : "doc.text",
                                      title: w.status == "writing"
                                        ? "Scarlet is writing"
                                        : "To \(w.recipient.isEmpty ? "…" : w.recipient)",
                                      detail: "\(draftChannelDisplayName(w.channel)). Nothing sends without you.",
                                      highlight: true)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !model.saved.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ScarletSectionHeader(title: "Drafts you parked",
                                             trailing: "\(model.saved.count)")
                        ForEach(model.saved) { d in
                            Button { sheet = .saved(d.id) } label: {
                                draftCard(icon: "doc.text",
                                          title: "To \(d.recipient.isEmpty ? "…" : d.recipient)",
                                          detail: d.subject.isEmpty
                                            ? draftChannelDisplayName(d.channel) + ". " + d.preview
                                            : draftChannelDisplayName(d.channel) + ". " + d.subject,
                                          highlight: false)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !work.rows.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ScarletSectionHeader(title: "Scarlet is working on")
                        WorkNowStrip()
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    ScarletSectionHeader(title: "Unread")
                    Button { ScarletNav.open(.inbox) } label: {
                        ScarletRow(icon: "envelope", title: "Amwell email",
                                   detail: counts.inboxBadge == 0 ? "Nothing unread" : "Focused, unread",
                                   badge: counts.inboxBadge)
                    }
                    .buttonStyle(.plain)
                    Button { ScarletNav.open(.chats) } label: {
                        ScarletRow(icon: "bubble.left.and.bubble.right", title: "Chats and Gmail",
                                   detail: counts.chatsBadge == 0 ? "Nothing unread" : "WhatsApp, Teams, iMessage, Gmail",
                                   badge: counts.chatsBadge)
                    }
                    .buttonStyle(.plain)
                    Button { ScarletNav.open(.journal) } label: {
                        ScarletRow(icon: "book.closed", title: "Journal to review",
                                   detail: "What Scarlet noticed, for your yes or no")
                    }
                    .buttonStyle(.plain)
                }

                if nothingWaits {
                    Text("Nothing waits on you right now.")
                        .font(ScarletTheme.body)
                        .foregroundStyle(ScarletTheme.dim)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 8)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 28)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.refresh(force: true) }
        .scrollContentBackground(.hidden)
        .task { await model.refresh(force: true) }
        .workNowLifecycle()
        .onAppear {
            convo.setFocus("[FOCUS] Ido is on Needs me: his waiting drafts and unread counts. No item focused.")
        }
        .reportsModalPresence(sheet != nil)
        .sheet(item: $sheet, onDismiss: { Task { await model.refresh(force: true) } }) { which in
            switch which {
            case .active:
                DraftView(seed: nil, attachToActive: true)
                    .environmentObject(convo)
                    .preferredColorScheme(.dark)
            case .saved(let id):
                DraftView(seed: nil, resumeSavedId: id)
                    .environmentObject(convo)
                    .preferredColorScheme(.dark)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Needs me")
                .font(ScarletTheme.title)
                .foregroundStyle(ScarletTheme.text)
            Text(summaryLine)
                .font(ScarletTheme.caption)
                .foregroundStyle(ScarletTheme.dim)
        }
        .padding(.horizontal, 4)
    }

    private var summaryLine: String {
        let n = model.waitingCount
        if !model.loadedOnce { return "Looking…" }
        if n == 0 { return "No drafts waiting" }
        return n == 1 ? "1 draft waits for you" : "\(n) drafts wait for you"
    }

    private func draftCard(icon: String, title: String, detail: String, highlight: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(ScarletTheme.gold)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(ScarletTheme.bodyBold)
                    .foregroundStyle(ScarletTheme.text)
                    .lineLimit(2)
                Text(detail)
                    .font(ScarletTheme.caption)
                    .foregroundStyle(ScarletTheme.dim)
                    .lineLimit(3)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ScarletTheme.faint)
                .padding(.top, 6)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlight ? ScarletTheme.goldDim : ScarletTheme.panel,
                    in: RoundedRectangle(cornerRadius: ScarletTheme.tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ScarletTheme.tileRadius, style: .continuous)
            .stroke(highlight ? ScarletTheme.gold.opacity(0.45) : ScarletTheme.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: ScarletTheme.tileRadius, style: .continuous))
    }
}

/// "Everything" — the fourth place on the iPhone: every other section as a
/// large tile, in order of use. A tile opens its section in place, with one
/// clear way back; nothing hides behind iOS's "More" list any more.
struct EverythingView: View {
    @ObservedObject var convo: Conversation
    @Binding var pick: ScarletSection?
    @ObservedObject private var counts = InboxCounts.shared

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        Group {
            if let s = pick {
                VStack(spacing: 0) {
                    backBar(for: s)
                    SectionContent(section: s, convo: convo)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(ScarletTheme.bg.ignoresSafeArea())
                .preferredColorScheme(.dark)
            } else {
                grid.scarletScreen()
            }
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Everything")
                    .font(ScarletTheme.title)
                    .foregroundStyle(ScarletTheme.text)
                    .padding(.horizontal, 4)
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(ScarletSection.rest + [.settings]) { s in
                        Button { pick = s } label: {
                            ScarletTile(title: s.title, state: s.subtitle, icon: s.icon,
                                        badge: scarletBadge(s, counts: counts))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
    }

    /// The one way back to the grid, always at the top of an opened section.
    private func backBar(for s: ScarletSection) -> some View {
        HStack(spacing: 6) {
            Button { pick = nil } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                    Text("Everything")
                        .font(ScarletTheme.label)
                }
                .foregroundStyle(ScarletTheme.gold)
                .frame(minHeight: ScarletTheme.hit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            Text(s.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ScarletTheme.dim)
        }
        .padding(.horizontal, 16)
        .background(ScarletTheme.bg)
        .overlay(alignment: .bottom) { Rectangle().fill(ScarletTheme.line).frame(height: 1) }
    }
}

/// The Home place. The native Home section (rooms, scenes, lights, shades,
/// climate, music, Apple TV) is built by the home control work on these same
/// design tokens and slots in here as `HomeSection`; until it lands this
/// says so plainly and offers the one thing that already works from the
/// phone: asking Scarlet.
struct HomeSectionHost: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Home")
                    .font(ScarletTheme.title)
                    .foregroundStyle(ScarletTheme.text)
                    .padding(.horizontal, 4)
                ScarletCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "house")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(ScarletTheme.gold)
                        Text("Your homes arrive here next")
                            .font(ScarletTheme.headline)
                            .foregroundStyle(ScarletTheme.text)
                        Text("Kfar Kisch first, then Tel Aviv: what's on now, your scenes, and every room, in the look of Scarlet Home on your Mac.")
                            .font(ScarletTheme.body)
                            .foregroundStyle(ScarletTheme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button { ScarletNav.open(.talk) } label: {
                    ScarletRow(icon: "waveform", title: "Ask Scarlet",
                               detail: "Talk to her about the house")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
    }
}
