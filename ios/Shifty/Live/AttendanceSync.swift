import ActivityKit
import Foundation
import UIKit
import UserNotifications

/// What the employer's attendance system recorded, brought here from a workplace's server that tells it
/// (Core/Attendance.swift): from each of its answers; asked for on opening the app, on arriving at the workplace and on
/// leaving it; and from the notification the server wakes the app with once the clock at work records the time in,
/// beside the shift's Live Activity it starts with the id given ahead on arriving. Kept on this iPhone, as the sending
/// is: whether the server tells it and sends notifications, the iPhone's tokens for them, the arriving, what was
/// recorded of each shift (its day's detail), the pairs taken and when what was last brought here was read.
extension Webhook {
    /// What was recorded of each shift (Attendance.Recorded), this iPhone's.
    static let clockedKey = "webhookClocked"
    private static let readsKey = "webhookReads"
    private static let pushKey = "webhookPush"
    private static let takenKey = "webhookTaken"
    private static let asOfKey = "webhookAsOf"
    private static let arrivalKey = "webhookArrival"
    private static let deviceTokenKey = "pushDeviceToken"
    private static let startTokenKey = "pushStartToken"

    /// Whether a workplace's server tells what was recorded: it did, since its address was set.
    static func reads(_ place: String?) -> Bool {
        on(place) && UserDefaults.standard.bool(forKey: Place.key(readsKey, place))
    }

    /// Whether it sends notifications through Apple, as it last said.
    static func pushes(_ place: String?) -> Bool {
        on(place) && UserDefaults.standard.bool(forKey: Place.key(pushKey, place))
    }

    /// What an answer told of the server: that it tells what was recorded, and whether it sends notifications.
    static func heard(_ answer: Reply, _ place: String?) {
        let defaults = UserDefaults.standard
        if answer.attendance != nil { defaults.set(true, forKey: Place.key(readsKey, place)) }
        if let push = answer.push { defaults.set(push, forKey: Place.key(pushKey, place)) }
    }

    /// Another address, or none: nothing heard from it yet.
    static func unheard(_ place: String?) {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Place.key(readsKey, place))
        defaults.removeObject(forKey: Place.key(pushKey, place))
        defaults.removeObject(forKey: Place.key(asOfKey, place))
        if let kept = arrival(), kept.place == place { keepArrival(nil) }
    }

    // MARK: The tokens

    /// The iPhone's token for Apple's notifications, as iOS gives it at each launch (AppDelegate).
    static func keepDeviceToken(_ token: Data) {
        UserDefaults.standard.set(hex(token), forKey: deviceTokenKey)
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    /// The tokens iOS gave, for a server that sends notifications; none in a build without them (SwiftWin's).
    static func pushTokens() -> Tokens? {
        let defaults = UserDefaults.standard
        let device = defaults.string(forKey: deviceTokenKey), start = defaults.string(forKey: startTokenKey)
        guard device != nil || start != nil else { return nil }
        #if DEBUG
        return Tokens(device: device, start: start, environment: "sandbox")
        #else
        return Tokens(device: device, start: start, environment: "production")
        #endif
    }

    /// The tokens sent with a workplace's sending: to a server that said it sends notifications.
    static func tokens(for place: String?) -> Tokens? {
        pushes(place) ? pushTokens() : nil
    }

    @MainActor private static var watching = false

    /// From the app's start on: the token that starts the shift's Live Activity from a server, kept as iOS gives it; and
    /// each activity started, the server's too, brought in step with the store at once (LiveShift).
    @MainActor
    static func watchTokens(_ store: ShiftStore) {
        guard !watching else { return }
        watching = true
        Task { @MainActor in
            for await token in Activity<ShiftActivityAttributes>.pushToStartTokenUpdates {
                UserDefaults.standard.set(hex(token), forKey: startTokenKey)
            }
        }
        Task { @MainActor in
            for await _ in Activity<ShiftActivityAttributes>.activityUpdates {
                await LiveShift.apply(store)
            }
        }
    }

    // MARK: Arriving

    /// Arriving at a workplace, kept until leaving it: the id given ahead to the shift there.
    struct Arrival: Codable, Equatable {
        var place: String?
        var id: String
        var at: Date
    }

    static func arrival() -> Arrival? {
        guard let data = UserDefaults.standard.data(forKey: arrivalKey) else { return nil }
        return try? JSONDecoder().decode(Arrival.self, from: data)
    }

    private static func keepArrival(_ arrival: Arrival?) {
        if let arrival, let data = try? JSONEncoder().encode(arrival) {
            UserDefaults.standard.set(data, forKey: arrivalKey)
        } else {
            UserDefaults.standard.removeObject(forKey: arrivalKey)
        }
    }

    /// The id given ahead to the next shift at a workplace, the arriving there of the last 14 hours's (ShiftStore.givenID):
    /// a shift started here takes the one the server's Live Activity would carry.
    static func givenID(for place: String?) -> String? {
        guard let kept = arrival(), kept.place == place,
              Date().timeIntervalSince(kept.at) < Attendance.runsHours * 3600 else { return nil }
        return kept.id
    }

    /// Arrived at a workplace whose server tells what was recorded: an id given ahead to the shift, and the server asked
    /// to watch for the time in, with what the Live Activity it starts on finding it is to show. Whether the server
    /// answered; where not, the place asks its question as before.
    @MainActor
    static func arrive(_ place: String?, _ store: ShiftStore) async -> Bool {
        guard let url = address(of: place) else { return false }
        let now = Date()
        let id = ShiftStore.newID()
        keepArrival(Arrival(place: place, id: id, at: now))
        var shift = Shift(id: id, start: now)
        shift.workplaceId = place
        let errand = Errand()
        defer { errand.end() }
        let answer = await post(body(.arrive, at: now, offsetMinutes: offsetMinutes(at: now), shiftID: id,
                                     workplace: store.settings.place(place).name, location: nil,
                                     push: tokens(for: place), live: live(shift, store, at: now)), to: url)
        heard(answer, place)
        if let told = answer.attendance { await align(told, place, store) }
        return answer.ok
    }

    /// What the Live Activity of a shift starting now shows, for the server to start it from the time in: the goal as
    /// LiveShift.state gives it.
    @MainActor
    private static func live(_ shift: Shift, _ store: ShiftStore, at now: Date) -> Live {
        let status = Calc.nowStatus(store.shifts, store.settings, active: shift, at: now.ms)
        let place = store.settings.effective(for: shift)
        return Live(goalSeconds: status.finishMs.map { ($0 - shift.start.ms) / 1000 }, goalHours: status.goal,
                    workplace: place.workplaceName, dark: LiveShift.dark(store.settings),
                    breaks: place.autoBreakMinutes == 0)
    }

    /// Left a workplace whose server tells what was recorded: the server no longer watching, and what was recorded
    /// brought here, a time out at the clock ending the shift before the place asks whether to.
    @MainActor
    static func leave(_ place: String?, _ store: ShiftStore) async {
        if let url = address(of: place) {
            let now = Date()
            let errand = Errand()
            defer { errand.end() }
            let answer = await post(body(.leave, at: now, offsetMinutes: offsetMinutes(at: now), shiftID: nil,
                                         workplace: store.settings.place(place).name, location: nil,
                                         push: tokens(for: place)), to: url)
            heard(answer, place)
            if let told = answer.attendance { await align(told, place, store) }
        }
        if let kept = arrival(), kept.place == place { keepArrival(nil) }
    }

    /// A Live Activity the server started on finding the time in, before the app heard of it: its shift added here as the
    /// activity shows it, with its id, so that it is not ended as one of no shift running (LiveShift).
    @MainActor
    static func adopt(_ store: ShiftStore) {
        guard store.active == nil, let kept = arrival(), reads(kept.place),
              let activity = Activity<ShiftActivityAttributes>.activities.first(where: { $0.attributes.shiftID == kept.id }),
              !store.records.contains(where: { $0.id == kept.id }) else { return }
        let start = activity.attributes.start
        let now = Date()
        guard start <= now.addingTimeInterval(5 * 60), now.timeIntervalSince(start) < Attendance.runsHours * 3600 else { return }
        var shift = Shift(id: kept.id, start: start)
        shift.workplaceId = kept.place
        if store.settings.effective(for: shift).lawOvertime { shift.isHoliday = Calc.isRestDay(start, store.settings) }
        store.upsert(shift)
    }

    // MARK: Asking

    @MainActor private static var asking: Set<String> = []
    @MainActor private static var asked: [String: Date] = [:]

    /// On opening the app: each workplace whose server tells what was recorded asked what it has, each no more than once
    /// in two minutes.
    @MainActor
    static func sync(_ store: ShiftStore) {
        let now = Date()
        for place in [nil] + store.settings.workplaces.map({ Optional($0.id) }) where reads(place) {
            let key = place ?? ""
            guard let url = address(of: place), !asking.contains(key),
                  now.timeIntervalSince(asked[key] ?? .distantPast) >= 120 else { continue }
            asking.insert(key)
            asked[key] = now
            let workplace = store.settings.place(place).name
            let errand = Errand()
            Task { @MainActor in
                let answer = await post(body(.sync, at: now, offsetMinutes: offsetMinutes(at: now), shiftID: nil,
                                             workplace: workplace, location: nil, push: tokens(for: place)), to: url)
                heard(answer, place)
                if let told = answer.attendance { await align(told, place, store) }
                asking.remove(key)
                errand.end()
            }
        }
    }

    /// A check of an address, which reports nothing: sent without the location, its answer shown on the page; to a
    /// server that sends notifications, with this iPhone's tokens, for it to check them (asked again with them where it
    /// first said it does); and what was recorded brought here.
    @MainActor
    static func check(_ url: URL, place: String?, store: ShiftStore) async -> Reply {
        let workplace = store.settings.place(place).name
        func ask(_ push: Tokens?) async -> Reply {
            let now = ShiftStore.now()
            return await post(body(.test, at: now, offsetMinutes: offsetMinutes(at: now), shiftID: nil, workplace: workplace,
                                   location: nil, push: push), to: url)
        }
        let sent = tokens(for: place)
        var answer = await ask(sent)
        if answer.push == true, sent == nil, let push = pushTokens() {
            answer = await ask(push)
        }
        heard(answer, place)
        if on(place), let told = answer.attendance { await align(told, place, store) }
        return answer
    }

    /// The server's notification, once the clock at work recorded the time in, with what was recorded (in a check,
    /// nothing): brought here at the workplace arrived at, or at the one whose server tells it. Whether a shift changed.
    @MainActor
    static func pushed(_ data: Data?, _ store: ShiftStore) async -> Bool {
        guard let data, let note = try? JSONDecoder().decode(Note.self, from: data), let told = note.attendance else {
            return false
        }
        let reading = ([nil] + store.settings.workplaces.map { Optional($0.id) }).filter { reads($0) }
        let place: String?
        if let kept = arrival(), kept.id == note.shiftId, reading.contains(kept.place) {
            place = kept.place
        } else if reading.count == 1 {
            place = reading[0]
        } else {
            return false
        }
        let before = store.records
        await align(told, place, store)
        return store.records != before
    }

    /// The server's notification's own keys, each read alone.
    private struct Note: Decodable {
        var shiftId: String?
        var attendance: Attendance.Told?

        private enum Keys: String, CodingKey {
            case shiftId, attendance
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            shiftId = try? c.decode(String.self, forKey: .shiftId)
            attendance = try? c.decode(Attendance.Told.self, forKey: .attendance)
        }
    }

    // MARK: Bringing it here

    /// What was recorded at a workplace brought here: its shifts in line with it, saved and synced, with the Live
    /// Activity, the notifications and the widgets; with the app not on screen, a notification of a shift the record
    /// started or ended. Not what was read before what was last brought here (Attendance.fresh): of two answers asked
    /// for close together, the one read first may come last.
    @MainActor
    static func align(_ told: Attendance.Told, _ place: String?, _ store: ShiftStore) async {
        let now = Date()
        // checked and kept before anything is awaited, for two answers at once to be taken one after the other
        let defaults = UserDefaults.standard, lastKey = Place.key(asOfKey, place)
        guard Attendance.fresh(told, after: defaults.object(forKey: lastKey) as? Date, now: now) else { return }
        if let asOf = told.asOf { defaults.set(asOf, forKey: lastKey) }
        let arrived = arrival().flatMap { $0.place == place ? $0 : nil }
        let outcome = Attendance.reconcile(told, records: store.records, settings: store.settings, place: place, now: now,
                                           given: arrived.map { (id: $0.id, at: $0.at) }, taken: Set(taken().keys),
                                           newID: ShiftStore.newID)
        keepTaken(outcome.taken, now: now)
        keepClocked(outcome.recorded, now: now)
        guard !outcome.shifts.isEmpty else { return }
        // the activities before: the server's, started with its own alert, among them
        let shown = Set(Activity<ShiftActivityAttributes>.activities.map(\.attributes.shiftID))
        for shift in outcome.shifts {
            store.upsert(shift)
        }
        ICloud.start(store)
        ICloud.syncNow()
        QuickActions.update(store)
        await LiveShift.apply(store)
        // the place's question answered by the record
        let center = UNUserNotificationCenter.current()
        if !outcome.started.isEmpty { center.removeDeliveredNotifications(withIdentifiers: [Place.arriveCategory]) }
        if !outcome.ended.isEmpty { center.removeDeliveredNotifications(withIdentifiers: [Place.leaveCategory]) }
        await announce(outcome, besides: shown)
    }

    /// A shift the record started or ended, as a notification, while the app is not on screen: no sound, the record's
    /// time and where it came from.
    @MainActor
    private static func announce(_ outcome: Attendance.Outcome, besides shown: Set<String>) async {
        guard UIApplication.shared.applicationState != .active else { return }
        var notes: [(id: String, title: String, body: String)] = []
        for moment in outcome.started where !shown.contains(moment.shift.id) {
            notes.append(("shifty.clock.start." + moment.shift.id, "המשמרת התחילה", Attendance.words(moment, start: true)))
        }
        for moment in outcome.ended {
            notes.append(("shifty.clock.end." + moment.shift.id, "המשמרת הסתיימה", Attendance.words(moment, start: false)))
        }
        guard !notes.isEmpty, await Alerts.allowed() else { return }
        for note in notes {
            let content = UNMutableNotificationContent()
            content.title = note.title
            content.body = note.body
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: note.id, content: content, trigger: nil))
        }
    }

    /// What was recorded of each shift, the last four months', from what is kept under clockedKey, as a view watching
    /// it has it.
    static func clocked(from data: Data?) -> [Attendance.Recorded] {
        guard let data, !data.isEmpty else { return [] }
        return (try? JSONDecoder().decode([Attendance.Recorded].self, from: data)) ?? []
    }

    private static func keepClocked(_ added: [Attendance.Recorded], now: Date) {
        guard !added.isEmpty else { return }
        let list = Attendance.keeping(added, in: clocked(from: UserDefaults.standard.data(forKey: clockedKey)), now: now)
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: clockedKey) }
    }

    private static func taken() -> [String: Date] {
        guard let data = UserDefaults.standard.data(forKey: takenKey) else { return [:] }
        return (try? JSONDecoder().decode([String: Date].self, from: data)) ?? [:]
    }

    private static func keepTaken(_ added: [String], now: Date) {
        let kept = Attendance.keeping(taken: added, in: taken(), now: now)
        if let data = try? JSONEncoder().encode(kept) { UserDefaults.standard.set(data, forKey: takenKey) }
    }
}
