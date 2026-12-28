import SwiftUI

/// What is new (Core/News.swift), as Apple's own such screens: the icon, and each novelty with its symbol. By itself
/// once after an update (NewsGate), with the versions since the last one seen; from Settings › מה חדש, all of them.
struct WhatsNew: View {
    let versions: [News.Version]
    /// The button that closes it.
    let button: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 10) {
                    AppIconImage(size: 76)
                        .shadow(color: .black.opacity(0.18), radius: 9, y: 6)
                        .padding(.bottom, 8)
                    Text("מה חדש במר משמרת")
                        .font(.largeTitle.weight(.bold))
                        .multilineTextAlignment(.center)
                    if versions.count == 1, let only = versions.first {
                        Text("גרסה \(only.version)")
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 34) {
                        ForEach(versions) { entry in
                            VStack(alignment: .leading, spacing: 22) {
                                if versions.count > 1 {
                                    Text("גרסה \(entry.version)")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .accessibilityAddTraits(.isHeader)
                                }
                                ForEach(entry.items, id: \.self) { item in
                                    FeatureRow(symbol: item.symbol, title: item.title, text: item.text)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 26)
                    .padding(.horizontal, 8)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 48)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            Button {
                dismiss()
            } label: {
                Text(button)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .background(Color.appBackground.ignoresSafeArea())
    }
}

/// The news already seen, on this iPhone.
enum SeenNews {
    /// The version they were last seen in.
    private static let key = "newsSeenVersion"

    private static var current: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// At the app's launch: to an app just installed, which opens on the first setup, nothing is new.
    static func arm(firstSetup: Bool) {
        if firstSetup { markSeen() }
    }

    static var fresh: [News.Version] {
        #if DEBUG
        // the screenshots show no news but on its own screen
        if let screen = Screenshot.current {
            return screen == .news ? News.fresh(seen: nil, current: current) : []
        }
        #endif
        return News.fresh(seen: UserDefaults.standard.string(forKey: key), current: current)
    }

    static func markSeen() {
        UserDefaults.standard.set(current, forKey: key)
    }
}

/// Over the tabs: the news by themselves, once after an update, when the app is in front, unlocked, and its opening
/// over. A sheet would come up over the lock's cover, so it waits for it (`appLocked`, set by LockGate around this).
struct NewsGate: ViewModifier {
    /// Something else is on the screen, or on its way: the first setup, or a quick action's sheet.
    let held: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.appLocked) private var locked
    @State private var versions: [News.Version] = []
    @State private var shown = false

    private var ready: Bool {
        phase == .active && !locked && !held && Opening.shared.over
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $shown) {
                WhatsNew(versions: versions, button: "המשך")
                    // seen once it is really up: one that could not come up does at the next launch
                    .onAppear { SeenNews.markSeen() }
            }
            .task(id: ready) {
                guard ready, !shown else { return }
                let fresh = SeenNews.fresh
                guard !fresh.isEmpty else { return }
                // a moment on the screen itself, after the opening or the lock
                try? await Task.sleep(for: .seconds(0.6))
                guard !Task.isCancelled else { return }
                versions = fresh
                shown = true
            }
            // a quick action's sheet takes its place
            .onChange(of: held) { _, now in
                if now { shown = false }
            }
    }
}

/// Settings › מה חדש: every version's news.
struct WhatsNewRow: View {
    @State private var shown = false

    var body: some View {
        Button {
            shown = true
        } label: {
            Text("מה חדש")
                .foregroundStyle(.tint)
                .settingsRow()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $shown) {
            WhatsNew(versions: News.versions, button: "סיום")
        }
    }
}
