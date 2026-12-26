import Foundation
import WatchConnectivity

/// Keeps the Apple Watch in sync with the locations watched in the iPhone app,
/// via WatchConnectivity's application context (the latest value is delivered
/// even if the other app isn't running at the time).
///
/// - iPhone: call `send(_:)` whenever the watched locations change.
/// - Watch: received locations are written to `LocationStorage` and
///   `onReceive` is called on the main queue.
final class LocationSync: NSObject, WCSessionDelegate {
    static let shared = LocationSync()

    private enum Key {
        static let watched = "watchedLocations"
    }

    private let storage = LocationStorage()
    private var pending: WatchedLocations?
    /// Watch only: called on the main queue when new locations arrive.
    var onReceive: ((WatchedLocations) -> Void)?

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Sends the locations to the counterpart app (latest value wins).
    func send(_ locations: WatchedLocations) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else {
            pending = locations
            return
        }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else { return }
        #endif
        guard let context = Self.context(for: locations) else { return }
        try? session.updateApplicationContext(context)
    }

    static func context(for locations: WatchedLocations) -> [String: Any]? {
        (try? JSONEncoder().encode(locations)).map { [Key.watched: $0] }
    }

    /// Parses a received context, dropping locations that aren't roughly within
    /// Czechia. `nil` if the context doesn't contain locations at all.
    static func locations(from context: [String: Any]) -> WatchedLocations? {
        guard let data = context[Key.watched] as? Data,
              let decoded = try? JSONDecoder().decode(WatchedLocations.self, from: data)
        else { return nil }
        return WatchedLocations(
            all: decoded.all.filter { GeoPoint($0.coordinate).isPlausible },
            selectedId: decoded.selectedId
        )
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        if let locations = pending {
            pending = nil
            send(locations)
        }
        #if os(watchOS)
        handle(session.receivedApplicationContext)
        #endif
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handle(applicationContext)
    }

    private func handle(_ context: [String: Any]) {
        #if os(watchOS)
        guard let received = Self.locations(from: context) else { return }
        // The watch remembers its own last viewed location, if still watched.
        let own = storage.load().selectedId
        let locations = WatchedLocations(
            all: received.all,
            selectedId: own.flatMap { received.contains(id: $0) ? $0 : nil } ?? received.selectedId
        )
        storage.save(locations)
        DispatchQueue.main.async { [weak self] in
            self?.onReceive?(locations)
        }
        #endif
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Re-activate so a newly paired watch keeps receiving updates.
        WCSession.default.activate()
    }
    #endif
}
