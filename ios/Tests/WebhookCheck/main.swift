import Foundation

// Checks a workplace's sending to a server without the network (Shifty/Core/Webhook.swift): the JSON sent, the server's
// answer read (with what the attendance system recorded), the address typed and as its page shows it, the offset of the
// clock, and what became of each sending, or what was recorded of it, as a day's detail shows it.
// TZ=Asia/Jerusalem webhook-check

var failures = 0
func expect(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok {
        failures += 1
        print("FAILED (line \(line)): \(what)")
    }
}

func json(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

// the JSON sent (LocalTime's months count from 0)
let start = LocalTime.date(2026, 11, 14, 8, 3)
let sent = json(Webhook.body(.start, at: start, offsetMinutes: 120, shiftID: "smk1", workplace: "המשרד",
                             location: Webhook.Fix(latitude: 32.0853, longitude: 34.7818, accuracy: 12)))
expect(sent["event"] as? String == "start", "the event")
expect(sent["at"] as? String == "2026-12-14T06:03:00.000Z", "the time in UTC, to the millisecond")
expect((sent["utcOffsetMinutes"] as? NSNumber)?.intValue == 120, "the clock's offset")
expect(sent["shiftId"] as? String == "smk1" && sent["workplace"] as? String == "המשרד", "the shift and its workplace")
let place = sent["location"] as? [String: Any]
expect((place?["latitude"] as? NSNumber)?.doubleValue == 32.0853 && (place?["longitude"] as? NSNumber)?.doubleValue == 34.7818
       && (place?["accuracy"] as? NSNumber)?.doubleValue == 12, "where the iPhone was")
let check = Webhook.body(.test, at: start, offsetMinutes: 120, shiftID: nil, workplace: "המשרד", location: nil)
let checked = json(check)
expect(checked["event"] as? String == "test", "a check")
expect(checked["shiftId"] is NSNull && checked["location"] is NSNull, "a check's shift and location are null")
expect(checked.keys.sorted() == ["at", "event", "location", "shiftId", "utcOffsetMinutes", "workplace"], "every key, always")
expect(!String(decoding: check, as: UTF8.self).contains("\\/"), "slashes as they are")
// an end with its shift's start, the tokens and what the Live Activity shows: each only where given
let ending = json(Webhook.body(.end, at: start, offsetMinutes: 120, shiftID: "smk1", workplace: "המשרד", location: nil,
                               shiftStart: LocalTime.date(2026, 11, 14, 7, 58),
                               push: Webhook.Tokens(device: "ab12", start: nil, environment: "production")))
expect(ending["shiftStart"] as? String == "2026-12-14T05:58:00.000Z", "an end with its shift's start")
let tokens = ending["push"] as? [String: Any]
expect(tokens?["device"] as? String == "ab12" && tokens?["start"] == nil && tokens?["environment"] as? String == "production",
       "the tokens there are")
expect(ending["activity"] == nil, "what the Live Activity shows, only on arriving")
let arriving = json(Webhook.body(.arrive, at: start, offsetMinutes: 120, shiftID: "sgiven", workplace: "המשרד", location: nil,
                                 live: Webhook.Live(goalSeconds: 30_600, goalHours: 8.5, workplace: "המשרד", dark: false,
                                                    breaks: true)))
let shown = arriving["activity"] as? [String: Any]
expect(arriving["event"] as? String == "arrive" && arriving["shiftId"] as? String == "sgiven", "arriving, with the id given ahead")
expect((shown?["goalSeconds"] as? NSNumber)?.doubleValue == 30_600 && (shown?["goalHours"] as? NSNumber)?.doubleValue == 8.5
       && shown?["workplace"] as? String == "המשרד" && shown?["dark"] as? Bool == false && shown?["breaks"] as? Bool == true,
       "what the Live Activity is to show")
expect(arriving["shiftStart"] == nil && arriving["push"] == nil, "nothing not given")
let noGoal = json(Webhook.body(.arrive, at: start, offsetMinutes: 120, shiftID: "sgiven", workplace: "המשרד", location: nil,
                               live: Webhook.Live(goalSeconds: nil, goalHours: 0, workplace: "המשרד", dark: true, breaks: false)))
expect((noGoal["activity"] as? [String: Any]).map { $0["goalSeconds"] == nil && $0["goalHours"] != nil } == true,
       "no goal, no key for it")
expect(Webhook.Event(rawValue: "sync") == .sync && Webhook.Event(rawValue: "leave") == .leave, "asking, and leaving")

// the server's answer
let taken = Webhook.reply(status: 200, data: Data(#"{"ok":true,"message":"נרשמה כניסה ב־08:03."}"#.utf8))
expect(taken == Webhook.Reply(ok: true, message: "נרשמה כניסה ב־08:03."), "taken, in its words")
expect(Webhook.reply(status: 200, data: Data(#"{"ok":false,"message":"  לא נרשמה.  "}"#.utf8))
       == Webhook.Reply(ok: false, message: "לא נרשמה."), "a 200 that says not, its words trimmed")
expect(Webhook.reply(status: 204, data: Data()) == Webhook.Reply(ok: true, message: nil), "a 2xx with nothing is taken, silently")
expect(Webhook.reply(status: 200, data: Data("OK".utf8)) == Webhook.Reply(ok: true, message: nil), "a 2xx with plain text too")
expect(Webhook.reply(status: 200, data: Data(#"{"ok":false}"#.utf8)).message == "השרת לא קיבל, ולא אמר למה.",
       "a refusal without words")
expect(Webhook.reply(status: 200, data: Data(#"{"ok":"yes","message":7}"#.utf8)) == Webhook.Reply(ok: true, message: nil),
       "keys of another kind are as none")
expect(Webhook.reply(status: 200, data: Data(#"{"ok":true,"message":"   "}"#.utf8)).message == nil, "blank words are none")
expect(Webhook.reply(status: 401, data: Data(#"{"ok":false,"message":"המפתח בכתובת שגוי."}"#.utf8))
       == Webhook.Reply(ok: false, message: "המפתח בכתובת שגוי."), "a 401 in its words")
expect(Webhook.reply(status: 404, data: Data(#"{"code":"NOT_FOUND","message":"Requested function was not found"}"#.utf8))
       == Webhook.Reply(ok: false, message: "Requested function was not found"), "a 404 with a message of its own")
expect(Webhook.reply(status: 502, data: Data("<html>Bad gateway</html>".utf8))
       == Webhook.Reply(ok: false, message: "השרת ענה בשגיאה 502."), "an error page")
expect(Webhook.reply(status: 500, data: Data(#"{"ok":true}"#.utf8)).ok == false, "a 5xx is never taken")
// what the attendance system recorded, and whether the server sends notifications, where it tells them
let recordedJSON = #"{"ok":true,"message":"","push":true,"attendance":{"asOf":"2026-12-14T06:30:00.000Z","pairs":[{"in":"2026-12-14T05:58:00.000Z","out":null,"inBy":"clock","outBy":null}]}}"#
let withRecord = Webhook.reply(status: 200, data: Data(recordedJSON.utf8))
expect(withRecord.ok && withRecord.message == nil && withRecord.push == true, "taken, silently, and it sends notifications")
expect(withRecord.attendance?.pairs == [Attendance.Pair(start: LocalTime.date(2026, 11, 14, 7, 58), end: nil, startBy: "clock",
                                                        endBy: nil)], "the record read")
let unread = Webhook.reply(status: 200, data: Data(#"{"ok":false,"attendance":"x","push":false}"#.utf8))
expect(!unread.ok && unread.attendance == nil && unread.push == false, "a record of another kind is none")
expect(Webhook.reply(status: 503, data: Data(recordedJSON.utf8)).attendance != nil, "read also with an answer not taken")
expect(Webhook.reply(status: 200, data: Data(#"{"ok":true}"#.utf8)) == Webhook.Reply(ok: true, message: nil),
       "a server that tells neither")
let long = String(repeating: "א", count: 1000)
expect(Webhook.reply(status: 200, data: Data("{\"message\":\"\(long)\"}".utf8)).message?.count == 400, "long words cut")

// the titles
expect(Webhook.title(.start, ok: false) == "⚠️ הכניסה לא דווחה" && Webhook.title(.end, ok: false) == "⚠️ היציאה לא דווחה",
       "what was not reported")
expect(Webhook.title(.end, ok: true) == "שליחה לשרת", "an answer taken")
expect(Webhook.title(.sync, ok: false) == "⚠️ השרת לא ענה", "asking, not answered")

// the address typed
let url = "https://abc.supabase.co/functions/v1/punch?key=Zx9-_a"
expect(Webhook.address(url)?.absoluteString == url, "an address with its key")
expect(Webhook.address("  " + url + "\n")?.absoluteString == url, "spaces and a line break around it let go")
expect(Webhook.address("HTTPS://example.com/hook") != nil, "the scheme in capitals")
expect(Webhook.address("http://example.com/hook") == nil, "not https")
expect(Webhook.address("example.com/hook") == nil, "no scheme")
expect(Webhook.address("https://") == nil && Webhook.address("") == nil, "no host")
expect(Webhook.address("https://exa mple.com") == nil, "a space inside")

// the clock's offset, in winter and in summer
let israel = TimeZone(identifier: "Asia/Jerusalem")!
expect(Webhook.offsetMinutes(at: start, in: israel) == 120, "Israel's winter")
expect(Webhook.offsetMinutes(at: LocalTime.date(2026, 6, 1, 8), in: israel) == 180, "Israel's summer")

// the address once kept: its host, the rest (and its key) as dots
expect(Webhook.masked(url) == "abc.supabase.co/•••", "the key out of sight")
expect(Webhook.masked(" https://example.com\n") == "example.com" && Webhook.masked("https://example.com/") == "example.com",
       "a bare host as it is")
expect(Webhook.masked("https://example.com?key=1") == "example.com/•••", "a key with no path hidden too")
expect(Webhook.masked("https://example.com:8443/hook") == "example.com:8443/•••", "a port kept")
expect(Webhook.masked("http://example.com/hook") == "" && Webhook.masked("") == "", "nothing where it can't be sent to")

// what became of each sending: Monday 14 December 2026, a shift from 8:03 to 17:10
let begun = LocalTime.date(2026, 11, 14, 8, 3)
let ended = LocalTime.date(2026, 11, 14, 17, 10)
let shift = Shift(id: "s1", start: begun, end: ended)
let later = LocalTime.date(2026, 11, 14, 20)
func sending(_ event: String, _ at: Date, ok: Bool?, sent: Date? = nil, shift: String = "s1") -> Webhook.Sending {
    Webhook.Sending(shift: shift, event: event, at: at, sent: sent ?? at, ok: ok)
}
let both = [sending("start", begun, ok: true), sending("end", ended, ok: true)]
expect(Webhook.marks(shift, both, since: nil, now: later) == Webhook.Marks(start: .taken(begun), end: .taken(ended)),
       "both taken, with the times sent")
expect(Webhook.marks(shift, both, since: nil, now: later)?.taken == true && Webhook.marks(shift, both, since: nil, now: later)?.missed == false,
       "nothing to fix")
let refused = [sending("start", begun, ok: true), sending("end", ended, ok: false)]
expect(Webhook.marks(shift, refused, since: nil, now: later) == Webhook.Marks(start: .taken(begun), end: .refused(ended))
       && Webhook.marks(shift, refused, since: nil, now: later)?.missed == true, "the end not taken: the day to fix")
expect(Webhook.marks(shift, [sending("start", begun, ok: true)], since: nil, now: later)
       == Webhook.Marks(start: .taken(begun), end: .unsent), "ended by hand: the end never sent")
expect(Webhook.marks(shift, [], since: nil, now: later) == nil, "nothing where it sends nothing")
expect(Webhook.marks(shift, [], since: LocalTime.date(2026, 11, 1), now: later) == Webhook.Marks(start: .unsent, end: .unsent),
       "added by hand where it sends: neither sent")
expect(Webhook.marks(shift, [], since: LocalTime.date(2026, 11, 14, 9), now: later) == nil, "begun before it sent: nothing")
expect(Webhook.marks(shift, [sending("start", begun, ok: true, shift: "other")], since: nil, now: later) == nil, "another's alone")
let running = Shift(id: "s1", start: begun)
expect(Webhook.marks(running, [sending("start", begun, ok: true)], since: nil, now: later) == Webhook.Marks(start: .taken(begun), end: nil)
       && Webhook.marks(running, [sending("start", begun, ok: true)], since: nil, now: later)?.taken == true, "running: no end yet")
let onItsWay = [sending("start", begun, ok: nil)]
expect(Webhook.marks(running, onItsWay, since: nil, now: begun.addingTimeInterval(30))?.start == .waiting(begun), "on its way")
expect(Webhook.marks(running, onItsWay, since: nil, now: begun.addingTimeInterval(600))?.start == .refused(begun),
       "no answer in two minutes: cut off")
var dayOff = Shift(id: "s1", start: begun, end: begun)
dayOff.type = .vacation
expect(Webhook.marks(dayOff, both, since: LocalTime.date(2026, 11, 1), now: later) == nil, "a day off sends nothing")
var deleted = shift
deleted.deleted = true
expect(Webhook.marks(deleted, both, since: nil, now: later) == nil, "a deleted one, nothing")

// what the attendance system recorded goes before what was sent: its times, from where they came
let clocked = LocalTime.date(2026, 11, 14, 7, 58)
let record = Attendance.Recorded(shift: "s1", start: clocked, startBy: "clock", end: ended, endBy: "portal", read: later)
expect(Webhook.marks(shift, refused, recorded: record, since: nil, now: later)
       == Webhook.Marks(start: .recorded(clocked, "clock"), end: .recorded(ended, "portal")), "as recorded")
expect(Webhook.marks(shift, refused, recorded: record, since: nil, now: later)?.taken == true
       && Webhook.marks(shift, refused, recorded: record, since: nil, now: later)?.missed == false, "recorded is taken")
let halfRecord = Attendance.Recorded(shift: "s1", start: clocked, startBy: "clock", end: nil, endBy: nil, read: later)
expect(Webhook.marks(shift, refused, recorded: halfRecord, since: nil, now: later)
       == Webhook.Marks(start: .recorded(clocked, "clock"), end: .refused(ended)), "an end the record lacks, as it was sent")
expect(Webhook.marks(shift, [], recorded: halfRecord, since: nil, now: later)
       == Webhook.Marks(start: .recorded(clocked, "clock"), end: .unsent), "recorded where nothing was sent")
let othersRecord = Attendance.Recorded(shift: "other", start: clocked, startBy: "clock", end: nil, endBy: nil, read: later)
expect(Webhook.marks(shift, [], recorded: othersRecord, since: nil, now: later) == nil, "another's record is not this one's")

// kept: the shift's last of each event in place of the one before, and the last four months alone
let retried = Webhook.keeping(sending("end", ended, ok: true, sent: later), in: refused, now: later)
expect(retried.count == 2 && retried.last?.ok == true && retried.first?.event == "start", "a second end in place of the first")
let old = sending("start", LocalTime.date(2026, 6, 1, 8), ok: true, shift: "s0")
let pruned = Webhook.keeping(sending("start", begun, ok: true), in: [old] + refused, now: later)
expect(pruned.count == 2 && !pruned.contains(old) && pruned.last == sending("start", begun, ok: true), "five months old, let go")
let data = try? JSONEncoder().encode(both)
expect(data.flatMap { try? JSONDecoder().decode([Webhook.Sending].self, from: $0) } == both, "kept as JSON and read back")

print(failures == 0 ? "Webhook: all checks passed" : "Webhook: \(failures) checks failed")
exit(failures == 0 ? 0 : 1)
