import Foundation

/// What is new in each version, for the screen shown once after an update and from Settings › מה חדש
/// (Views/WhatsNew.swift): the App Store's "What's New" (store/listing.md) in a few short lines. A version with nothing
/// here opens no screen. Each new version adds its own first; Tests/NewsCheck says when project.yml's has none.
enum News {
    struct Item: Hashable {
        /// Its SF Symbol.
        let symbol: String
        let title: String
        let text: String
    }

    struct Version: Hashable, Identifiable {
        let version: String
        let items: [Item]
        var id: String { version }
    }

    /// The newest first.
    static let versions: [Version] = [
        Version(version: "1.12", items: [
            Item(symbol: "sparkles", title: "מסך מה חדש",
                 text: "אחרי כל עדכון רואים כאן פעם אחת מה התחדש. אפשר לחזור אליו בהגדרות › מה חדש."),
            Item(symbol: "clock.arrow.circlepath", title: "מערכת הנוכחות, מדויק יותר",
                 text: "למי שמחובר לשרת: תשובה ישנה שמגיעה באיחור כבר לא משנה שעות שכבר התעדכנו."),
        ]),
        Version(version: "1.11", items: [
            Item(symbol: "clock.badge.checkmark", title: "לפי מערכת הנוכחות",
                 text: "למי שמחובר לשרת: החתמת כרטיס בעבודה פותחת את המשמרת כאן, יציאה סוגרת אותה, והפסקה נרשמת לבד."),
            Item(symbol: "lock.iphone", title: "המשמרת מתחילה לבד",
                 text: "ברגע שנרשמת הכניסה היא מופיעה במסך הנעילה, גם כשהאפליקציה סגורה."),
            Item(symbol: "calendar", title: "השעות כפי שנרשמו",
                 text: "בפירוט של כל יום רואים את השעות ממערכת הנוכחות, ומאיפה הגיעה כל אחת."),
        ]),
        Version(version: "1.10", items: [
            Item(symbol: "paperplane", title: "שליחה לשרת",
                 text: "כל התחלה וסיום של משמרת נשלחים לכתובת שקובעים בדף של מקום העבודה, ובפירוט היום רואים אם דווחו."),
            Item(symbol: "hourglass", title: "בלי חוסר באמצע משמרת",
                 text: "כשמשמרת פתוחה, השעות שעוד לא עבדת היום לא נספרות כחוסר."),
        ]),
        Version(version: "1.9", items: [
            Item(symbol: "banknote", title: "שכר בסיס בשכר גלובלי",
                 text: "רושמים ממה מופרשות הפנסיה וקרן ההשתלמות, והנטו המשוער מחושב לפיו."),
        ]),
        Version(version: "1.8", items: [
            Item(symbol: "location", title: "מתי הגעת ומתי יצאת",
                 text: "בפירוט של כל יום, לפי תזכורת המיקום. ביום בלי משמרת, לחיצה רושמת אחת בשעות האלה."),
        ]),
        Version(version: "1.7", items: [
            Item(symbol: "theatermasks", title: "שש פתיחות חדשות",
                 text: "מר משמרת עצמו משחק בהן. בוחרים בהגדרות › פתיחה, או פתיחה אחרת בכל כניסה."),
        ]),
    ]

    /// What to show by itself in `current`, when the news were last seen in `seen`: those of the versions since, or, on
    /// an iPhone that never showed any (updated from a version before this screen), of this one alone.
    static func fresh(seen: String?, current: String, in versions: [Version] = versions) -> [Version] {
        versions.filter { entry in
            guard let seen else { return entry.version == current }
            return isOlder(seen, than: entry.version) && !isOlder(current, than: entry.version)
        }
    }

    /// By the numbers: 1.9 is older than 1.10, and 1.10 is 1.10.0.
    static func isOlder(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p < q }
        }
        return false
    }
}
