import SwiftUI

/// The Scarlet place (redesign of 2026-12-13): black, white text, one gold
/// accent, and ONE intake bar. Ido found getting things in "clunky": talk,
/// dictate, type and attach lived in five round buttons, a top icon and a
/// long-press. Now the bar at the bottom carries all four:
///   + (attach: camera, photos, files)  |  "Ask Scarlet…" (type)  |  mic
/// Tap the mic to talk, hold it to dictate, type and the mic becomes Send.
/// While she is live a slim row above the bar holds mute, her voice,
/// the speaker route and End.
struct TalkView: View {
    @EnvironmentObject var session: AppSession
    @ObservedObject var convo: Conversation   // owned by RootView, survives tab switches
    @State private var showSettings = false
    @State private var showDictate = false
    @State private var typed = ""
    @FocusState private var typeFocused: Bool

    /// The orb yields space to the transcript while he's typing.
    private var orbSize: CGFloat { typeFocused ? 56 : 104 }
    private var live: Bool { convo.state != .idle }

    var body: some View {
        VStack(spacing: 14) {
            topBar
                .workNowLifecycle()

            // "Scarlet is working on": draws nothing while nothing is open.
            WorkNowStrip()

            Orb(active: convo.state == .speaking,
                userLevel: convo.micStreaming && convo.state == .listening
                    ? max(0, (convo.inputLevel - 0.14) / 0.86) : 0)
                .frame(width: orbSize, height: orbSize)
                .animation(.easeInOut(duration: 0.25), value: typeFocused)
                // The orb is still the Scarlet button: tap wakes her when
                // asleep and cuts her off while she speaks (Ido 2026-08-11).
                .onTapGesture {
                    if convo.state == .idle {
                        convo.hasAutoStarted = true
                        convo.start(token: TokenStore.token ?? "")
                    } else {
                        convo.stopSpeaking()
                    }
                }
                .onLongPressGesture(minimumDuration: 0.5) { openDictate() }
                .accessibilityLabel(live ? "Scarlet is live. Tap to interrupt her." : "Tap to talk to Scarlet")

            // The live capture wave: motion is proof his voice is registered.
            if live && !convo.chatMode {
                VoiceWave(level: convo.inputLevel,
                          streaming: convo.micStreaming,
                          muted: !convo.micOn,
                          connecting: convo.state == .connecting)
            }

            Text(convo.status)
                .font(ScarletTheme.caption)
                .foregroundStyle(ScarletTheme.dim)
                .frame(minHeight: 20)

            // The mic she actually ended up on, only when it is NOT his pick.
            if let note = convo.micFallbackNote {
                Button { convo.micFallbackNote = nil } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "mic.badge.xmark")
                        Text(note)
                            .font(ScarletTheme.caption)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "xmark").font(.caption2).foregroundStyle(ScarletTheme.faint)
                    }
                    .foregroundStyle(ScarletTheme.warn)
                    .padding(12)
                    .background(ScarletTheme.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }

            // Her reply: always a real, readable, scrollable area.
            Transcript(lines: convo.transcript)
                .frame(minHeight: typeFocused ? 80 : 150, maxHeight: .infinity)
                .layoutPriority(1)
                .simultaneousGesture(TapGesture().onEnded { typeFocused = false })

            if live { liveControls }

            intakeBar
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
        // ONE source of truth for the typing pause: every way the keyboard
        // rises or falls flows through focus (the swipe-dismiss included).
        .onChange(of: typeFocused) { _, focused in
            if focused { convo.beginTyping() } else { convo.endTyping() }
        }
        .reportsModalPresence(showSettings || showDictate)
        .sheet(isPresented: $showSettings) { SettingsView().preferredColorScheme(.dark) }
        // Dictate rides the ONE allowed .fullScreenCover next to the one
        // .sheet (Mac Catalyst single-sheet rule).
        .fullScreenCover(isPresented: $showDictate) { DictateView() }
        // Auto-connect ONCE per app session: one press → talking.
        .onAppear {
            if convo.state == .idle && !convo.hasAutoStarted {
                convo.hasAutoStarted = true
                convo.start(token: TokenStore.token ?? "")
            }
        }
    }

    private func openDictate() {
        // One audio owner at a time (the double-tap crash rule).
        if convo.state != .idle { convo.end() }
        typeFocused = false
        showDictate = true
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 0) {
            Text("SCARLET")
                .font(.system(size: 14, weight: .semibold))
                .tracking(3.4)
                .foregroundStyle(ScarletTheme.gold)
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 19, weight: .light))
                    .foregroundStyle(ScarletTheme.dim)
                    .frame(width: ScarletTheme.hit, height: ScarletTheme.hit)
            }
            .accessibilityLabel("Settings")
        }
        .padding(.top, 6)
    }

    // MARK: Live controls (only while she is live)

    private var liveControls: some View {
        HStack(spacing: 10) {
            LiveToggle(icon: convo.micOn ? "mic" : "mic.slash",
                       label: convo.micOn ? "Mic on" : "Muted",
                       changed: !convo.micOn) { convo.toggleMic() }
            LiveToggle(icon: convo.speakerOn ? "speaker.wave.2" : "speaker.slash",
                       label: convo.speakerOn ? "Her voice" : "Silent",
                       changed: !convo.speakerOn) { convo.toggleSpeaker() }
            LiveToggle(icon: convo.loudspeaker ? "speaker.wave.3" : "ear",
                       label: convo.loudspeaker ? "Speaker" : "Earpiece",
                       changed: !convo.loudspeaker) { convo.toggleLoudspeaker() }
            Spacer(minLength: 4)
            Button { convo.end() } label: {
                Text("End")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(height: ScarletTheme.hit)
                    .background(Capsule().fill(ScarletTheme.bad.opacity(0.85)))
            }
            .accessibilityLabel("End the conversation")
        }
    }

    // MARK: The one intake bar

    private var hasText: Bool { !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var intakeBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            AttachToScarletButton(convo: convo, compact: true)

            TextField("Ask Scarlet…", text: $typed, axis: .vertical)
                .font(ScarletTheme.body)
                .foregroundStyle(ScarletTheme.text)
                .lineLimit(1...5)
                .focused($typeFocused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(minHeight: 48)
                .background(ScarletTheme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(typeFocused ? ScarletTheme.gold.opacity(0.5) : ScarletTheme.line, lineWidth: 1))
                // The guaranteed exit above the keyboard: Done plus live
                // Mic/Voice toggles, so muted mic + muted voice + open
                // keyboard can never trap him (the reinstall dead end).
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Button { convo.toggleMic() } label: {
                            Image(systemName: convo.micOn ? "mic" : "mic.slash")
                        }
                        Button { convo.toggleSpeaker() } label: {
                            Image(systemName: convo.speakerOn ? "speaker.wave.2" : "speaker.slash")
                        }
                        Spacer()
                        Button("Done") { typeFocused = false }
                            .fontWeight(.semibold)
                    }
                }

            primaryButton
        }
    }

    /// Send when there is text; otherwise the mic: tap to talk (or, while
    /// live, to mute and unmute), hold to dictate.
    @ViewBuilder
    private var primaryButton: some View {
        if hasText {
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(ScarletTheme.bg)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(ScarletTheme.gold))
            }
            .accessibilityLabel("Send to Scarlet")
        } else {
            let muted = live && !convo.micOn
            Image(systemName: muted ? "mic.slash" : "mic")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(live ? ScarletTheme.bg : ScarletTheme.gold)
                .frame(width: 48, height: 48)
                .background(Circle().fill(live ? (muted ? ScarletTheme.warn : ScarletTheme.gold)
                                               : ScarletTheme.goldDim))
                .overlay(Circle().stroke(ScarletTheme.gold.opacity(live ? 0 : 0.5), lineWidth: 1))
                .contentShape(Circle())
                .onTapGesture {
                    if convo.state == .idle {
                        convo.hasAutoStarted = true
                        convo.start(token: TokenStore.token ?? "")
                    } else {
                        convo.toggleMic()
                    }
                }
                .onLongPressGesture(minimumDuration: 0.45) { openDictate() }
                .accessibilityElement()
                .accessibilityLabel(live ? (muted ? "Unmute" : "Mute") : "Talk to Scarlet")
                .accessibilityHint("Hold to dictate")
                .accessibilityAddTraits(.isButton)
        }
    }

    private func send() {
        guard hasText else { return }
        convo.sendText(typed)
        typed = ""
    }
}

/// A small labelled toggle for the live row (mute, her voice, route).
/// A changed state is tinted warm amber, never gold (gold means live).
struct LiveToggle: View {
    var icon: String, label: String, changed: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 17, weight: .light))
                Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .frame(width: 66, height: ScarletTheme.hit + 6)
            .foregroundStyle(changed ? ScarletTheme.warn : ScarletTheme.text.opacity(0.85))
            .background(changed ? ScarletTheme.warn.opacity(0.14) : ScarletTheme.panel,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(changed ? ScarletTheme.warn.opacity(0.5) : ScarletTheme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Small building blocks

struct Orb: View {
    var active: Bool
    /// Live mic energy (0…1) while she's listening — the orb visibly reacts
    /// to IDO's voice, not just her own speech: glow and a subtle swell track
    /// what the mic is capturing in real time.
    var userLevel: Float = 0
    @State private var breathe = false
    var body: some View {
        let lift = CGFloat(min(1, max(0, userLevel)))
        Circle()
            .fill(RadialGradient(colors: [ScarletTheme.gold2,
                                          ScarletTheme.gold,
                                          Color(hex: 0x3A2E1F)],
                                 center: .init(x: 0.35, y: 0.3), startRadius: 4, endRadius: 110))
            .shadow(color: ScarletTheme.gold
                        .opacity(active ? 0.6 : 0.3 + 0.4 * lift),
                    radius: (active ? 40 : 22) + lift * 26)
            .scaleEffect((breathe ? 1.05 : 1.0) + lift * 0.06)
            .animation(.easeInOut(duration: active ? 0.6 : 2.2).repeatForever(autoreverses: true),
                       value: breathe)
            .animation(.linear(duration: 0.08), value: lift)
            .onAppear { breathe = true }
    }
}

/// The Wispr-Flow-style live capture wave, v2 (the build-218 version froze:
/// it advanced only when the level VALUE changed, so a dead audio path left
/// bars stuck mid-height, and room noise kept "silence" visibly wavy).
/// Now a 24 fps ticker drives the strip unconditionally:
///  - silence and room hum sit BELOW a display noise floor → truly flat line;
///  - real speech (even soft) rises above it → visible motion, boosted by a
///    perceptual curve so a quiet murmur still swings the bars;
///  - motion renders ONLY while the mic is genuinely streaming to the server
///    (`streaming`), so her own loudspeaker voice or a dead session can never
///    fake "your voice is being captured";
///  - muted = flat amber; reconnecting = dimmed flat.
struct VoiceWave: View {
    var level: Float
    var streaming: Bool
    var muted: Bool
    var connecting: Bool
    static let barCount = 36
    @State private var history: [CGFloat] = Array(repeating: 0, count: VoiceWave.barCount)
    private static let scarlet = ScarletTheme.gold
    private static let amber = ScarletTheme.warn
    private let ticker = Timer.publish(every: 1.0 / 24.0, on: .main, in: .common).autoconnect()

    @State private var phase: CGFloat = 0

    var body: some View {
        Canvas { ctx, size in
            let n = Self.barCount
            let midY = size.height / 2
            let step = size.width / CGFloat(n - 1)
            let color: Color = muted ? Self.amber : Self.scarlet
            let dotOpacity = muted ? 0.85 : (connecting ? 0.25 : 0.6)
            // Wispr Flow's grammar, mirrored: ONE row of very small dots.
            // Silence = a perfectly flat, thin dotted line. Voice = each dot
            // rides a travelling waveform whose height tracks the captured
            // level sample-by-sample — the line literally moves as he speaks,
            // as much or as little as his voice does.
            // 1-2-1 smoothing keeps the motion organic, never jagged.
            var amp = [CGFloat](repeating: 0, count: n)
            for i in 0..<n {
                let a = history[max(0, i - 1)], b = history[i], c = history[min(n - 1, i + 1)]
                amp[i] = (a + 2 * b + c) / 4 * (midY - 3)
            }
            var points = [CGPoint](repeating: .zero, count: n)
            for i in 0..<n {
                let x = CGFloat(i) * step
                let y = midY - amp[i] * sin(CGFloat(i) * 0.75 + phase)
                points[i] = CGPoint(x: x, y: y)
            }
            // When the voice is strong enough, the dots connect into a live
            // line (Wispr's speaking state); the dots stay on top throughout.
            if (amp.max() ?? 0) > 2.5, !muted, !connecting {
                var line = Path()
                line.move(to: points[0])
                for i in 1..<n {
                    let mid = CGPoint(x: (points[i - 1].x + points[i].x) / 2,
                                      y: (points[i - 1].y + points[i].y) / 2)
                    line.addQuadCurve(to: mid, control: points[i - 1])
                }
                line.addLine(to: points[n - 1])
                ctx.stroke(line, with: .color(color.opacity(0.55)), lineWidth: 1.5)
            }
            let r: CGFloat = 1.3
            for p in points {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                         with: .color(color.opacity(dotOpacity)))
            }
        }
        .frame(height: 36)
        .onReceive(ticker) { _ in
            phase += 0.35   // the waveform travels, like Wispr's
            var v: CGFloat = 0
            if streaming && !muted {
                // Display noise floor at ~-52 dB: the room's hum stays a flat
                // dotted line, speech — even soft — moves it. pow 0.6 lifts
                // whispers into clearly visible motion.
                let raw = CGFloat(min(1, max(0, level)))
                let gated = raw < 0.14 ? 0 : (raw - 0.14) / 0.86
                v = pow(gated, 0.6)
            }
            var h = history
            h.removeFirst()
            h.append(v)
            history = h
        }
    }
}

struct Transcript: View {
    var lines: [Conversation.Line]
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(lines) { l in
                        Text(l.text)
                            .font(ScarletTheme.body)
                            .foregroundStyle(l.fromHer ? ScarletTheme.text : ScarletTheme.dim)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(l.id)
                    }
                }.padding(14)
            }
            .background(ScarletTheme.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: ScarletTheme.tileRadius, style: .continuous))
            // Dragging the transcript pulls the keyboard down with it —
            // the same escape iMessage teaches every thumb.
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: lines.count) { _, _ in
                if let last = lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
    }
}

struct RoundControl: View {
    var icon: String, label: String, off: Bool, action: () -> Void
    // A control in its non-default state (mic/voice muted, output on earpiece,
    // keyboard open) is tinted AMBER — a distinct "heads-up / changed" cue that
    // is deliberately NOT the scarlet primary color (which means active/live on
    // the Start button, orb and send arrow), so a muted Mic no longer reads as
    // "live".
    private static let amber = Color(red: 0.96, green: 0.62, blue: 0.22)
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18))
                Text(label).font(.system(size: 9, weight: .semibold)).tracking(0.5)
            }
            .frame(width: 62, height: 62)
            .foregroundStyle(off ? Self.amber : .white)
            .background((off ? Self.amber.opacity(0.16) : .white.opacity(0.07)), in: Circle())
            .overlay(Circle().stroke(off ? Self.amber.opacity(0.6) : .white.opacity(0.16), lineWidth: 1))
        }
    }
}
