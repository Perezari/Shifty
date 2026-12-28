// Checks what is new (Core/News.swift): which versions' news open by themselves after an update, and that the list is
// in order. Given project.yml's version, says when it has no news: allowed, but usually forgotten.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok {
        failures += 1
        print("FAILED: " + what)
    }
}

let item = News.Item(symbol: "star", title: "א", text: "ב")
let list = ["1.12", "1.10", "1.9"].map { News.Version(version: $0, items: [item]) }
func fresh(_ seen: String?, _ current: String) -> [String] {
    News.fresh(seen: seen, current: current, in: list).map(\.version)
}

check(News.isOlder("1.9", than: "1.10"), "1.9 is older than 1.10")
check(!News.isOlder("1.10", than: "1.9"), "1.10 is not older than 1.9")
check(!News.isOlder("1.10", than: "1.10.0"), "1.10 is 1.10.0")
check(News.isOlder("1.10", than: "1.10.1"), "1.10 is older than 1.10.1")

check(fresh(nil, "1.10") == ["1.10"], "updated from before the screen: this version's alone")
check(fresh(nil, "1.11") == [], "updated from before the screen to a version with no news")
check(fresh("1.10", "1.10") == [], "seen already, also in a newer build of the version")
check(fresh("1.9", "1.10") == ["1.10"], "the next version")
check(fresh("1.9", "1.12") == ["1.12", "1.10"], "versions skipped")
check(fresh("1.10", "1.11") == [], "an update with no news")
check(fresh("1.11", "1.12") == ["1.12"], "the one after it")
check(fresh("1.9", "1.11") == ["1.10"], "none of a version still ahead")
check(fresh("1.12", "1.10") == [], "an older version installed over")

for (newer, older) in zip(News.versions, News.versions.dropFirst()) {
    check(News.isOlder(older.version, than: newer.version), "\(newer.version) comes before \(older.version)")
}
for entry in News.versions {
    check(!entry.items.isEmpty, "\(entry.version) has news")
    check(entry.items.allSatisfy { !$0.symbol.isEmpty && !$0.title.isEmpty && !$0.text.isEmpty }, "\(entry.version)'s are whole")
}

if CommandLine.arguments.count > 1 {
    let version = CommandLine.arguments[1]
    if !News.versions.contains(where: { $0.version == version }) {
        print("NewsCheck: note: \(version) has no news in Core/News.swift, and opens no screen after the update")
    }
}

print(failures == 0 ? "NewsCheck: all passed" : "NewsCheck: \(failures) failed")
exit(failures == 0 ? 0 : 1)
