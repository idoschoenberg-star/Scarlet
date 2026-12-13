import SwiftUI

/// The app's places, ordered by Ido's actual use (redesign of 2026-12-13).
///
/// The evidence behind the order (60 days to 2026-12-13): 741 voice sessions
/// from the app, about 2,100 drafts written or reviewed (WhatsApp 1,088,
/// Amwell email 607, Gmail 287, LinkedIn 160), 106 typed messages; every
/// other section was opened about once a day or less (the app-api request
/// log for the week to 2026-12-13). So the app is built around three
/// places he lives in, Scarlet (talk and the one intake bar), Needs me
/// (drafts and work waiting on him) and Home, plus Everything else in
/// order of use. On the iPhone those four are the bottom bar (his card
/// choice of 2026-12-13); on iPad and Mac they head the sidebar.
enum ScarletSection: String, CaseIterable, Identifiable, Hashable {
    // The three places he lives in.
    case now, talk, people, home, needs
    // Everything else, most used first.
    case inbox, chats, calendar, library, travel, estate, finance, shopping,
         health, desk, journal, active, news, music, photos
    case settings

    var id: String { rawValue }

    /// The places that head the sidebar and own a tab on the phone.
    static let primary: [ScarletSection] = [.now, .talk, .people, .home]
    /// Everything else, in order of use; Settings last.
    static let rest: [ScarletSection] = [
        .inbox, .needs, .chats, .calendar, .library, .travel, .estate, .finance,
        .shopping, .health, .desk, .journal, .active, .news, .music,
        // .photos left the navigation 2026-12-13 (Ido: "photos that don't
        // connect to anything"); the screen stays in code, unreachable.
    ]

    var title: String {
        switch self {
        case .now: return "Now"
        case .talk: return "Scarlet"
        case .people: return "People"
        case .needs: return "Drafts"
        case .home: return "Home"
        case .inbox: return "Mail"
        case .chats: return "Chats"
        case .calendar: return "Calendar"
        case .library: return "Library"
        case .travel: return "Travel"
        case .estate: return "Estate"
        case .finance: return "Finance"
        case .shopping: return "Shopping"
        case .health: return "Health"
        case .desk: return "Reminders"
        case .journal: return "Journal"
        case .active: return "Working on"
        case .news: return "News"
        case .music: return "Music"
        case .photos: return "Photos"
        case .settings: return "Settings"
        }
    }

    /// One plain line under the tile: what is in there.
    var subtitle: String {
        switch self {
        case .now: return "What needs you, ranked"
        case .talk: return "Talk, dictate or type"
        case .people: return "People and promises"
        case .needs: return "Drafts you parked"
        case .home: return "Rooms, lights, music"
        case .inbox: return "Amwell email"
        case .chats: return "WhatsApp, Teams, iMessage, Gmail"
        case .calendar: return "Your day and week"
        case .library: return "Reports and briefs"
        case .travel: return "Trips and passes"
        case .estate: return "Repairs, suppliers, bills"
        case .finance: return "Spending and open items"
        case .shopping: return "Buy again, lists"
        case .health: return "Your numbers"
        case .desk: return "Reminders and notes"
        case .journal: return "Your story, to review"
        case .active: return "What Scarlet is doing"
        case .news: return "Today's news"
        case .music: return "Spotify"
        case .photos: return "Pictures she made"
        case .settings: return "Voice, devices, sign in"
        }
    }

    /// Line-drawn symbols, like the Mac Home app's icons (never `.fill`).
    var icon: String {
        switch self {
        case .now: return "scope"
        case .talk: return "waveform"
        case .people: return "person.2"
        case .needs: return "doc.text"
        case .home: return "house"
        case .inbox: return "envelope"
        case .chats: return "bubble.left.and.bubble.right"
        case .calendar: return "calendar"
        case .library: return "books.vertical"
        case .travel: return "airplane"
        case .estate: return "wrench.and.screwdriver"
        case .finance: return "creditcard"
        case .shopping: return "bag"
        case .health: return "heart"
        case .desk: return "checklist"
        case .journal: return "book.closed"
        case .active: return "dot.radiowaves.left.and.right"
        case .news: return "newspaper"
        case .music: return "music.note"
        case .photos: return "photo.on.rectangle"
        case .settings: return "gearshape"
        }
    }

    /// ⌘ shortcut on a hardware keyboard (iPad, Mac), digits by use.
    var shortcutKey: KeyEquivalent {
        switch self {
        case .now: return "1"
        case .talk: return "2"
        case .people: return "e"
        case .needs: return "g"
        case .home: return "3"
        case .inbox: return "4"
        case .chats: return "5"
        case .calendar: return "6"
        case .library: return "7"
        case .travel: return "8"
        case .estate: return "9"
        case .settings: return "0"
        case .finance: return "m"
        case .shopping: return "b"
        case .health: return "h"
        case .desk: return "d"
        case .journal: return "j"
        case .active: return "a"
        case .news: return "n"
        case .music: return "u"
        case .photos: return "p"
        }
    }

    /// The legacy shell name RootView's desk-focus guard compares with
    /// ("talk" is the only value it tests).
    var shellName: String { rawValue }
}

extension Notification.Name {
    /// Open a place from anywhere (a Needs me row, a menu item). `object` is
    /// a `ScarletSection` rawValue. Both shells answer it.
    static let scarletOpenSection = Notification.Name("scarletOpenSection")
}

enum ScarletNav {
    static func open(_ s: ScarletSection) {
        NotificationCenter.default.post(name: .scarletOpenSection, object: s.rawValue)
    }
}

/// The one place every section's view is built, for both shells, so the
/// phone and the iPad can never host a section differently.
struct SectionContent: View {
    let section: ScarletSection
    @ObservedObject var convo: Conversation

    var body: some View {
        switch section {
        case .now:
            NowView(convo: convo)
        case .people:
            PeopleView()
        case .talk:
            TalkView(convo: convo)
        case .needs:
            NeedsMeView(convo: convo)
        case .home:
            HomeSectionHost()
        case .inbox:
            InboxView().environmentObject(convo)
        case .journal:
            PersonalSurface(section: "journal", title: "Your journal", icon: "book.closed") {
                JournalView().environmentObject(convo)
            }
        case .active:
            ActiveView().environmentObject(convo)
        case .calendar:
            CalendarView().environmentObject(convo)
        case .chats:
            ChatsView().environmentObject(convo)
        case .photos:
            PersonalSurface(section: "photos", title: "Your photos", icon: "photo.on.rectangle") {
                PhotosView().environmentObject(convo)
            }
        case .music:
            MusicView().environmentObject(convo)
        case .news:
            NewsView()
        case .library:
            LibraryView().environmentObject(convo)
        case .health:
            PersonalSurface(section: "health", title: "Your health", icon: "heart") {
                HealthView().environmentObject(convo)
            }
        case .desk:
            DeskView().environmentObject(convo)
        case .estate:
            EstateView().environmentObject(convo)
        case .travel:
            TravelView().environmentObject(convo)
        case .shopping:
            ShoppingView().environmentObject(convo)
        case .finance:
            FinanceView().environmentObject(convo)
        case .settings:
            SettingsView(presentedAsSheet: false)
        }
    }
}

/// Which unread count a place wears; one store for tab bar, sidebar, tiles.
@MainActor
func scarletBadge(_ s: ScarletSection, counts: InboxCounts) -> Int {
    switch s {
    case .inbox: return counts.inboxBadge
    case .chats: return counts.chatsBadge
    default: return 0
    }
}
