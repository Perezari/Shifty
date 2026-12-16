import SwiftUI
import UIKit

/// The pay period as a month of days (app.js renderCalendar), a heat map of the work: each day worked filled
/// by its hours against its standard, red when it fell short, a day off and a holiday marked, and today
/// ringed. A day opens with its shifts, to add one or a day off; a long press lifts it with its menu. Drawn
/// again each minute while it is on screen.
struct CalendarView: View {
    @Environment(ShiftStore.self) private var store
    @Environment(\.lifter) private var lifter
    @State private var offset = 0
    @State private var picking = false
    @State private var opened: DayRef?
    @State private var adding: DayRef?
    @State private var adjusting: DayRef?
    @State private var copying: Shift?
    /// The minute the month shows, again each minute while it is on screen.
    @State private var now = Date()
    @AppStorage(HebrewDates.key) private var hebrewDate = false
    @AppStorage(UnrecordedDays.key) private var marksUnrecorded = true

    var body: some View {
        let range = Calc.period(around: now, monthStartDay: store.settings.monthStartDay, offset: offset)
        month(range, at: now)
            // a day's shifts just deleted, offered back for a few seconds
            .safeAreaInset(edge: .bottom, spacing: 0) {
                UndoStrip()
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("לוח")
            .minutes($now)
            .toolbar {
                // back to the period of today, from any other
                if offset != 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("היום") {
                            withAnimation { offset = 0 }
                        }
                    }
                }
            }
            .sheet(item: $opened) { day in
                // its own place to lift a shift over, as a sheet is drawn over the tabs
                DayDetail(date: day.date)
                    .environment(store)
                    .liftHost()
            }
            .sheet(item: $adding) { day in
                ShiftEditor(shift: nil, day: day.date)
                    .environment(store)
            }
            .sheet(item: $adjusting) { day in
                AdjustmentSheet(day: day.date)
                    .environment(store)
            }
            .sheet(item: $copying) { shift in
                ShiftEditor(shift: nil, day: Date(), from: shift)
                    .environment(store)
            }
            .sheet(isPresented: $picking) {
                PeriodPicker(current: Calc.periodMonth(range)) { year, month in
                    offset = Calc.periodOffset(year: year, month0: month, monthStartDay: store.settings.monthStartDay, now: Date())
                }
                .environment(store)
            }
            #if DEBUG
            .task {
                if Screenshot.current == .day {
                    // after the tab has appeared: a sheet asked for during the switch is dropped
                    try? await Task.sleep(for: .seconds(1.5))
                    // the last day worked before today, not a Saturday's empty sheet
                    let today = LocalTime.startOfDay(Date())
                    let last = store.shifts.filter { $0.type == .work && $0.end != nil && $0.start < today }.map(\.start).max()
                    opened = DayRef(date: LocalTime.startOfDay(last ?? LocalTime.addingDays(-1, to: today)))
                }
            }
            #endif
    }

    private func month(_ range: TimeRange, at date: Date) -> some View {
        Perf.drew("לוח")
        let settings = store.settings
        let summary = Calc.summary(store.shifts, settings, range: range, asOf: date.ms)
        let days = Calc.gridDays(range)
        let today = LocalTime.dayKey(date)
        // each day's shifts or day off, for its menu and its lifted card
        let records = Dictionary(grouping: store.shifts.filter { $0.start >= range.start && $0.start < range.end },
                                 by: { LocalTime.dayKey($0.start) })
        let sick = Calc.sickDates(of: store.shifts)
        let before = Calc.workedBefore(store.shifts, settings, range: range, asOf: date.ms)
        let unrecorded: Set<String> = marksUnrecorded ? Calc.unrecordedDays(store.shifts, settings, range: range, asOf: date.ms) : []
        let cells = [
            SummaryCell(title: "ימי עבודה", value: String(summary.totals.workedDays)),
            SummaryCell(title: "שעות", value: Format.hoursToHM(summary.totals.netHours)),
            SummaryCell(title: "שעות חוסר", value: Format.hoursToHM(summary.shortfall.total)),
            SummaryCell(title: "סה״כ", value: Format.moneyShort(summary.totals.total, settings.currency)),
        ]
        return ScrollView {
            VStack(spacing: 12) {
                PeriodBar(range: range, offset: $offset, hebrew: hebrewDate) { picking = true }
                VStack(spacing: 8) {
                    // the days as large as the screen's width has room for, square
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                        ForEach(Format.weekdays, id: \.self) { name in
                            Text(name.replacingOccurrences(of: "׳", with: ""))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(days, id: \.self) { day in
                            let key = LocalTime.dayKey(day)
                            let inPeriod = day >= range.start && day < range.end
                            let cell = DayCell(date: day, inPeriod: inPeriod, today: key == today,
                                               sum: inPeriod ? summary.days[key] : nil, settings: settings, hebrew: hebrewDate,
                                               unrecorded: unrecorded.contains(key))
                            if inPeriod {
                                let onDay = (records[key] ?? []).sorted { $0.start < $1.start }
                                Button {
                                    // not the finger lifted after a long press
                                    if lifter?.isShowing != true { opened = DayRef(date: day) }
                                } label: {
                                    cell
                                }
                                .buttonStyle(.plain)
                                .liftable(card: true) {
                                    DayPreview(date: day, shifts: onDay, settings: settings, sickDates: sick, before: before,
                                               holidayPays: summary.holidayPays.filter { LocalTime.dayKey($0.date) == key })
                                } sections: {
                                    daySections(day, onDay)
                                }
                            } else {
                                cell
                            }
                        }
                    }
                }
                .card(padding: 6)
                SummaryCard(cells: cells)
                PeriodCards(summary: summary, shifts: store.shifts, settings: settings, date: date)
            }
            .padding(.horizontal, ScreenMargin.side)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    /// A day's menu: an empty day takes a shift or a day off; a day with any opens, is copied to today, or is
    /// emptied.
    private func daySections(_ day: Date, _ onDay: [Shift]) -> [LiftSection] {
        if onDay.isEmpty {
            return [.adding(shift: { adding = DayRef(date: day) }, dayOff: { type in
                withAnimation { _ = store.addDayOff(day, type: type) }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }, adjustment: { adjusting = DayRef(date: day) })]
        }
        var items = [LiftItem(title: "פתיחת היום", systemImage: "calendar") { opened = DayRef(date: day) }]
        if onDay.count == 1, let only = onDay.first, store.canCopyToToday(only) {
            items.append(LiftItem(title: "שכפול להיום", systemImage: "plus.square.on.square") { copying = only })
        }
        let delete = LiftItem(title: onDay.count > 1 ? "מחיקת המשמרות" : "מחיקה", systemImage: "trash", destructive: true) {
            // as one deletion, which the strip brings back at once
            withAnimation { store.delete(onDay.map(\.id)) }
        }
        return [LiftSection(items: items), LiftSection(items: [delete])]
    }
}

/// A day to open in a sheet.
struct DayRef: Identifiable {
    let date: Date
    var id: String { LocalTime.dayKey(date) }
}

/// A day of the calendar, square, its number in the very middle of every day, and at its bottom what the day holds: the
/// hours worked, a sum once or the holiday's name. A day off fills the whole day with its color, its word at the bottom
/// and its symbol in the top left corner. The Hebrew day is in the top right one when it is on.
private struct DayCell: View {
    let date: Date
    let inPeriod: Bool
    let today: Bool
    let sum: DaySum?
    let settings: Settings
    let hebrew: Bool
    /// A past day of work with nothing recorded (Calc.unrecordedDays): a dashed frame.
    var unrecorded = false

    var body: some View {
        let _ = Perf.drew("יום")
        let holiday = holidayInfo
        let off = sum?.dayOff
        ZStack {
            Text(verbatim: String(LocalTime.parts(date).day))
                .font(.system(size: 17, weight: numberWeight))
                .monospacedDigit()
                .foregroundStyle(numberColor(holiday))
            under(off, holiday)
                .padding(.bottom, 4)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .overlay(alignment: .topLeading) {
            if hebrew && inPeriod {
                Text(Holidays.hebrewDate(date).day)
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(off != nil ? Color.white.opacity(0.85) : Color.secondary)
                    .padding(.top, 3)
                    .padding(.leading, 5)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let off {
                DayOffSymbol(type: off, size: 11)
                    .foregroundStyle(.white)
                    .padding(.top, 4)
                    .padding(.trailing, 4)
            }
        }
        .background {
            if let off {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(off.dayOffColor.gradient)
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(fill(holiday))
            }
        }
        .overlay {
            if today {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.6)
                // a gap between the ring and a day's full color
                if off != nil {
                    RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                        .strokeBorder(Color.cardBackground, lineWidth: 1.4)
                        .padding(1.6)
                }
            } else if unrecorded {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.75), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            }
        }
        .accessibilityHint(unrecorded ? "יום עבודה בלי רישום" : "")
        .opacity(inPeriod ? 1 : 0.3)
        .contentShape(Rectangle())
    }

    /// What the day holds, under its number.
    @ViewBuilder
    private func under(_ off: ShiftType?, _ holiday: Holidays.Info?) -> some View {
        if let off {
            Text(off.dayOffWord)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityLabel(off.dayOffTitle)
        } else if let sum, sum.count > 0 {
            Text(Format.hoursToHM(sum.netHours))
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(sum.short ? Color.red : Color.secondary)
        } else if let sum, sum.adjustment != 0 {
            Text(Format.signedMoney(sum.adjustment, settings.currency))
                .font(.system(size: 8, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else if let name = holiday?.name {
            Text(name)
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(Color.holidayGold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    /// The day's holiday, when the holidays are on.
    private var holidayInfo: Holidays.Info? {
        guard inPeriod, settings.holidaysEnabled else { return nil }
        let info = Holidays.info(date)
        return info.kind == nil ? nil : info
    }

    private var worked: Bool {
        (sum?.count ?? 0) > 0
    }

    private var numberWeight: Font.Weight {
        if sum?.dayOff != nil { return .bold }
        if today { return .heavy }
        return worked ? .bold : .medium
    }

    private func numberColor(_ holiday: Holidays.Info?) -> Color {
        if sum?.dayOff != nil { return .white }
        if let sum, sum.short { return .red }
        if worked { return .accentColor }
        if holiday != nil { return Color.holidayGold }
        return today ? .accentColor : .primary
    }

    /// Accent by the share of the standard worked; red when short; the holiday's color for a holiday, lighter for a
    /// shortened day. A day off has its own (body).
    private func fill(_ holiday: Holidays.Info?) -> Color {
        if let sum, sum.count > 0 {
            if sum.short { return Color.red.opacity(0.13) }
            let standard = Calc.standardHours(date, settings)
            let share = max(0, min(1, standard > 0 ? sum.netHours / standard : 0))
            return Color.accentColor.opacity(0.09 + share * 0.17)
        }
        if let holiday {
            return Color.holidayGold.opacity(holiday.kind == .chag ? 0.14 : 0.07)
        }
        return inPeriod ? Color.primary.opacity(0.04) : Color.clear
    }
}

/// A day's shifts and adding to them (app.js openDayDetail): a day is either work, one shift or more, or one
/// paid day off, never both. The days around it are pages: a swipe, or an arrow beside the date, moves to the day
/// before or after, the day before on the right. A shift goes from its long press's menu, as a swipe is the pages'.
struct DayDetail: View {
    let date: Date
    @AppStorage(HebrewDates.key) private var hebrewDate = false
    @Environment(ShiftStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.lifter) private var lifter
    /// What became of each sending to a server, watched: an answer that comes with the day open shows at once.
    @AppStorage(Webhook.sendingsKey) private var sendingsData = Data()
    /// What the attendance system recorded of each shift, where a workplace's server tells it, watched the same way.
    @AppStorage(Webhook.clockedKey) private var clockedData = Data()
    /// The day shown, in days from `date`.
    @State private var page: Int? = 0
    @State private var adding = false
    @State private var adjusting = false
    @State private var editing: Shift?
    @State private var copying: Shift?
    /// A shift in the hours of a day's stay at work, to be recorded.
    @State private var recording: Shift?

    /// The days a swipe reaches, each way: two months.
    private static let reach = 62

    /// The day shown.
    private var day: Date {
        LocalTime.addingDays(page ?? 0, to: LocalTime.startOfDay(date))
    }

    var body: some View {
        let settings = store.settings
        let all = store.shifts
        let sick = Calc.sickDates(of: all)
        let before = Calc.workedBefore(all, settings, asOf: Date().ms)
        // each day's shifts, once for all the pages
        let byDay = Dictionary(grouping: all) { LocalTime.dayKey($0.start) }
        // the stays at work by the location, and what became of each sending to a server, this iPhone's
        let stays = Stays.of(Place.crossings())
        let sendings = Webhook.sendings(from: sendingsData)
        let clocked = Webhook.clocked(from: clockedData)
        NavigationStack {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(-Self.reach...Self.reach, id: \.self) { offset in
                        let day = LocalTime.addingDays(offset, to: LocalTime.startOfDay(date))
                        dayPage(day, (byDay[LocalTime.dayKey(day)] ?? []).sorted { $0.start < $1.start }, settings, sick, before, all,
                                Stays.day(LocalTime.dayKey(day), stays), sendings, clocked)
                            .containerRelativeFrame(.horizontal)
                            .id(offset)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            // the day opened, in the middle of the days each way
            .defaultScrollAnchor(.center)
            .scrollIndicators(.hidden)
            // a shift just deleted here, offered back at the sheet's bottom, as the tabs' is under it
            .safeAreaInset(edge: .bottom, spacing: 0) {
                UndoStrip()
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle(Format.dateFull(day))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        step(-1)
                    } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .disabled((page ?? 0) <= -Self.reach)
                    .accessibilityLabel("היום הקודם")
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(Format.dateFull(day))
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if hebrewDate || holidayLine(day, settings) != nil {
                            dateLine(day, settings)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        step(1)
                    } label: {
                        Image(systemName: "chevron.forward")
                    }
                    .disabled((page ?? 0) >= Self.reach)
                    .accessibilityLabel("היום הבא")
                }
            }
            .sensoryFeedback(.selection, trigger: page)
            .sheet(isPresented: $adding) {
                ShiftEditor(shift: nil, day: day)
                    .environment(store)
            }
            .sheet(item: $recording) { shift in
                ShiftEditor(shift: nil, day: shift.start, from: shift)
                    .environment(store)
            }
            .sheet(isPresented: $adjusting) {
                AdjustmentSheet(day: day)
                    .environment(store)
            }
            .sheet(item: $editing) { shift in
                ShiftEditor(shift: shift, day: nil)
                    .environment(store)
            }
            .sheet(item: $copying) { shift in
                ShiftEditor(shift: nil, day: Date(), from: shift)
                    .environment(store)
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// A day's page: its shifts or day off, each opening, and lifted by a long press with its menu; whether each was
    /// reported where its workplace sends to a server, or how the attendance system recorded it; when the iPhone arrived
    /// at work and left by the location; and adding to it.
    private func dayPage(_ day: Date, _ shifts: [Shift], _ settings: Settings, _ sick: Set<String>,
                         _ before: [String: WorkedBefore], _ all: [Shift], _ stays: [Stay],
                         _ sendings: [Webhook.Sending], _ clocked: [Attendance.Recorded]) -> some View {
        let hasDayOff = shifts.contains { $0.isDayOff }
        let hasWork = shifts.contains { $0.type == .work }
        let holidayPays = Calc.holidayPays(all, settings, range: Calc.dayRange(day), asOf: Date().ms)
        let sent = Self.sent(shifts, sendings, clocked, settings)
        return ScrollView {
            VStack(spacing: 10) {
                if shifts.isEmpty && holidayPays.isEmpty {
                    Text("אין משמרת ביום זה")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }
                ForEach(shifts) { shift in
                    let breakdown = Calc.breakdown(shift, settings, asOf: Date().ms, sickDates: sick, before: before[shift.id])
                    Button {
                        // not the finger lifted after a long press
                        if lifter?.isShowing != true { editing = shift }
                    } label: {
                        ShiftRow(shift: shift, breakdown: breakdown, currency: settings.currency, showsDate: false,
                                 byHours: settings.isMonthly(shift), place: settings.placeName(of: shift))
                    }
                    .buttonStyle(.plain)
                    .shiftMenu(shift, breakdown, settings, edit: { editing = shift }, copy: { copying = shift })
                }
                ForEach(holidayPays) { pay in
                    HolidayPayRow(day: pay, currency: settings.currency,
                                  place: settings.workplaces.isEmpty ? nil : settings.place(pay.place.isEmpty ? nil : pay.place).name,
                                  showsDate: false)
                }
                ForEach(sent) { shift in
                    SentRow(marks: shift.marks)
                }
                ForEach(Array(stays.enumerated()), id: \.offset) { _, stay in
                    StayRow(stay: stay, place: settings.workplaces.isEmpty ? nil : settings.place(stay.place).name,
                            record: hasWork || hasDayOff ? nil : Self.shift(in: stay).map { shift in { recording = shift } })
                }
                if !hasDayOff {
                    VStack(spacing: 10) {
                        Button {
                            adding = true
                        } label: {
                            Label("הוספת משמרת ליום זה", systemImage: "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        if !hasWork {
                            HStack(spacing: 10) {
                                Button {
                                    addDayOff(.vacation, on: day)
                                } label: {
                                    Text("יום חופש")
                                        .frame(maxWidth: .infinity)
                                }
                                Button {
                                    addDayOff(.sick, on: day)
                                } label: {
                                    Text("יום מחלה")
                                        .frame(maxWidth: .infinity)
                                }
                                Button {
                                    addDayOff(.reserve, on: day)
                                } label: {
                                    Text("מילואים")
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .buttonStyle(.glass)
                        }
                    }
                    .controlSize(.large)
                    .padding(.top, 6)
                }
                Button {
                    adjusting = true
                } label: {
                    Label("תוספת או ניכוי", systemImage: "plusminus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
            .padding(.horizontal, ScreenMargin.side)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    /// A new shift in a stay's hours, at its workplace, where both are known and on one day.
    private static func shift(in stay: Stay) -> Shift? {
        guard let arrived = stay.arrived, let left = stay.left,
              LocalTime.dayKey(arrived) == LocalTime.dayKey(left) else { return nil }
        return Shift(id: "stay", start: arrived, end: left, workplaceId: stay.place)
    }

    /// The day's shifts whose sending to a server, or the attendance system's record, left something to show
    /// (Webhook.marks).
    private static func sent(_ shifts: [Shift], _ sendings: [Webhook.Sending], _ clocked: [Attendance.Recorded],
                             _ settings: Settings) -> [SentShift] {
        let now = Date()
        return shifts.compactMap { shift in
            Webhook.marks(shift, sendings, recorded: clocked.last { $0.shift == shift.id },
                          since: Webhook.since(settings.workplace(of: shift)?.id), now: now)
                .map { SentShift(id: shift.id, marks: $0) }
        }
    }

    /// The day before (-1) or after (1), sliding in.
    private func step(_ by: Int) {
        let next = min(Self.reach, max(-Self.reach, (page ?? 0) + by))
        withAnimation { page = next }
    }

    /// "ערב פסח · יום מקוצר", or the holiday's name.
    private func holidayLine(_ day: Date, _ settings: Settings) -> String? {
        guard settings.holidaysEnabled else { return nil }
        let info = Holidays.info(day)
        guard let kind = info.kind, let name = info.name else { return nil }
        return kind == .short ? name + " · יום מקוצר" : name
    }

    /// The Hebrew date when it is on, "כ״ג בחשוון תשפ״ז", then the holiday's line in its color.
    private func dateLine(_ day: Date, _ settings: Settings) -> Text {
        let holiday = holidayLine(day, settings).map { Text($0).foregroundStyle(Color.holidayGold) }
        guard hebrewDate else { return holiday ?? Text(verbatim: "") }
        let hebrew = Text(Format.hebrewDate(day) + " " + Holidays.hebrewDate(day).year).foregroundStyle(.secondary)
        guard let holiday else { return hebrew }
        return hebrew + Text(verbatim: " · ").foregroundStyle(.secondary) + holiday
    }

    private func addDayOff(_ type: ShiftType, on day: Date) {
        store.addDayOff(day, type: type)
        dismiss()
    }
}

/// A shift and what its sending to a server left.
private struct SentShift: Identifiable {
    let id: String
    let marks: Webhook.Marks
}

/// Whether a shift's start and end reached its workplace's server (Webhook.marks): at a glance a check where both were
/// taken, a warning where one was not, or never sent, so that the day to fix where it reports stands out.
private struct SentRow: View {
    let marks: Webhook.Marks

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(recorded ? "מערכת הנוכחות" : "שליחה לשרת")
                    .font(.body.weight(.semibold))
                line
                    .font(.footnote)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .card(padding: 14)
    }

    /// Whether the attendance system's record shows here, in place of what was sent.
    private var recorded: Bool {
        if case .recorded = marks.start { return true }
        if case .recorded? = marks.end { return true }
        return false
    }

    private var symbol: String {
        marks.missed ? "exclamationmark.triangle.fill" : marks.taken ? "checkmark.circle.fill" : "paperplane.fill"
    }

    private var tint: AnyShapeStyle {
        marks.missed ? AnyShapeStyle(Color.orange) : marks.taken ? AnyShapeStyle(Color.green) : AnyShapeStyle(.tint)
    }

    /// "כניסה 08:03 · יציאה 17:10 לא דווחה": each as it was sent, what was not taken or never sent in orange; or as it
    /// was recorded, "כניסה 07:58 בשעון".
    private var line: Text {
        let start = part("כניסה", marks.start)
        guard let end = marks.end else { return start }
        return start + Text(verbatim: " · ").foregroundStyle(.secondary) + part("יציאה", end)
    }

    private func part(_ name: String, _ mark: Webhook.Mark) -> Text {
        switch mark {
        case .taken(let at):
            return Text(name + " " + Format.clock(at)).foregroundStyle(.secondary)
        case .waiting(let at):
            return Text(name + " " + Format.clock(at) + " נשלחת").foregroundStyle(.secondary)
        case .refused(let at):
            return Text(name + " " + Format.clock(at) + " לא דווחה").foregroundStyle(.orange)
        case .unsent:
            return Text(name + " לא נשלחה").foregroundStyle(.orange)
        case .recorded(let at, let by):
            return Text(name + " " + Format.clock(at) + Attendance.by(by)).foregroundStyle(.secondary)
        }
    }
}

/// When the iPhone arrived at work on a day and left, by the location reminder's place (Place, Stays), beside the
/// shifts recorded; on a day with none, a shift in those hours a tap away.
private struct StayRow: View {
    let stay: Stay
    /// Its workplace's name, with more than one.
    var place: String? = nil
    /// Records a shift in its hours; nil where the day has one, or its hours aren't both known on one day.
    var record: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "location.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text("לפי המיקום")
                        .font(.body.weight(.semibold))
                    Text(([place, times] as [String?]).compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if let record {
                Button(action: record) {
                    Label("רישום משמרת בשעות האלה", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
        }
        .card(padding: 14)
    }

    /// "הגעה 07:52 · יציאה 17:10": the leaving the next day's after a night, or still there.
    private var times: String {
        var parts: [String] = []
        if let arrived = stay.arrived { parts.append("הגעה " + Format.clock(arrived)) }
        if let left = stay.left {
            let nextDay = stay.arrived.map { LocalTime.dayKey($0) != LocalTime.dayKey(left) } ?? false
            parts.append("יציאה " + Format.clock(left) + (nextDay ? " למחרת" : ""))
        } else if let arrived = stay.arrived, Date().timeIntervalSince(arrived) < Stays.longest {
            parts.append("עדיין שם")
        }
        return parts.joined(separator: " · ")
    }
}
