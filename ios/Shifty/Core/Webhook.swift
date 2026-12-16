import Foundation

/// A workplace's sending to a server (its page, "שליחה לשרת"): each shift started or ended here, by the app's button,
/// Siri, a widget, the Live Activity or a place's notification, is POSTed as JSON to an address the user sets, with its
/// time, its workplace and where the iPhone was, where the location is allowed. The server answers whether it took it,
/// in its own words, and a notification shows them. A shift added or changed by hand, or one from iCloud, is not sent.
/// What became of each, a day's detail shows. A server that also tells what the employer's attendance system recorded
/// has the shifts here brought in line with it (Core/Attendance.swift, Live/AttendanceSync.swift). Here what is sent and
/// what is read back, what became of each and the address as its page shows it, without the network
/// (Live/WebhookSend.swift sends and keeps).
enum Webhook {
    /// A shift started or ended, or a check of the address, which the server is to report nowhere.
    enum Event: String {
        case start, end, test
        /// To a server that tells what was recorded, reporting nothing: asked on opening the app; on arriving at the
        /// workplace, to watch for the time in after it; and on leaving it.
        case sync, arrive, leave
    }

    /// Where the iPhone was: its degrees, and how far off they may be, in meters.
    struct Fix: Equatable {
        var latitude: Double
        var longitude: Double
        var accuracy: Double
    }

    /// The iPhone's tokens for Apple's notifications, sent to a server that said it sends them (Reply.push).
    struct Tokens: Equatable {
        /// The iPhone's, for the notification that wakes the app with what was recorded.
        var device: String?
        /// The one that starts the shift's Live Activity (ActivityKit's push to start).
        var start: String?
        /// "production"; "sandbox" in a build run from Xcode.
        var environment: String
    }

    /// What the shift's Live Activity shows, sent on arriving, for the server to start it on finding the time in
    /// (LiveShift.state's fields; the goal from the time in).
    struct Live: Equatable {
        /// From the time in to the day's goal, with the breaks; none without a goal.
        var goalSeconds: Double?
        var goalHours: Double
        var workplace: String
        var dark: Bool
        var breaks: Bool
    }

    /// The JSON sent: {"event", "at" (UTC to the millisecond, as the files write a time), "utcOffsetMinutes" (the
    /// iPhone's clock's then), "shiftId" (null in a check), "workplace" (its name), "location" (or null)}; with an end,
    /// "shiftStart" (the shift's start, for the server to tell its end); to a server that sends notifications, "push"
    /// ({"device", "start", "environment"}); on arriving, "activity" ({"goalSeconds", "goalHours", "workplace", "dark",
    /// "breaks"}), "shiftId" being the one given ahead to the shift.
    static func body(_ event: Event, at date: Date, offsetMinutes: Int, shiftID: String?, workplace: String,
                     location: Fix?, shiftStart: Date? = nil, push: Tokens? = nil, live: Live? = nil) -> Data {
        let body = Body(event: event.rawValue, at: ISODate.string(date), utcOffsetMinutes: offsetMinutes, shiftId: shiftID,
                        workplace: workplace, location: location, shiftStart: shiftStart.map(ISODate.string), push: push,
                        live: live)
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
        let shiftStart: String?
        let push: Tokens?
        let live: Live?

        enum CodingKeys: String, CodingKey {
            case event, at, utcOffsetMinutes, shiftId, workplace, location, shiftStart, push, activity
        }

        enum FixKeys: String, CodingKey {
            case latitude, longitude, accuracy
        }

        enum PushKeys: String, CodingKey {
            case device, start, environment
        }

        enum LiveKeys: String, CodingKey {
            case goalSeconds, goalHours, workplace, dark, breaks
        }

        /// Each key of every sending written, a missing one as null; those of some, only where they are.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(event, forKey: .event)
            try c.encode(at, forKey: .at)
            try c.encode(utcOffsetMinutes, forKey: .utcOffsetMinutes)
            try c.encode(shiftId, forKey: .shiftId)
            try c.encode(workplace, forKey: .workplace)
            try c.encodeIfPresent(shiftStart, forKey: .shiftStart)
            if let push {
                var tokens = c.nestedContainer(keyedBy: PushKeys.self, forKey: .push)
                try tokens.encodeIfPresent(push.device, forKey: .device)
                try tokens.encodeIfPresent(push.start, forKey: .start)
                try tokens.encode(push.environment, forKey: .environment)
            }
            if let live {
                var shown = c.nestedContainer(keyedBy: LiveKeys.self, forKey: .activity)
                try shown.encodeIfPresent(live.goalSeconds, forKey: .goalSeconds)
                try shown.encode(live.goalHours, forKey: .goalHours)
                try shown.encode(live.workplace, forKey: .workplace)
                try shown.encode(live.dark, forKey: .dark)
                try shown.encode(live.breaks, forKey: .breaks)
            }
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

    /// The server's answer: whether it took what was sent, and its words, if it gave any; and, from a server that tells
    /// them, what the attendance system recorded and whether it sends notifications through Apple.
    struct Reply: Equatable {
        var ok: Bool
        var message: String?
        var attendance: Attendance.Told? = nil
        var push: Bool? = nil
    }

    /// A 2xx is taken, unless its JSON says "ok": false; anything else is not. The words are the JSON's "message", or,
    /// where it is not taken and gave none, what is known. What was recorded is read either way.
    static func reply(status: Int, data: Data) -> Reply {
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        let words = answer?.message
            .map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400)) }
            .flatMap { $0.isEmpty ? nil : $0 }
        let success = (200..<300).contains(status)
        if success && answer?.ok != false {
            return Reply(ok: true, message: words, attendance: answer?.attendance, push: answer?.push)
        }
        return Reply(ok: false, message: words ?? (success ? "השרת לא קיבל, ולא אמר למה." : "השרת ענה בשגיאה \(status)."),
                     attendance: answer?.attendance, push: answer?.push)
    }

    /// A reply's JSON, each key read alone: one of another kind is as none.
    private struct Answer: Decodable {
        var ok: Bool?
        var message: String?
        var attendance: Attendance.Told?
        var push: Bool?

        enum CodingKeys: String, CodingKey {
            case ok, message, attendance, push
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ok = try? c.decode(Bool.self, forKey: .ok)
            message = try? c.decode(String.self, forKey: .message)
            attendance = try? c.decode(Attendance.Told.self, forKey: .attendance)
            push = try? c.decode(Bool.self, forKey: .push)
        }
    }

    /// A notification's title: that the server has an answer, or what was not reported.
    static func title(_ event: Event, ok: Bool) -> String {
        guard !ok else { return "שליחה לשרת" }
        switch event {
        case .start: return "⚠️ הכניסה לא דווחה"
        case .end: return "⚠️ היציאה לא דווחה"
        case .test: return "⚠️ הבדיקה לא עברה"
        case .sync, .arrive, .leave: return "⚠️ השרת לא ענה"
        }
    }

    /// The address typed, if it can be sent to: https, with a host; spaces and line breaks around it let go.
    static func address(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty else { return nil }
        return parts.url
    }

    /// An address as its workplace's page shows it once kept: its host, and dots for the rest, which may hold a key.
    /// Nothing where it can't be sent to.
    static func masked(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address(trimmed) != nil, let parts = URLComponents(string: trimmed), let host = parts.host else { return "" }
        let port = parts.port.map { ":\($0)" } ?? ""
        let bare = (parts.path.isEmpty || parts.path == "/") && parts.query == nil && parts.fragment == nil
        return host + port + (bare ? "" : "/•••")
    }

    // MARK: What became of each

    /// A shift's start or end sent, and what became of it: kept on this iPhone alone, as the address is, for a day's
    /// detail to show whether it was reported.
    struct Sending: Codable, Equatable {
        var shift: String
        /// Its Event: "start" or "end".
        var event: String
        /// The shift's start or end, as it was sent.
        var at: Date
        /// When it was sent.
        var sent: Date
        /// Whether the server took it; none while it is on its way, or where the app was stopped before the answer.
        var ok: Bool?
    }

    /// How long the sendings are kept, in days: as the place's crossings.
    static let keptDays = 120
    /// A sending with no answer after this was cut off: as not taken.
    static let longestWait: TimeInterval = 120

    /// The sendings with one more: in place of the shift's earlier one of the same event, and those sent more than
    /// four months before `now` let go.
    static func keeping(_ sending: Sending, in list: [Sending], now: Date) -> [Sending] {
        let since = now.addingTimeInterval(-Double(keptDays) * 86_400)
        return list.filter { $0.sent > since && ($0.shift != sending.shift || $0.event != sending.event) } + [sending]
    }

    /// A shift's start or end, as its sending left it, or as the attendance system recorded it.
    enum Mark: Equatable {
        /// Sent with this time, and taken.
        case taken(Date)
        /// Sent with this time, and not taken, or cut off before an answer.
        case refused(Date)
        /// Sent with this time, its answer still to come.
        case waiting(Date)
        /// Never sent: added or changed by hand, or with no address set.
        case unsent
        /// Recorded in the attendance system at this time, from where it came (Attendance.by).
        case recorded(Date, String?)

        var isTaken: Bool {
            switch self {
            case .taken, .recorded: return true
            case .refused, .waiting, .unsent: return false
            }
        }

        /// The day is to be fixed where it reports: not taken, or never sent.
        var missed: Bool {
            switch self {
            case .refused, .unsent: return true
            case .taken, .waiting, .recorded: return false
            }
        }
    }

    /// A shift's start and end, as their sendings left them.
    struct Marks: Equatable {
        var start: Mark
        /// None while the shift runs.
        var end: Mark?

        var missed: Bool { start.missed || end?.missed == true }
        var taken: Bool { start.isTaken && end?.isTaken != false }
    }

    /// What a shift's sending left, where there is something to show: one of its sendings kept, what the attendance
    /// system recorded of it (`recorded`, which goes before a sending), or its workplace sending since before it began
    /// (`since`; none where it doesn't send), what is missing then never sent. A day off, nothing.
    static func marks(_ shift: Shift, _ list: [Sending], recorded: Attendance.Recorded? = nil, since: Date?,
                      now: Date) -> Marks? {
        guard shift.type == .work, !shift.deleted else { return nil }
        let own = list.filter { $0.shift == shift.id }
        let record = recorded?.shift == shift.id ? recorded : nil
        guard !own.isEmpty || record != nil || since.map({ shift.start >= $0 }) == true else { return nil }
        func mark(_ event: Event) -> Mark {
            if let record {
                if event == .start, let at = record.start { return .recorded(at, record.startBy) }
                if event == .end, let at = record.end { return .recorded(at, record.endBy) }
            }
            guard let sending = own.last(where: { $0.event == event.rawValue }) else { return .unsent }
            switch sending.ok {
            case true?: return .taken(sending.at)
            case false?: return .refused(sending.at)
            case nil: return now.timeIntervalSince(sending.sent) < longestWait ? .waiting(sending.at) : .refused(sending.at)
            }
        }
        return Marks(start: mark(.start), end: shift.end == nil ? nil : mark(.end))
    }
}
