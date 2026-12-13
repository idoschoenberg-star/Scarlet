import SwiftUI
import WebKit

/// "Now" — the control tower (Ido 2026-12-13: "a control tower in an
/// airport"). The first screen scans what is important, most important
/// first, with old items retired: what needs him now from every source
/// (mail, WhatsApp, Teams, Gmail, promises), today's meetings, what Scarlet
/// is working on, Home, and one command bar to tell her what to do.
///
/// Server: `app-api op=tower` (ranked items, weather; no model, no write;
/// the auto-suggested drafts are not a lane here) and `op=cal_day`.
/// Colour is used only to make a point: gold for the one action that
/// matters, amber for urgent. Everything else is white on black.
@MainActor
final class TowerModel: ObservableObject {
    static let shared = TowerModel()
    private init() {}

    struct Item: Identifiable, Equatable {
        let id: String
        let kind: String        // comms | commitment | secret
        let title: String
        let who: String
        let when: Date?
        let why: String
        let channel: String
        let rank: Int
        var urgent: Bool { rank == 0 || kind == "secret" }
    }

    struct Weather: Equatable {
        let temp: Double?
        let code: Int?
        let high: Double?
        let low: Double?
        let rain: Double?
    }

    struct Meeting: Identifiable, Equatable {
        let id: String
        let subject: String
        let start: Date?
        let end: Date?
        let allDay: Bool
        let location: String
        let join: URL?
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var weather: Weather?
    @Published private(set) var meetings: [Meeting] = []
    @Published private(set) var tz: TimeZone = .current
    @Published private(set) var loadedOnce = false
    @Published private(set) var failed = false
    private var lastLoad = Date.distantPast

    func refresh(force: Bool = false) async {
        guard force || Date().timeIntervalSince(lastLoad) > 30 else { return }
        lastLoad = Date()
        async let t = Self.get("op=tower")
        async let c = Self.get("op=cal_day")
        let (tower, cal) = await (t, c)
        if let tower {
            parseTower(tower)
            failed = false
        } else if !loadedOnce {
            failed = true
        }
        if let cal { parseCalendar(cal) }
        loadedOnce = true
    }

    private func parseTower(_ o: [String: Any]) {
        if let z = o["tz"] as? String, let zone = TimeZone(identifier: z) { tz = zone }
        if let w = o["weather"] as? [String: Any] {
            weather = Weather(temp: w["temp"] as? Double, code: w["code"] as? Int,
                              high: w["high"] as? Double, low: w["low"] as? Double,
                              rain: w["rain"] as? Double)
        }
        let rows = (o["items"] as? [[String: Any]]) ?? []
        items = rows.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            let title = ((r["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let why = (r["why"] as? String) ?? ""
            return Item(id: id,
                        kind: (r["kind"] as? String) ?? "",
                        title: title.isEmpty ? why : title,
                        who: (r["who"] as? String) ?? "",
                        when: Self.date(r["when"] as? String),
                        why: why,
                        channel: (r["channel"] as? String) ?? "",
                        rank: (r["rank"] as? Int) ?? 4)
        }
    }

    private func parseCalendar(_ o: [String: Any]) {
        let rows = (o["events"] as? [[String: Any]]) ?? []
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = tz
        local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        func d(_ s: String?) -> Date? {
            guard let s, !s.isEmpty else { return nil }
            return local.date(from: String(s.prefix(19)))
        }
        meetings = rows.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            return Meeting(id: id,
                           subject: (r["subject"] as? String) ?? "",
                           start: d(r["start"] as? String),
                           end: d(r["end"] as? String),
                           allDay: (r["all_day"] as? Bool) ?? false,
                           location: (r["location"] as? String) ?? "",
                           join: (r["join"] as? String).flatMap { URL(string: $0) })
        }
    }

    private static func date(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        return day.date(from: String(s.prefix(10)))
    }

    // Same plumbing shape as WorkNowModel: apiBase + v=2 + x-scarlet-token.
    private static func get(_ query: String) async -> [String: Any]? {
        guard let url = URL(string: "\(AppConfig.apiBase)/app-api?v=2&\(query)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        req.setValue(TokenStore.token ?? "", forHTTPHeaderField: "x-scarlet-token")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

struct NowView: View {
    @ObservedObject var convo: Conversation
    @ObservedObject private var model = TowerModel.shared
    @ObservedObject private var drafts = NeedsMeModel.shared
    @State private var showAll = false
    @State private var typed = ""
    @FocusState private var typeFocused: Bool

    private let topCount = 3

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                header
                needsYou
                today
                if !drafts.saved.isEmpty || drafts.waiting != nil { parkedDrafts }
                VStack(alignment: .leading, spacing: 10) {
                    WorkNowStrip()
                }
                .workNowLifecycle()
                homeTile
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.refresh(force: true) }
        .safeAreaInset(edge: .bottom) { commandBar }
        .task { await model.refresh(force: true) }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await model.refresh() }
        }
    }

    // MARK: header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(dateLine.uppercased())
                .font(ScarletTheme.eyebrow)
                .tracking(2)
                .foregroundStyle(ScarletTheme.dim)
            Text(greeting)
                .font(ScarletTheme.title)
                .foregroundStyle(ScarletTheme.text)
            if let w = model.weather, let t = w.temp {
                Text(weatherLine(w, t))
                    .font(ScarletTheme.label)
                    .foregroundStyle(ScarletTheme.dim)
            }
        }
    }

    private var dateLine: String {
        let f = DateFormatter()
        f.timeZone = model.tz
        f.dateFormat = "EEEE d MMMM"
        return f.string(from: Date())
    }

    private var greeting: String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = model.tz
        let h = cal.component(.hour, from: Date())
        if h < 12 { return "Good morning" }
        if h < 18 { return "Good afternoon" }
        return "Good evening"
    }

    private func weatherLine(_ w: TowerModel.Weather, _ t: Double) -> String {
        var parts = ["\(Int(t.rounded()))°, \(Self.sky(w.code))"]
        if let hi = w.high, let lo = w.low { parts.append("high \(Int(hi.rounded()))°, low \(Int(lo.rounded()))°") }
        if let r = w.rain, r >= 30 { parts.append("rain \(Int(r))%") }
        return parts.joined(separator: " · ")
    }

    private static func sky(_ code: Int?) -> String {
        switch code ?? -1 {
        case 0: return "clear"
        case 1, 2: return "partly cloudy"
        case 3: return "cloudy"
        case 45, 48: return "fog"
        case 51...67: return "rain"
        case 71...77: return "snow"
        case 80...82: return "showers"
        case 95...99: return "storms"
        default: return "weather"
        }
    }

    // MARK: needs you now

    @ViewBuilder
    private var needsYou: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScarletSectionHeader(title: "Needs you now",
                                 trailing: model.items.isEmpty ? nil : "\(model.items.count)")
            if !model.loadedOnce {
                Text("Reading your sources…")
                    .font(ScarletTheme.body)
                    .foregroundStyle(ScarletTheme.dim)
            } else if model.failed && model.items.isEmpty {
                Text("Could not reach Scarlet. Pull down to try again.")
                    .font(ScarletTheme.body)
                    .foregroundStyle(ScarletTheme.dim)
            } else if model.items.isEmpty {
                Text("Nothing waits on you right now.")
                    .font(ScarletTheme.body)
                    .foregroundStyle(ScarletTheme.dim)
            } else {
                let shown = showAll ? model.items : Array(model.items.prefix(topCount))
                ForEach(shown) { item in itemCard(item) }
                if model.items.count > topCount {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showAll.toggle() }
                    } label: {
                        Text(showAll ? "Show the top \(topCount) only"
                                     : "See the other \(model.items.count - topCount), by importance")
                            .font(ScarletTheme.label)
                            .foregroundStyle(ScarletTheme.gold)
                            .frame(minHeight: ScarletTheme.hit)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func itemCard(_ item: TowerModel.Item) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if item.urgent {
                    Circle().fill(ScarletTheme.warn).frame(width: 8, height: 8)
                }
                Text(sourceLine(item))
                    .font(ScarletTheme.caption)
                    .foregroundStyle(ScarletTheme.dim)
                    .lineLimit(1)
            }
            Text(item.title)
                .font(ScarletTheme.bodyBold)
                .foregroundStyle(ScarletTheme.text)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !whyText(item).isEmpty {
                Text(whyText(item))
                    .font(ScarletTheme.caption)
                    .foregroundStyle(ScarletTheme.dim)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button { handle(item) } label: { Text("Handle with Scarlet") }
                    .buttonStyle(ScarletPrimaryButtonStyle())
                if let s = section(for: item) {
                    Button { ScarletNav.open(s) } label: {
                        Text("Open")
                            .font(ScarletTheme.label)
                            .foregroundStyle(ScarletTheme.text)
                            .padding(.horizontal, 16)
                            .frame(minHeight: ScarletTheme.hit)
                            .overlay(Capsule().stroke(ScarletTheme.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
        .padding(16)
        .background(ScarletTheme.panel, in: RoundedRectangle(cornerRadius: ScarletTheme.rowRadius))
    }

    private func sourceLine(_ item: TowerModel.Item) -> String {
        var parts: [String] = [Self.channelName(item.channel, kind: item.kind)]
        if !item.who.isEmpty { parts.append(item.who) }
        if let w = item.when { parts.append(Self.ago(w)) }
        return parts.joined(separator: " · ")
    }

    /// The classifier's own reason, without the lane word the title already
    /// implies ("urgent: …" reads as "…").
    private func whyText(_ item: TowerModel.Item) -> String {
        var w = item.why
        for p in ["urgent: ", "needs you: ", "still open from an earlier day: "] where w.hasPrefix(p) {
            w = String(w.dropFirst(p.count))
        }
        if w == item.title || w == "urgent" || w == "needs you" { return "" }
        return w
    }

    private static func channelName(_ c: String, kind: String) -> String {
        if kind == "commitment" { return "Promise" }
        if kind == "secret" { return "1Password approval" }
        switch c.lowercased() {
        case "outlook", "email_outlook", "mail": return "Outlook"
        case "gmail", "email_gmail": return "Gmail"
        case "teams": return "Teams"
        case "whatsapp", "wa", "whatsapp_us", "whatsapp_il": return "WhatsApp"
        case "imessage": return "iMessage"
        case "": return "Message"
        default: return c.prefix(1).uppercased() + c.dropFirst()
        }
    }

    private func section(for item: TowerModel.Item) -> ScarletSection? {
        if item.kind == "commitment" { return .people }
        switch item.channel.lowercased() {
        case "outlook", "email_outlook", "mail": return .inbox
        case "gmail", "email_gmail", "teams", "whatsapp", "wa", "whatsapp_us", "whatsapp_il", "imessage": return .chats
        default: return nil
        }
    }

    private static func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 3600 { return "\(max(1, Int(s / 60))) min ago" }
        if s < 86_400 { return "\(Int(s / 3600)) h ago" }
        let days = Int(s / 86_400)
        return days == 1 ? "yesterday" : "\(days) days ago"
    }

    /// Hands the item to Scarlet in words she already understands (its id,
    /// its source), opens the conversation, and lets her propose the move.
    private func handle(_ item: TowerModel.Item) {
        var line = "Help me handle this now: \"\(item.title)\""
        if !item.who.isEmpty { line += " from \(item.who)" }
        line += " (\(Self.channelName(item.channel, kind: item.kind)), id \(item.id)). Tell me in one line what you propose."
        convo.sendText(line)
        NotificationCenter.default.post(name: .scarletGoToTalk, object: nil)
    }

    // MARK: today

    @ViewBuilder
    private var today: some View {
        let upcoming = model.meetings.filter { m in
            m.allDay || (m.end ?? m.start ?? .distantFuture) > Date()
        }
        if !upcoming.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ScarletSectionHeader(title: "Today", trailing: "\(upcoming.count)")
                VStack(spacing: 0) {
                    ForEach(Array(upcoming.prefix(6).enumerated()), id: \.element.id) { idx, m in
                        meetingRow(m)
                        if idx < min(upcoming.count, 6) - 1 {
                            Rectangle().fill(ScarletTheme.line).frame(height: 1)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .background(ScarletTheme.panel, in: RoundedRectangle(cornerRadius: ScarletTheme.rowRadius))
            }
        }
    }

    private func meetingRow(_ m: TowerModel.Meeting) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Text(timeText(m))
                .font(ScarletTheme.label)
                .monospacedDigit()
                .foregroundStyle(ScarletTheme.dim)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(m.subject)
                    .font(ScarletTheme.body)
                    .foregroundStyle(ScarletTheme.text)
                    .lineLimit(2)
                if !m.location.isEmpty {
                    Text(m.location)
                        .font(ScarletTheme.caption)
                        .foregroundStyle(ScarletTheme.dim)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let j = m.join, isSoon(m) {
                Link(destination: j) {
                    Text("Join")
                        .font(ScarletTheme.label)
                        .foregroundStyle(ScarletTheme.bg)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(ScarletTheme.gold, in: Capsule())
                }
            }
        }
        .padding(.vertical, 12)
    }

    private func timeText(_ m: TowerModel.Meeting) -> String {
        if m.allDay { return "All day" }
        guard let s = m.start else { return "" }
        let f = DateFormatter()
        f.timeZone = model.tz
        f.dateFormat = "HH:mm"
        return f.string(from: s)
    }

    private func isSoon(_ m: TowerModel.Meeting) -> Bool {
        guard let s = m.start else { return false }
        let now = Date()
        return s.timeIntervalSince(now) < 15 * 60 && (m.end ?? s) > now
    }

    // MARK: drafts he parked (his own, never the auto-suggested ones)

    private var parkedDrafts: some View {
        let n = drafts.saved.count + (drafts.waiting == nil ? 0 : 1)
        return Button { ScarletNav.open(.needs) } label: {
            ScarletRow(icon: "doc.text",
                       title: n == 1 ? "1 draft you parked" : "\(n) drafts you parked",
                       detail: "Nothing sends without you")
        }
        .buttonStyle(.plain)
    }

    // MARK: home

    private var homeTile: some View {
        Button { ScarletNav.open(.home) } label: {
            ScarletRow(icon: "house", title: "Home", detail: "Rooms, lights, music, cameras")
        }
        .buttonStyle(.plain)
    }

    // MARK: the command bar

    private var commandBar: some View {
        HStack(spacing: 10) {
            AttachToScarletButton(convo: convo, compact: true)
            TextField("", text: $typed,
                      prompt: Text("Tell Scarlet what to do…").foregroundColor(ScarletTheme.faint),
                      axis: .vertical)
                .font(ScarletTheme.body)
                .foregroundStyle(ScarletTheme.text)
                .lineLimit(1...4)
                .focused($typeFocused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(ScarletTheme.panel, in: RoundedRectangle(cornerRadius: 24))
            Button {
                if typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    talk()
                } else {
                    send()
                }
            } label: {
                Image(systemName: typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      ? "mic" : "arrow.up")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(ScarletTheme.bg)
                    .frame(width: 52, height: 52)
                    .background(ScarletTheme.gold, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(typed.isEmpty ? "Talk to Scarlet" : "Send to Scarlet")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(ScarletTheme.bg.opacity(0.96))
    }

    private func send() {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        typed = ""
        typeFocused = false
        convo.sendText(t)
        NotificationCenter.default.post(name: .scarletGoToTalk, object: nil)
    }

    /// The mic: open the conversation and wake her (the same path as
    /// "Hey Siri, Talk to Scarlet").
    private func talk() {
        typeFocused = false
        NotificationCenter.default.post(name: .scarletStartFromIntent, object: nil)
    }
}

/// The conversation over the tabs: Scarlet's screen with a way back to Now.
struct TalkCover: View {
    @ObservedObject var convo: Conversation
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.down")
                        Text("Now")
                    }
                    .font(ScarletTheme.label)
                    .foregroundStyle(ScarletTheme.text)
                    .frame(minHeight: ScarletTheme.hit)
                    .padding(.horizontal, 16)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to Now")
                Spacer()
            }
            TalkView(convo: convo)
        }
        .scarletScreen()
    }
}

/// People and promises: the promises page (who owes what, prep before a
/// conversation), in the app. The page keeps its own trust (one passkey tap
/// or the Scarlet code, then 90 days) in this web view's storage.
struct PeopleView: View {
    private let url = URL(string: "https://idoschoenberg-star.github.io/Base-/promises.html")!

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("PEOPLE")
                .font(ScarletTheme.eyebrow)
                .tracking(2)
                .foregroundStyle(ScarletTheme.gold)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            PeopleWebView(url: url)
        }
    }
}

struct PeopleWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero)
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1)
        web.scrollView.backgroundColor = web.backgroundColor
        web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}
}
