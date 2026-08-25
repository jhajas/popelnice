import SwiftUI
import Charts

struct ContentView: View {
    @EnvironmentObject var viewModel: TrashBinViewModel
    @State private var showingSettings = false
    
    var body: some View {
        NavigationView {
            VStack {
                // Show settings screen for first time users
                if !viewModel.hasConfiguredLocation() {
                    VStack(spacing: 20) {
                        Image(systemName: "location.circle")
                            .font(.system(size: 60))
                            .foregroundColor(.blue)
                        
                        Text("Welcome!")
                            .font(.title)
                            .fontWeight(.bold)
                        
                        Text("To get started, choose a location where you'd like to track trash bins.")
                            .multilineTextAlignment(.center)
                            .foregroundColor(.secondary)
                            .padding(.horizontal)
                        
                        Button(action: {
                            showingSettings = true
                        }) {
                            Text("Choose Location")
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                                .padding()
                                .frame(maxWidth: .infinity)
                                .background(Color.blue)
                                .cornerRadius(10)
                        }
                        .padding(.horizontal)
                    }
                    .navigationTitle("Trash Bins")
                } else if viewModel.isLoading {
                    ProgressView("Loading data...")
                } else if let errorMessage = viewModel.errorMessage {
                    ErrorView(message: errorMessage, onRetry: {
                        viewModel.fetchData()
                    })
                } else if viewModel.selectedBin != nil {
                    DetailChartView(bin: viewModel.selectedBin!)
                        .navigationTitle("Trend Details")
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                Button(action: {
                                    viewModel.clearSelection()
                                }) {
                                    Image(systemName: "arrow.left")
                                        .foregroundColor(.blue)
                                }
                            }
                            ToolbarItem(placement: .navigationBarTrailing) {
                                Button(action: {
                                    showingSettings = true
                                }) {
                                    Image(systemName: "gearshape")
                                        .foregroundColor(.blue)
                                }
                            }
                        }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Fill Level Overview")
                                .font(.headline)
                                .padding(.horizontal)
                            
                            if viewModel.trashBins.isEmpty {
                                Text("No trash bins found")
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding()
                            } else {
                                BarChartView(bins: viewModel.trashBins)
                                    .frame(height: 300)
                                    .padding(.horizontal)
                            }
                        }
                        .padding(.vertical)
                    }
                    .navigationTitle("Trash Bins")
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button(action: {
                                showingSettings = true
                            }) {
                                Image(systemName: "gearshape")
                                    .foregroundColor(.blue)
                            }
                        }
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button(action: {
                                viewModel.fetchData()
                            }) {
                                Image(systemName: "arrow.clockwise")
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .fullScreenCover(isPresented: $showingSettings) {
            SettingsView()
                .environmentObject(viewModel)
        }
    }
}

struct BarChartView: View {
    let bins: [Feature]
    @EnvironmentObject var viewModel: TrashBinViewModel
    
    var body: some View {
        VStack {
            Chart {
                ForEach(bins, id: \.id) { bin in
                    BarMark(
                        x: .value("Type", bin.properties.komodita),
                        y: .value("Fill Level", bin.properties.latestFillLevel)
                    )
                    .foregroundStyle(bin.properties.color)
                    .annotation(position: .top) {
                        if bin.properties.isCritical {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.red)
                                .font(.title3)
                        }
                    }
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let intValue = value.as(Int.self) {
                            Text("\(intValue)%")
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let category = value.as(String.self) {
                            Text(category)
                                .font(.caption)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
            }
            .frame(height: 250)
            .padding(.top)
            
            // Legend with clickable items
            VStack(alignment: .leading, spacing: 10) {
                Text("Tap an item to see details:")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                HStack(spacing: 16) {
                    ForEach(bins, id: \.id) { bin in
                        Button(action: {
                            viewModel.selectBin(bin)
                        }) {
                            HStack(spacing: 5) {
                                Rectangle()
                                    .fill(bin.properties.color)
                                    .frame(width: 12, height: 12)
                                
                                Text(bin.properties.komodita)
                                    .font(.caption)
                                    .foregroundColor(.primary)
                            }
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
            }
            .padding(.top, 8)
        }
    }
}

struct DetailChartView: View {
    let bin: Feature
    @EnvironmentObject var viewModel: TrashBinViewModel
    @State private var selectedDataPoint: (date: Date, fillLevel: Int)?
    
    private static let displayDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d. M. yyyy"
        formatter.locale = Locale(identifier: "cs_CZ")
        return formatter
    }()
    
    private var schedule: WasteCollectionFeature? {
        viewModel.scheduleInfo(for: bin)
    }
    
    // Add these functions to handle date formatting outside the View context
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM HH:mm"
        return formatter.string(from: date)
    }
    
    private func formatDetailDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM.yyyy HH:mm"
        return formatter.string(from: date)
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading) {
                Text(bin.properties.komodita)
                    .font(.headline)
                    .foregroundColor(bin.properties.color)
                
                HStack(spacing: 4) {
                    Text("Volume:")
                    Text(String(bin.properties.objem))
                    Text("L")
                }
                .font(.subheadline)
                .foregroundColor(.secondary)
                
                collectionScheduleSection
                
                Divider()
                
                Text("Fill Level Over Time")
                    .font(.headline)
                    .padding(.top)
                
                let timeSeriesData = bin.properties.timeSeriesData
                
                Chart {
                    ForEach(timeSeriesData, id: \.date) { dataPoint in
                        LineMark(
                            x: .value("Time", dataPoint.date),
                            y: .value("Fill Level", dataPoint.fillLevel)
                        )
                        .foregroundStyle(bin.properties.color)
                        
                        PointMark(
                            x: .value("Time", dataPoint.date),
                            y: .value("Fill Level", dataPoint.fillLevel)
                        )
                        .foregroundStyle(bin.properties.color)
                    }
                    
                    if let selected = selectedDataPoint {
                        RuleMark(
                            x: .value("Selected", selected.date)
                        )
                        .foregroundStyle(.gray.opacity(0.3))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 5]))
                        
                        PointMark(
                            x: .value("Selected Time", selected.date),
                            y: .value("Selected Value", selected.fillLevel)
                        )
                        .symbolSize(CGSize(width: 10, height: 10))
                        .foregroundStyle(.primary)
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let intValue = value.as(Int.self) {
                                Text("\(intValue)%")
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(formatDate(date))
                                    .font(.caption)
                            }
                        }
                    }
                }
                .frame(height: 300)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(Color.clear)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        let xPosition = value.location.x
                                        guard let date = proxy.value(atX: xPosition, as: Date.self) else { return }
                                        
                                        // Find the closest data point
                                        if let closestPoint = timeSeriesData.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) {
                                            selectedDataPoint = closestPoint
                                        }
                                    }
                                    .onEnded { _ in
                                        selectedDataPoint = nil
                                    }
                            )
                    }
                }
                
                if let selected = selectedDataPoint {
                    HStack {
                        HStack(spacing: 4) {
                            Text("Date:")
                            Text(formatDetailDate(selected.date))
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            Text("Fill level:")
                            Text("\(selected.fillLevel)%")
                        }
                    }
                    .padding(.top)
                    .foregroundColor(.secondary)
                    .font(.footnote)
                }
                
                Spacer()
            }
            .padding()
        }
    }
    
    @ViewBuilder
    private var collectionScheduleSection: some View {
        if let schedule = schedule {
            VStack(alignment: .leading, spacing: 8) {
                Text("Waste Collection")
                    .font(.headline)
                
                if let next = schedule.properties.nextCollectionDate {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundColor(.blue)
                        HStack(spacing: 4) {
                            Text("Next collection:")
                            Text(Self.displayDateFormatter.string(from: next))
                        }
                        .fontWeight(.semibold)
                    }
                } else {
                    Text("No collection scheduled")
                        .foregroundColor(.secondary)
                }
                
                let following = schedule.properties.followingCollectionDates
                if !following.isEmpty {
                    HStack(spacing: 4) {
                        Text("Upcoming dates:")
                        Text(following.map { Self.displayDateFormatter.string(from: $0) }.joined(separator: ", "))
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
                
                if let last = schedule.properties.lastCollectionDate {
                    HStack(spacing: 4) {
                        Text("Last collection:")
                        Text(Self.displayDateFormatter.string(from: last))
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
                
                Divider()
                
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text("Address:")
                        Text(schedule.properties.ulice)
                    }
                    HStack(spacing: 4) {
                        Text("Location:")
                        Text(schedule.properties.stanovisteNazev)
                    }
                    HStack(spacing: 4) {
                        Text("Collection cycle:")
                        Text(schedule.properties.cyklus)
                    }
                    HStack(spacing: 4) {
                        Text("Container type:")
                        Text(schedule.properties.typ)
                    }
                    HStack(spacing: 4) {
                        Text("Volume:")
                        Text(String(schedule.properties.objem))
                        Text("L,")
                        Text("containers:")
                        Text(String(schedule.properties.pocet))
                    }
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground))
            .cornerRadius(12)
            .padding(.top, 8)
        }
    }
}

struct ErrorView: View {
    let message: String
    let onRetry: () -> Void
    
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 50))
                .foregroundColor(.red)
            
            Text("Error")
                .font(.title)
            
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            
            Button(action: onRetry) {
                Text("Try Again")
                    .fontWeight(.bold)
                    .foregroundColor(.white)
                    .padding()
                    .background(Color.blue)
                    .cornerRadius(10)
            }
        }
        .padding()
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        let viewModel = TrashBinViewModel()
        ContentView()
            .environmentObject(viewModel)
    }
}
