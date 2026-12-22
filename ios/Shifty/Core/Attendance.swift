import Foundation

/// What the employer's attendance system recorded, as a workplace's server tells it (Webhook.Reply's attendance, and the
/// notification the server wakes the app with), and the shifts at that workplace brought in line with it: the record
/// is what the pay goes by, so a shift begun at the clock at work runs here too, and one ended there ends here. Without
/// the network: Live/AttendanceSync.swift asks, keeps and tells.
///
/// The server's JSON, "attendance": {"asOf": "2026-12-14T06:30:00.000Z", "pairs": [{"in": ISO or null, "out": ISO or
/// null, "inBy": a source or null, "outBy": a source or null}]}, the pairs from the start of yesterday on. A source is
/// where the time came from: "clock" (the clock at work), "portal" (the system's site, through which the server reports
/// what is sent from here), "app" (the system's own app), "manual" (a correction by hand), or "other". A pair without
/// its time out runs, while it is the last one and began in the last 14 hours; one without its time in has an end alone.
enum Attendance {
    /// A time in and its time out.
    struct Pair: Equatable {
        var start: Date?
        var end: Date?
        var startBy: String?
        var endBy: String?
    }

    /// What the server told.
    struct Told: Equatable, Decodable {
        var asOf: Date?
        var pairs: [Pair]

        init(asOf: Date? = nil, pairs: [Pair]) {
            self.asOf = asOf
            self.pairs = pairs
        }

        private enum Keys: String, CodingKey {
            case asOf, pairs
        }

        /// The pairs read one by one: one of another shape, or whose times don't read, as none. Without the list, nothing
        /// was told.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            asOf = (try? c.decode(String.self, forKey: .asOf)).flatMap(ISODate.parse)
            pairs = try c.decode([Read].self, forKey: .pairs).compactMap(\.pair)
        }

        private struct Read: Decodable {
            var pair: Pair?

            private enum Keys: String, CodingKey {
                case start = "in", end = "out", startBy = "inBy", endBy = "outBy"
            }

            init(from decoder: Decoder) throws {
                guard let c = try? decoder.container(keyedBy: Keys.self) else { return }
                func time(_ key: Keys) -> Date? {
                    (try? c.decode(String.self, forKey: key)).flatMap(ISODate.parse)
                }
                func source(_ key: Keys) -> String? {
                    try? c.decode(String.self, forKey: key)
                }
                let found = Pair(start: time(.start), end: time(.end), startBy: source(.startBy), endBy: source(.endBy))
                pair = found.start != nil || found.end != nil ? found : nil
            }
        }
    }

    /// A time in this long ago without its time out was left open, and runs no more (the server's RUNS_HOURS). A shift
    /// here left running as long is as its start alone.
    static let runsHours = 14.0
    /// Pairs this close are one shift, the time between them its break.
    static let gapHours = 3.0
    /// A shift here and a pair that start this close are one shift, though their hours don't meet.
    static let near: TimeInterval = 30 * 60
    /// How long the keys of the pairs taken are kept: past the two days the server tells.
    static let takenDays = 3.0
    /// How long what was recorded of each shift is kept, as the sendings are.
    static let keptDays = 120.0

    /// What the system recorded of a shift here, for its day's detail (Webhook.marks).
    struct Recorded: Codable, Equatable {
        var shift: String
        var start: Date?
        var startBy: String?
        var end: Date?
        var endBy: String?
        /// When it was read.
        var read: Date
    }

    /// A shift's time in or time out as the record has it, for a notification.
    struct Moment: Equatable {
        var shift: Shift
        var at: Date
        var by: String?
    }

    /// The shifts at a workplace brought in line with what was recorded there.
    struct Outcome: Equatable {
        /// The shifts changed, and those added, to save.
        var shifts: [Shift] = []
        /// Of them, those that run and did not (added, or back at work after the shift ended here), at their time in;
        /// and those that ran and the record ended, at their time out.
        var started: [Moment] = []
        var ended: [Moment] = []
        /// What was recorded of each shift brought in line or added.
        var recorded: [Recorded] = []
        /// The keys of the pairs taken.
        var taken: [String] = []
        /// Whether the id given ahead went to a shift added.
        var usedID = false
    }

    /// A pair's key among those taken: its time in, or its time out where it has none.
    static func key(_ pair: Pair) -> String {
        pair.start.map { "in " + ISODate.string($0) } ?? pair.end.map { "out " + ISODate.string($0) } ?? ""
    }

    /// Whether what was told is to be brought here: read no earlier than what was last brought here (`last`, when that
    /// was read). One read before it and come after it would take back what the newer brought: a time out the newer
    /// has, or a shift back at work closed again at the time out before. Either time unknown, it is; and a last time
    /// ahead of now is none, for a server's clock wrong once not to let go all that comes after.
    static func fresh(_ told: Told, after last: Date?, now: Date) -> Bool {
        guard let asOf = told.asOf, let last, last <= now.addingTimeInterval(5 * 60) else { return true }
        return asOf >= last
    }

    /// The work shifts at `place` brought in line with the pairs told. Each pair goes to the shift here it shares the
    /// most hours with, or whose start is within half an hour of its own; one back within three hours of the time out of
    /// a pair of a shift's, to that shift too. The shift takes its first pair's time in, its last one's time out, and
    /// the time between them as breaks. A time out is never taken from a pair that runs: a shift ended here stays ended,
    /// unless the pair began after its end, back at work. A run of pairs of no shift here is added as a shift: unless one
    /// of them was taken before (`taken`: the shift added from it moved elsewhere since), a deleted shift here has it,
    /// it falls on another shift or a day off, or it runs while another shift does. One added running takes the id given
    /// ahead (`given`: the one the Live Activity the server started carries, from arriving at the workplace). `records`
    /// are all the shifts, the deleted too.
    static func reconcile(_ told: Told, records: [Shift], settings: Settings, place: String?, now: Date,
                          given: (id: String, at: Date)? = nil, taken: Set<String> = [],
                          newID: () -> String) -> Outcome {
        var out = Outcome()
        // by time; a time ahead of now let go
        let ahead = now.addingTimeInterval(5 * 60)
        let pairs = told.pairs
            .filter { ($0.start ?? $0.end ?? .distantFuture) <= ahead && ($0.end ?? .distantPast) <= ahead }
            .sorted { at($0) < at($1) }

        func runs(_ i: Int) -> Bool {
            guard i == pairs.count - 1, pairs[i].end == nil, let start = pairs[i].start else { return false }
            return now.timeIntervalSince(start) < runsHours * 3600
        }
        // a pair's hours: to now while it runs; a time alone, a moment
        func pairHours(_ i: Int) -> (from: Date, to: Date) {
            let from = at(pairs[i])
            return (from, pairs[i].end ?? (runs(i) ? max(now, from) : from))
        }
        // a shift's: to now while it runs, its start alone once left running past 14 hours
        func shiftHours(_ s: Shift) -> (from: Date, to: Date) {
            if let end = s.end { return (s.start, max(end, s.start)) }
            return now.timeIntervalSince(s.start) < runsHours * 3600 ? (s.start, max(now, s.start)) : (s.start, s.start)
        }
        func shared(_ a: (from: Date, to: Date), _ b: (from: Date, to: Date)) -> TimeInterval {
            max(0, min(a.to, b.to).timeIntervalSince(max(a.from, b.from)))
        }
        func meets(_ s: Shift, _ i: Int) -> Bool {
            let a = shiftHours(s), b = pairHours(i)
            if b.from == b.to ? (a.from <= b.from && b.from <= a.to) : (a.from < b.to && b.from < a.to) { return true }
            // a start this close, unless one of them is over before the other begins
            guard let start = pairs[i].start, abs(start.timeIntervalSince(s.start)) <= near else { return false }
            return (s.end.map { start < $0 } ?? true) && (pairs[i].end.map { $0 > s.start } ?? true)
        }

        // each pair's shift here: the one it shares the most hours with, then the one that starts nearest; a deleted one
        // only where none other is, for the pairs of a shift deleted here not to come back
        let here = records.filter { $0.type == .work && $0.workplaceId == place }
        var owner = [Int?](repeating: nil, count: pairs.count)
        for i in pairs.indices {
            func best(deleted: Bool) -> Int? {
                here.indices
                    .filter { here[$0].deleted == deleted && meets(here[$0], i) }
                    .max { a, b in
                        let x = shared(shiftHours(here[a]), pairHours(i)), y = shared(shiftHours(here[b]), pairHours(i))
                        if x != y { return x < y }
                        return abs(at(pairs[i]).timeIntervalSince(here[a].start)) > abs(at(pairs[i]).timeIntervalSince(here[b].start))
                    }
            }
            owner[i] = best(deleted: false) ?? best(deleted: true)
        }
        // back within three hours of the time out of a pair of a shift's: the same shift, after a break
        for i in pairs.indices.dropFirst() where owner[i] == nil {
            guard let shift = owner[i - 1], let left = pairs[i - 1].end, let back = pairs[i].start, back >= left,
                  back.timeIntervalSince(left) <= gapHours * 3600 else { continue }
            owner[i] = shift
        }

        // the shifts here that have pairs, brought in line
        let kept = pairs.indices.filter { i in owner[i].map { !here[$0].deleted } ?? false }
        for (r, list) in Dictionary(grouping: kept, by: { owner[$0]! }).sorted(by: { $0.key < $1.key }) {
            let was = here[r]
            var s = was
            let first = pairs[list.first!], last = pairs[list.last!]
            if let start = first.start, !sameMinute(start, s.start) { s.start = start }
            var back: Date? = nil
            if let end = last.end {
                if s.end.map({ !sameMinute(end, $0) }) ?? true { s.end = end }
            } else if runs(list.last!), let end = s.end, let start = last.start, start > end,
                      !records.contains(where: { $0.id != s.id && !$0.deleted && $0.type == .work && $0.end == nil }) {
                // back at work after the shift ended here: it runs again, the time between a break
                s.end = nil
                back = start
            }
            let added = gaps(list, pairs, besides: s.breaks)
            if s.start != was.start || s.end != was.end || !added.isEmpty {
                s.breaks = fitted(s.breaks + added, to: s)
            }
            // never a shift that ends before it starts
            if let end = s.end, end <= s.start {
                s = was
                back = nil
            }
            if s != was {
                out.shifts.append(s)
                if was.end == nil, let end = s.end { out.ended.append(Moment(shift: s, at: end, by: last.endBy)) }
                if let back { out.started.append(Moment(shift: s, at: back, by: last.startBy)) }
            }
            out.recorded.append(Recorded(shift: s.id, start: first.start, startBy: first.start == nil ? nil : first.startBy,
                                         end: last.end, endBy: last.end == nil ? nil : last.endBy, read: now))
            out.taken += list.map { key(pairs[$0]) }
        }

        // the pairs of no shift here, not taken before, in runs: each pair with its time in, and its time out or running
        var runsOfPairs: [[Int]] = []
        for i in pairs.indices where owner[i] == nil && !taken.contains(key(pairs[i])) {
            guard let start = pairs[i].start, pairs[i].end != nil || runs(i) else { continue }
            if let last = runsOfPairs.last?.last, last == i - 1, let left = pairs[last].end, start >= left,
               start.timeIntervalSince(left) <= gapHours * 3600 {
                runsOfPairs[runsOfPairs.count - 1].append(i)
            } else {
                runsOfPairs.append([i])
            }
        }
        for list in runsOfPairs {
            let first = pairs[list.first!], last = pairs[list.last!]
            guard let start = first.start else { continue }
            let running = runs(list.last!)
            let end = running ? nil : last.end
            let span = (from: start, to: end ?? max(now, start))
            // not on another shift, here or elsewhere, nor on a day off, nor running beside another
            let clash = records.contains { r in
                guard !r.deleted else { return false }
                if r.isDayOff { return LocalTime.dayKey(r.start) == LocalTime.dayKey(start) }
                guard r.type == .work else { return false }
                return shared(shiftHours(r), span) > 0 || (running && r.end == nil)
            }
            if clash { continue }
            var shift = Shift(id: newID(), start: start, end: end, workplaceId: place)
            if running, let given, !out.usedID, start >= given.at.addingTimeInterval(-near),
               start <= given.at.addingTimeInterval(runsHours * 3600), !records.contains(where: { $0.id == given.id }) {
                shift.id = given.id
                out.usedID = true
            }
            shift.breaks = gaps(list, pairs, besides: [])
            // Shabbat or a holiday marked as a shift started here is (ShiftStore.startShift)
            if settings.effective(for: shift).lawOvertime { shift.isHoliday = Calc.isRestDay(start, settings) }
            out.shifts.append(shift)
            if running { out.started.append(Moment(shift: shift, at: start, by: first.startBy)) }
            out.recorded.append(Recorded(shift: shift.id, start: start, startBy: first.startBy, end: end,
                                         endBy: end == nil ? nil : last.endBy, read: now))
            out.taken += list.map { key(pairs[$0]) }
        }
        return out
    }

    private static func at(_ pair: Pair) -> Date {
        pair.start ?? pair.end ?? .distantPast
    }

    /// The record keeps minutes: a time within the same minute as the shift's is as the shift's.
    private static func sameMinute(_ a: Date, _ b: Date) -> Bool {
        (a.ms / 60_000).rounded(.down) == (b.ms / 60_000).rounded(.down)
    }

    /// The time between a shift's pairs, one right after the other, as breaks: each not already in a break of the
    /// shift's.
    private static func gaps(_ list: [Int], _ pairs: [Pair], besides breaks: [Break]) -> [Break] {
        var found: [Break] = []
        for (a, b) in zip(list, list.dropFirst()) where b == a + 1 {
            guard let left = pairs[a].end, let back = pairs[b].start, back > left else { continue }
            if !breaks.contains(where: { $0.start < back && ($0.end ?? .distantFuture) > left }) {
                found.append(Break(start: left, end: back))
            }
        }
        return found
    }

    /// A shift's breaks within its hours, by time: one before its start or past its end let go, one across either cut
    /// there, and an open one closed at the end of a shift that ended.
    private static func fitted(_ breaks: [Break], to s: Shift) -> [Break] {
        breaks.compactMap { b -> Break? in
            var b = b
            b.start = max(b.start, s.start)
            if let end = s.end {
                if b.start >= end { return nil }
                b.end = min(b.end ?? end, end)
            }
            if let e = b.end, e <= b.start { return nil }
            return b
        }
        .sorted { $0.start < $1.start }
    }

    // MARK: Kept

    /// What was recorded of each shift, with the new: in place of a shift's earlier, and those read over four months
    /// ago let go.
    static func keeping(_ added: [Recorded], in list: [Recorded], now: Date) -> [Recorded] {
        let since = now.addingTimeInterval(-keptDays * 86_400)
        let ids = Set(added.map(\.shift))
        return list.filter { $0.read > since && !ids.contains($0.shift) } + added
    }

    /// The keys of the pairs taken, with the new, each with when it was last seen; those not seen in three days let go.
    static func keeping(taken added: [String], in kept: [String: Date], now: Date) -> [String: Date] {
        let since = now.addingTimeInterval(-takenDays * 86_400)
        var kept = kept.filter { $0.value > since }
        for key in added { kept[key] = now }
        return kept
    }

    /// Where a time came from, in words after it ("נרשמה כניסה ב־08:03 בשעון"); nothing for another way, or none.
    static func by(_ source: String?) -> String {
        switch source ?? "" {
        case "clock": " בשעון"
        case "portal": " בפורטל"
        case "app": " באפליקציית הנוכחות"
        case "manual": " בתיקון ידני"
        default: ""
        }
    }

    /// A notification's words for a time the record has: "נרשמה כניסה ב־08:03 בשעון."
    static func words(_ moment: Moment, start: Bool) -> String {
        (start ? "נרשמה כניסה ב־" : "נרשמה יציאה ב־") + Format.clock(moment.at) + by(moment.by) + "."
    }
}
