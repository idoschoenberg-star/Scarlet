import SwiftUI

/// Scarlet Home in the app (2026-12-13). Ido: "build iPhone and iPad", one app
/// for both homes with a home switch, in the Scarlet Home look.
///
/// Server: `app-api op=home_maps` (each home's rooms and what is on, as its
/// Mac last reported), `op=home_say` (his sentence, understood by Scarlet),
/// `op=home_cmd` (one tile tap). Nothing here talks to a device: the home's
/// own Mac acts, and it refuses gates and doors from the cloud (those stay
/// in the Mac app with a confirm tap).
@MainActor
final class HomeModel: ObservableObject {
    static let shared = HomeModel()
    private init() {
        selected = UserDefaults.standard.string(forKey: "home.selected") ?? "kisch"
    }

    struct Btn: Identifiable, Hashable {
        let id: String
        let label: String
        let kind: String?
        let dimmable: Bool
    }
    struct Room: Identifiable, Hashable {
        var id: String { name }
        let name: String
        let building: String?
        let scenes: [Btn]
        let lights: [Btn]
        let shades: [Btn]
        let climate: [Btn]
        let media: [Btn]
    }
    struct AcOn: Hashable { let room: String; let label: String; let setpoint: String; let temp: String }
    struct MediaOn: Hashable { let room: String; let source: String; let kind: String }
    struct Home: Identifiable {
        let id: String
        let name: String
        let online: Bool
        let rooms: [Room]
        let ac: [AcOn]
        let media: [MediaOn]
    }

    @Published var homes: [Home] = []
    @Published var selected: String { didSet { UserDefaults.standard.set(selected, forKey: "home.selected") } }
    @Published var loaded = false
    @Published var failed = false
    @Published var reply: String?
    @Published var pendingConfirm: String?
    @Published var busy: Set<String> = []

    var current: Home? { homes.first { $0.id == selected } ?? homes.first }

    func refresh() async {
        guard let data = try? await Self.request("op=home_maps", method: "GET"),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["homes"] as? [[String: Any]] else {
            failed = !loaded
            return
        }
        homes = list.compactMap(Self.parseHome)
        loaded = true
        failed = false
    }

    /// His sentence, as typed ("start the news in the master bedroom").
    func say(_ text: String, confirmed: Bool = false) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        reply = "…"
        var body: [String: Any] = ["text": t, "confirmed": confirmed]
        if let h = current?.id { body["home"] = h }
        guard let data = try? await Self.request("op=home_say", method: "POST", body: body, acceptAnyStatus: true),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            reply = "Scarlet didn't answer. Nothing was changed."
            return
        }
        reply = (obj["say"] as? String) ?? (obj["error"] as? String)
        pendingConfirm = (obj["status"] as? String) == "needs_confirm" ? t : nil
        Task { try? await Task.sleep(nanoseconds: 1_500_000_000); await refresh() }
    }

    /// One tile tap: a press on one button, with its value.
    func press(_ btn: Btn, value: String?) async {
        guard let home = current?.id else { return }
        busy.insert(btn.id)
        defer { busy.remove(btn.id) }
        var args: [String: Any] = ["id": btn.id]
        if let value { args["value"] = value }
        let body: [String: Any] = ["home": home, "op": "press", "args": args]
        guard let data = try? await Self.request("op=home_cmd", method: "POST", body: body, acceptAnyStatus: true),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            reply = "Scarlet didn't answer. Nothing was changed."
            return
        }
        if (obj["ok"] as? Bool) != true {
            let status = obj["status"] as? String
            reply = status == "sent" ? "Sent to the house; it hasn't confirmed yet."
                : "That didn't work: \((obj["error"] as? String) ?? "no answer")."
        }
        Task { try? await Task.sleep(nanoseconds: 1_200_000_000); await refresh() }
    }

    // MARK: parsing

    private static func btns(_ any: Any?) -> [Btn] {
        ((any as? [[String: Any]]) ?? []).compactMap { b in
            guard let id = b["id"] as? String else { return nil }
            return Btn(id: id, label: (b["label"] as? String) ?? id, kind: b["kind"] as? String,
                       dimmable: (b["dimmable"] as? Bool) ?? false)
        }
    }
    private static func text(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }
    private static func parseHome(_ h: [String: Any]) -> Home? {
        guard let id = h["home"] as? String else { return nil }
        let map = h["map"] as? [String: Any]
        let rooms: [Room] = ((map?["rooms"] as? [[String: Any]]) ?? []).compactMap { r in
            guard let name = r["name"] as? String else { return nil }
            return Room(name: name, building: r["building"] as? String,
                        scenes: btns(r["scenes"]) + btns(r["savant_scenes"]), lights: btns(r["lights"]),
                        shades: btns(r["shades"]), climate: btns(r["climate"]), media: btns(r["media"]))
        }
        let now = h["now"] as? [String: Any]
        let ac = ((now?["ac"] as? [[String: Any]]) ?? []).map {
            AcOn(room: text($0["room"]), label: text($0["label"]), setpoint: text($0["setpoint"]), temp: text($0["temp"]))
        }
        let media = ((now?["media"] as? [[String: Any]]) ?? []).map {
            MediaOn(room: text($0["room"]), source: text($0["source"]), kind: text($0["kind"]))
        }
        return Home(id: id, name: (h["name"] as? String) ?? id, online: (h["online"] as? Bool) ?? false,
                    rooms: rooms, ac: ac, media: media)
    }

    private static func request(_ query: String, method: String, body: [String: Any]? = nil,
                                acceptAnyStatus: Bool = false) async throws -> Data {
        guard let url = URL(string: "\(AppConfig.apiBase)/app-api?v=2&\(query)") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 30
        req.setValue(TokenStore.token ?? "", forHTTPHeaderField: "x-scarlet-token")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if !acceptAnyStatus, let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    /// Plain room names, as the Mac app shows them.
    static func plain(_ n: String) -> String {
        var s = n
        if s.hasPrefix("PH ") { s = "Pool House " + s.dropFirst(3) }
        if s.hasPrefix("PS ") { s = "Pool Side " + s.dropFirst(3) }
        s = s.replacingOccurrences(of: "NW ", with: "North West ").replacingOccurrences(of: "SW ", with: "South West ")
        return s.replacingOccurrences(of: "Norht", with: "North").replacingOccurrences(of: "Stairts", with: "Stairs")
    }
}

/// The Home place: home switch, the say-it bar, what's on now, rooms by building.
struct HomeSection: View {
    @ObservedObject private var model = HomeModel.shared
    @State private var text = ""
    @FocusState private var typing: Bool

    private let columns = [GridItem(.adaptive(minimum: 160), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                sayBar
                if let reply = model.reply { replyCard(reply) }
                if let home = model.current {
                    onNow(home)
                    rooms(home)
                } else if model.failed {
                    note("Scarlet couldn't load your homes. Pull down to try again.")
                } else if model.loaded {
                    note("No home's Mac has reported to Scarlet yet.")
                } else {
                    ProgressView().tint(ScarletTheme.gold).frame(maxWidth: .infinity).padding(.top, 40)
                }
                Button { ScarletNav.open(.talk) } label: {
                    ScarletRow(icon: "waveform", title: "Ask Scarlet", detail: "Say it: \"start the news in the master bedroom\"")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 30)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .scarletScreen()
        .refreshable { await model.refresh() }
        .task {
            await model.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                await model.refresh()
            }
        }
        .navigationDestination(for: HomeModel.Room.self) { room in
            HomeRoomView(room: room)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Home")
                .font(ScarletTheme.title)
                .foregroundStyle(ScarletTheme.text)
            if model.homes.count > 1 {
                HStack(spacing: 8) {
                    ForEach(model.homes) { h in
                        Button { model.selected = h.id } label: {
                            ScarletChip(title: h.name, selected: h.id == model.current?.id)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let h = model.current {
                Text(h.online ? "\(h.name) is connected" : "\(h.name) isn't answering right now")
                    .font(ScarletTheme.caption)
                    .foregroundStyle(h.online ? ScarletTheme.dim : ScarletTheme.warn)
            }
        }
        .padding(.horizontal, 4)
    }

    private var sayBar: some View {
        HStack(spacing: 10) {
            TextField("", text: $text, prompt: Text("Say it: dim the office to 30%").foregroundColor(ScarletTheme.faint))
                .font(ScarletTheme.body)
                .foregroundStyle(ScarletTheme.text)
                .focused($typing)
                .submitLabel(.go)
                .onSubmit(send)
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(text.isEmpty ? ScarletTheme.faint : ScarletTheme.gold)
            }
            .buttonStyle(.plain)
            .disabled(text.isEmpty)
            .frame(minWidth: ScarletTheme.hit, minHeight: ScarletTheme.hit)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .background(ScarletTheme.panel, in: RoundedRectangle(cornerRadius: ScarletTheme.rowRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ScarletTheme.rowRadius, style: .continuous).stroke(ScarletTheme.line, lineWidth: 1))
    }

    private func send() {
        let t = text
        text = ""
        typing = false
        Task { await model.say(t) }
    }

    private func replyCard(_ reply: String) -> some View {
        ScarletCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(reply)
                    .font(ScarletTheme.body)
                    .foregroundStyle(ScarletTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let pending = model.pendingConfirm {
                    HStack(spacing: 10) {
                        Button("Yes, go ahead") { Task { await model.say(pending, confirmed: true) } }
                            .buttonStyle(ScarletPrimaryButtonStyle())
                        Button("Cancel") { model.pendingConfirm = nil; model.reply = nil }
                            .font(ScarletTheme.label)
                            .foregroundStyle(ScarletTheme.dim)
                            .frame(minHeight: ScarletTheme.hit)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func onNow(_ home: HomeModel.Home) -> some View {
        if !home.ac.isEmpty || !home.media.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ScarletSectionHeader(title: "On now")
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(home.media, id: \.self) { m in
                        roomLink(home, m.room) {
                            ScarletTile(title: HomeModel.plain(m.room), state: m.source,
                                        icon: m.kind == "tv" ? "tv" : "music.note", on: true)
                        }
                    }
                    ForEach(home.ac, id: \.self) { a in
                        roomLink(home, a.room) {
                            ScarletTile(title: HomeModel.plain(a.room),
                                        state: a.setpoint.isEmpty ? "On" : "Set to \(a.setpoint)°, room \(a.temp)°",
                                        icon: "thermometer.medium", on: true)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func roomLink<L: View>(_ home: HomeModel.Home, _ name: String, @ViewBuilder label: () -> L) -> some View {
        if let room = home.rooms.first(where: { $0.name == name }) {
            NavigationLink(value: room) { label() }.buttonStyle(.plain)
        } else {
            label()
        }
    }

    private func rooms(_ home: HomeModel.Home) -> some View {
        let groups = Dictionary(grouping: home.rooms) { $0.building ?? home.name }
        let order = groups.keys.sorted()
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(order, id: \.self) { b in
                VStack(alignment: .leading, spacing: 10) {
                    ScarletSectionHeader(title: b)
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(groups[b] ?? []) { room in
                            NavigationLink(value: room) {
                                ScarletTile(title: HomeModel.plain(room.name), state: summary(room),
                                            icon: icon(room),
                                            on: home.media.contains { $0.room == room.name } || home.ac.contains { $0.room == room.name })
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func summary(_ r: HomeModel.Room) -> String {
        var parts: [String] = []
        if !r.lights.isEmpty { parts.append("\(r.lights.count) lights") }
        if !r.shades.isEmpty { parts.append("\(r.shades.count) shades") }
        if !r.climate.isEmpty { parts.append("climate") }
        if parts.isEmpty, !r.media.isEmpty { parts.append("media") }
        return parts.joined(separator: " · ")
    }

    private func icon(_ r: HomeModel.Room) -> String {
        if r.media.contains(where: { $0.kind == "tv" }) { return "tv" }
        if !r.media.isEmpty { return "music.note" }
        if !r.climate.isEmpty { return "thermometer.medium" }
        if !r.shades.isEmpty { return "blinds.horizontal.closed" }
        return "lightbulb"
    }

    private func note(_ s: String) -> some View {
        ScarletCard {
            Text(s).font(ScarletTheme.body).foregroundStyle(ScarletTheme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One room: scenes, lights, shades, climate, media. Every tap is one press,
/// sent to the home's Mac.
struct HomeRoomView: View {
    let room: HomeModel.Room
    @ObservedObject private var model = HomeModel.shared
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(HomeModel.plain(room.name))
                    .font(ScarletTheme.title)
                    .foregroundStyle(ScarletTheme.text)
                    .padding(.horizontal, 4)
                if let reply = model.reply {
                    Text(reply).font(ScarletTheme.caption).foregroundStyle(ScarletTheme.dim).padding(.horizontal, 4)
                }
                if !room.scenes.isEmpty {
                    group("Scenes") {
                        ForEach(room.scenes) { s in
                            tap(s, nil) { ScarletTile(title: s.label, icon: "sparkles", on: model.busy.contains(s.id)) }
                        }
                    }
                }
                if !room.lights.isEmpty {
                    group("Lights") {
                        ForEach(room.lights) { l in
                            ScarletCard {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(l.label).font(ScarletTheme.label).foregroundStyle(ScarletTheme.text)
                                    HStack(spacing: 8) {
                                        action(l, "on", "On")
                                        action(l, "off", "Off")
                                    }
                                }
                            }
                        }
                    }
                }
                if !room.shades.isEmpty {
                    group("Shades") {
                        ForEach(room.shades) { s in
                            ScarletCard {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(s.label).font(ScarletTheme.label).foregroundStyle(ScarletTheme.text)
                                    HStack(spacing: 8) {
                                        action(s, "up", "Open")
                                        action(s, "stop", "Stop")
                                        action(s, "down", "Close")
                                    }
                                }
                            }
                        }
                    }
                }
                if !room.climate.isEmpty {
                    group("Climate") {
                        ForEach(room.climate) { c in
                            ScarletCard {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(c.label).font(ScarletTheme.label).foregroundStyle(ScarletTheme.text)
                                    HStack(spacing: 8) {
                                        action(c, "on", "On")
                                        action(c, "off", "Off")
                                        action(c, "temp=22", "22°")
                                        action(c, "temp=24", "24°")
                                    }
                                }
                            }
                        }
                    }
                }
                if !room.media.isEmpty {
                    group("Watch and listen") {
                        ForEach(room.media) { m in
                            tap(m, "on") { ScarletTile(title: m.label, state: m.kind == "tv" ? "TV" : "Music",
                                                       icon: m.kind == "tv" ? "tv" : "music.note",
                                                       on: model.busy.contains(m.id)) }
                        }
                    }
                    HStack(spacing: 8) {
                        if let m = room.media.first {
                            action(m, "pause", "Pause")
                            action(m, "play", "Play")
                            action(m, "off", "Off")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 30)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .scarletScreen()
    }

    private func group<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ScarletSectionHeader(title: title)
            LazyVGrid(columns: columns, spacing: 12) { content() }
        }
    }

    private func tap<L: View>(_ b: HomeModel.Btn, _ value: String?, @ViewBuilder label: () -> L) -> some View {
        Button { Task { await model.press(b, value: value) } } label: { label() }
            .buttonStyle(.plain)
    }

    private func action(_ b: HomeModel.Btn, _ value: String, _ title: String) -> some View {
        Button { Task { await model.press(b, value: value) } } label: {
            ScarletChip(title: title)
        }
        .buttonStyle(.plain)
        .frame(minHeight: ScarletTheme.hit)
    }
}
