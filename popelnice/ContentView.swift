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
                        
                        Text("Vítejte!")
                            .font(.title)
                            .fontWeight(.bold)
                        
                        Text("Pro začátek je potřeba vybrat lokaci, kde chcete sledovat popelnice.")
                            .multilineTextAlignment(.center)
                            .foregroundColor(.secondary)
                            .padding(.horizontal)
                        
                        Button(action: {
                            showingSettings = true
                        }) {
                            Text("Vybrat lokaci")
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                                .padding()
                                .frame(maxWidth: .infinity)
                                .background(Color.blue)
                                .cornerRadius(10)
                        }
                        .padding(.horizontal)
                    }
                    .navigationTitle("Popelnice")
                } else if viewModel.isLoading {
                    ProgressView("Načítání dat...")
                } else if let errorMessage = viewModel.errorMessage {
                    ErrorView(message: errorMessage, onRetry: {
                        viewModel.fetchData()
                    })
                } else if viewModel.selectedBin != nil {
                    DetailChartView(bin: viewModel.selectedBin!)
                        .navigationTitle("Detail vývoje")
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
                            Text("Přehled naplněnosti")
                                .font(.headline)
                                .padding(.horizontal)
                            
                            if viewModel.trashBins.isEmpty {
                                Text("Žádné popelnice nenalezeny")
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
                    .navigationTitle("Popelnice")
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
        .sheet(isPresented: $showingSettings) {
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
                        x: .value("Typ", bin.properties.komodita),
                        y: .value("Naplněnost", bin.properties.latestFillLevel)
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
                Text("Kliknutím na položku zobrazíte detail:")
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
                
                Text("Objem: \(bin.properties.objem) litrů")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                
                collectionScheduleSection
                
                Divider()
                
                Text("Vývoj naplněnosti v čase")
                    .font(.headline)
                    .padding(.top)
                
                let timeSeriesData = bin.properties.timeSeriesData
                
                Chart {
                    ForEach(timeSeriesData, id: \.date) { dataPoint in
                        LineMark(
                            x: .value("Čas", dataPoint.date),
                            y: .value("Naplněnost", dataPoint.fillLevel)
                        )
                        .foregroundStyle(bin.properties.color)
                        
                        PointMark(
                            x: .value("Čas", dataPoint.date),
                            y: .value("Naplněnost", dataPoint.fillLevel)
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
                        Text("Datum: \(formatDetailDate(selected.date))")
                        Spacer()
                        Text("Naplněnost: \(selected.fillLevel)%")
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
                Text("Svoz odpadu")
                    .font(.headline)
                
                if let next = schedule.properties.nextCollectionDate {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundColor(.blue)
                        Text("Příští svoz: \(Self.displayDateFormatter.string(from: next))")
                            .fontWeight(.semibold)
                    }
                } else {
                    Text("Příští svoz není naplánován")
                        .foregroundColor(.secondary)
                }
                
                let following = schedule.properties.followingCollectionDates
                if !following.isEmpty {
                    Text("Další termíny: " + following.map { Self.displayDateFormatter.string(from: $0) }.joined(separator: ", "))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                if let last = schedule.properties.lastCollectionDate {
                    Text("Poslední svoz: \(Self.displayDateFormatter.string(from: last))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                Divider()
                
                VStack(alignment: .leading, spacing: 2) {
                    Text("Adresa: \(schedule.properties.ulice)")
                    Text("Stanoviště: \(schedule.properties.stanovisteNazev)")
                    Text("Cyklus svozu: \(schedule.properties.cyklus)")
                    Text("Typ nádoby: \(schedule.properties.typ)")
                    Text("Objem: \(schedule.properties.objem) l, počet nádob: \(schedule.properties.pocet)")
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
            
            Text("Chyba")
                .font(.title)
            
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            
            Button(action: onRetry) {
                Text("Zkusit znovu")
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
