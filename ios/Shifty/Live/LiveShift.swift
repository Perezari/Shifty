import ActivityKit
import Foundation
import UIKit
import UserNotifications
import WidgetKit

/// Does an action for Siri, the Shortcuts app, the Action button, the Control Center, the widgets and the
/// Live Activity on the app's store, and brings iCloud, the Live Activity, the notifications and the
/// widgets along before it answers: the app may have been woken in the background for it, and goes back
/// to sleep once it is done.
@MainActor
enum ShiftActions {
    /// `date`: when an end is to be, instead of now (the place's question of the leaving, endTime).
    static func run(_ action: ShiftAction, at date: Date? = nil) async -> String {
        let store = ShiftStore.shared
        let message = apply(action, to: store, at: date)
        ICloud.start(store)
        ICloud.syncNow()
        // the icon's quick actions too, for the shift's state now
        QuickActions.update(store)
        await LiveShift.apply(store)
        return message
    }

    /// When the iPhone left the workplace, as the end of the shift the question asked about: while it runs, after its
    /// start and its breaks, and not ahead of now; else nil, for now.
    static func endTime(left: Date?, of shift: String?) -> Date? {
        guard let left, let running = ShiftStore.shared.active, running.id == shift, left <= Date() else { return nil }
        let last = running.breaks.map { $0.end ?? $0.start }.max() ?? running.start
        return left > max(last, running.start) ? left : nil
    }

    private static func apply(_ action: ShiftAction, to store: ShiftStore, at date: Date? = nil) -> String {
        switch action {
        case .start:
            if let running = store.active {
                return "כבר במשמרת מ־" + Format.clock(running.start) + "."
            }
            let shift = store.startShift()
            return "המשמרת התחילה ב־" + Format.clock(shift.start) + "."
        case .end:
            guard let ended = store.endShift(at: date ?? ShiftStore.now()) else { return "אין משמרת פעילה." }
            let b = Calc.breakdown(ended, store.settings, before: Calc.workedBefore(of: ended, in: store.shifts, store.settings))
            // a month's fixed pay's shift has no pay of its own
            guard !store.settings.isMonthly(ended) else { return "המשמרת הסתיימה: " + Format.hoursToHM(b.netHours) + " שעות." }
            return "המשמרת הסתיימה: " + Format.hoursToHM(b.netHours) + " שעות, " + Format.money(b.pay, store.settings.currency) + "."
        case .startBreak:
            guard let running = store.active else { return "אין משמרת פעילה." }
            if store.activeBreak(of: running) != nil { return "כבר בהפסקה." }
            store.startBreak()
            return "ההפסקה התחילה."
        case .endBreak:
            guard let running = store.active, store.activeBreak(of: running) != nil else { return "אין הפסקה פעילה." }
            store.endBreak()
            return "ההפסקה הסתיימה."
        case .toggleShift:
            let next: ShiftAction = store.active == nil ? .start : .end
            return apply(next, to: store)
        case .toggleBreak:
            guard let running = store.active else { return "אין משמרת פעילה." }
            let next: ShiftAction = store.activeBreak(of: running) == nil ? .startBreak : .endBreak
            return apply(next, to: store)
        }
    }
}

/// The running shift outside the app, in step with the store after each change, here or from iCloud: its
/// Live Activity on the Lock Screen and in the Dynamic Island, its notifications, the widgets and the
/// Control Center's switch.
@MainActor
enum LiveShift {
    private static var pending: Task<Void, Never>?
    private static var last: Task<Void, Never>?

    /// After a change on screen: a moment later, once for a run of changes (a wage being typed).
    static func refresh(_ store: ShiftStore) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await apply(store)
        }
    }

    /// At once, and one after another, so that two changes close together never start two activities.
    static func apply(_ store: ShiftStore) async {
        let previous = last
        let task = Task {
            await previous?.value
            await updateActivity(store)
            await Alerts.schedule(store)
            WidgetCenter.shared.reloadAllTimelines()
            ControlCenter.shared.reloadAllControls()
        }
        last = task
        await task.value
    }

    /// The running shift now, for its Live Activity.
    static func state(_ store: ShiftStore, _ shift: Shift, at now: Date = Date()) -> ShiftActivityAttributes.ContentState {
        let status = Calc.nowStatus(store.shifts, store.settings, active: shift, at: now.ms)
        let place = store.settings.effective(for: shift)
        var goalAt: Date? = nil
        if let finish = status.finishMs { goalAt = Date(ms: finish) }
        return ShiftActivityAttributes.ContentState(workingSince: Date(ms: now.ms - status.netMs), goalAt: goalAt,
                                                    breakSince: status.activeBreak?.start, worked: status.netMs / 1000,
                                                    goalHours: status.goal, start: shift.start,
                                                    workplace: place.workplaceName, dark: dark(store.settings),
                                                    breaks: place.autoBreakMinutes == 0)
    }

    /// Whether the Lock Screen's activity is dark: as Shifty looks, by its setting or by the iPhone's. iOS
    /// draws it light or dark by the wallpaper, and a light one stayed light with the iPhone dark.
    static func dark(_ settings: Settings) -> Bool {
        switch settings.theme {
        case "dark": true
        case "light": false
        default: iPhoneDark
        }
    }

    /// The iPhone's appearance, from the app's screen; woken in the background without one, as it was last.
    private static var iPhoneDark: Bool {
        let key = "iPhoneDark"
        let scene = UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene
        guard let style = scene?.screen.traitCollection.userInterfaceStyle, style != .unspecified else {
            return UserDefaults.standard.bool(forKey: key)
        }
        UserDefaults.standard.set(style == .dark, forKey: key)
        return style == .dark
    }

    /// Starts the running shift's activity, updates it, or ends it; and ends any of a shift no longer running, and a
    /// second one of the same shift's. One a workplace's server started, before the app heard of its shift, brings the
    /// shift here first (Webhook.adopt).
    private static func updateActivity(_ store: ShiftStore) async {
        Webhook.adopt(store)
        let activities = Activity<ShiftActivityAttributes>.activities
        guard let shift = store.active else {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return
        }
        let state = Self.state(store, shift)
        // past the goal the activity shows it reached, without a change
        let content = ActivityContent(state: state, staleDate: state.goalAt)
        let current = activities.first(where: { $0.attributes.shiftID == shift.id })
        if let current {
            await current.update(content)
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            let attributes = ShiftActivityAttributes(shiftID: shift.id, start: shift.start,
                                                     workplace: store.settings.effective(for: shift).workplaceName)
            _ = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        }
        for other in activities where other.id != current?.id {
            await other.end(nil, dismissalPolicy: .immediate)
        }
    }
}

/// The notifications, on the device: of the running shift, the day's goal reached, the second tier of
/// overtime, six hours on end without a break, and a shift still open after twelve hours; and each pay
/// period's summary, on the morning after it ends. Planned again after each change; asked for at the first.
@MainActor
enum Alerts {
    /// Whether the shift's are on (Settings), and the break's reminder and the period's summary: each on by
    /// default.
    static let key = "shiftAlerts"
    static let breakKey = "breakReminder"
    static let summaryKey = "periodSummary"
    private static let ids = ["shifty.goal", "shifty.overtime", "shifty.open", "shifty.break"]
    private static let summaryPrefix = "shifty.summary."

    static var enabled: Bool {
        on(key)
    }

    private static func on(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    static func schedule(_ store: ShiftStore) async {
        let center = UNUserNotificationCenter.current()
        let summaries = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(summaryPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids + summaries)
        let now = Date()
        var planned: [Planned] = []
        if enabled, let shift = store.active { planned += plan(store, shift, now: now) }
        if on(summaryKey) { planned += periodSummaries(store, now: now) }
        guard !planned.isEmpty, await allowed() else { return }
        for item in planned {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            if let category = item.category { content.categoryIdentifier = category }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, item.date.timeIntervalSinceNow), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: trigger))
        }
    }

    private struct Planned {
        let id: String
        let date: Date
        let title: String
        let body: String
        var category: String? = nil
    }

    /// The pay period's summary on the morning after it ends, and the one before's while that morning is
    /// still ahead (a shift started early on a period's first day plans them again before it).
    private static func periodSummaries(_ store: ShiftStore, now: Date) -> [Planned] {
        let s = store.settings
        return [-1, 0].compactMap { offset -> Planned? in
            let range = Calc.period(around: now, monthStartDay: s.monthStartDay, offset: offset)
            let next = LocalTime.parts(range.end)
            let morning = LocalTime.date(next.year, next.month0, next.day, 9)
            let totals = Calc.periodTotals(store.shifts, s, range: range, asOf: now.ms)
            guard morning > now, totals.total > 0 else { return nil }
            let hours = Format.hoursToHM(totals.netHours)
            var body = "\(hours) שעות · \(Format.moneyShort(totals.total, s.currency)) ברוטו"
            // and the net pay
            body += " · כ־" + Format.moneyShort(Calc.periodNet(store.shifts, s, range: range, asOf: now.ms, projected: false).net, s.currency) + " נטו"
            return Planned(id: summaryPrefix + LocalTime.dayKey(range.start), date: morning, title: "סיכום " + Calc.periodTitle(range), body: body)
        }
    }

    private static func plan(_ store: ShiftStore, _ shift: Shift, now: Date) -> [Planned] {
        let s = store.settings
        // the shift's workplace's rules: its overtime and its automatic break
        let rules = s.effective(for: shift)
        let status = Calc.nowStatus(store.shifts, s, active: shift, at: now.ms)
        var planned: [Planned] = []
        // its place in its day and week, where overtime is counted as the law does
        let before = Calc.workedBefore(of: shift, in: store.shifts, s, asOf: now.ms)
        // the goal and the overtime move with a break: they are planned again when it ends
        if status.activeBreak == nil, let finish = status.finishMs {
            let b = Calc.breakdown(shift, s, asOf: finish, before: before)
            // a month's fixed pay's shift has no pay of its own
            let pay = s.isMonthly(shift) ? "" : Format.money(b.pay, s.currency) + " · "
            planned.append(Planned(id: "shifty.goal", date: Date(ms: finish), title: "🎯 הגעת ליעד היומי",
                                   body: Format.hoursToHM(b.netHours) + " שעות · " + pay + "מעכשיו שעות נוספות"))
            // Shabbat and holidays have overtime too, where the law's count is set; the day's first tier may be part gone
            let firstTier = rules.lawOvertime ? max(0, rules.overtime1Hours - (before?.dayOvertime ?? 0)) : rules.overtime1Hours
            if (!shift.isHoliday || rules.lawOvertime) && firstTier > 0 && rules.overtime2Mult != rules.overtime1Mult {
                let percent = Format.percent(shift.isHoliday ? rules.holidayMult + rules.overtime2Mult - 1 : rules.overtime2Mult)
                planned.append(Planned(id: "shifty.overtime", date: Date(ms: finish + firstTier * Calc.hour),
                                       title: "⏱️ " + Format.hoursToHM(firstTier) + " שעות נוספות",
                                       body: "מעכשיו כל שעה ב־\(percent)."))
            }
        }
        // six hours on end without a break, from the start or from the last break's end; none where the workplace
        // takes an automatic break, as no break is pressed there
        if on(breakKey) && status.activeBreak == nil && rules.autoBreakMinutes == 0 {
            let since = max(shift.start, shift.breaks.compactMap(\.end).max() ?? shift.start)
            planned.append(Planned(id: "shifty.break", date: since.addingTimeInterval(6 * 3600), title: "⏸️ שש שעות ברצף",
                                   body: "זה זמן טוב לעצור להפסקה.", category: Place.breakCategory))
        }
        planned.append(Planned(id: "shifty.open", date: shift.start.addingTimeInterval(12 * 3600), title: "המשמרת עדיין פתוחה",
                               body: "התחלת ב־" + Format.clock(shift.start) + ". אם סיימת, אפשר לסיים אותה מהמסך הנעול או במר משמרת."))
        return planned.filter { $0.date > now }
    }

    /// Asks once; the answer stands after.
    static func allowed() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default:
            return false
        }
    }
}
