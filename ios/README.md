# Shifty for iPhone

A native SwiftUI app of Shifty (iOS 26 or later, iPhone, Hebrew, right to left): the hours of each
shift and the wage they earn, kept on the device. Its name on the iPhone is "מר משמרת" since 1.6, after its
logo; the project, its targets and the bundle IDs keep Shifty. It is built only on a Mac, which this project
does not have: `codemagic.yaml`, at the root of the repository, builds it on Codemagic's Macs.

## Layout

- `project.yml`: the XcodeGen spec. The Xcode project, the Info.plists and the entitlements are generated
  on the build Mac and not kept in git.
- `Shifty/`: the app. `ShiftyApp.swift` holds the store and the tabs, `Theme.swift` the glass card and
  the screens' colors, `Lock.swift` the lock (Face ID, or the iPhone's passcode, on launch and after a
  minute away: the web app's four digits the iPhone's way, this device's alone), `Review.swift` the App
  Store's rating, asked for when the day's goal is reached, after a week and ten shifts, once a version,
  and `Demo.swift` the made-up shifts the screenshots show (debug builds only).
- `Shifty/Views/`: the screens. `NowView` (the running shift on a twelve-hour dial, `Core/Dial.swift`: its
  goal's flag dragged to see the wage of leaving later, a global pay's overtime and the hours left to its
  next bonus; its end held a second and a half until the button fills, and no break button where the
  workplace takes an automatic break; then the week, the pay period, a holiday coming and each workplace's
  days off left), `ShiftsView`
  (a pay period's shifts, its hours, hours missing and income), `CalendarView` (the period as a heat map
  of the work, its days square and as large as the screen's width has room for, a day off filling its day in its color with its symbol,
  `ShiftType.dayOffColor`, a past day of work with nothing recorded in a dashed frame; under it `PeriodCards`, how the
  period comes to its sum, its hours by week and its days off; and a day's sheet, `DayDetail`, to add a shift or a day off), `SettingsView` (the user's own
  settings: the holidays, the income goal, the credit points, the look, the notifications, the lock, iCloud,
  the backup to a file and back, and what is new), `WhatsNew` (what is new in each version, on `Core/News.swift`: by
  itself once after an update, after the opening and the lock, and from Settings › מה חדש; never to an app just
  installed, and not again in a newer build of the same version), `UndoStrip` (a deletion offered back for six seconds at the bottom of
  the Shifts list, the calendar and a day's sheet), `RecentlyDeleted` (Settings › נמחקו לאחרונה: the shifts
  deleted in the last 30 days, brought back from their tombstones), `WorkplaceViews` (the workplaces in the settings, each on its page
  with what its employer sets: its pay from each date, its pay month (the own one's is the app's pay
  period), standard hours, overtime, breaks, Shabbat and night,
  a holiday's eve, vacation and sick days and the days left of them, the pension's shares (the employee's,
  the employer's and severance) and the study fund's, travel by the day or a fixed sum a month, and the
  place's reminder; and the sheet of a pay: by the hour or global, what a global pay does with the overtime, all
  of it covered, some hours, none, or a bonus at each target of hours a month, and an annual bonus) and
  `ShiftEditor` (a shift by hand), `AdjustmentSheet` (a sum once on a day, added or taken off) and `ReportSheet` (the
  pay period's hours report, or the year's on one page for Form 106, as a PDF with the app's stamp at the top
  left of its first page, on `Core/Report.swift`). `Components` holds what they share: the period's bar and picker, the
  summary card, a shift's row, the settings' cards and the wheel of hours and minutes.
- `Shifty/Live/`: the shift outside the app. `ShiftIntents` holds what its buttons do (start, end, a
  break, as App Intents that the system performs in the app, woken in the background if need be),
  `Shortcuts` the sentences Siri knows ("התחל משמרת בShifty"), `ShiftActivity` the Live Activity's data,
  and `LiveShift` keeps the Live Activity, the notifications (the goal reached, the overtime's 150%, a
  shift open twelve hours) and the widgets in step with the store after each change. `Place` watches each
  workplace's place (set on its page, this iPhone's alone) and asks on arriving whether to start a shift
  there and on leaving whether to end the one running there, in notifications whose buttons do it, also
  with the app closed. `WebhookSend` sends each shift started or ended, by any of these or the app's button, to
  the address a workplace sets on its page ("שליחה לשרת", this iPhone's alone, in its keychain, shown by its host),
  as JSON with its time, the workplace's name and where the iPhone was, shows the server's answer in a notification,
  and keeps what became of each for the day's detail ("שליחה לשרת": taken, not taken, or never sent);
  `Core/Webhook.swift` writes what is sent, reads the answer and tells each shift's marks. Where the server's answer
  lists the times in and out the employer's attendance system recorded (a card punched at the clock at work),
  `AttendanceSync` brings the shifts in line with them, on `Core/Attendance.swift`: each answer, the app's opening,
  arriving and leaving the place, and the server's notifications bring them, and a shift begins, takes the recorded
  start, ends, or runs again after a break by them, each recorded pair taken once. Where the server sends
  notifications, the app gives it its push tokens: after arriving, the server starts the shift's Live Activity on the
  time in (push-to-start) and wakes the app to record the shift with the id `AttendanceSync` gave the arrival.
- `Widget/`: the widget extension (`com.perezari.shifty.widget`), with the app's engine and store to read
  the shifts from the App Group: the shift's widget for the home screen and the lock screen, the Live
  Activity on the Lock Screen and in the Dynamic Island, and the shift's switch for the Control Center
  and the Action button.
- The app is free in full, with no in-app purchase (since 1.4). Until then Shifty Pro, a non-consumable
  (`com.perezari.shifty.pro.lifetime`), opened the net pay, the days off left, the Live Activity and the widgets,
  Siri, iCloud and the place's reminder; its code (`Pro.swift`, `Core/ProFlag.swift`, `Views/ProSheet.swift`) is in
  git's history.
- `Shifty/ICloud.swift`: the shifts and the settings in iCloud's key-value store, on the user's other
  devices and back after a reinstall. The merging is `Core/CloudMirror.swift`: each shift by its
  `updatedAt`, the settings as the web app's cloud.js merges them. (The web app and the desktop widget
  sync through Supabase instead, and do not see the iPhone's shifts.)
- `Shifty/Core/`: everything without SwiftUI, ported line by line from the web app's `assets/js`:
  `Calc` (the wage engine, calc.js), `Holidays` (holidays.js, on Foundation's Hebrew calendar),
  `Format` (format.js), `Models` (a shift and the settings, in the web app's JSON), `Period` (a pay
  period as the Shifts and Calendar screens add it up) and `ShiftStore` (store.js: two JSON files in the
  App Group's container; restoring a backup replaces the shifts in iCloud too). `LocalTime` makes dates
  the way JavaScript's `Date` does, so the engine gives the web app's results to the last bit. `Pay` is the
  app's own: the workplaces besides the settings', each with its employer's rules
  (`EmployerRules`: overtime, breaks, Shabbat and night, a holiday's eve, vacation and sick days, the
  pension) and its pay from each date, by the hour or a month's fixed pay (global: its hour is the month
  over 182; its overtime covered, paid beyond some hours or all, or a bonus at each target of hours
  reached) with an annual bonus; each shift is counted by its workplace's rules, standard hours and the
  wage of its day's pay (`Settings.effective`), and a period's income adds the months' pay, the overtime
  they do not cover, the bonuses of the targets reached (each workplace's by its own pay month, a month the
  period holds in part for its share of the days), travel as a fixed sum a month where it is one, and a
  bonus due in it; `Calc.accruedBonuses` the yearly bonus accrued toward its payment. `Leave` and `Net` keep
  the days off left, the pension and the study fund (up to its ceiling) by workplace, and `Net` what each
  employer saves besides: its pension, severance and study fund. Each workplace's start date gives its
  seniority (`Calc.seniority`): the vacation days a year by the law (`legalVacationDays`, the extension order's
  or the law's table, in a five- or six-day week) when more than its own number, and recuperation pay
  (`recuperation`, by the years of work, its day's worth and the job's share of 42 hours) in the period of its
  month, or each month's twelfth. Three things are the law's as kolzchut.org.il gives them, each off unless the
  workplace turns it on (the first setup does for a worker paid by the hour), so that the engine stays the web
  app's: overtime by the day and the week (`lawOvertime`, `Calc.workedBefore`: a day's shifts together, the hours past
  `weeklyHours`, on Shabbat and holidays 175% and 200%, a new shift on them marked by the clock), and holiday pay
  (`holidayPay`, `Calc.holidayPays`). `Net` has each year's rates in `Calc.taxYears`: each January its year is added
  there and a version submitted; a period takes its last day's year, and until its rates are in, the net says so. With one workplace and one pay, the settings are as the web
  app's and the engine gives its results.
- `Shifty/Opening/`: the openings in which the logo's man acts (since 1.7; Settings › פתיחה chooses one, the
  classic one, or another at each launch), without SwiftUI. A scene (`Scenes/`, one file each) draws each
  moment's whole frame from nothing with the kit (`OpeningKit`): two lists of drawing operations (`OpeningPen`),
  one under the Now screen's parts and one over them, and each part's state. In `Shifty/Views`,
  `OpeningStage.swift` is a scene's host on the real screen (where the scenes' design of 402 x 874 points lies
  on this iPhone, the day on the dial and the app's colors as the scene is told them, the two canvases),
  `OpeningRenderer.swift` plays a list on a SwiftUI canvas, `OpeningPicker.swift` is the choice, its small
  pictures and its preview, and `Opening.swift` decides whether an opening is shown, begins it and ends it, and
  plays the classic one itself. No file with SwiftUI may be put under `Shifty/Opening/`: the check below
  compiles that folder on its own.
- `Tests/`: the proof that the engine equals the web app's (`calc-cases.mjs`, `CalcCheck`,
  `compare.mjs`), and the checks of the store (`StoreCheck`), the cloud mirror (`SyncCheck`) and the pay
  period (`PeriodCheck`). `OpeningCheck/` holds the openings against the browser mock they were designed in
  (`mock/`): WSL's Swift dumps a scene's frames as JSON, headless Chrome replays them in the mock's own page,
  and `tools/compare.py` holds them against the mock's picture by picture, `tools/check.py` on nine days of the
  dial in light and dark (the first frame is the launch picture, the last ones the finished Now screen, no
  jumps between), `tools/film.py` makes strips to look at. `PORTING.md` there is the guide to writing a scene.
- `brand/MrShift.webp`: the logo since 1.6, the user's own picture: the man on flat yellow inside nine clock
  ticks, his shirt running off the bottom and both sides, for iOS's own rounded corners to cut it.
- `Shifty/Assets.xcassets`: the icons, all made from the logo by `scripts/icons.py`: the app's own, white with
  navy ticks (`AppIcon`), and the alternates picked in Settings (`AppIcon-Yellow`, the logo as drawn, `-Navy`,
  `-Purple`, `-Teal` and `-Plain`, yellow without the ticks), each light, dark and tinted, with a small picture
  `IconChoice-…` for the picker. The app's own again as `Icon` inside the app and, light and dark, as
  `LaunchMister`, the launch screen's picture; `OpeningMark`, its ticks and man, for the opening; `BannerMark`,
  the man in lines of one color, for the reports' stamp. `OpeningRig-…` are the man in twelve layers (the shirt,
  the head, the bow tie's wings and knot, the mustache whole and in halves, the brows, the eyes), cut from the
  logo by `scripts/rig.py`, for the openings to move him. Then the accent color and the background, light and dark.
- `scripts/`: the builds (`testflight.sh`, `screenshots.sh`, `review.py`, and `codemagic.py` to run
  them from the computer), the icons (`icons.py`), the man's layers (`rig.py`) and the check of the Swift
  without a Mac (`check-swift.sh`).
- `preview/`: the screens in the browser, to see a design before a build (`preview/README.md`).
- `swiftwin.toml`: the app for SwiftWin, on the iPhone from Windows (below).

## Checking the Swift without a Mac

WSL's Ubuntu has Swift: `check-swift.sh` parses every file, type-checks those that do not use
SwiftUI and runs the checks of the store, the cloud mirror (two devices on a cloud in memory) and the
pay period. From PowerShell, at the root of the repository:

```powershell
wsl -d Ubuntu-24.04 -- bash -lc "cd /mnt/c/Users/ari/Documents/GitHub/Shifty && tr -d '\r' < ios/scripts/check-swift.sh | bash"
```

`check-calc.sh` proves the wage engine equal to the web app's: Node runs `calc.js`, `holidays.js` and
`format.js` on some 31,000 generated cases (two years of random shifts, the edges, sick runs, the nights
the clocks change, every day's holidays from 2019 to 2032, pay periods, night windows, formatting),
WSL's Swift runs `Shifty/Core` on the same cases, both in Jerusalem time, and every result must be the
same. Run it after any change to the engine, here or in `assets/js`. From Git Bash, at the root:

```bash
bash ios/scripts/check-calc.sh
```

## Running on the iPhone from Windows

SwiftWin (github.com/Dadon-11/SwiftWin-Studio, in `%LOCALAPPDATA%\SwiftWin\bin`) builds the app with the Swift
toolchain for Windows and Xcode's iOS SDK, signs it with an App Store Connect key, installs it on the iPhone over
USB and shows the phone live in a window: a change runs on the phone in seconds, without a Codemagic build.
`swiftwin.toml` makes it a separate app, `com.perezari.shifty.dev` ("משמרת פיתוח"), with data of its own. In `ios/`:

```powershell
swiftwin run
swiftwin launch com.perezari.shifty.dev --arg=-screenshot --arg now
swiftwin phone
```

`run` builds, installs and opens it; `launch` with `-screenshot` opens it on the made-up shifts (`Shifty/Demo.swift`)
at one of `Screenshot`'s screens; `phone` shows the iPhone on the computer's screen. It has no widgets, Live Activity,
iCloud or icon choices, and with no compiled asset catalog its colors come from code (`Color.asset`, `Theme.swift`,
kept equal to the catalog's) and each image keeps one of its looks. For it the app uses no SwiftUI macro (`@Entry`
is written out) and no compiler flag of its own (the widget extension carries `SHIFTY_WIDGET`).

## Building

Builds run on Codemagic, only when started there by hand (Start new build) or from the computer; a
personal account has 500 free Mac minutes a month. `scripts/codemagic.py` reaches them through
Codemagic's API, with the token in `~/.codemagic-token`: the latest builds, starting one, following it,
a failed step's errors, a step's log, and the screenshots downloaded into `build/screenshots`.

When the month's free minutes are spent, Codemagic refuses a build (HTTP 402), and `codemagic.py start` sends
TestFlight and App Review to CircleCI's Macs instead, on its Free plan with no card (`.circleci/config.yml`, the
pipeline "shifty" of the account's Sogia project, whose environment variables hold the App Store key; the token
in `~/.circleci-token`, the project in `scripts/circleci.json`). Such a build is `circleci:<pipeline id>`, which
`wait`, `errors` and `log` take too; `start testflight circleci` goes there at once.

- "Shifty · TestFlight" signs the app and uploads it to TestFlight. It reads the variable group
  `app_store`: `APPLE_API_ISSUER`, `APPLE_API_KEY` (the Key ID), `APPLE_API_KEY_P8` (the text of the
  .p8 file) and `APPLE_DEVELOPMENT_TEAM`.
- "Shifty · screenshots" builds for the simulator and photographs the App Store's screens with made-up
  shifts (`Shifty/Demo.swift`), 1206 × 2622, numbered in the store's order: the running shift, the
  shifts, the calendar, a shift's menu on a long press, a day, a new shift, the settings, and three of
  them in dark. The app runs on Israel's clock, and the status bar shows the same
  minute.
- "Shifty · App Review" submits the newest build of `MARKETING_VERSION` to App Review through the App
  Store Connect API (`scripts/review.py`, with the same key): it makes the version if it isn't there, puts
  the build on it, writes its texts from `store/listing.md` (What's New, and the app's name, the
  description and the App Review notes when the version's section has them) and submits it; the rest of
  the page carries over from the version before. Started without `SUBMIT=yes` it only looks and says what
  it would do (`codemagic.py start review`, then `codemagic.py log <id> "App Review"`).

Each new version also has its news in the app, a few short lines at the top of `Shifty/Core/News.swift`, from the same
What's New: without them the update opens no screen, and `check-swift.sh` says so.

`scripts/testflight.sh` archives without signing (the team has no registered devices, so there is no
development profile), signs the archive for no one with the app's entitlements (an unsigned archive
carries none), then `xcodebuild -exportArchive` signs it for the App Store with the App Store Connect
key and uploads it. The build number is the time of the build.

The bundle ID is `com.perezari.shifty`. Its App ID, and the widget's (`com.perezari.shifty.widget`),
have the App Groups capability with `group.com.perezari.shifty`; the app's has iCloud too, for the
key-value store (no CloudKit container).
