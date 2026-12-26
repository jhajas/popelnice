import Foundation
import CoreLocation
import WatchKit

/// State for the watch app: loads nearby containers from Golemio, merges in the
/// latest crowd-sourced reports from CloudKit, and submits quick reports.
@MainActor
final class WatchViewModel: ObservableObject {
    enum LoadState: Equatable {
        case idle, loading, loaded, failed(String)
    }

    @Published private(set) var bins: [BinSummary] = []
    @Published private(set) var state: LoadState = .idle
    @Published private(set) var lastUpdated: Date?
    /// Locations watched in the iPhone app; the selection is the watch's own.
    @Published private(set) var watched: WatchedLocations
    /// Whether to use the watch's GPS position instead of a watched location.
    @Published private(set) var usesCurrentPosition: Bool

    /// The watched location on screen, `nil` when showing the current position.
    var shownLocation: WatchedLocation? {
        usesCurrentPosition ? nil : watched.selected
    }

    var plasticBins: [BinSummary] { bins.filter(\.isPlastic) }
    var otherBins: [BinSummary] { bins.filter { !$0.isPlastic } }

    private static let usesCurrentPositionKey = "watch_uses_current_position"
    /// Watch GPS is less precise than a station's position.
    private static let currentPositionRadius = 100

    private let apiService: TrashBinAPIService
    private let reportService: any ContainerReportServicing
    private let storage: LocationStorage
    private let locator = OneShotLocator()
    /// Identifies the newest refresh; results of older ones are dropped.
    private var refreshGeneration = 0

    init(
        apiService: TrashBinAPIService = TrashBinAPIService(),
        reportService: any ContainerReportServicing = ContainerReportService(),
        storage: LocationStorage = LocationStorage()
    ) {
        self.apiService = apiService
        self.reportService = reportService
        self.storage = storage
        self.watched = storage.load()
        self.usesCurrentPosition = UserDefaults.standard.bool(forKey: Self.usesCurrentPositionKey)

        LocationSync.shared.onReceive = { [weak self] locations in
            guard let self else { return }
            let shownBefore = self.shownLocation
            self.watched = locations
            guard self.shownLocation != shownBefore else { return }
            self.reload()
        }
        LocationSync.shared.activate()
    }

    // MARK: Choosing a location

    func show(_ location: WatchedLocation) {
        watched.select(id: location.id)
        storage.save(watched)
        setUsesCurrentPosition(false)
        reload()
    }

    func showCurrentPosition() {
        setUsesCurrentPosition(true)
        reload()
    }

    private func setUsesCurrentPosition(_ value: Bool) {
        usesCurrentPosition = value
        UserDefaults.standard.set(value, forKey: Self.usesCurrentPositionKey)
    }

    /// Drops the previous location's bins and loads the new ones.
    private func reload() {
        bins = []
        Task { await refresh() }
    }

    // MARK: Loading

    func refresh() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        state = .loading
        do {
            let response = try await fetchStations(for: shownLocation)
            guard generation == refreshGeneration else { return }
            var summaries = response.binSummaries()
            bins = summaries
            state = .loaded
            lastUpdated = Date()

            // Reports are a bonus: show sensor data first, then merge reports in.
            let ids = Set(summaries.filter(\.isPlastic).map(\.id))
            guard !ids.isEmpty,
                  let reports = try? await reportService.fetchReports(for: Array(ids)),
                  generation == refreshGeneration
            else { return }
            let latest = BinSummary.latestReports(reports, for: ids)
            for index in summaries.indices {
                summaries[index].latestReport = latest[summaries[index].id]
            }
            bins = BinSummary.sorted(summaries)
        } catch {
            guard generation == refreshGeneration else { return }
            state = .failed(error.localizedDescription)
        }
    }

    /// Loads the given station, or everything around the watch when `nil`.
    private func fetchStations(for location: WatchedLocation?) async throws -> GolemioStationsResponse {
        guard let location else {
            return try await fetchStations(near: locator.requestLocation(), radius: Self.currentPositionRadius)
        }
        return try await fetchStations(near: location.coordinate, radius: WatchedLocation.searchRadiusMeters)
            .limited(to: location)
    }

    private func fetchStations(near coordinates: CLLocationCoordinate2D, radius: Int) async throws -> GolemioStationsResponse {
        let url = apiService.buildURL(for: coordinates, radius: radius)
        return try await withCheckedThrowingContinuation { continuation in
            apiService.fetchTrashBins(from: url) { continuation.resume(with: $0) }
        }
    }

    // MARK: Reporting

    /// Submits a crowd-sourced fill level for a plastic container.
    /// - Returns: `nil` on success, otherwise a user-facing error message.
    func report(fillLevel: Int, for bin: BinSummary) async -> String? {
        let report = ContainerReport(
            id: nil,
            containerIdentifier: bin.id,
            cisloPopisne: nil,
            fillLevel: fillLevel,
            reportedAt: Date(),
            isGeneric: false
        )
        do {
            try await reportService.submit(report)
            if let index = bins.firstIndex(where: { $0.id == bin.id }) {
                bins[index].latestReport = report
                bins = BinSummary.sorted(bins)
            }
            WKInterfaceDevice.current().play(.success)
            return nil
        } catch {
            WKInterfaceDevice.current().play(.failure)
            return error.localizedDescription
        }
    }
}

// MARK: - One-shot location

/// Wraps `CLLocationManager.requestLocation()` in async/await.
@MainActor
final class OneShotLocator: NSObject, CLLocationManagerDelegate {
    enum LocatorError: LocalizedError {
        case denied
        var errorDescription: String? {
            String(localized: "Allow location access in Settings, or pick a location in the iPhone app.")
        }
    }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocationCoordinate2D, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    func requestLocation() async throws -> CLLocationCoordinate2D {
        continuation?.resume(throwing: CancellationError())
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            case .denied, .restricted:
                finish(.failure(LocatorError.denied))
            default:
                manager.requestLocation()
            }
        }
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard continuation != nil else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways: self.manager.requestLocation()
            case .denied, .restricted: finish(.failure(LocatorError.denied))
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        Task { @MainActor in finish(.success(coordinate)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in finish(.failure(error)) }
    }
}
