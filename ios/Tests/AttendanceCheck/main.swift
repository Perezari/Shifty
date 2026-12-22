import Foundation

// Checks the shifts brought in line with what the employer's attendance system recorded (Shifty/Core/Attendance.swift):
// the server's JSON read, a shift begun or ended at the clock at work, a break at the clock, a shift ended here that
// stays ended, the pairs never added twice, and an answer read before the last one brought here let go.
// TZ=Asia/Jerusalem attendance-check

var failures = 0
func expect(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok {
        failures += 1
        print("FAILED (line \(line)): \(what)")
    }
}

// Monday 14 December 2026 (LocalTime's months count from 0)
func at(_ hour: Int, _ minute: Int = 0, day: Int = 14) -> Date {
    LocalTime.date(2026, 11, day, hour, minute)
}
func pair(_ start: Date?, _ end: Date?, _ startBy: String? = "clock", _ endBy: String? = "clock") -> Attendance.Pair {
    Attendance.Pair(start: start, end: end, startBy: start == nil ? nil : startBy, endBy: end == nil ? nil : endBy)
}
var made = 0
func newID() -> String {
    made += 1
    return "new\(made)"
}
let settings = Settings()
func reconcile(_ pairs: [Attendance.Pair], _ records: [Shift], now: Date, given: (id: String, at: Date)? = nil,
               taken: Set<String> = [], place: String? = nil) -> Attendance.Outcome {
    Attendance.reconcile(Attendance.Told(pairs: pairs), records: records, settings: settings, place: place, now: now,
                         given: given, taken: taken, newID: newID)
}

// the server's JSON
let json = #"""
{"asOf":"2026-12-14T06:30:00.000Z","pairs":[
 {"in":"2026-12-14T05:58:00.000Z","out":null,"inBy":"clock","outBy":null},
 {"in":"2026-12-13T06:00:00.000Z","out":"2026-12-13T14:00:00.000Z","inBy":"portal","outBy":"manual"},
 {"in":null,"out":null},
 {"in":"not a time","out":7},
 "a pair of another shape"
]}
"""#
let told = try? JSONDecoder().decode(Attendance.Told.self, from: Data(json.utf8))
expect(told?.asOf == at(8, 30), "when it was read")
expect(told?.pairs == [pair(at(7, 58), nil), pair(at(8, day: 13), at(16, day: 13), "portal", "manual")],
       "the pairs that read, the rest let go")
expect((try? JSONDecoder().decode(Attendance.Told.self, from: Data(#"{"asOf":"x"}"#.utf8))) == nil, "no pairs, nothing told")

// a time in at the clock, no shift here: a shift running from it, with the id given on arriving
var outcome = reconcile([pair(at(7, 58), nil)], [], now: at(8, 10), given: (id: "sgiven", at: at(7, 50)))
expect(outcome.shifts.count == 1 && outcome.shifts[0].id == "sgiven" && outcome.shifts[0].start == at(7, 58)
       && outcome.shifts[0].end == nil && outcome.usedID, "begun at the clock, with the id given ahead")
expect(outcome.started.map(\.at) == [at(7, 58)] && outcome.started.first?.by == "clock" && outcome.ended.isEmpty,
       "a start to tell of")
expect(outcome.recorded == [Attendance.Recorded(shift: "sgiven", start: at(7, 58), startBy: "clock", end: nil, endBy: nil,
                                                read: at(8, 10))], "what was recorded of it")
expect(outcome.taken == [Attendance.key(pair(at(7, 58), nil))], "its pair taken")
expect(Attendance.words(outcome.started[0], start: true) == "נרשמה כניסה ב־07:58 בשעון.", "in words")
outcome = reconcile([pair(at(7, 58), nil)], [], now: at(8, 10), given: (id: "sgiven", at: at(9)))
expect(outcome.shifts.first?.id.hasPrefix("new") == true && !outcome.usedID, "a time in long before arriving: a new id")
outcome = reconcile([pair(at(7, 58), nil)], [Shift(id: "sgiven", start: at(7), end: at(7, 30))], now: at(8, 10),
                    given: (id: "sgiven", at: at(7, 50)))
expect(outcome.shifts.count == 1 && outcome.shifts[0].id != "sgiven", "an id taken already is not given twice")

// started here at 8:05 after the clock at 7:58: one shift, from the clock's time
let pressed = Shift(id: "s1", start: at(8, 5))
outcome = reconcile([pair(at(7, 58), nil)], [pressed], now: at(8, 10))
expect(outcome.shifts.count == 1 && outcome.shifts[0].id == "s1" && outcome.shifts[0].start == at(7, 58)
       && outcome.shifts[0].end == nil, "the shift here takes the clock's start, and none is added")
expect(outcome.started.isEmpty && outcome.ended.isEmpty, "it ran already: nothing to tell")
// the same minute as the record's: nothing changes
outcome = reconcile([pair(at(8, 5), nil, "portal")], [Shift(id: "s1", start: at(8, 5).addingTimeInterval(30))], now: at(8, 10))
expect(outcome.shifts.isEmpty && outcome.recorded.first?.startBy == "portal", "the record's minute is the shift's")

// running here, and the clock's time out: ended at it
let morning = Shift(id: "s1", start: at(8))
outcome = reconcile([pair(at(8), at(17, 2))], [morning], now: at(17, 20))
expect(outcome.shifts.count == 1 && outcome.shifts[0].end == at(17, 2), "ended at the clock's time out")
expect(outcome.ended.map(\.at) == [at(17, 2)] && outcome.ended.first?.by == "clock", "an end to tell of")
expect(Attendance.words(outcome.ended[0], start: false) == "נרשמה יציאה ב־17:02 בשעון.", "in words")
// with a break pressed here and not ended
var pausing = morning
pausing.breaks = [Break(start: at(16, 50), end: nil)]
outcome = reconcile([pair(at(8), at(17, 2))], [pausing], now: at(17, 20))
expect(outcome.shifts.first?.breaks == [Break(start: at(16, 50), end: at(17, 2))], "a break open closes with the shift")

// a break at the clock: out at noon and back at 12:30, one shift with a break
outcome = reconcile([pair(at(8), at(12)), pair(at(12, 30), nil)], [morning], now: at(13))
expect(outcome.shifts.count == 1 && outcome.shifts[0].end == nil && outcome.shifts[0].breaks == [Break(start: at(12), end: at(12, 30))],
       "running, the time between a break")
// ended at noon by the clock's time out, and back after: running again
let ateNoon = Shift(id: "s1", start: at(8), end: at(12))
outcome = reconcile([pair(at(8), at(12)), pair(at(12, 30), nil)], [ateNoon], now: at(13))
expect(outcome.shifts.count == 1 && outcome.shifts[0].id == "s1" && outcome.shifts[0].end == nil
       && outcome.shifts[0].breaks == [Break(start: at(12), end: at(12, 30))], "back at work: the same shift runs again")
expect(outcome.started.map(\.at) == [at(12, 30)], "back, to tell of")
// ended here at 12:02, after the clock's time out at noon, and back at 12:30
outcome = reconcile([pair(at(8), at(12)), pair(at(12, 30), nil)], [Shift(id: "s1", start: at(8), end: at(12, 2))], now: at(13))
expect(outcome.shifts.first?.end == nil && outcome.shifts.first?.breaks == [Break(start: at(12), end: at(12, 30))],
       "ended here a moment after the clock: back at work too")
// and both out and back: ended at the second time out
outcome = reconcile([pair(at(8), at(12)), pair(at(12, 30), at(17))], [ateNoon], now: at(18))
expect(outcome.shifts.first?.end == at(17) && outcome.shifts.first?.breaks == [Break(start: at(12), end: at(12, 30))],
       "the whole day, its break between")
expect(outcome.ended.isEmpty, "it was not running: nothing to tell")
// back over three hours later: a shift of its own
outcome = reconcile([pair(at(8), at(12)), pair(at(15, 30), nil)], [ateNoon], now: at(16))
expect(outcome.shifts.count == 1 && outcome.shifts[0].id != "s1" && outcome.shifts[0].start == at(15, 30)
       && outcome.shifts[0].end == nil, "another shift")

// ended here, the record still running (the end not taken there): it stays ended
let endedHere = Shift(id: "s1", start: at(8), end: at(17))
outcome = reconcile([pair(at(8), nil)], [endedHere], now: at(17, 30))
expect(outcome.shifts.isEmpty && outcome.started.isEmpty, "never opened again")
expect(outcome.recorded.first?.end == nil, "the record's end is missing")
// another shift running: never two
outcome = reconcile([pair(at(8), at(12)), pair(at(12, 30), nil)],
                    [ateNoon, Shift(id: "elsewhere", start: at(12, 40), workplaceId: "w2")], now: at(13))
expect(outcome.shifts.isEmpty, "not running again beside another")

// no shift here: the record's day added, its breaks between
outcome = reconcile([pair(at(8, day: 13), at(12, day: 13)), pair(at(12, 30, day: 13), at(17, day: 13))], [], now: at(8))
expect(outcome.shifts.count == 1 && outcome.shifts[0].start == at(8, day: 13) && outcome.shifts[0].end == at(17, day: 13)
       && outcome.shifts[0].breaks == [Break(start: at(12, day: 13), end: at(12, 30, day: 13))], "yesterday's, as one shift")
expect(outcome.started.isEmpty && outcome.ended.isEmpty, "a day gone: nothing to tell")
// not on a day off, nor on another shift, nor twice
var vacation = Shift(id: "v1", start: at(12, day: 13), end: at(12, day: 13))
vacation.type = .vacation
expect(reconcile([pair(at(8, day: 13), at(17, day: 13))], [vacation], now: at(8)).shifts.isEmpty, "a day off")
expect(reconcile([pair(at(8, day: 13), at(17, day: 13))], [Shift(id: "o", start: at(9, day: 13), end: at(10, day: 13),
                                                                   workplaceId: "w2")], now: at(8)).shifts.isEmpty,
       "another workplace's shift then")
let yesterday = pair(at(8, day: 13), at(17, day: 13))
expect(reconcile([yesterday], [], now: at(8), taken: [Attendance.key(yesterday)]).shifts.isEmpty, "a pair taken before")
var gone = Shift(id: "s0", start: at(8, day: 13), end: at(17, day: 13))
gone.deleted = true
expect(reconcile([yesterday], [gone], now: at(8)).shifts.isEmpty, "a shift deleted here does not come back")
expect(reconcile([yesterday], [gone], now: at(8), place: "w2").shifts.count == 1, "one deleted at another workplace is not this one's")
// running beside another running shift: not added
expect(reconcile([pair(at(7, 58), nil)], [Shift(id: "o", start: at(6), workplaceId: "w2")], now: at(8, 10)).shifts.isEmpty,
       "one running at a time")

// what is not a shift: a time out alone, a time in left open, a time ahead
expect(reconcile([pair(nil, at(17, day: 13))], [], now: at(8)).shifts.isEmpty, "a time out alone")
expect(reconcile([pair(at(8, day: 13), nil)], [], now: at(8)).shifts.isEmpty, "a time in left open past 14 hours")
expect(reconcile([pair(at(9), nil)], [], now: at(8)).shifts.isEmpty, "a time ahead of now")

// two shifts here, each its own pair
let first = Shift(id: "a", start: at(8), end: at(12, 1))
let second = Shift(id: "b", start: at(12, 35), end: at(17))
outcome = reconcile([pair(at(8), at(12)), pair(at(12, 30), at(17))], [first, second], now: at(18))
expect(outcome.shifts.map(\.id).sorted() == ["a", "b"] && outcome.shifts.first { $0.id == "a" }?.end == at(12)
       && outcome.shifts.first { $0.id == "b" }?.start == at(12, 30), "each in line with its own")
expect(outcome.shifts.allSatisfy { $0.breaks.isEmpty }, "no break across two shifts")

// at another workplace: this one's shifts alone
outcome = reconcile([pair(at(7, 58), nil)], [Shift(id: "s1", start: at(8, 5))], now: at(8, 10), place: "w2")
expect(outcome.shifts.isEmpty, "a shift of the own workplace is not the other's, and runs already")

// an answer read before what was last brought here, come after it: let go
func toldAt(_ asOf: Date?) -> Attendance.Told { Attendance.Told(asOf: asOf, pairs: []) }
expect(!Attendance.fresh(toldAt(at(15, 30)), after: at(16, 5), now: at(16, 6)), "read before the last: let go")
expect(Attendance.fresh(toldAt(at(16, 5)), after: at(16, 5), now: at(16, 6)), "read with it: brought again")
expect(Attendance.fresh(toldAt(at(16, 6)), after: at(16, 5), now: at(16, 6)), "read after it")
expect(Attendance.fresh(toldAt(at(15, 30)), after: nil, now: at(16, 6)), "the first")
expect(Attendance.fresh(toldAt(nil), after: at(16, 5), now: at(16, 6)), "a server that does not say when: as before")
expect(Attendance.fresh(toldAt(at(15, 30)), after: at(16, day: 15), now: at(16, 6)), "a last time ahead of now is none")

// kept: a shift's last record in place of its earlier, four months, three days of keys
let older = Attendance.Recorded(shift: "s1", start: at(8), startBy: "clock", end: nil, endBy: nil, read: at(9))
let newer = Attendance.Recorded(shift: "s1", start: at(8), startBy: "clock", end: at(17), endBy: "clock", read: at(18))
let ancient = Attendance.Recorded(shift: "s0", start: at(8, day: 1), startBy: nil, end: nil, endBy: nil,
                                  read: LocalTime.date(2026, 6, 1))
expect(Attendance.keeping([newer], in: [ancient, older], now: at(18)) == [newer], "the newer alone")
let keys = Attendance.keeping(taken: ["k2"], in: ["k1": at(8, day: 10), "k0": at(8, day: 13)], now: at(18))
expect(keys == ["k0": at(8, day: 13), "k2": at(18)], "keys of the last three days")
let data = try? JSONEncoder().encode([newer])
expect(data.flatMap { try? JSONDecoder().decode([Attendance.Recorded].self, from: $0) } == [newer], "kept as JSON and read back")

// where each time came from
expect(Attendance.by("clock") == " בשעון" && Attendance.by("portal") == " בפורטל" && Attendance.by("manual") == " בתיקון ידני"
       && Attendance.by("app") == " באפליקציית הנוכחות", "the sources")
expect(Attendance.by("other") == "" && Attendance.by(nil) == "", "another, or none: nothing")

print(failures == 0 ? "Attendance: all checks passed" : "Attendance: \(failures) checks failed")
exit(failures == 0 ? 0 : 1)
