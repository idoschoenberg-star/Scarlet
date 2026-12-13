import SwiftUI
import UIKit

/// The one design language of the Scarlet app (redesign of 2026-12-13, Ido:
/// "closer to the design of the Scarlet Home Mac app ... white text over a
/// very dark or black screen, very minimalist, easy to read").
///
/// Every value here is taken from the Scarlet Home Mac app's page
/// (`desks/estate/home-bridge/ui.html` in base-, its `:root`), so the Home
/// section and every other section read as one app. New screens use these
/// tokens and components; nothing new hard-codes a color or a font size.
///
/// Type is sized for a small iPhone read in the morning by someone whose
/// eyesight matters (docs/IDO_DESIGN_GUIDE.md, durable directive 6): body
/// text never below 15 pt, the common reading size 19 pt; each size
/// stays fixed so layouts hold on the smallest phone.
enum ScarletTheme {
    // MARK: Colors (ui.html :root)
    static let bg        = Color(hex: 0x050505)   // --bg
    static let panel     = Color(hex: 0x151413)   // --panel-solid
    static let panelHi   = Color(hex: 0x1D1C1A)   // a pressed / raised panel
    static let line      = Color.white.opacity(0.08) // --line
    static let text      = Color(hex: 0xF6F2EC)   // --text
    static let dim       = Color(hex: 0xA39D94)   // --dim
    static let faint     = Color(hex: 0x6F6A63)   // --faint
    static let gold      = Color(hex: 0xD8B98A)   // --gold, the one accent
    static let gold2     = Color(hex: 0xF1DFC0)   // --gold-2, text on gold-dim
    static let goldDim   = Color(hex: 0xD8B98A).opacity(0.16) // --gold-dim
    static let warn      = Color(hex: 0xE8A25A)   // --warn (muted, changed)
    static let bad       = Color(hex: 0xFF6B6B)   // --bad (end, delete)

    // MARK: Shape
    static let tileRadius: CGFloat = 22           // --r
    static let rowRadius: CGFloat = 14
    static let hit: CGFloat = 44                  // minimum touch target

    // MARK: Type (small iPhone first, weak eyesight)
    static let title    = Font.system(size: 30, weight: .semibold, design: .default)
    static let headline = Font.system(size: 22, weight: .semibold)
    static let body     = Font.system(size: 19)
    static let bodyBold = Font.system(size: 19, weight: .semibold)
    static let label    = Font.system(size: 17, weight: .medium)
    static let caption  = Font.system(size: 15)
    static let eyebrow  = Font.system(size: 12, weight: .semibold)
}

extension Color {
    /// 0xRRGGBB literal, for the design tokens above.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

// MARK: - Screen backdrop

extension View {
    /// The black backdrop every screen sits on, edge to edge, dark scheme.
    func scarletScreen() -> some View {
        self
            .background(ScarletTheme.bg.ignoresSafeArea())
            .preferredColorScheme(.dark)
    }
}

// MARK: - Components

/// A small uppercase gold label over a group, like the Mac app's `.navh`.
struct ScarletSectionHeader: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(ScarletTheme.eyebrow)
                .tracking(2)
                .foregroundStyle(ScarletTheme.gold)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(ScarletTheme.caption)
                    .foregroundStyle(ScarletTheme.faint)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A rounded panel on the black backdrop (the Mac app's cards).
struct ScarletCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ScarletTheme.panel,
                        in: RoundedRectangle(cornerRadius: ScarletTheme.tileRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ScarletTheme.tileRadius, style: .continuous)
                .stroke(ScarletTheme.line, lineWidth: 1))
    }
}

/// The large rounded tile: line-drawn icon, label, state under the label.
/// `on` lights it in gold, as an active room or a live device does at home.
struct ScarletTile: View {
    let title: String
    var state: String? = nil
    let icon: String
    var on: Bool = false
    var badge: Int = 0
    /// A room photograph behind the tile (Home's room tiles). A dark
    /// gradient keeps the white label readable on any picture.
    var image: Image? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .light))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(on ? ScarletTheme.gold : ScarletTheme.text.opacity(0.85))
                    .frame(width: 32, height: 32, alignment: .leading)
                Spacer(minLength: 4)
                if badge > 0 {
                    Text(badge > 99 ? "99+" : "\(badge)")
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(ScarletTheme.bg)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(ScarletTheme.gold))
                }
            }
            Spacer(minLength: 14)
            Text(title)
                .font(ScarletTheme.label)
                .foregroundStyle(ScarletTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let state, !state.isEmpty {
                Text(state)
                    .font(ScarletTheme.caption)
                    .foregroundStyle(on ? ScarletTheme.gold2 : ScarletTheme.dim)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background {
            ZStack {
                (on ? ScarletTheme.goldDim : ScarletTheme.panel)
                if let image {
                    image.resizable().scaledToFill()
                    LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.78)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: ScarletTheme.tileRadius, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: ScarletTheme.tileRadius, style: .continuous)
            .stroke(on ? ScarletTheme.gold.opacity(0.45) : ScarletTheme.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: ScarletTheme.tileRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A pill chip (room switchers, filters), the Mac app's `.chip`.
struct ScarletChip: View {
    let title: String
    var selected: Bool = false
    var body: some View {
        Text(title)
            .font(.system(size: 16, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? ScarletTheme.gold2 : ScarletTheme.dim)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .background(Capsule().fill(selected ? ScarletTheme.goldDim : ScarletTheme.panel))
            .overlay(Capsule().stroke(selected ? ScarletTheme.gold.opacity(0.45) : ScarletTheme.line,
                                      lineWidth: 1))
            .contentShape(Capsule())
    }
}

/// A full-width list row on a panel: icon, title, detail, chevron.
struct ScarletRow: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var badge: Int = 0
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(ScarletTheme.gold)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(ScarletTheme.label)
                    .foregroundStyle(ScarletTheme.text)
                    .lineLimit(2)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(ScarletTheme.caption)
                        .foregroundStyle(ScarletTheme.dim)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if badge > 0 {
                Text(badge > 99 ? "99+" : "\(badge)")
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(ScarletTheme.gold2)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ScarletTheme.faint)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 60)
        .background(ScarletTheme.panel,
                    in: RoundedRectangle(cornerRadius: ScarletTheme.rowRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ScarletTheme.rowRadius, style: .continuous)
            .stroke(ScarletTheme.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: ScarletTheme.rowRadius, style: .continuous))
    }
}

// MARK: - UIKit chrome (tab bar, navigation bars)

extension ScarletTheme {
    /// Black bars with dim icons and a gold selection, app-wide. Called
    /// once from the App's init, before any bar is built.
    static func applyAppearance() {
        let gold = UIColor(red: 0xD8/255, green: 0xB9/255, blue: 0x8A/255, alpha: 1)
        let dim = UIColor(red: 0xA3/255, green: 0x9D/255, blue: 0x94/255, alpha: 1)
        let text = UIColor(red: 0xF6/255, green: 0xF2/255, blue: 0xEC/255, alpha: 1)
        let black = UIColor(red: 0x05/255, green: 0x05/255, blue: 0x05/255, alpha: 1)

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = black
        tab.shadowColor = UIColor.white.withAlphaComponent(0.08)
        for layout in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance,
                       tab.compactInlineLayoutAppearance] {
            layout.normal.iconColor = dim
            layout.normal.titleTextAttributes = [.foregroundColor: dim,
                                                 .font: UIFont.systemFont(ofSize: 12, weight: .medium)]
            layout.selected.iconColor = gold
            layout.selected.titleTextAttributes = [.foregroundColor: gold,
                                                   .font: UIFont.systemFont(ofSize: 12, weight: .semibold)]
            layout.normal.badgeBackgroundColor = gold
            layout.normal.badgeTextAttributes = [.foregroundColor: black]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = black
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: text]
        nav.largeTitleTextAttributes = [.foregroundColor: text]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = gold
    }
}

/// The primary action: a gold capsule with black text (white on gold is
/// too faint to read). Replaces `.borderedProminent` tinted gold.
struct ScarletPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(ScarletTheme.bg)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Capsule().fill(ScarletTheme.gold
                .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)))
            .contentShape(Capsule())
    }
}
