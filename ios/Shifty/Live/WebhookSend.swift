import CoreLocation
import Foundation
import UIKit
import UserNotifications

/// A workplace's sending, on this iPhone: whether it is on, and its address, kept here as the place's reminder is (the
/// own workplace's under the keys below, another's with its id), not in iCloud or a backup; and the sending itself,
/// after each shift started or ended here (ShiftStore.onStartOrEnd), with time to finish in the background. Its answer
/// comes as a notification: a quiet one where the server took it and said so, one with a sound where it did not.
extension Webhook {
    static let onKey = "webhookOn"
    static let addressKey = "webhookAddress"

    static func on(_ place: String?) -> Bool {
        UserDefaults.standard.bool(forKey: Place.key(onKey, place))
    }

    /// The address set for a workplace, if it can be sent to.
    static func address(of place: String?) -> URL? {
        address(UserDefaults.standard.string(forKey: Place.key(addressKey, place)) ?? "")
    }

    /// A shift just started or ended here, sent if its workplace sends: its time, the workplace's name and where the
    /// iPhone is. Nothing waits for it.
    @MainActor
    static func send(_ shift: Shift, _ store: ShiftStore) {
        let place = store.settings.workplace(of: shift)?.id
        guard on(place), let url = address(of: place) else { return }
        let event: Event = shift.end == nil ? .start : .end
        let at = shift.end ?? shift.start
        let workplace = store.settings.place(place).name
        let errand = Errand()
        Task { @MainActor in
            let fix = await Locator.shared.fix()
            let sent = body(event, at: at, offsetMinutes: offsetMinutes(at: at), shiftID: shift.id, workplace: workplace,
                            location: fix)
            let answer = await post(sent, to: url)
            await tell(event, answer, shift: shift.id)
            errand.end()
        }
    }

    /// A check of an address, which reports nothing: sent without the location, its answer shown on the page.
    @MainActor
    static func test(_ url: URL, workplace: String) async -> Reply {
        let now = ShiftStore.now()
        return await post(body(.test, at: now, offsetMinutes: offsetMinutes(at: now), shiftID: nil, workplace: workplace,
                               location: nil), to: url)
    }

    private static let session = URLSession(configuration: .ephemeral)

    /// The JSON POSTed and its answer read; a server not reached is an answer not taken, in words.
    private static func post(_ body: Data, to url: URL) async -> Reply {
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

/// Time to finish in the background: a sending started as the app goes to sleep, or with the app woken for a button.
@MainActor
private final class Errand {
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
