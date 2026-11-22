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
    private let reportService: any ContainerReportServicing
    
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
        reportService: (any ContainerReportServicing)? = nil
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
    
    /// Fetches fill levels and pickup schedules for the current location from Golemio.
    /// A single request returns both, so `trashBins` and `collectionSchedules` are
    /// updated together.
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
                self?.reportsByContainerId = latest
            }
        }
    }
    
    /// Refreshes the list of user-added generic (non-API) bins. Runs asynchronously;
    /// failures are non-critical and don't block the primary UI flow.
    func refreshGenericBins() {
        Task { [weak self, reportService] in
            guard let reports = try? await reportService.fetchGenericReports() else { return }
            let sorted = Self.latestPerContainer(reports.filter(\.isGeneric))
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

// MARK: - API Configuration
/// Reads the Golemio API key injected at build time.
///
/// The key is defined in the git-ignored `Secrets.xcconfig` (see
/// `Secrets.example.xcconfig`), exposed through `Config.xcconfig` as the
/// `GOLEMIO_API_KEY` build setting and copied into Info.plist as `GolemioAPIKey`.
enum APIConfiguration {
    static var golemioAPIKey: String? {
        key(from: Bundle.main.object(forInfoDictionaryKey: "GolemioAPIKey") as? String)
    }

    /// Normalizes a raw Info.plist value: returns `nil` when empty or when the
    /// build setting wasn't substituted (no `Secrets.xcconfig`).
    static func key(from raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !trimmed.hasPrefix("$(")
        else { return nil }
        return trimmed
    }
}

// MARK: - API Service
/// Handles communication with the Golemio open data API
/// (`GET /v2/sortedwastestations`, docs: https://api.golemio.cz/docs/public-openapi/).
class TrashBinAPIService {
    enum API {
        static let baseURL = "https://api.golemio.cz/v2/sortedwastestations"
        static let host = "api.golemio.cz"
        static let accessTokenHeader = "X-Access-Token"
        static let requestTimeout: TimeInterval = 30
        static let resourceTimeout: TimeInterval = 60
    }
    
    /// Session used in production. Ephemeral with no URL cache or cookies (so
    /// authenticated requests/responses aren't persisted to disk) and with a
    /// delegate that refuses redirects away from `api.golemio.cz`, because
    /// `URLSession` would otherwise forward the `X-Access-Token` header to the
    /// redirect target.
    static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = API.requestTimeout
        configuration.timeoutIntervalForResource = API.resourceTimeout
        return URLSession(configuration: configuration, delegate: GolemioRedirectGuard(), delegateQueue: nil)
    }()
    
    /// Whether the API key may be sent to `url`: HTTPS to the Golemio API host only.
    static func isAllowedAPIURL(_ url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == API.host,
              url.port == nil || url.port == 443
        else { return false }
        return true
    }
    
    private let session: URLSession
    private let apiKey: String?
    
    /// - Parameters:
    ///   - session: Inject a mock-backed session in tests.
    ///   - apiKey: Golemio API key; defaults to the key bundled at build time.
    init(session: URLSession = TrashBinAPIService.defaultSession, apiKey: String? = APIConfiguration.golemioAPIKey) {
        self.session = session
        self.apiKey = apiKey
    }
    
    /// Builds the request URL for stations within `radius` meters of `coordinates`,
    /// sorted by distance. Golemio expects `latlng` as "latitude,longitude".
    func buildURL(for coordinates: CLLocationCoordinate2D, radius: Int) -> String {
        var components = URLComponents(string: API.baseURL)!
        components.queryItems = [
            URLQueryItem(name: "latlng", value: "\(coordinates.latitude),\(coordinates.longitude)"),
            URLQueryItem(name: "range", value: String(radius))
        ]
        return components.url?.absoluteString ?? API.baseURL
    }
    
    /// Fetches waste stations (with per-container fill levels and pickup schedule).
    func fetchTrashBins(from urlString: String, completion: @escaping (Result<GolemioStationsResponse, Error>) -> Void) {
        performRequest(urlString: urlString, decodingType: GolemioStationsResponse.self, completion: completion)
    }
    
    /// Shared request + decode logic. Adds the `X-Access-Token` header and maps
    /// HTTP/auth failures to `APIError`.
    private func performRequest<T: Decodable>(
        urlString: String,
        decodingType: T.Type,
        completion: @escaping (Result<T, Error>) -> Void
    ) {
        // Never attach the API key to anything but HTTPS requests to Golemio.
        guard let url = URL(string: urlString), Self.isAllowedAPIURL(url) else {
            completion(.failure(APIError.invalidURL))
            return
        }
        guard let apiKey, !apiKey.isEmpty else {
            completion(.failure(APIError.missingAPIKey))
            return
        }
        
        var request = URLRequest(url: url, timeoutInterval: API.requestTimeout)
        request.setValue(apiKey, forHTTPHeaderField: API.accessTokenHeader)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        
        session.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(APIError.networkError(error)))
                return
            }
            
            guard let data = data else {
                completion(.failure(APIError.noData))
                return
            }
            
            if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
                if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
                    completion(.failure(APIError.unauthorized))
                } else {
                    // The body is kept for debugging only; `errorDescription` never
                    // shows it to the user.
                    let body = String(data: data.prefix(500), encoding: .utf8) ?? ""
                    completion(.failure(APIError.serverError(statusCode: httpResponse.statusCode, message: body)))
                }
                return
            }
            
            do {
                let decoded = try JSONDecoder().decode(decodingType, from: data)
                completion(.success(decoded))
            } catch {
                completion(.failure(APIError.decodingError(error)))
            }
        }.resume()
    }
}

// MARK: - Redirect guard
/// Refuses HTTP redirects to anything other than HTTPS `api.golemio.cz`, so the
/// `X-Access-Token` header (which `URLSession` copies onto redirected requests)
/// can't leak to another host. A refused redirect surfaces as a non-2xx
/// `APIError.serverError`.
final class GolemioRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(TrashBinAPIService.isAllowedAPIURL(request.url) ? request : nil)
    }
}

// MARK: - API Errors
enum APIError: LocalizedError {
    case invalidURL
    case noData
    case networkError(Error)
    case decodingError(Error)
    case serverError(statusCode: Int, message: String)
    case missingAPIKey
    case unauthorized
    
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
        case .missingAPIKey:
            return String(localized: "Golemio API key is not configured")
        case .unauthorized:
            return String(localized: "Golemio API key was rejected")
        }
    }
}
