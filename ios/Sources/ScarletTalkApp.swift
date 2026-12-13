import Combine
import SwiftUI
import UIKit
import UserNotifications

/// Local-notification plumbing: the navigation chain's lock-screen fallback
/// ("Continue to X") must open its Apple Maps link on tap, and chain
/// notifications should present even while the app is foregrounded.
final class NotificationOpener: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let s = response.notification.request.content.userInfo["open_url"] as? String,
           let url = URL(string: s),
           url.host?.lowercased() == "maps.apple.com" || url.scheme?.lowercased() == "maps" {
            UIApplication.shared.open(url)
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

@main
struct ScarletTalkApp: App {
    @StateObject private var session = AppSession()
    @UIApplicationDelegateAdaptor(NotificationOpener.self) private var notificationOpener

    init() {
        // Install the crash black-box before anything else can die, so the
        // faulting stack is captured and reported on the next launch.
        FlightRecorder.installCrashHandlers()
        // Hand the device token to a paired Apple Watch (no-op without one).
        PhoneWatchBridge.shared.start()
        // The phone recorder: finish and upload anything a killed or
        // offline recording left on disk.
        MeetingRecorder.recoverOrphans()
        // The journal's "where" axis (task #112): significant-change monitoring
        // runs for the life of the install, not the life of a session — iOS
        // relaunches the app in the background to deliver each point. Started
        // here so a cold background launch (which never reaches a scene phase
        // change) re-arms it too. No-op until Always is granted.
        LocationReporter.shared.startTrail()
        // The redesign's chrome: black bars, gold selection (ScarletTheme).
        ScarletTheme.applyAppearance()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                ScarletTheme.bg.ignoresSafeArea()
                if session.unlocked {
                    RootView().environmentObject(session)
                } else {
                    UnlockView().environmentObject(session)
                }
            }
            .overlay(alignment: .top) { RecordingBar() }
            .preferredColorScheme(.dark)
        }
    }
}

/// Post-unlock shell: Talk, Inbox, Calendar and Chats tabs. The conversation
/// lives HERE, above the tabs, so switching pages never tears down a live
/// call — only the explicit End button (or the OS) ends it.
struct RootView: View {
    // The one process-wide conversation — shared with the CarPlay scene so the
    // car continues the same session instead of racing a second audio graph.
    @StateObject private var convo = Conversation.shared
    /// Unified-inbox badge counts (`op=inbox_counts`) — drive the Inbox and
    /// Chats tab badges here and the segment/sidebar bubbles elsewhere.
    /// Refreshed by piggybacking the existing backstop loop below (the store
    /// gates itself to ~30s) — no timer of its own.
    @ObservedObject private var counts = InboxCounts.shared
    /// Injected by ScarletTalkApp — the auth-expired path signs out through it.
    @EnvironmentObject private var session: AppSession
    @State private var tab: Tab = .now
    /// The conversation, opened over the tabs from Now's command bar, a
    /// "Handle with Scarlet" tap, Siri or the presence capsule.
    @State private var talkOpen = false
    @State private var voiceDraftPresented = false
    /// The compose_draft tool arguments (recipient, instruction, channel) posted
    /// the instant Scarlet calls the tool — handed to the DraftView so the
    /// writing card paints his request before the server row exists.
    @State private var voiceDraftIntent: [String: String]? = nil
    /// Draft ids this process has SEEN, with where they stand: "live" while
    /// their sheet is on screen, or the Date the sheet was dismissed. The
    /// backstop poll uses this to (a) never re-open a draft he just swiped
    /// away unchanged — the false "your draft was interrupted" 2s after a
    /// dismissal — and (b) STILL re-open it, quietly, when a later voice
    /// revision lands server-side (updated_at after the dismissal): work he
    /// asked for must reach the screen. A fresh launch (crash) starts empty,
    /// so real recovery still announces.
    @State private var seenDrafts: [String: DraftMark] = [:]
    enum DraftMark: Equatable { case live, dismissed(Date) }
    /// True while ANY draft sheet is on screen (RootView's or Inbox/Chats/Desk's,
    /// via the shared scarletDraftSheetVisible signal) — the backstop poll must
    /// not open a second window over one already up.
    @State private var draftSheetOpen = false
    /// Process start, for the stale-draft guard: a fresh open always lands in
    /// Talk — the draft window may auto-open only for work from THIS run or a
    /// crash moments ago, never for an old row (Ido 2026-08-13: "she should
    /// not initiate a session with a draft").
    private let launchedAt = Date()
    /// SplitShell's frontmost section (regular width), mirrored via
    /// .scarletShellSection. On the phone `tab` is the truth instead.
    @State private var splitSection = "talk"
    /// Device Boundary: the one-time tier question, presented as a
    /// FULL-SCREEN COVER because this view's single Catalyst-safe .sheet
    /// slot belongs to the draft window (one .sheet + one .fullScreenCover
    /// on a view is the allowed pairing). Driven by DeviceBoundary's
    /// published flag via onReceive so answering closes it by itself.
    @State private var tierQuestionPresented = false
    @Environment(\.scenePhase) private var scenePhase

    /// Whether the Talk screen is what Ido is actually looking at, on either
    /// presentation. The desk-mode Mac-focus poll runs ONLY then — desktop
    /// Outlook focus must never overwrite the [FOCUS] of a pane he has open
    /// in the app itself (the iPad/Mac clobber bug).
    private var talkIsFrontmost: Bool {
        hSize == .regular ? splitSection == "talk" : talkOpen
    }
    /// Restart key for the desk poll: changes whenever the frontmost screen
    /// (on the relevant axis for this width class) changes.
    private var deskPollKey: String {
        hSize == .regular ? "r-" + splitSection : "c-" + (talkOpen ? "talk" : String(describing: tab))
    }
    /// iPhone keeps the TabView; iPad/Mac (regular width) get the
    /// three-pane SplitShell — one codebase, presentation by surface.
    @Environment(\.horizontalSizeClass) private var hSize

    /// The iPhone bottom bar (Ido's card choice of 2026-12-13): Scarlet,
    /// Needs me, Home, Everything. Every other place opens inside
    /// Everything (`everythingPick`), never behind iOS's "More" list.
    enum Tab: Hashable { case now, streams, people, home }
    /// The place open inside the Everything tab (nil = the grid).
    @State private var everythingPick: ScarletSection?
    /// Drafts waiting on him: the Needs me badge.
    @ObservedObject private var needsMe = NeedsMeModel.shared

    /// Ambient focus for the Talk screen; the Inbox hierarchy reports its
    /// own (list vs. open email) from its onAppears.
    private static let talkFocus =
        "[FOCUS] Ido is on the Talk screen, in live conversation. No item focused."

    // body was one ~150-line modifier chain; at that size the Swift type
    // checker gives up ("unable to type-check this expression in reasonable
    // time", build 299's first attempt). It is split into shellCore + thin
    // closures that forward to named handlers below — same behavior, sane
    // inference cost.
    private var shellCore: some View {
        Group {
            if hSize == .regular {
                SplitShell(convo: convo)
            } else {
                phoneTabs
            }
        }
    }

    var body: some View {
        shellCore
        .tint(ScarletTheme.gold)
        // 1Password approval cards float at the ROOT so they appear over any
        // tab, any pushed detail, and a live call alike — an overlay, not a
        // sheet, per the Catalyst one-sheet rule and because a credential
        // decision must never tear down what he's doing.
        .overlay(alignment: .bottom) { SecretApprovalCardOverlay() }
        // The Scarlet Presence capsule is EMBEDDED inside each list screen
        // (safeAreaInset in InboxView / CalendarView / ChatsView), not
        // overlaid here — a pushed detail or a sheet structurally replaces
        // it, so it can never cover another screen's buttons. This shell
        // only answers the capsule's "take me to Talk" request.
        .onReceive(NotificationCenter.default.publisher(for: .scarletGoToTalk)) { _ in
            talkOpen = true
        }
        // "Hey Siri, Talk to Scarlet" (App Intent): wake the live conversation.
        // Warm launch (app already running) arrives here via the notification;
        // the cold-launch case is drained in .onAppear below.
        .onReceive(NotificationCenter.default.publisher(for: .scarletStartFromIntent)) { _ in
            startFromIntent()
        }
        // "Ask Scarlet about this email": the mail reader posts a notification;
        // this shell (which owns the conversation) switches to Talk and hands
        // her the question — waking the conversation first if it isn't live.
        .onReceive(NotificationCenter.default.publisher(for: .scarletAskAboutEmail)) { note in
            handleAskAboutEmail(note)
        }
        // Scarlet started a draft by voice (compose_draft tool): open the
        // drafting table over whatever screen Ido is on. The sheet attaches
        // to the active server-side draft instead of composing its own.
        .onReceive(NotificationCenter.default.publisher(for: .scarletVoiceDraftStarted)) { note in
            handleVoiceDraftStarted(note)
        }
        // The INSTANT Scarlet calls compose_draft (before the network round-trip):
        // capture his request and open the window immediately so it reacts the
        // moment he finishes speaking, with the body streaming in a beat later.
        .onReceive(NotificationCenter.default.publisher(for: .scarletVoiceDraftIntent)) { note in
            if let intent = note.object as? [String: String] { voiceDraftIntent = intent }
            if !draftSheetOpen { voiceDraftPresented = true }
        }
        // Track any draft sheet's visibility (from every DraftView) so the
        // backstop poll never double-opens.
        .onReceive(NotificationCenter.default.publisher(for: .scarletDraftSheetVisible)) { note in
            let visible = (note.userInfo?["visible"] as? Bool) ?? false
            draftSheetOpen = visible
            if !visible { stampDismissedDrafts() }
        }
        // Reliability backstop: a voice-composed draft reaches the window even if
        // the compose_draft tool-result notification is missed. Every ~2s, if no
        // draft sheet is open, check for a fresh server-side draft and open it.
        // recoverActiveDraft() only opens ids not already seen, so a dismissed
        // draft is never reopened.
        .task { await runDraftBackstopLoop() }
        .sheet(isPresented: $voiceDraftPresented, onDismiss: {
            voiceDraftIntent = nil
            stampDismissedDrafts()
            // Reliably clear the gate when THIS voice-draft sheet closes.
            // draftSheetOpen was otherwise driven ONLY by DraftView's
            // .onDisappear notification, and SwiftUI does not guarantee
            // .onDisappear fires for a dismissing sheet (Ido 2026-08-26: a
            // wire draft composed by voice never appeared — the previous
            // voice draft's missed onDisappear left draftSheetOpen stuck true,
            // which silently blocked both the compose notifications AND the 2s
            // backstop for every later voice draft). onDismiss IS reliably
            // called, so resetting here can never leave the gate wedged.
            draftSheetOpen = false
        }) {
            DraftView(seed: nil, attachToActive: true, voiceIntent: voiceDraftIntent)
                .environmentObject(convo)
                .preferredColorScheme(.dark)
        }
        // DEVICE BOUNDARY: the one-time "is this device company-managed?"
        // question. DeviceBoundary raises the flag at most once per launch
        // (device_me came back 'unknown'); answering or "Not now" clears it
        // and this cover follows. Until answered the device renders as
        // corporate — the fail-closed contract.
        .fullScreenCover(isPresented: $tierQuestionPresented) {
            DeviceTierQuestionView()
        }
        .onReceive(DeviceBoundary.shared.$needsClassification) { needs in
            tierQuestionPresented = needs
        }
        // Launch refresh: adopt the server's tier for this device (and ask
        // the one-time question when it is still unclassified).
        .task { await DeviceBoundary.shared.refresh() }
        // Ambient focus: Talk at launch and whenever the tab returns to it;
        // switching to Inbox lets that hierarchy report itself.
        .onAppear { handleAppear() }
        // Coming back to the foreground re-checks for an orphaned draft —
        // a crash or an iOS kill mid-draft must NEVER lose Ido's work.
        // Badges refresh immediately too: stale counts on wake read as lies.
        .onChange(of: scenePhase) { _, phase in handleScenePhase(phase) }
        .onChange(of: talkOpen) { _, open in
            if open { convo.setFocus(Self.talkFocus) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .scarletShellSection)) { note in
            if let name = note.object as? String { splitSection = name }
        }
        // A revoked/rotated device key (two consecutive 401/403s from the
        // API) is a sign-in problem, not a network problem: drop to the
        // unlock screen instead of letting every list claim the network is
        // down while showing stale rows.
        .onReceive(NotificationCenter.default.publisher(for: .scarletAuthExpired)) { _ in
            session.signOut()
        }
        // Desk mode: while the phone sits open on Talk next to his Mac, poll
        // what he's focused on at the desk. Reading an email in DESKTOP
        // Outlook flows to Scarlet as [FOCUS] — he speaks to the phone, the
        // draft opens here, and the approved reply lands back in Outlook.
        // Only on the Talk tab: inside the app, each screen owns its focus.
        .task(id: deskPollKey) { await runDeskFocusPoll() }
    }

    /// The iPhone presentation (Ido's control tower, 2026-12-13): Now,
    /// Streams, People, Home. The conversation opens over them from Now's
    /// command bar (a full-screen cover; this view's sheet slot stays free).
    private var phoneTabs: some View {
        TabView(selection: $tab) {
            NowView(convo: convo)
                .scarletScreen()
                .tabItem { Label("Now", systemImage: "scope") }
                .tag(Tab.now)
            EverythingView(convo: convo, pick: $everythingPick)
                .tabItem { Label("Streams", systemImage: "tray.2") }
                .tag(Tab.streams)
            PeopleView()
                .scarletScreen()
                .tabItem { Label("People", systemImage: "person.2") }
                .tag(Tab.people)
            HomeSectionHost()
                .scarletScreen()
                .tabItem { Label("Home", systemImage: "house") }
                .tag(Tab.home)
        }
        .tint(ScarletTheme.gold)
        .fullScreenCover(isPresented: $talkOpen) {
            TalkCover(convo: convo, close: { talkOpen = false })
                .environmentObject(session)
                .preferredColorScheme(.dark)
        }
        // Parked drafts count is read for Now's drafts row.
        .task { await NeedsMeModel.shared.refresh(force: true) }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await NeedsMeModel.shared.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .scarletDraftSheetVisible)) { note in
            if (note.userInfo?["visible"] as? Bool) == false {
                Task { await NeedsMeModel.shared.refresh(force: true) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .scarletOpenSection)) { note in
            guard let raw = note.object as? String,
                  let s = ScarletSection(rawValue: raw) else { return }
            talkOpen = false
            switch s {
            case .talk: talkOpen = true
            case .now: tab = .now
            case .people: tab = .people
            case .home: tab = .home
            default:
                everythingPick = s
                tab = .streams
            }
        }
    }

    /// Wake the conversation from the "Talk to Scarlet" App Intent — switch to
    /// Talk and start a session if one isn't already live.
    private func startFromIntent() {
        talkOpen = true
        if convo.state == .idle {
            convo.hasAutoStarted = true
            convo.start(token: TokenStore.token ?? "")
        }
    }

    /// Crash/kill recovery: if a draft is still open server-side (status
    /// "draft" — the server keeps them), reopen the drafting table over
    /// whatever screen we're on. Once per draft per process: a fresh launch
    /// after a crash offers again; dismissing it doesn't nag within a run.
    // @MainActor: after the `await` below the continuation can resume off-main,
    // and everything past it mutates SwiftUI @State (seenDrafts,
    // voiceDraftPresented) and touches `convo`. Pin the whole method to main.
    @MainActor
    // MARK: body handlers (extracted so body's type-check stays tractable)

    private func handleAskAboutEmail(_ note: Notification) {
        guard let text = note.userInfo?["text"] as? String, !text.isEmpty else { return }
        talkOpen = true
        if convo.state == .idle {
            convo.hasAutoStarted = true
            convo.start(token: TokenStore.token ?? "")
        }
        Task { @MainActor in
            // Give a cold socket a moment to come up before delivering.
            var waited = 0
            while convo.state == .connecting && waited < 40 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                waited += 1
            }
            convo.sendText(text)
        }
    }

    /// A sheet already on screen IS this draft's window (attach mode) —
    /// record the id as live either way; only the PRESENTATION is gated.
    /// Not recording it here was the false-interruption bug: he dismissed
    /// the sheet, the backstop found the still-active id it had never
    /// "seen", and re-opened it 2s later announcing an interruption that
    /// never happened. The dismissal stamp (not a permanent blind) is what
    /// keeps the backstop able to re-open on a real later revision.
    private func handleVoiceDraftStarted(_ note: Notification) {
        if let id = note.object as? String { seenDrafts[id] = .live }
        if !draftSheetOpen { voiceDraftPresented = true }
    }

    private func runDraftBackstopLoop() async {
        while !Task.isCancelled {
            if !draftSheetOpen && !voiceDraftPresented { await recoverActiveDraft() }
            // Badge counts ride the same heartbeat — the store's own
            // stale-gate turns this into a ~30s poll, no extra timer.
            await InboxCounts.shared.refreshIfStale()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    private func handleAppear() {
        convo.setFocus(Self.talkFocus)
        FlightRecorder.reportUncleanExitIfAny()
        FlightRecorder.note(screen: "talk")
        Task { await recoverActiveDraft() }
        // Cold-launch "Talk to Scarlet": the intent may have fired before
        // the observer above was listening, so drain the pending flag once.
        if ScarletLauncher.shared.consumePendingStart() { startFromIntent() }
        // Health sync must not depend on the Health TAB being opened —
        // that left health_days stale for days and Scarlet answering
        // "how many steps today" from an old row (CarPlay 2026-08-15).
        // Register the HealthKit observers and push once at launch.
        if HealthSync.shared.authorized {
            Task { await HealthSync.shared.syncNow() }
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        if phase == .active {
            Task { await recoverActiveDraft() }
            Task { await InboxCounts.shared.refresh() }
            // Fresh GPS fix to the backend so "here" answers (where am I,
            // weather, directions) are minutes old, never a stale share.
            LocationReporter.shared.report()
            // Re-arm the trail: he may have granted Always from the
            // Settings row since the last foreground, and a grant that
            // lands while we're backgrounded has nothing else to start it.
            LocationReporter.shared.startTrail()
            // Same for the body: every return to the foreground pushes
            // today's HealthKit numbers so the server row stays current —
            // today's fast path first, then the full window behind it.
            if HealthSync.shared.authorized {
                Task {
                    await HealthSync.shared.syncToday()
                    await HealthSync.shared.syncNow()
                }
            }
        }
        FlightRecorder.note(screen: "phase:\(phase)")
    }

    private func runDeskFocusPoll() async {
        guard talkIsFrontmost else { return }
        var lastSig = ""
        while !Task.isCancelled {
            if convo.state == .listening || convo.state == .speaking {
                if let desk = await Self.fetchMacFocus() {
                    if desk.sig != lastSig {
                        lastSig = desk.sig
                        convo.setFocus(desk.focusText)
                    }
                } else if lastSig != "" {
                    lastSig = ""
                    if talkIsFrontmost { convo.setFocus(Self.talkFocus) }
                }
            }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
        }
    }

    /// Every draft marked live gets a dismissal stamp the moment its sheet
    /// leaves the screen — the timestamp the backstop compares revisions to.
    private func stampDismissedDrafts() {
        let now = Date()
        for (id, mark) in seenDrafts where mark == .live {
            seenDrafts[id] = .dismissed(now)
        }
    }

    private func recoverActiveDraft() async {
        guard !voiceDraftPresented, !draftSheetOpen else { return }
        var comps = URLComponents(url: AppConfig.appAPIURL, resolvingAgainstBaseURL: false)!
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "op", value: "draft_active"))
        comps.queryItems = items
        guard let url = comps.url else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(TokenStore.token ?? "", forHTTPHeaderField: "x-scarlet-token")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let draft = obj["draft"] as? [String: Any],
              let id = draft["id"] as? String, !id.isEmpty,
              // Open on "writing" too, not only "draft": a voice-composed draft
              // sits in "writing" for the seconds the body streams in, and the
              // window is meant to open immediately and show it filling. Gating
              // on "draft" alone meant the window often never opened.
              ["writing", "draft"].contains(draft["status"] as? String ?? "") else { return }
        // STALE-DRAFT GUARD (Ido 2026-08-13, replaces the 48h window that let
        // ANY lingering server-side draft hijack a fresh open — "she should
        // not initiate a session with a draft"): auto-open ONLY drafts
        // touched during THIS run (a voice-composed draft still pops
        // instantly, as designed) or in the 15 minutes before launch — a
        // real crash recovery IS reopening the app right away. Anything
        // older stays quietly in the table; the app opens in Talk. A row
        // with no parseable timestamp can't prove freshness — don't hijack.
        guard let ts = draft["updated_at"] as? String,
              let when = MailDates.parse(ts),
              when >= launchedAt.addingTimeInterval(-15 * 60) else { return }
        switch seenDrafts[id] {
        case .live:
            // Its sheet is (or moments ago was) on screen — nothing to recover.
            return
        case .dismissed(let at):
            // He swiped this one away. Unchanged → stays away. Revised AFTER
            // the dismissal (5s grace absorbs the compose-stream's own tail
            // writes) → his spoken revision landed and must reach the screen:
            // re-open QUIETLY — no "interrupted" announcement, he asked for
            // this change seconds ago.
            guard when > at.addingTimeInterval(5) else { return }
            seenDrafts[id] = .live
            FlightRecorder.note(screen: "draft-reopened-revision:\(id)")
            voiceDraftPresented = true
            return
        case nil:
            break   // never seen this run — genuine recovery, announce below
        }
        seenDrafts[id] = .live
        FlightRecorder.note(screen: "draft-recovered:\(id)")
        voiceDraftPresented = true
        // She announces it — Ido should never have to go looking for lost
        // work. Sent as a hidden system turn so she speaks up proactively.
        let recipient = (draft["recipient"] as? String) ?? ""
        let channel = (draft["channel"] as? String) ?? ""
        convo.sendSystemNudge(
            "[SYSTEM] The app just recovered a draft that was interrupted mid-work" +
            (recipient.isEmpty ? "" : " (a \(channel) message to \(recipient))") +
            ". It is back on his screen now. Tell Ido in ONE warm short sentence that his draft to " +
            (recipient.isEmpty ? "them" : recipient) +
            " was interrupted and is back on his screen, and that you can pick up right where you left off. Nothing more.")
    }

    /// One desk-focus poll. Returns nil when the Mac is idle/stale or not
    /// on Outlook — the phone then falls back to its own ambient focus.
    private struct DeskFocus { let sig: String; let focusText: String }
    private static func fetchMacFocus() async -> DeskFocus? {
        var comps = URLComponents(url: AppConfig.appAPIURL, resolvingAgainstBaseURL: false)!
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "op", value: "mac_focus"))
        comps.queryItems = items
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(TokenStore.token ?? "", forHTTPHeaderField: "x-scarlet-token")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["fresh"] as? Bool) == true,
              let outlook = obj["outlook"] as? [String: Any],
              let subject = outlook["subject"] as? String, !subject.isEmpty else { return nil }
        let sender = (outlook["sender"] as? String) ?? ""
        let messageId = (outlook["message_id"] as? String) ?? ""
        var text = "[FOCUS] DESK MODE: Ido is at his Mac, reading in desktop Outlook — \"\(subject)\""
        if !sender.isEmpty { text += " from \(sender)" }
        text += ". If he gives a drafting instruction, it refers to THIS email: ONE compose_draft with channel email_outlook"
        if !messageId.isEmpty { text += " and message_id \(messageId)" }
        text += ". The draft window opens on his phone; the approved draft appears in Outlook Drafts on his desktop."
        return DeskFocus(sig: subject + "|" + sender, focusText: text)
    }
}

/// Flight recorder: a tiny black box. Every screen change stamps local
/// state; if the app dies without a clean record (crash, freeze-kill, iOS
/// memory reclaim), the NEXT launch reports what was on screen and when —
/// so "she froze and everything disappeared" leaves evidence, not mystery.
enum FlightRecorder {
    private static let stateKey = "scarlet.flight.state"
    private static let aliveKey = "scarlet.flight.alive"
    private static let crashKey = "scarlet.flight.crash"
    /// One capture per process — the first fault wins (an NSException that
    /// aborts would otherwise be overwritten by the ensuing SIGABRT's thinner
    /// stack).
    private static var didCapture = false

    static func note(screen: String) {
        let d = UserDefaults.standard
        d.set(["screen": screen, "ts": ISO8601DateFormatter().string(from: Date())],
              forKey: stateKey)
        d.set(true, forKey: aliveKey)
    }

    /// Install once at launch. Captures BOTH uncaught Obj-C/Swift exceptions and
    /// fatal POSIX signals (EXC_BAD_ACCESS→SIGSEGV/SIGBUS, SIGABRT, SIGILL,
    /// SIGTRAP, SIGFPE), persisting the backtrace so the next launch reports
    /// exactly where it died. A pragmatic in-house reporter — enough to pinpoint
    /// the faulting frame without a third-party SDK. The handler closures capture
    /// no context, so they convert cleanly to the C function pointers both APIs
    /// require.
    static func installCrashHandlers() {
        NSSetUncaughtExceptionHandler { exc in
            FlightRecorder.capture(
                type: "exception",
                name: exc.name.rawValue,
                reason: exc.reason ?? "",
                stack: exc.callStackSymbols.joined(separator: "\n"))
        }
        for sig in [SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGTRAP, SIGFPE] {
            signal(sig) { s in
                if !FlightRecorder.didCapture {
                    FlightRecorder.capture(
                        type: "signal",
                        name: "signal_\(s)",
                        reason: "fatal signal \(s)",
                        stack: Thread.callStackSymbols.joined(separator: "\n"))
                }
                // Re-raise through the default handler so the OS still records it.
                signal(s, SIG_DFL)
                raise(s)
            }
        }
    }

    private static func capture(type: String, name: String, reason: String, stack: String) {
        if didCapture { return }
        didCapture = true
        let d = UserDefaults.standard
        let last = d.dictionary(forKey: stateKey) ?? [:]
        d.set([
            "type": type, "name": name, "reason": reason,
            // callStackSymbols runs top-first (the faulting frame leads), so a
            // prefix still names the culprit; cap keeps the JSON body sane.
            "stack": String(stack.prefix(9000)),
            "last_screen": last["screen"] ?? "unknown",
            "last_ts": last["ts"] ?? "",
            "ts": ISO8601DateFormatter().string(from: Date()),
        ], forKey: crashKey)
        d.synchronize() // we are about to die — force it to disk
    }

    /// Server-visible breadcrumb for pipelines that fail silently on-device
    /// (first user: the Health sync, which went dark for a day with zero
    /// trace — 2026-08-15). Lands in agent_log as stage app_<kind>.
    static func telemetry(kind: String, detail: [String: Any]) {
        post(kind: kind, detail: detail)
    }

    static func reportUncleanExitIfAny() {
        let d = UserDefaults.standard
        // A caught crash from the previous run — the richest signal there is.
        if let crash = d.dictionary(forKey: crashKey) {
            d.removeObject(forKey: crashKey)
            d.set(true, forKey: aliveKey) // handled — don't also fire unclean_exit
            post(kind: "crash", detail: crash)
            return
        }
        // Otherwise: the pre-existing heuristic (freeze/jetsam kill no handler caught).
        guard d.bool(forKey: aliveKey) else { d.set(true, forKey: aliveKey); return }
        let last = d.dictionary(forKey: stateKey) ?? [:]
        post(kind: "unclean_exit",
             detail: ["last_screen": last["screen"] ?? "unknown", "last_ts": last["ts"] ?? ""])
    }

    private static func post(kind: String, detail: [String: Any]) {
        Task {
            var comps = URLComponents(url: AppConfig.appAPIURL, resolvingAgainstBaseURL: false)!
            var items = comps.queryItems ?? []
            items.append(URLQueryItem(name: "op", value: "app_event"))
            comps.queryItems = items
            guard let url = comps.url else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue(TokenStore.token ?? "", forHTTPHeaderField: "x-scarlet-token")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["kind": kind, "detail": detail])
            _ = try? await URLSession.shared.data(for: req)
        }
    }
}

/// App-wide state: whether we hold a valid device token.
final class AppSession: ObservableObject {
    @Published var unlocked: Bool

    init() { self.unlocked = TokenStore.token != nil }

    func setToken(_ token: String) {
        TokenStore.token = token
        unlocked = true
        // A fresh sign-in reaches the paired Watch IMMEDIATELY — waiting for
        // the next app-foreground left the wrist on "Sign in again" for the
        // whole gap (2026-08-15).
        PhoneWatchBridge.shared.pushToken()
    }
    func signOut() {
        TokenStore.token = nil
        unlocked = false
    }
}

/// The app backdrop. Since the redesign of 2026-12-13 it is the Scarlet
/// Home black (ScarletTheme.bg), so every screen that still names it reads
/// as the same app.
struct ScarletBackground: View {
    var body: some View { ScarletTheme.bg }
}
