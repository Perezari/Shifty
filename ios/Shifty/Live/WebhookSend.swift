import CoreLocation
import Foundation
import Security
import UIKit
import UserNotifications

/// A workplace's sending, on this iPhone: whether it is on and since when, kept here as the place's reminder is (the
/// own workplace's under the keys below, another's with its id), not in iCloud; its address in the iPhone's keychain,
/// as it may hold a key, out of the iPhone's backups too; what became of each sending, for a day's detail; and the
/// sending itself, after each shift started or ended here (ShiftStore.onStartOrEnd), with time to finish in the
/// background. Its answer comes as a notification: a quiet one where the server took it and said so, one with a sound
/// where it did not.
extension Webhook {
    static let onKey = "webhookOn"
    static let addressKey = "webhookAddress"
    /// When the sending was turned on: a shift begun since that sent nothing shows as not sent.
    static let sinceKey = "webhookSince"
    /// What became of each sending (Sending), this iPhone's.
    static let sendingsKey = "webhookSendings"

    static func on(_ place: String?) -> Bool {
        UserDefaults.standard.bool(forKey: Place.key(onKey, place))
    }

    /// Since when a workplace sends, where it does.
    static func since(_ place: String?) -> Date? {
        guard on(place) else { return nil }
        let time = UserDefaults.standard.double(forKey: Place.key(sinceKey, place))
        return time > 0 ? Date(timeIntervalSince1970: time) : nil
    }

    /// The sending turned on or off on a workplace's page: since now, or since nothing.
    static func turned(_ on: Bool, _ place: String?) {
        let key = Place.key(sinceKey, place)
        if on {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// The address kept for a workplace, as typed; empty where none.
    static func keptAddress(_ place: String?) -> String {
        let key = Place.key(addressKey, place)
        // or one kept in the app's defaults: by 1.10's first builds until moved, or where the keychain refused it
        return AddressVault.read(key) ?? UserDefaults.standard.string(forKey: key) ?? ""
    }

    /// The address kept for a workplace, if it can be sent to.
    static func address(of place: String?) -> URL? {
        address(keptAddress(place))
    }

    /// A workplace's address kept, in the keychain; let go where it is empty.
    static func keep(address text: String, for place: String?) {
        let key = Place.key(addressKey, place)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // another server, which has told nothing yet (Live/AttendanceSync.swift)
        if trimmed != keptAddress(place) { unheard(place) }
        if trimmed.isEmpty {
            AddressVault.delete(key)
            UserDefaults.standard.removeObject(forKey: key)
        } else if AddressVault.write(key, trimmed) {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            // a keychain that refuses it (a build signed without one) keeps the sending working
            UserDefaults.standard.set(trimmed, forKey: key)
        }
    }

    /// A deleted workplace's sending let go: off, its day since and its address.
    static func forget(_ place: String?) {
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: Place.key(onKey, place))
        defaults.removeObject(forKey: Place.key(sinceKey, place))
        defaults.removeObject(forKey: Place.key(addressKey, place))
        AddressVault.delete(Place.key(addressKey, place))
        unheard(place)
    }

    /// At launch: the addresses 1.10's first builds kept in the app's defaults, which the iPhone's backups hold, moved
    /// into the keychain; and a workplace that sent before the day since was kept sends since now.
    static func moveAddresses() {
        let defaults = UserDefaults.standard
        let kept = defaults.dictionaryRepresentation()
        for (key, value) in kept where key == addressKey || key.hasPrefix(addressKey + ".") {
            guard let text = value as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || AddressVault.read(key) != nil || AddressVault.write(key, trimmed) {
                defaults.removeObject(forKey: key)
            }
        }
        for (key, value) in kept where key == onKey || key.hasPrefix(onKey + ".") {
            let since = sinceKey + String(key.dropFirst(onKey.count))
            if (value as? Bool) == true && defaults.object(forKey: since) == nil {
                defaults.set(Date().timeIntervalSince1970, forKey: since)
            }
        }
    }

    /// What became of each sending, the last four months'.
    static func sendings() -> [Sending] {
        sendings(from: UserDefaults.standard.data(forKey: sendingsKey))
    }

    /// The same, from what is kept under sendingsKey, as a view watching it has it.
    static func sendings(from data: Data?) -> [Sending] {
        guard let data, !data.isEmpty else { return [] }
        return (try? JSONDecoder().decode([Sending].self, from: data)) ?? []
    }

    private static func record(_ sending: Sending) {
        if let data = try? JSONEncoder().encode(keeping(sending, in: sendings(), now: Date())) {
            UserDefaults.standard.set(data, forKey: sendingsKey)
        }
    }

    /// A shift just started or ended here, sent if its workplace sends: its time, the workplace's name and where the
    /// iPhone is (an end with the shift's start); kept as on its way, then as its answer left it, and what was recorded,
    /// where the server tells it, brought here. Nothing waits for it.
    @MainActor
    static func send(_ shift: Shift, _ store: ShiftStore) {
        let place = store.settings.workplace(of: shift)?.id
        guard on(place), let url = address(of: place) else { return }
        let event: Event = shift.end == nil ? .start : .end
        let at = shift.end ?? shift.start
        let workplace = store.settings.place(place).name
        let sending = Sending(shift: shift.id, event: event.rawValue, at: at, sent: Date(), ok: nil)
        record(sending)
        let errand = Errand()
        Task { @MainActor in
            let fix = await Locator.shared.fix()
            let sent = body(event, at: at, offsetMinutes: offsetMinutes(at: at), shiftID: shift.id, workplace: workplace,
                            location: fix, shiftStart: event == .end ? shift.start : nil, push: tokens(for: place))
            let answer = await post(sent, to: url)
            var answered = sending
            answered.ok = answer.ok
            record(answered)
            heard(answer, place)
            if let told = answer.attendance { await align(told, place, store) }
            await tell(event, answer, shift: shift.id)
            errand.end()
        }
    }

    private static let session = URLSession(configuration: .ephemeral)

    /// The JSON POSTed and its answer read; a server not reached is an answer not taken, in words.
    static func post(_ body: Data, to url: URL) async -> Reply {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body
        do {
            let (data, response) = try await session.data(for: request)
            return reply(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
        } catch {
            return Reply(ok: false, message: failure(error))
        }
    }

    /// Why nothing came back, in words.
    private static func failure(_ error: Error) -> String {
        guard let code = (error as? URLError)?.code else { return "השליחה נכשלה." }
        switch code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return "אין חיבור לאינטרנט."
        case .timedOut:
            return "השרת לא ענה בזמן."
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost:
            return "השרת לא נמצא. כדאי לבדוק את הכתובת."
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
            return "החיבור המאובטח לשרת נכשל."
        default:
            return "השליחה נכשלה (\(code.rawValue))."
        }
    }

    /// The answer as a notification: where the server took it, a quiet one, and only if it said something; where it did
    /// not, one with a sound.
    @MainActor
    private static func tell(_ event: Event, _ answer: Reply, shift: String) async {
        guard !answer.ok || answer.message != nil, await Alerts.allowed() else { return }
        let content = UNMutableNotificationContent()
        content.title = title(event, ok: answer.ok)
        content.body = answer.message ?? ""
        if answer.ok {
            content.interruptionLevel = .passive
        } else {
            content.sound = .default
        }
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "shifty.webhook." + event.rawValue + "." + shift, content: content, trigger: nil))
    }
}

/// The addresses in the iPhone's keychain: this iPhone's alone, out of its backups and off any other iPhone, and readable
/// from the first unlock after a restart on, as a sending may come with the iPhone locked.
private enum AddressVault {
    private static let service = "com.perezari.shifty.webhook"

    static func read(_ account: String) -> String? {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Whether it was kept.
    @discardableResult
    static func write(_ account: String, _ value: String) -> Bool {
        let data = Data(value.utf8)
        let status = SecItemUpdate(item(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var new = item(account)
        new[kSecValueData as String] = data
        new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) {
        SecItemDelete(item(account) as CFDictionary)
    }

    private static func item(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}

/// Time to finish in the background: a sending started as the app goes to sleep, or with the app woken for a button,
/// a place or a notification.
@MainActor
final class Errand {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask(withName: "webhook") { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// Where the iPhone is, once, for a sending: the last fix iOS has, if it is of the last two minutes and close, or a new
/// one within eight seconds; none where the location is not allowed, or not found in time.
@MainActor
final class Locator: NSObject, CLLocationManagerDelegate {
    static let shared = Locator()
    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        return manager
    }()
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []
    /// The asking under way, so that an earlier one's timeout ends no later one.
    private var round = 0

    func fix() async -> Webhook.Fix? {
        guard let location = await location() else { return nil }
        return Webhook.Fix(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                           accuracy: location.horizontalAccuracy)
    }

    private func location() async -> CLLocation? {
        let status = manager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return nil }
        if let last = manager.location, last.horizontalAccuracy >= 0, last.horizontalAccuracy <= 100,
           -last.timestamp.timeIntervalSinceNow < 120 {
            return last
        }
        return await withCheckedContinuation { c in
            waiting.append(c)
            guard waiting.count == 1 else { return }
            round += 1
            let mine = round
            manager.requestLocation()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(8))
                if self.round == mine { self.finish(nil) }
            }
        }
    }

    private func finish(_ location: CLLocation?) {
        round += 1
        let list = waiting
        waiting = []
        for c in list { c.resume(returning: location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let found = locations.last { $0.horizontalAccuracy >= 0 }
        Task { @MainActor in self.finish(found) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
