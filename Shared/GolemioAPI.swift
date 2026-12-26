import Foundation
import CoreLocation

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
