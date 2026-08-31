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
    /// Latest report for each user-added generic (non-API) bin, sorted by "číslo popisné".
    @Published var genericBins: [ContainerReport] = []
    /// Set when submitting/loading a crowd-sourced report fails.
    @Published var reportError: String?
    
    // MARK: - Private Properties
    private var currentCoordinates: CLLocationCoordinate2D
    private let locationStorage: LocationStorage
    private let apiService: TrashBinAPIService
    private let reportService: ContainerReportService
    
    // MARK: - Constants
    private enum Constants {
        static let defaultLatitude = 50.0755
        static let defaultLongitude = 14.4378
        static let searchRadiusMeters = 50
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
        reportService: ContainerReportService? = nil
    ) {
        self.apiService = apiService ?? TrashBinAPIService()
        let storage = locationStorage ?? LocationStorage()
        self.locationStorage = storage
        self.reportService = reportService ?? ContainerReportService()
        self.currentCoordinates = storage.loadCoordinates() ??
            CLLocationCoordinate2D(
                latitude: Constants.defaultLatitude,
                longitude: Constants.defaultLongitude
            )
        fetchData()
    }
    
    // MARK: - Public Methods
    
    /// Fetches trash bin data from the API
    func fetchData() {
        isLoading = true
        errorMessage = nil
        
        let url = apiService.buildURL(for: currentCoordinates, radius: Constants.searchRadiusMeters)
        
        apiService.fetchTrashBins(from: url) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                
                // Update the result data *before* flipping `isLoading`, since
                // `@Published` notifies subscribers synchronously as soon as a
                // property changes — observers reacting to `isLoading` becoming
                // `false` should already see the final `trashBins`/`errorMessage`.
                switch result {
                case .success(let response):
                    self.trashBins = response.features
                    self.errorMessage = nil
                    self.refreshMultikomoditniReports()
                case .failure(let error):
                    self.errorMessage = error.localizedDescription
                    self.trashBins = []
                }
                
                self.isLoading = false
            }
        }
        
        fetchCollectionSchedule()
        refreshGenericBins()
    }
    
    /// Fetches the waste collection schedule (next/previous pickup dates) for the current location
    func fetchCollectionSchedule() {
        let url = apiService.buildScheduleURL(for: currentCoordinates, radius: Constants.searchRadiusMeters)
        
        apiService.fetchCollectionSchedule(from: url) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                
                switch result {
                case .success(let response):
                    self.collectionSchedules = response.features
                case .failure:
                    // Schedule data is a secondary enhancement; failures shouldn't block the main UI.
                    self.collectionSchedules = []
                }
            }
        }
    }
    
    /// Returns the collection schedule matching the given trash bin, if available.
    func scheduleInfo(for bin: Feature) -> WasteCollectionFeature? {
        collectionSchedules.first { $0.properties.komodita == bin.properties.komodita }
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
        return reports.sorted { $0.reportedAt < $1.reportedAt }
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
            let latest = Self.latestPerContainer(reports)
                .reduce(into: [String: ContainerReport]()) { result, report in result[report.containerIdentifier] = report }
            await MainActor.run { [weak self] in
                self?.reportsByContainerId = latest
            }
        }
    }
    
    /// Refreshes the list of user-added generic (non-API) bins. Runs asynchronously;
    /// failures are non-critical and don't block the primary UI flow.
    func refreshGenericBins() {
        Task { [weak self, reportService] in
            guard let reports = try? await reportService.fetchGenericReports() else { return }
            let sorted = Self.latestPerContainer(reports)
                .sorted { ($0.cisloPopisne ?? "") < ($1.cisloPopisne ?? "") }
            await MainActor.run { [weak self] in
                self?.genericBins = sorted
            }
        }
    }
    
    /// Submits a crowd-sourced fill-level report for a "Multikomoditní sběr" bin,
    /// shared with all users via CloudKit's public database.
    /// - Returns: `true` if the report was saved successfully; `false` if it failed
    ///   (see `reportError` for the reason), in which case callers should not treat
    ///   the value as persisted.
    @MainActor
    @discardableResult
    func submitReport(fillLevel: Int, for bin: Feature) async -> Bool {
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
    func addGenericBin(cisloPopisne: String, fillLevel: Int) async -> Bool {
        let identifier = ContainerReport.genericIdentifier(for: cisloPopisne)
        let report = ContainerReport(
            id: nil,
            containerIdentifier: identifier,
            cisloPopisne: cisloPopisne,
            fillLevel: fillLevel,
            reportedAt: Date(),
            isGeneric: true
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
    private static func latestPerContainer(_ reports: [ContainerReport]) -> [ContainerReport] {
        Dictionary(grouping: reports, by: { $0.containerIdentifier })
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
    
    /// Checks if user has configured a custom location
    func hasConfiguredLocation() -> Bool {
        return locationStorage.hasConfiguredLocation()
    }
    
    /// Returns the current coordinates being used
    func getCurrentCoordinates() -> CLLocationCoordinate2D {
        return currentCoordinates
    }
    
    /// Updates coordinates and fetches new data
    func updateCoordinates(_ newCoordinates: CLLocationCoordinate2D) {
        currentCoordinates = newCoordinates
        locationStorage.saveCoordinates(newCoordinates)
        fetchData()
    }
    
    /// Resets to default location
    func resetToDefaultLocation() {
        let defaultCoords = CLLocationCoordinate2D(
            latitude: Constants.defaultLatitude,
            longitude: Constants.defaultLongitude
        )
        updateCoordinates(defaultCoords)
    }
}

// MARK: - Location Storage
/// Handles persistent storage of user's location preferences
class LocationStorage {
    private enum Keys {
        static let latitude = "saved_latitude"
        static let longitude = "saved_longitude"
        static let hasConfigured = "has_configured_location"
    }
    
    private let userDefaults: UserDefaults
    
    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }
    
    func saveCoordinates(_ coordinates: CLLocationCoordinate2D) {
        userDefaults.set(coordinates.latitude, forKey: Keys.latitude)
        userDefaults.set(coordinates.longitude, forKey: Keys.longitude)
        userDefaults.set(true, forKey: Keys.hasConfigured)
    }
    
    func loadCoordinates() -> CLLocationCoordinate2D? {
        let latitude = userDefaults.double(forKey: Keys.latitude)
        let longitude = userDefaults.double(forKey: Keys.longitude)
        
        // Check if coordinates were previously saved (0.0 is default for doubles)
        guard latitude != 0.0 || longitude != 0.0 else { return nil }
        
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
    
    func hasConfiguredLocation() -> Bool {
        return userDefaults.bool(forKey: Keys.hasConfigured)
    }
    
    func clearStoredLocation() {
        userDefaults.removeObject(forKey: Keys.latitude)
        userDefaults.removeObject(forKey: Keys.longitude)
        userDefaults.removeObject(forKey: Keys.hasConfigured)
    }
}

// MARK: - API Service
/// Handles API communication for fetching trash bin data
class TrashBinAPIService {
    private enum API {
        static let baseURL = "https://webgis.mepnet.cz/services/mapserver/common/paod/gservice"
        static let typeName = "odse-bar-i"
        static let service = "WFS"
        static let request = "GetFeature"
        static let outputFormat = "json"
        static let version = "1.1.0"
        static let srsName = "EPSG:4326"
    }
    
    private enum ScheduleAPI {
        static let baseURL = "https://webgis.mepnet.cz/services/mapserver/common/paod-loc/gservice"
        static let typeName = "odse-i"
        static let service = "WFS"
        static let request = "GetFeature"
        static let outputFormat = "json"
        static let version = "1.1.0"
        static let srsName = "EPSG:4326"
    }
    
    private let session: URLSession
    
    init(session: URLSession = .shared) {
        self.session = session
    }
    
    func buildURL(for coordinates: CLLocationCoordinate2D, radius: Int) -> String {
        let cqlFilter = "DWITHIN(geom,POINT(\(coordinates.longitude) \(coordinates.latitude)),\(radius),meters)"
        
        var components = URLComponents(string: API.baseURL)!
        components.queryItems = [
            URLQueryItem(name: "typeName", value: API.typeName),
            URLQueryItem(name: "service", value: API.service),
            URLQueryItem(name: "request", value: API.request),
            URLQueryItem(name: "outputFormat", value: API.outputFormat),
            URLQueryItem(name: "version", value: API.version),
            URLQueryItem(name: "srsName", value: API.srsName),
            URLQueryItem(name: "cql_filter", value: cqlFilter)
        ]
        
        return components.url?.absoluteString ?? API.baseURL
    }
    
    /// Builds the URL for fetching the waste collection schedule (odse-i layer),
    /// using standard WGS84 (GPS) coordinates like the other layers.
    func buildScheduleURL(for coordinates: CLLocationCoordinate2D, radius: Int) -> String {
        let cqlFilter = "DWITHIN(geom,POINT(\(coordinates.longitude) \(coordinates.latitude)),\(radius),meters)"
        
        var components = URLComponents(string: ScheduleAPI.baseURL)!
        components.queryItems = [
            URLQueryItem(name: "typeName", value: ScheduleAPI.typeName),
            URLQueryItem(name: "service", value: ScheduleAPI.service),
            URLQueryItem(name: "request", value: ScheduleAPI.request),
            URLQueryItem(name: "outputFormat", value: ScheduleAPI.outputFormat),
            URLQueryItem(name: "version", value: ScheduleAPI.version),
            URLQueryItem(name: "srsName", value: ScheduleAPI.srsName),
            URLQueryItem(name: "cql_filter", value: cqlFilter)
        ]
        
        return components.url?.absoluteString ?? ScheduleAPI.baseURL
    }
    
    func fetchTrashBins(from urlString: String, completion: @escaping (Result<TrashBinResponse, Error>) -> Void) {
        performRequest(urlString: urlString, decodingType: TrashBinResponse.self, completion: completion)
    }
    
    /// Fetches the waste collection schedule from the odse-i layer
    func fetchCollectionSchedule(from urlString: String, completion: @escaping (Result<WasteCollectionResponse, Error>) -> Void) {
        performRequest(urlString: urlString, decodingType: WasteCollectionResponse.self, completion: completion)
    }
    
    /// Shared request + decode logic used by all WFS layer fetches.
    /// Detects non-JSON responses (e.g. WFS/GeoServer exception reports returned as
    /// HTML or XML) and surfaces a clearer error instead of a generic decoding failure.
    private func performRequest<T: Decodable>(
        urlString: String,
        decodingType: T.Type,
        completion: @escaping (Result<T, Error>) -> Void
    ) {
        guard let url = URL(string: urlString) else {
            completion(.failure(APIError.invalidURL))
            return
        }
        
        session.dataTask(with: url) { data, response, error in
            if let error = error {
                completion(.failure(APIError.networkError(error)))
                return
            }
            
            guard let data = data else {
                completion(.failure(APIError.noData))
                return
            }
            
            if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
                let body = String(data: data.prefix(500), encoding: .utf8) ?? ""
                completion(.failure(APIError.serverError(statusCode: httpResponse.statusCode, message: body)))
                return
            }
            
            let trimmed = String(data: data.prefix(200), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.hasPrefix("<") {
                // Server returned an HTML/XML error (e.g. a WFS ServiceExceptionReport)
                // instead of the requested JSON, most often due to an invalid CQL filter
                // or coordinate system mismatch.
                completion(.failure(APIError.serverError(statusCode: 0, message: trimmed)))
                return
            }
            
            do {
                let decoder = JSONDecoder()
                let decoded = try decoder.decode(decodingType, from: data)
                completion(.success(decoded))
            } catch {
                completion(.failure(APIError.decodingError(error)))
            }
        }.resume()
    }
}

// MARK: - API Errors
enum APIError: LocalizedError {
    case invalidURL
    case noData
    case networkError(Error)
    case decodingError(Error)
    case serverError(statusCode: Int, message: String)
    
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return String(localized: "Invalid URL configuration")
        case .noData:
            return String(localized: "No data received from server")
        case .networkError(let error):
            return String(localized: "Network error:") + " " + error.localizedDescription
        case .decodingError(let error):
            return String(localized: "Failed to parse data:") + " " + error.localizedDescription
        case .serverError(let statusCode, _):
            if statusCode > 0 {
                return String(localized: "Server returned an error") + " (\(statusCode))"
            }
            return String(localized: "Server returned an unexpected response")
        }
    }
}
