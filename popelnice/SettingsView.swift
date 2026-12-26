import SwiftUI
import MapKit

/// Lets the user choose which waste stations to watch, from a map of all of them.
/// Changes apply immediately.
struct SettingsView: View {
    @EnvironmentObject var viewModel: TrashBinViewModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var locationManager = LocationManagerViewModel()
    @State private var focus = MapFocus(
        coordinate: CLLocationCoordinate2D(latitude: 50.0755, longitude: 14.4378),
        spanDegrees: 0.15
    )
    @State private var selectedStations: [StationSummary] = []
    /// Set when the user asks for their position before it is known.
    @State private var isWaitingForLocation = false

    private static let closeSpan = 0.006

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    map.frame(height: geometry.size.height * 0.55)
                    legend
                    stationList
                }
            }
            .navigationTitle("Watched Locations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await viewModel.loadStations() }
        .onAppear {
            if let current = viewModel.watched.selected {
                show(current.coordinate)
            } else {
                isWaitingForLocation = true
            }
        }
        .onReceive(locationManager.$currentLocation) { location in
            guard isWaitingForLocation, let location else { return }
            isWaitingForLocation = false
            show(location)
        }
    }

    private func show(_ coordinate: CLLocationCoordinate2D) {
        focus = MapFocus(coordinate: coordinate, spanDegrees: Self.closeSpan)
    }

    // MARK: Map

    private var map: some View {
        StationMapView(
            stations: viewModel.stations,
            watched: viewModel.watched.all,
            focus: focus,
            onSelect: { selectedStations = $0 }
        )
        .overlay(alignment: .topTrailing) { currentLocationButton.padding() }
        .overlay(alignment: .top) { loadingStatus.padding() }
    }

    private var currentLocationButton: some View {
        Button {
            if let location = locationManager.currentLocation {
                show(location)
            } else {
                isWaitingForLocation = true
                locationManager.requestLocation()
            }
        } label: {
            Image(systemName: "location.fill")
                .font(.title3)
                .padding(10)
                .background(.regularMaterial, in: Circle())
        }
        .accessibilityLabel(Text("Show My Location"))
    }

    @ViewBuilder
    private var loadingStatus: some View {
        if viewModel.isLoadingStations {
            ProgressView("Loading stations...")
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        } else if let error = viewModel.stationsError {
            VStack(spacing: 6) {
                Text(error).font(.caption).multilineTextAlignment(.center)
                Button("Retry") { Task { await viewModel.loadStations() } }
            }
            .padding(10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 48)
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            Label("With sensor", systemImage: "circle.fill").foregroundStyle(.green)
            Label("Without sensor", systemImage: "circle.fill").foregroundStyle(.gray)
            Label("Residents only", systemImage: "house.fill").foregroundStyle(.secondary)
        }
        .font(.caption2)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.vertical, 6)
        .padding(.horizontal)
    }

    // MARK: List

    private var stationList: some View {
        List {
            if !selectedStations.isEmpty {
                Section("Selected on the Map") {
                    ForEach(selectedStations) { stationRow($0) }
                }
            }
            Section("Watched Locations") {
                if viewModel.watched.all.isEmpty {
                    Text("Tap a station on the map to start watching it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(viewModel.watched.all) { location in
                    Button {
                        show(location.coordinate)
                    } label: {
                        Label(location.displayName, systemImage: "star.fill")
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { viewModel.unwatch(id: location.id) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func stationRow(_ station: StationSummary) -> some View {
        let location = station.watchedLocation
        let isWatched = viewModel.watched.contains(id: location.id)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(location.displayName).font(.headline)
                Text(station.wasteTypes.joined(separator: ", "))
                    .font(.caption)
                HStack(spacing: 4) {
                    station.hasSensor ? Text("With sensor") : Text("Without sensor")
                    if station.isResidentsOnly {
                        Text(verbatim: "·")
                        Text("Residents only")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if isWatched {
                Button("Stop Watching") { viewModel.unwatch(id: location.id) }
                    .buttonStyle(.bordered)
            } else {
                Button("Watch") { viewModel.watch(location) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

// Location Manager as ObservableObject
class LocationManagerViewModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let locationManager = CLLocationManager()
    @Published var currentLocation: CLLocationCoordinate2D?
    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined
    
    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.requestWhenInUseAuthorization()
    }
    
    func requestLocation() {
        guard authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways else {
            locationManager.requestWhenInUseAuthorization()
            return
        }
        locationManager.requestLocation()
    }
    
    // MARK: - CLLocationManagerDelegate
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.first else { return }
        DispatchQueue.main.async {
            self.currentLocation = location.coordinate
        }
    }
    
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("Location manager failed with error: \(error.localizedDescription)")
    }
    
    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        DispatchQueue.main.async {
            self.authorizationStatus = status
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                self.requestLocation()
            }
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(TrashBinViewModel())
}
