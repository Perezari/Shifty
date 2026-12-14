import Foundation

// Checks a workplace's sending to a server without the network (Shifty/Core/Webhook.swift): the JSON sent, the server's
// answer read, the address typed, and the offset of the clock.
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
let long = String(repeating: "א", count: 1000)
expect(Webhook.reply(status: 200, data: Data("{\"message\":\"\(long)\"}".utf8)).message?.count == 400, "long words cut")

// the titles
expect(Webhook.title(.start, ok: false) == "⚠️ הכניסה לא דווחה" && Webhook.title(.end, ok: false) == "⚠️ היציאה לא דווחה",
       "what was not reported")
expect(Webhook.title(.end, ok: true) == "שליחה לשרת", "an answer taken")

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

print(failures == 0 ? "Webhook: all checks passed" : "Webhook: \(failures) checks failed")
exit(failures == 0 ? 0 : 1)
