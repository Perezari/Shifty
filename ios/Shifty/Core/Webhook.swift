import Foundation

/// A workplace's sending to a server (its page, "שליחה לשרת"): each shift started or ended here, by the app's button,
/// Siri, a widget, the Live Activity or a place's notification, is POSTed as JSON to an address the user sets, with its
/// time, its workplace and where the iPhone was, where the location is allowed. The server answers whether it took it,
/// in its own words, and a notification shows them. A shift added or changed by hand, or one from iCloud, is not sent.
/// Here what is sent and what is read back, without the network (Live/WebhookSend.swift sends).
enum Webhook {
    /// A shift started or ended, or a check of the address, which the server is to report nowhere.
    enum Event: String {
        case start, end, test
    }

    /// Where the iPhone was: its degrees, and how far off they may be, in meters.
    struct Fix: Equatable {
        var latitude: Double
        var longitude: Double
        var accuracy: Double
    }

    /// The JSON sent: {"event", "at" (UTC to the millisecond, as the files write a time), "utcOffsetMinutes" (the
    /// iPhone's clock's then), "shiftId" (null in a check), "workplace" (its name), "location" (or null)}.
    static func body(_ event: Event, at date: Date, offsetMinutes: Int, shiftID: String?, workplace: String,
                     location: Fix?) -> Data {
        let body = Body(event: event.rawValue, at: ISODate.string(date), utcOffsetMinutes: offsetMinutes, shiftId: shiftID,
                        workplace: workplace, location: location)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(body)) ?? Data()
    }

    private struct Body: Encodable {
        let event: String
        let at: String
        let utcOffsetMinutes: Int
        let shiftId: String?
        let workplace: String
        let location: Fix?

        enum CodingKeys: String, CodingKey {
            case event, at, utcOffsetMinutes, shiftId, workplace, location
        }

        enum FixKeys: String, CodingKey {
            case latitude, longitude, accuracy
        }

        /// Each key written, a missing one as null.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(event, forKey: .event)
            try c.encode(at, forKey: .at)
            try c.encode(utcOffsetMinutes, forKey: .utcOffsetMinutes)
            try c.encode(shiftId, forKey: .shiftId)
            try c.encode(workplace, forKey: .workplace)
            guard let location else {
                try c.encodeNil(forKey: .location)
                return
            }
            var fix = c.nestedContainer(keyedBy: FixKeys.self, forKey: .location)
            try fix.encode(location.latitude, forKey: .latitude)
            try fix.encode(location.longitude, forKey: .longitude)
            try fix.encode(location.accuracy, forKey: .accuracy)
        }
    }

    /// The offset of the iPhone's clock from UTC at a moment, in minutes: 120 in Israel's winter, 180 in its summer.
    static func offsetMinutes(at date: Date, in zone: TimeZone = .current) -> Int {
        zone.secondsFromGMT(for: date) / 60
    }

    /// The server's answer: whether it took what was sent, and its words, if it gave any.
    struct Reply: Equatable {
        var ok: Bool
        var message: String?
    }

    /// A 2xx is taken, unless its JSON says "ok": false; anything else is not. The words are the JSON's "message", or,
    /// where it is not taken and gave none, what is known.
    static func reply(status: Int, data: Data) -> Reply {
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        let words = answer?.message
            .map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400)) }
            .flatMap { $0.isEmpty ? nil : $0 }
        let success = (200..<300).contains(status)
        if success && answer?.ok != false {
            return Reply(ok: true, message: words)
        }
        return Reply(ok: false, message: words ?? (success ? "השרת לא קיבל, ולא אמר למה." : "השרת ענה בשגיאה \(status)."))
    }

    /// A reply's JSON, each key read alone: one of another kind is as none.
    private struct Answer: Decodable {
        var ok: Bool?
        var message: String?

        enum CodingKeys: String, CodingKey {
            case ok, message
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ok = try? c.decode(Bool.self, forKey: .ok)
            message = try? c.decode(String.self, forKey: .message)
        }
    }

    /// A notification's title: that the server has an answer, or what was not reported.
    static func title(_ event: Event, ok: Bool) -> String {
        guard !ok else { return "שליחה לשרת" }
        switch event {
        case .start: return "⚠️ הכניסה לא דווחה"
        case .end: return "⚠️ היציאה לא דווחה"
        case .test: return "⚠️ הבדיקה לא עברה"
        }
    }

    /// The address typed, if it can be sent to: https, with a host; spaces and line breaks around it let go.
    static func address(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty else { return nil }
        return parts.url
    }
}
