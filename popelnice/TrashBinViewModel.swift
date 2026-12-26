import Foundation
import SwiftUI
import MapKit

// MARK: - TrashBinViewModel
/// ViewModel responsible for managing trash bin data fetching and user location settings
class TrashBinViewModel: ObservableObject {
    // MARK: - Published Properties
    @Published var trashBins: [Feature] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var selectedBin: Feature?
    @Published var collectionSchedules: [WasteCollectionFeature] = []
    /// Latest crowd-sourced report per multikomoditní bin, keyed by `Feature.id`.
    @Published var reportsByContainerId: [String: ContainerReport] = [:]
    /// Latest report for each user-added generic (non-API) bin near the selected
    /// location, sorted by "číslo popisné".
    @Published var genericBins: [ContainerReport] = []
    /// Set when submitting/loading a crowd-sourced report fails.
    @Published var reportError: String?
    /// Locations the user follows and the one currently shown. Persisted, so the
    /// app reopens on the location viewed last.
    @Published private(set) var watched: WatchedLocations
    /// Every station in the city, loaded when the map picker first needs it.
    @Published private(set) var stations: [StationSummary] = []
    @Published private(set) var isLoadingStations = false
    @Published private(set) var stationsError: String?
    /// Called after the watched locations or the selection change (syncs the watch).
    var watchedDidChange: ((WatchedLocations) -> Void)?
    
    // MARK: - Private Properties
    /// Identifies the newest `fetchData()`; responses to older ones are ignored,
    /// so quickly switching locations can't show another location's bins.
    private var fetchGeneration = 0
    private let locationStorage: LocationStorage
    private let apiService: TrashBinAPIService
    private let reportService: any ContainerReportServicing
    
    // MARK: - Constants
    private enum Constants {
        static let defaultLatitude = 50.0755
        static let defaultLongitude = 14.4378
    }
    
    // MARK: - Initialization
    /// - Parameters:
    ///   - apiService: Networking dependency; defaults to a real `TrashBinAPIService`.
    ///     Inject a custom instance (e.g. backed by a mock `URLSession`) in tests.
    ///   - locationStorage: Persistence dependency; defaults to a real `LocationStorage`
    ///     backed by `UserDefaults.standard`. Inject a custom instance in tests to avoid
    ///     polluting/relying on shared `UserDefaults` state across test runs.
    ///   - reportService: CloudKit-backed dependency for crowd-sourced fill level
    ///     reports; defaults to a real `ContainerReportService`.
    init(
        apiService: TrashBinAPIService? = nil,
        locationStorage: LocationStorage? = nil,
        reportService: (any ContainerReportServicing)? = nil
    ) {
        self.apiService = apiService ?? TrashBinAPIService()
        let storage = locationStorage ?? LocationStorage()
        self.locationStorage = storage
        self.reportService = reportService ?? ContainerReportService()
        self.watched = storage.load()
        fetchData()
    }
    
    // MARK: - Public Methods
    
    /// Fetches fill levels and pickup schedules for the current location from Golemio.
    /// A single request returns both, so `trashBins` and `collectionSchedules` are
    /// updated together.
    func fetchData() {
        isLoading = true
        errorMessage = nil
        
        fetchGeneration += 1
        let generation = fetchGeneration
        let location = watched.selected
        let url = apiService.buildURL(for: currentCoordinates, radius: WatchedLocation.searchRadiusMeters)
        
        apiService.fetchTrashBins(from: url) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, generation == self.fetchGeneration else { return }
                
                // Update the result data *before* flipping `isLoading`, since
                // `@Published` notifies subscribers synchronously as soon as a
                // property changes — observers reacting to `isLoading` becoming
                // `false` should already see the final `trashBins`/`errorMessage`.
                switch result {
                case .success(let unfiltered):
                    let shown = location.map { self.resolveStation(of: $0, in: unfiltered) }
                    let response = shown.map(unfiltered.limited) ?? unfiltered
                    self.collectionSchedules = response.collectionSchedules
                    self.trashBins = response.trashBins
                    self.errorMessage = nil
                    self.refreshMultikomoditniReports()
                case .failure(let error):
                    self.errorMessage = error.localizedDescription
                    self.trashBins = []
                    self.collectionSchedules = []
                }
                
                self.isLoading = false
            }
        }
        
        refreshGenericBins()
    }
    
    /// Returns the collection schedule matching the given trash bin, if available.
    func scheduleInfo(for bin: Feature) -> WasteCollectionFeature? {
        collectionSchedules.first { $0.id == bin.id }
    }
    
    /// Latest crowd-sourced report for the given "Multikomoditní sběr" bin, if any user
    /// has submitted one.
    func latestReport(for bin: Feature) -> ContainerReport? {
        reportsByContainerId[bin.id]
    }
    
    /// Fetches the full crowd-sourced report history for a specific bin, sorted
    /// chronologically (oldest first) — used for the detail chart of multikomoditní
    /// bins, since the city API always reports 0% fill level for that commodity.
    func reportHistory(for bin: Feature) async -> [ContainerReport] {
        let reports = (try? await reportService.fetchReports(for: [bin.id])) ?? []
        return reports
            .filter { $0.isValid() && $0.containerIdentifier == bin.id }
            .sorted { $0.reportedAt < $1.reportedAt }
    }
    
    /// Refreshes the latest crowd-sourced report for each currently loaded
    /// multikomoditní bin. Runs asynchronously; failures are non-critical and don't
    /// block the primary UI flow.
    func refreshMultikomoditniReports() {
        let identifiers = trashBins
            .filter { $0.properties.isMultikomoditniSber }
            .map { $0.id }
        guard !identifiers.isEmpty else {
            reportsByContainerId = [:]
            return
        }
        
        Task { [weak self, reportService] in
            guard let reports = try? await reportService.fetchReports(for: identifiers) else { return }
            let requested = Set(identifiers)
            let latest = Self.latestPerContainer(reports.filter { requested.contains($0.containerIdentifier) })
                .reduce(into: [String: ContainerReport]()) { result, report in result[report.containerIdentifier] = report }
            await MainActor.run { [weak self] in
                // Ignore a late response for a location the user has since left.
                guard let self, requested.isSubset(of: self.trashBins.map(\.id)) else { return }
                self.reportsByContainerId = latest
            }
        }
    }
    
    /// Refreshes the list of user-added generic (non-API) bins near the selected
    /// location. Runs asynchronously; failures are non-critical and don't block
    /// the primary UI flow.
    func refreshGenericBins() {
        let center = currentCoordinates
        let radius = ContainerReport.genericBinRadiusMeters
        Task { [weak self, reportService] in
            guard let reports = try? await reportService.fetchGenericReports(near: center, radius: radius) else { return }
            let sorted = Self.genericBins(from: reports, near: center, radius: radius)
            await MainActor.run { [weak self] in
                // Ignore a late response for a location the user has since left.
                guard let self, self.currentCoordinates.latitude == center.latitude,
                      self.currentCoordinates.longitude == center.longitude else { return }
                self.genericBins = sorted
            }
        }
    }

    /// Latest valid report per generic bin located within `radius` of `center`.
    /// The distance is checked here too: records in the public database are
    /// untrusted, and reports saved before locations were recorded have none.
    static func genericBins(from reports: [ContainerReport], near center: CLLocationCoordinate2D, radius: CLLocationDistance) -> [ContainerReport] {
        let nearby = reports.filter { report in
            guard report.isGeneric, let location = report.location else { return false }
            return location.distance(to: center) <= radius
        }
        return latestPerContainer(nearby)
            .sorted { ($0.cisloPopisne ?? "") < ($1.cisloPopisne ?? "") }
    }
    
    /// Submits a crowd-sourced fill-level report for a "Multikomoditní sběr" bin,
    /// shared with all users via CloudKit's public database.
    /// - Returns: `true` if the report was saved successfully; `false` if it failed
    ///   (see `reportError` for the reason), in which case callers should not treat
    ///   the value as persisted.
    @MainActor
    @discardableResult
    func submitReport(fillLevel: Int, for bin: Feature) async -> Bool {
        guard ContainerReport.isValidFillLevel(fillLevel) else {
            reportError = ContainerReportError.invalidFillLevel.localizedDescription
            return false
        }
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
            reportsByContainerId[bin.id] = report
            reportError = nil
            return true
        } catch {
            reportError = error.localizedDescription
            return false
        }
    }
    
    /// Adds/updates a fill-level report for a generic, non-API container identified
    /// only by its "číslo popisné" (building registration number), shared with all
    /// users via CloudKit's public database. Submitting again for the same "číslo
    /// popisné" replaces the previous report rather than creating a duplicate.
    /// - Returns: `true` if the report was saved successfully; `false` if it failed
    ///   (see `reportError` for the reason), in which case callers should not treat
    ///   the value as persisted.
    @MainActor
    @discardableResult
    func addGenericBin(cisloPopisne rawCisloPopisne: String, fillLevel: Int) async -> Bool {
        guard ContainerReport.isValidFillLevel(fillLevel) else {
            reportError = ContainerReportError.invalidFillLevel.localizedDescription
            return false
        }
        guard let cisloPopisne = ContainerReport.normalizedCisloPopisne(rawCisloPopisne) else {
            reportError = ContainerReportError.invalidCisloPopisne.localizedDescription
            return false
        }
        let identifier = ContainerReport.genericIdentifier(for: cisloPopisne)
        let report = ContainerReport(
            id: nil,
            containerIdentifier: identifier,
            cisloPopisne: cisloPopisne,
            fillLevel: fillLevel,
            reportedAt: Date(),
            isGeneric: true,
            location: GeoPoint(currentCoordinates)
        )
        do {
            try await reportService.submit(report)
            genericBins.removeAll { $0.containerIdentifier == identifier }
            genericBins.append(report)
            genericBins.sort { ($0.cisloPopisne ?? "") < ($1.cisloPopisne ?? "") }
            reportError = nil
            return true
        } catch {
            reportError = error.localizedDescription
            return false
        }
    }

    
    /// Reduces a list of reports down to only the most recent one per `containerIdentifier`.
    /// Invalid reports (public-database records anyone can write) are dropped first.
    private static func latestPerContainer(_ reports: [ContainerReport]) -> [ContainerReport] {
        Dictionary(grouping: reports.filter { $0.isValid() }, by: { $0.containerIdentifier })
            .values
            .compactMap { $0.max(by: { $0.reportedAt < $1.reportedAt }) }
    }
    
    /// Selects a trash bin for detailed view
    func selectBin(_ bin: Feature) {
        selectedBin = bin
    }
    
    /// Clears the current bin selection
    func clearSelection() {
        selectedBin = nil
    }
    
    // MARK: - Watched locations

    /// Whether the user watches at least one location.
    func hasConfiguredLocation() -> Bool {
        !watched.all.isEmpty
    }

    /// Coordinates of the location on screen (central Prague if there is none).
    var currentCoordinates: CLLocationCoordinate2D {
        watched.selected?.coordinate ?? CLLocationCoordinate2D(
            latitude: Constants.defaultLatitude,
            longitude: Constants.defaultLongitude
        )
    }

    /// Shows another watched location.
    func selectLocation(id: String) {
        update { $0.select(id: id) }
    }

    /// Starts watching a location.
    func watch(_ location: WatchedLocation) {
        update { $0.add(location) }
    }

    /// Stops watching a location.
    func unwatch(id: String) {
        update { $0.remove(id: id) }
    }

    /// Turns a map point saved by an older app version into the actual stations
    /// around it (nearest first, as Golemio returns them), which have real names.
    /// Returns the location to show.
    private func resolveStation(of location: WatchedLocation, in response: GolemioStationsResponse) -> WatchedLocation {
        guard location.stationId == nil else { return location }
        let stations = response.features.compactMap { StationSummary(station: $0)?.watchedLocation }
        guard let nearest = stations.first else { return location }
        watched.replace(id: location.id, with: stations)
        locationStorage.save(watched)
        watchedDidChange?(watched)
        refreshGenericBins() // the centre moved, so a pending response is ignored
        return nearest
    }

    /// Applies a change, persists it, and reloads if another location is now shown.
    private func update(_ change: (inout WatchedLocations) -> Void) {
        var updated = watched
        change(&updated)
        guard updated != watched else { return }
        let isLocationChanged = updated.selected?.id != watched.selected?.id
        watched = updated
        locationStorage.save(updated)
        watchedDidChange?(updated)

        guard isLocationChanged else { return }
        // Data of the previous location must not linger while the new one loads.
        selectedBin = nil
        trashBins = []
        collectionSchedules = []
        reportsByContainerId = [:]
        genericBins = []
        fetchData()
    }

    // MARK: - Station catalog

    /// Loads all stations for the map picker, once per app launch.
    @MainActor
    func loadStations() async {
        guard stations.isEmpty, !isLoadingStations else { return }
        isLoadingStations = true
        stationsError = nil
        do {
            stations = try await apiService.fetchAllStations()
        } catch {
            stationsError = error.localizedDescription
        }
        isLoadingStations = false
    }
}
