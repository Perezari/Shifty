import SwiftUI
import UserNotifications

@main
struct ShiftyApp: App {
    /// The icon's quick actions reach the app through its delegate (Live/QuickActions.swift).
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store: ShiftStore

    init() {
        #if DEBUG
        if let screen = Screenshot.current {
            _store = State(initialValue: ShiftStore.demo(screen))
            return
        }
        #endif
        _store = State(initialValue: ShiftStore.shared)
        // the notifications' buttons, and the workplace watched: here, as the app may be launched in the
        // background for them
        UNUserNotificationCenter.current().delegate = Notifications.shared
        Place.registerCategories()
        Place.shared.start()
        // a shift started or ended, by a button anywhere, sent where its workplace sends to a server; the addresses in
        // the keychain, also those 1.10's first builds kept elsewhere
        Webhook.moveAddresses()
        ShiftStore.shared.onStartOrEnd = { Webhook.send($0, ShiftStore.shared) }
        // a shift started after arriving at a workplace whose server watches the clock there takes the id its Live
        // Activity would carry (Live/AttendanceSync.swift)
        ShiftStore.shared.givenID = { Webhook.givenID(for: $0) }
        let firstSetup = Welcome.due(ShiftStore.shared)
        Opening.shared.arm(firstSetup: firstSetup)
        SeenNews.arm(firstSetup: firstSetup)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "he_IL"))
                // in SwiftWin's build alone, which has no asset catalog (Theme.swift)
                .accentWithoutCatalog()
        }
    }
}

/// The app's tabs.
enum AppTab: Hashable {
    case now, shifts, calendar, settings

    /// Its name on the tab bar, and on the speed's strip.
    var name: String {
        switch self {
        case .now: "עכשיו"
        case .shifts: "משמרות"
        case .calendar: "לוח"
        case .settings: "הגדרות"
        }
    }
}

/// The tabs: the running shift, the shifts by period, the period's calendar, and settings. Built with
/// the iOS 26 SDK, the tab bar is Liquid Glass and floats over the content.
struct RootView: View {
    @Environment(ShiftStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(CardLook.key) private var glassCards = false
    @AppStorage(Perf.key) private var measuring = false
    @State private var tab: AppTab = .now
    /// The first setup (Welcome), at the first launch.
    @State private var welcoming = false

    /// The look chosen in the settings: the iPhone's, light or dark.
    private var scheme: ColorScheme? {
        switch store.settings.theme {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    /// iCloud and the Live Activity, but not for the screenshots' made-up shifts.
    private var syncs: Bool {
        #if DEBUG
        return Screenshot.current == nil
        #else
        return true
        #endif
    }

    /// The tab chosen, timed on the speed's strip from the tap to its first frame.
    private var selection: Binding<AppTab> {
        Binding {
            tab
        } set: { chosen in
            Perf.event(chosen.name)
            tab = chosen
        }
    }

    var body: some View {
        TabView(selection: selection) {
            Tab("עכשיו", systemImage: "timer", value: AppTab.now) {
                NowView()
            }
            Tab("משמרות", systemImage: "list.bullet", value: AppTab.shifts) {
                NavigationStack {
                    ShiftsView()
                }
            }
            Tab("לוח", systemImage: "calendar", value: AppTab.calendar) {
                NavigationStack {
                    CalendarView()
                }
            }
            Tab("הגדרות", systemImage: "gearshape", value: AppTab.settings) {
                NavigationStack {
                    SettingsView()
                }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        // a long press lifts a shift, a day or a button over the tabs, the tab bar blurred too (Lift.swift)
        .liftHost()
        // at a launch, the opening (Opening.swift)
        .overlay {
            OpeningCover()
        }
        // a shift or a vacation day to add, from the icon's quick actions
        .sheet(item: Bindable(QuickActions.shared).adding) { adding in
            switch adding {
            case .shift:
                ShiftEditor(shift: nil, day: nil)
                    .environment(store)
            case .vacation:
                DayOffSheet(type: .vacation)
                    .environment(store)
            }
        }
        .onChange(of: QuickActions.shared.shiftActions) { _, _ in
            tab = .now
        }
        // an opening played again from the settings: on the Now screen, under its cover, and back (OpeningPicker.swift)
        .onChange(of: OpeningPreview.shared.onNow) { _, on in
            tab = on ? AppTab.now : AppTab.settings
        }
        // the first setup: into the app after it, a shift started or not, or to the settings to restore a backup
        .fullScreenCover(isPresented: $welcoming) {
            Welcome { finish in
                welcoming = false
                switch finish {
                case .start:
                    tab = .now
                    Task { _ = await ShiftActions.run(.start) }
                case .restore:
                    tab = .settings
                case .app:
                    tab = .now
                }
            }
            .environment(store)
        }
        // shifts from iCloud, of an earlier install: the app is set up already
        .onChange(of: store.records.isEmpty) { _, empty in
            guard !empty, welcoming else { return }
            UserDefaults.standard.set(true, forKey: Welcome.doneKey)
            welcoming = false
        }
        // what is new, by itself once after an update (WhatsNew.swift)
        .modifier(NewsGate(held: welcoming || QuickActions.shared.adding != nil))
        .environment(\.glassCards, glassCards)
        .overlay(alignment: .top) {
            if measuring {
                PerfStrip()
            }
        }
        .onChange(of: measuring, initial: true) { _, on in
            Perf.shared.run(on)
        }
        .preferredColorScheme(scheme)
        .modifier(LockGate())
        .task {
            QuickActions.update(store)
            // at the first launch, the setup over the tabs from the first frame, not sliding up
            if Welcome.due(store) {
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { welcoming = true }
            }
            guard syncs else { return }
            ICloud.start(store)
            LiveShift.refresh(store)
            // what the attendance system recorded, where a workplace's server tells it
            Webhook.watchTokens(store)
            Webhook.sync(store)
        }
        .onChange(of: phase) { _, now in
            // coming back may bring another device's changes; leaving sends this device's at once
            if syncs && now != .inactive { ICloud.syncNow() }
            // and the Lock Screen's activity is drawn again, in the iPhone's light or dark of now; and what the
            // attendance system recorded since is brought here
            if syncs && now == .active {
                LiveShift.refresh(store)
                Webhook.sync(store)
            }
        }
        // each change, here, from iCloud or from a button outside the app, reaches the Lock Screen,
        // the Dynamic Island, the notifications and the widgets
        .onChange(of: store.records) { _, _ in
            QuickActions.update(store)
            if syncs { LiveShift.refresh(store) }
        }
        .onChange(of: store.settings) { _, _ in
            QuickActions.update(store)
            if syncs { LiveShift.refresh(store) }
        }
        // the iPhone turned light or dark: the Lock Screen's activity with it
        .onChange(of: colorScheme) { _, _ in
            if syncs { LiveShift.refresh(store) }
        }
        // a widget or the Live Activity opens the app on the running shift
        .onOpenURL { _ in
            Opening.shared.skip()
            tab = .now
        }
        .onAppear {
            #if DEBUG
            if let screen = Screenshot.current {
                tab = screen.tab
            }
            #endif
        }
    }
}

enum AppInfo {
    /// The app's pages on the web (the repository shifty-app, on GitHub Pages), which App Store Connect asks
    /// for and the settings link to.
    static let support = URL(string: "https://perezari.github.io/shifty-app/")!
    static let privacy = URL(string: "https://perezari.github.io/shifty-app/privacy.html")!
    /// The address the support page gives.
    static let email = "ari.perez25.06@gmail.com"

    /// A mail to it (Settings › שליחת משוב), with the app's version, the iOS version and the iPhone's model under
    /// the space to write in, and nothing of the shifts or the pay.
    @MainActor
    static var feedback: URL {
        var mail = URLComponents()
        mail.scheme = "mailto"
        mail.path = email
        mail.queryItems = [
            URLQueryItem(name: "subject", value: "משוב על מר משמרת"),
            URLQueryItem(name: "body", value: "\n\n\n—\nמר משמרת \(version)\niOS \(UIDevice.current.systemVersion)\n\(model)"),
        ]
        return mail.url ?? URL(string: "mailto:" + email)!
    }

    /// The iPhone's model, as "iPhone18,1".
    private static var model: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// "1.0 (263011530)": the version, and the build, which is the time it was built.
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "\(short) (\(build))"
    }
}
