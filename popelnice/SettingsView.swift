import SwiftUI
import MapKit

struct SettingsView: View {
    @EnvironmentObject var viewModel: TrashBinViewModel
    @Environment(\.dismiss) private var dismiss
    
    @State private var region: MKCoordinateRegion = {
        let center = CLLocationCoordinate2D(latitude: 50.008806, longitude: 14.430389)
        let span = MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
        return MKCoordinateRegion(center: center, span: span)
    }()
    
    @State private var selectedCoordinate: CLLocationCoordinate2D?
    @State private var showingAlert = false
    @State private var alertMessage = ""
    @StateObject private var locationManager = LocationManagerViewModel()
    @State private var userLocation: CLLocationCoordinate2D?
    
    var body: some View {
        NavigationView {
            GeometryReader { outerGeometry in
                VStack(spacing: 16) {
                    headerSection
                    mapViewSection(availableHeight: outerGeometry.size.height)
                    buttonSection
                    Spacer()
                }
                .padding(.vertical)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .alert("Information", isPresented: $showingAlert) {
            Button("OK") { }
        } message: {
            Text(alertMessage)
        }
        .onAppear {
            loadCurrentLocation()
        }
        .onReceive(locationManager.$currentLocation) { newLocation in
            if let location = newLocation {
                userLocation = location
                if selectedCoordinate == nil && !viewModel.hasConfiguredLocation() {
                    selectedCoordinate = location
                    withAnimation {
                        region.center = location
                    }
                }
            }
        }
    }
    
    private var headerSection: some View {
        VStack(spacing: 8) {
            Text("Choose a Location on the Map")
                .font(.headline)
                .padding(.horizontal)
            
            Text("Tap the map to select a new location for tracking trash bins")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
    }
    
    private func mapViewSection(availableHeight: CGFloat) -> some View {
        ZStack {
            GeometryReader { geometry in
                mapContent(geometry: geometry)
            }
            mapControlsOverlay
        }
        .frame(height: max(availableHeight * 0.55, 250))
        .padding(.horizontal)
    }
    
    private func mapContent(geometry: GeometryProxy) -> some View {
        Map(coordinateRegion: $region, interactionModes: [.pan, .zoom], showsUserLocation: true, annotationItems: selectedCoordinate != nil ? [MapAnnotationItem(coordinate: selectedCoordinate!)] : []) { annotation in
            MapPin(coordinate: annotation.coordinate, tint: .red)
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.gray.opacity(0.3), lineWidth: 1)
        )
        .simultaneousGesture(
            TapGesture()
                .onEnded { _ in
                    // Handled by DragGesture
                }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onEnded { value in
                    if abs(value.translation.width) < 5 && abs(value.translation.height) < 5 {
                        handleMapTap(location: value.location, geometry: geometry)
                    }
                }
        )
    }
    
    private var mapControlsOverlay: some View {
        VStack {
            HStack {
                Spacer()
                VStack(spacing: 8) {
                    currentLocationButton
                    if selectedCoordinate != nil {
                        zoomToSelectionButton
                    }
                    zoomInButton
                    zoomOutButton
                }
                .padding(.trailing, 16)
            }
            Spacer()
        }
        .padding(.top, 16)
    }
    
    private var currentLocationButton: some View {
        Button(action: {
            if let userLocation = locationManager.currentLocation {
                withAnimation(.easeInOut(duration: 1.0)) {
                    region.center = userLocation
                    region.span = MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
                }
            } else {
                locationManager.requestLocation()
            }
        }) {
            Image(systemName: "location.fill")
                .foregroundColor(.blue)
                .font(.title2)
                .padding(10)
                .background(Color.white)
                .clipShape(Circle())
                .shadow(radius: 3)
        }
    }
    
    private var zoomInButton: some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.3)) {
                let newLatDelta = max(region.span.latitudeDelta * 0.5, 0.001)
                let newLngDelta = max(region.span.longitudeDelta * 0.5, 0.001)
                region.span = MKCoordinateSpan(
                    latitudeDelta: newLatDelta,
                    longitudeDelta: newLngDelta
                )
            }
        }) {
            Image(systemName: "plus")
                .foregroundColor(.blue)
                .font(.title2)
                .padding(10)
                .background(Color.white)
                .clipShape(Circle())
                .shadow(radius: 3)
        }
    }
    
    private var zoomOutButton: some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.3)) {
                let newLatDelta = min(region.span.latitudeDelta * 2.0, 1.0)
                let newLngDelta = min(region.span.longitudeDelta * 2.0, 1.0)
                region.span = MKCoordinateSpan(
                    latitudeDelta: newLatDelta,
                    longitudeDelta: newLngDelta
                )
            }
        }) {
            Image(systemName: "minus")
                .foregroundColor(.blue)
                .font(.title2)
                .padding(10)
                .background(Color.white)
                .clipShape(Circle())
                .shadow(radius: 3)
        }
    }
    
    private var zoomToSelectionButton: some View {
        Button(action: {
            if let coordinate = selectedCoordinate {
                withAnimation(.easeInOut(duration: 1.0)) {
                    region.center = coordinate
                    region.span = MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
                }
            }
        }) {
            Image(systemName: "scope")
                .foregroundColor(.red)
                .font(.title2)
                .padding(10)
                .background(Color.white)
                .clipShape(Circle())
                .shadow(radius: 3)
        }
    }
    
    private var buttonSection: some View {
        HStack(spacing: 16) {
            Button("Cancel") {
                dismiss()
            }
            .foregroundColor(.red)
            .padding()
            .frame(maxWidth: .infinity)
            .background(Color.red.opacity(0.1))
            .cornerRadius(10)
            
            Button("Save") {
                saveLocation()
            }
            .disabled(selectedCoordinate == nil)
            .foregroundColor(selectedCoordinate == nil ? .gray : .white)
            .padding()
            .frame(maxWidth: .infinity)
            .background(selectedCoordinate == nil ? Color.gray.opacity(0.3) : Color.blue)
            .cornerRadius(10)
        }
        .padding(.horizontal)
    }
    
    private func handleMapTap(location: CGPoint, geometry: GeometryProxy) {
        let normalizedX = location.x / geometry.size.width
        let normalizedY = location.y / geometry.size.height
        
        let deltaLat = region.span.latitudeDelta
        let deltaLng = region.span.longitudeDelta
        
        let newLatitude = region.center.latitude - (normalizedY - 0.5) * deltaLat
        let newLongitude = region.center.longitude + (normalizedX - 0.5) * deltaLng
        
        selectedCoordinate = CLLocationCoordinate2D(
            latitude: newLatitude,
            longitude: newLongitude
        )
    }
    
    private func loadCurrentLocation() {
        let currentCoords = viewModel.getCurrentCoordinates()
        selectedCoordinate = currentCoords
        region.center = currentCoords
        
        if !viewModel.hasConfiguredLocation() {
            locationManager.requestLocation()
        }
    }
    
    private func saveLocation() {
        guard let coordinate = selectedCoordinate else { return }
        
        viewModel.updateCoordinates(coordinate)
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            dismiss()
        }
    }
}

// Helper struct for map annotations
struct MapAnnotationItem: Identifiable {
    let id = UUID()
    let coordinate: CLLocationCoordinate2D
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
