import SwiftUI
import Charts

struct ContentView: View {
    @EnvironmentObject var viewModel: TrashBinViewModel
    @State private var showingSettings = false
    
    var body: some View {
        NavigationView {
            VStack {
                if viewModel.hasConfiguredLocation() && viewModel.selectedBin == nil {
                    LocationSwitcher(onAdd: { showingSettings = true })
                }
                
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
                        .navigationTitle("Details")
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
                                Text(viewModel.collectionSchedules.isEmpty
                                     ? "No trash bins found"
                                     : "The containers here have no fill level sensor.")
                                    .foregroundColor(.secondary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding()
                            } else {
                                BarChartView(bins: viewModel.trashBins)
                                    .frame(height: 300)
                                    .padding(.horizontal)
                            }
                            
                            NextCollectionSectionView()
                            
                            MultikomoditniSectionView(
                                bins: viewModel.trashBins.filter { $0.properties.isMultikomoditniSber }
                            )
                            
                            GenericBinsSectionView()
                        }
                        .padding(.vertical)
                    }
                    .navigationTitle("Trash Bins")
                    .navigationBarTitleDisplayMode(.inline)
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

/// One-tap switcher between the watched locations, above the main content. It is
/// also visible while loading or after an error, so the user can always switch.
struct LocationSwitcher: View {
    @EnvironmentObject var viewModel: TrashBinViewModel
    let onAdd: () -> Void
    
    var body: some View {
        let selectedId = viewModel.watched.selected?.id
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(viewModel.watched.all) { location in
                        let isSelected = location.id == selectedId
                        Button {
                            viewModel.selectLocation(id: location.id)
                        } label: {
                            Text(location.displayName)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .foregroundColor(isSelected ? .white : .primary)
                                .background(isSelected ? Color.blue : Color(.secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .id(location.id)
                    }
                    Button(action: onAdd) {
                        Image(systemName: "plus")
                            .padding(8)
                            .background(Color(.secondarySystemBackground), in: Circle())
                    }
                    .accessibilityLabel(Text("Add Location"))
                }
                .padding(.horizontal)
            }
            .onAppear { proxy.scrollTo(selectedId, anchor: .center) }
            .onChange(of: selectedId) { _, id in
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}

/// A single bar in the fill-level overview chart, representing all bins sharing the
/// same "komodita" (commodity/waste type) at the current location.
struct AggregatedFillLevel: Identifiable {
    let id: String
    let komodita: String
    let color: Color
    let fillLevel: Int
    let isCritical: Bool
    /// One of the underlying bins, used when the user taps this bar/legend item to
    /// open `DetailChartView`.
    let representativeBin: Feature
}

/// Next pickup for one waste type at the current location, shown on the main screen.
struct NextCollectionItem: Identifiable, Equatable {
    var id: String { komodita }
    let komodita: String
    let trashTypeId: Int
    let date: Date

    var color: Color { Color(hex: WasteType.hexColor(forTrashTypeId: trashTypeId)) }
}

/// Pure logic behind the "Next Collection" section, kept free of SwiftUI so it can
/// be unit tested directly.
enum NextCollectionAggregator {
    /// The earliest upcoming pickup (today or later) per waste type, sorted by date
    /// and then by name. Schedules without a date, or whose date is already in the
    /// past (stale data), are ignored.
    static func nextCollections(
        from schedules: [WasteCollectionFeature],
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> [NextCollectionItem] {
        let startOfToday = calendar.startOfDay(for: today)
        return Dictionary(grouping: schedules, by: { $0.properties.komodita })
            .compactMap { komodita, group -> NextCollectionItem? in
                let upcoming = group.compactMap { schedule -> (Date, Int)? in
                    guard let date = schedule.properties.nextCollectionDate, date >= startOfToday else { return nil }
                    return (date, schedule.properties.trashTypeId)
                }
                guard let earliest = upcoming.min(by: { $0.0 < $1.0 }) else { return nil }
                return NextCollectionItem(komodita: komodita, trashTypeId: earliest.1, date: earliest.0)
            }
            .sorted { ($0.date, $0.komodita) < ($1.date, $1.komodita) }
    }
}

/// Main-screen list of the next pickup date for each waste type nearby.
struct NextCollectionSectionView: View {
    @EnvironmentObject var viewModel: TrashBinViewModel

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "cs_CZ")
        formatter.setLocalizedDateFormatFromTemplate("EEEE d. M.")
        return formatter
    }()

    private var items: [NextCollectionItem] {
        NextCollectionAggregator.nextCollections(from: viewModel.collectionSchedules)
    }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Next Collection")
                    .font(.headline)

                ForEach(items) { item in
                    HStack(spacing: 8) {
                        Rectangle()
                            .fill(item.color)
                            .frame(width: 12, height: 12)
                        Text(item.komodita)
                        Spacer()
                        Text(Self.dateFormatter.string(from: item.date))
                            .foregroundColor(.secondary)
                    }
                    .font(.subheadline)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground))
            .cornerRadius(12)
            .padding(.horizontal)
        }
    }
}

/// Pure aggregation logic for the overview bar chart, kept free of SwiftUI/CloudKit
/// dependencies so it can be unit tested directly.
enum BarChartAggregator {
    /// Groups bins by commodity and reduces each group down to a single bar showing
    /// the **minimum** fill level among fresh readings (rather than summing/stacking
    /// multiple containers of the same commodity, which is what Swift Charts does by
    /// default for `BarMark`s sharing an x value). Groups with no fresh reading at all
    /// are omitted entirely.
    ///
    /// - Parameters:
    ///   - bins: All bins to aggregate.
    ///   - fillLevel: Returns the fill level to use for a given bin, or `nil` if
    ///     there's no fresh value to show for it (see `isFresh(readingDate:lastCollectionDate:)`).
    static func aggregate(bins: [Feature], fillLevel: (Feature) -> Int?) -> [AggregatedFillLevel] {
        Dictionary(grouping: bins, by: { $0.properties.komodita })
            .compactMap { komodita, groupBins -> AggregatedFillLevel? in
                let levels = groupBins.compactMap { bin in fillLevel(bin).map { (bin, $0) } }
                guard let minEntry = levels.min(by: { $0.1 < $1.1 }) else { return nil }
                return AggregatedFillLevel(
                    id: komodita,
                    komodita: komodita,
                    color: minEntry.0.properties.color,
                    fillLevel: minEntry.1,
                    isCritical: minEntry.1 > 75,
                    representativeBin: minEntry.0
                )
            }
            .sorted { $0.komodita < $1.komodita }
    }
    
    /// Whether a fill-level reading should be considered fresh enough to display.
    /// A reading is fresh if it was taken *after* the bin's last actual
    /// collection/emptying ("poslední svoz") — otherwise it predates the collection
    /// and would misleadingly show an old (pre-emptying) value.
    ///
    /// - Parameters:
    ///   - readingDate: When the latest fill-level reading/report was taken; `nil` if
    ///     there's no reading at all.
    ///   - lastCollectionDate: When the bin was last actually collected, if known.
    static func isFresh(readingDate: Date?, lastCollectionDate: Date?) -> Bool {
        guard let readingDate else { return false }
        guard let lastCollectionDate else {
            // No known collection date to compare against — show the reading as-is.
            return true
        }
        return readingDate >= lastCollectionDate
    }
}

struct BarChartView: View {
    let bins: [Feature]
    @EnvironmentObject var viewModel: TrashBinViewModel
    
    /// The fill level to display for a bin: the city API's value normally, or the
    /// latest crowd-sourced report for "Multikomoditní sběr" (yellow) bins, whose API
    /// fill level is always 0%. Returns `nil` if there's no fresh value to show.
    private func fillLevel(for bin: Feature) -> Int? {
        let lastCollectionDate = viewModel.scheduleInfo(for: bin)?.properties.lastCollectionDate
        guard BarChartAggregator.isFresh(readingDate: latestReadingDate(for: bin), lastCollectionDate: lastCollectionDate) else {
            return nil
        }
        if bin.properties.isMultikomoditniSber {
            return viewModel.latestReport(for: bin)?.fillLevel
        }
        return bin.properties.latestFillLevel
    }
    
    /// The date of the most recent fill-level reading for a bin (API sensor reading,
    /// or crowd-sourced report for multikomoditní bins).
    private func latestReadingDate(for bin: Feature) -> Date? {
        if bin.properties.isMultikomoditniSber {
            return viewModel.latestReport(for: bin)?.reportedAt
        }
        return bin.properties.measuredAt
    }
    
    private var aggregatedBins: [AggregatedFillLevel] {
        BarChartAggregator.aggregate(bins: bins, fillLevel: fillLevel)
    }
    
    var body: some View {
        VStack {
            Chart {
                ForEach(aggregatedBins) { item in
                    BarMark(
                        x: .value("Type", item.komodita),
                        y: .value("Fill Level", item.fillLevel)
                    )
                    .foregroundStyle(item.color)
                    .annotation(position: .top) {
                        if item.isCritical {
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
                    ForEach(aggregatedBins) { item in
                        Button(action: {
                            viewModel.selectBin(item.representativeBin)
                        }) {
                            HStack(spacing: 5) {
                                Rectangle()
                                    .fill(item.color)
                                    .frame(width: 12, height: 12)
                                
                                Text(item.komodita)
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
    @State private var reportHistory: [ContainerReport] = []
    @State private var isLoadingReportHistory = false
    @State private var showingReportSheet = false
    
    private static let displayDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d. M. yyyy"
        formatter.locale = Locale(identifier: "cs_CZ")
        return formatter
    }()
    
    private static let reportDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM.yyyy HH:mm"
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
    
    private func loadReportHistory() async {
        isLoadingReportHistory = true
        reportHistory = await viewModel.reportHistory(for: bin)
        isLoadingReportHistory = false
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
                
                if bin.properties.isMultikomoditniSber {
                    multikomoditniReportSection
                        .task {
                            await loadReportHistory()
                        }
                } else {
                    apiFillLevelSection
                }
                
                Spacer()
            }
            .padding()
        }
    }
    
    /// Latest sensor reading. There is no trend chart: Golemio's public API only
    /// exposes the latest measurement (the history endpoint
    /// `/v2/sortedwastestations/measurements` returns 403 for standard API keys).
    @ViewBuilder
    private var apiFillLevelSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("Fill level:")
                Text("\(bin.properties.latestFillLevel)%")
                    .foregroundColor(bin.properties.isCritical ? .red : .primary)
            }
            .font(.headline)
            
            if let measuredAt = bin.properties.measuredAt {
                HStack(spacing: 4) {
                    Text("Measured:")
                    Text(Self.reportDateFormatter.string(from: measuredAt))
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }
        }
        .padding(.top)
    }
    
    /// Crowd-sourced fill level history for "Multikomoditní sběr" bins, since the city
    /// API always reports 0% for this commodity.
    @ViewBuilder
    private var multikomoditniReportSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Community-Reported Fill Level")
                    .font(.headline)
                Spacer()
                Button {
                    showingReportSheet = true
                } label: {
                    Label("Report Fill Level", systemImage: "square.and.pencil")
                        .font(.caption)
                }
            }
            .padding(.top)
            
            Text("The city doesn't report real fill levels for these containers. Values shown here were reported by other users.")
                .font(.caption)
                .foregroundColor(.secondary)
            
            if isLoadingReportHistory {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical)
            } else if reportHistory.isEmpty {
                Text("No reports yet")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical)
            } else {
                if let latest = reportHistory.last {
                    HStack(spacing: 4) {
                        Text("Reported:")
                        Text("\(latest.fillLevel)%")
                        Text("·")
                        Text(Self.reportDateFormatter.string(from: latest.reportedAt))
                    }
                    .font(.subheadline)
                    .fontWeight(.semibold)
                }
                
                Chart {
                    ForEach(reportHistory, id: \.reportedAt) { report in
                        LineMark(
                            x: .value("Time", report.reportedAt),
                            y: .value("Fill Level", report.fillLevel)
                        )
                        .foregroundStyle(bin.properties.color)
                        
                        PointMark(
                            x: .value("Time", report.reportedAt),
                            y: .value("Fill Level", report.fillLevel)
                        )
                        .foregroundStyle(bin.properties.color)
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
                .frame(height: 250)
            }
        }
        .sheet(isPresented: $showingReportSheet) {
            ReportFillLevelSheet(title: String(localized: "Report Fill Level")) { fillLevel in
                let success = await viewModel.submitReport(fillLevel: fillLevel, for: bin)
                if success {
                    await loadReportHistory()
                }
                return success
            }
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

// MARK: - Multikomoditní sběr (crowd-sourced fill levels)

/// Shows nearby "Multikomoditní sběr" (yellow) bins with the latest crowd-sourced fill
/// level reported by other users (the city API always reports 0% for this commodity,
/// so that value is never shown).
struct MultikomoditniSectionView: View {
    let bins: [Feature]
    @EnvironmentObject var viewModel: TrashBinViewModel
    @State private var reportingBin: Feature?
    
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "cs_CZ")
        return formatter
    }()
    
    var body: some View {
        if !bins.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Multicommodity Collection (Yellow Containers)")
                    .font(.headline)
                Text("The city doesn't report real fill levels for these containers. Help others by reporting what you see!")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                ForEach(bins, id: \.id) { bin in
                    Button {
                        reportingBin = bin
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bin.properties.displayName)
                                    .font(.subheadline)
                                if let report = viewModel.latestReport(for: bin) {
                                    HStack(spacing: 4) {
                                        Text("Reported:")
                                        Text("\(report.fillLevel)%")
                                        Text("·")
                                        Text(Self.relativeFormatter.localizedString(for: report.reportedAt, relativeTo: Date()))
                                    }
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                } else {
                                    Text("No reports yet")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "square.and.pencil")
                                .foregroundColor(.blue)
                        }
                        .padding()
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
            .sheet(item: $reportingBin) { bin in
                ReportFillLevelSheet(title: String(localized: "Report Fill Level")) { fillLevel in
                    await viewModel.submitReport(fillLevel: fillLevel, for: bin)
                }
            }
        }
    }
}

// MARK: - Community-reported generic bins

/// Lists user-added generic (non-API) bins, identified by "číslo popisné" (building
/// registration number), with a button to add a new one. Reports are shared between
/// all users via CloudKit.
struct GenericBinsSectionView: View {
    @EnvironmentObject var viewModel: TrashBinViewModel
    @State private var showingAddSheet = false
    @State private var editingBin: ContainerReport?
    
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "cs_CZ")
        return formatter
    }()
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Community-Reported Bins")
                    .font(.headline)
                Spacer()
                Button {
                    showingAddSheet = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                }
            }
            
            if viewModel.genericBins.isEmpty {
                Text("No bins added yet. Add one by its building registration number.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                ForEach(viewModel.genericBins, id: \.containerIdentifier) { report in
                    Button {
                        editingBin = report
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text("House number:")
                                    Text(report.cisloPopisne ?? "")
                                }
                                .font(.subheadline)
                                HStack(spacing: 4) {
                                    Text("Fill level:")
                                    Text("\(report.fillLevel)%")
                                    Text("·")
                                    Text(Self.relativeFormatter.localizedString(for: report.reportedAt, relativeTo: Date()))
                                }
                                .font(.caption)
                                .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "square.and.pencil")
                                .foregroundColor(.blue)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal)
        .sheet(isPresented: $showingAddSheet) {
            AddGenericBinSheet { cisloPopisne, fillLevel in
                await viewModel.addGenericBin(cisloPopisne: cisloPopisne, fillLevel: fillLevel)
            }
        }
        .sheet(item: $editingBin) { report in
            ReportFillLevelSheet(
                title: String(localized: "Update Fill Level"),
                initialFillLevel: report.fillLevel
            ) { fillLevel in
                await viewModel.addGenericBin(cisloPopisne: report.cisloPopisne ?? "", fillLevel: fillLevel)
            }
        }
    }
}

// MARK: - Report sheets

/// Reusable sheet for reporting a fill level (0...100%) for a "Multikomoditní sběr" bin.
struct ReportFillLevelSheet: View {
    let title: String
    var initialFillLevel: Int = 50
    let onSubmit: (Int) async -> Bool
    @EnvironmentObject var viewModel: TrashBinViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var fillLevel: Double
    @State private var isSubmitting = false
    @State private var submissionError: String?
    
    init(title: String, initialFillLevel: Int = 50, onSubmit: @escaping (Int) async -> Bool) {
        self.title = title
        self.initialFillLevel = initialFillLevel
        self.onSubmit = onSubmit
        self._fillLevel = State(initialValue: Double(initialFillLevel))
    }
    
    var body: some View {
        NavigationView {
            VStack(spacing: 20) {
                Text("\(Int(fillLevel))%")
                    .font(.system(size: 48, weight: .bold))
                Slider(value: $fillLevel, in: 0...100, step: 5)
                    .padding(.horizontal)
                Spacer()
            }
            .padding()
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        isSubmitting = true
                        Task {
                            let success = await onSubmit(Int(fillLevel))
                            isSubmitting = false
                            if success {
                                dismiss()
                            } else {
                                submissionError = viewModel.reportError ?? String(localized: "An unknown error occurred.")
                            }
                        }
                    }
                    .disabled(isSubmitting)
                }
            }
            .alert(
                "Failed to Save",
                isPresented: Binding(
                    get: { submissionError != nil },
                    set: { if !$0 { submissionError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { submissionError = nil }
            } message: {
                Text(submissionError ?? "")
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// Sheet for adding a new generic (non-API) bin identified by its "číslo popisné", with
/// an initial fill-level report.
struct AddGenericBinSheet: View {
    let onSubmit: (String, Int) async -> Bool
    @EnvironmentObject var viewModel: TrashBinViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var cisloPopisne = ""
    @State private var fillLevel: Double = 50
    @State private var isSubmitting = false
    @State private var submissionError: String?
    
    private var canSave: Bool {
        !cisloPopisne.trimmingCharacters(in: .whitespaces).isEmpty
    }
    
    var body: some View {
        NavigationView {
            Form {
                Section("Building registration number") {
                    TextField("e.g. 1234/5", text: $cisloPopisne)
                        .keyboardType(.numbersAndPunctuation)
                }
                Section("Fill level") {
                    VStack {
                        Text("\(Int(fillLevel))%")
                            .font(.title2.bold())
                            .frame(maxWidth: .infinity, alignment: .center)
                        Slider(value: $fillLevel, in: 0...100, step: 5)
                    }
                }
            }
            .navigationTitle("Add Bin")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        isSubmitting = true
                        Task {
                            let success = await onSubmit(cisloPopisne.trimmingCharacters(in: .whitespaces), Int(fillLevel))
                            isSubmitting = false
                            if success {
                                dismiss()
                            } else {
                                submissionError = viewModel.reportError ?? String(localized: "An unknown error occurred.")
                            }
                        }
                    }
                    .disabled(!canSave || isSubmitting)
                }
            }
            .alert(
                "Failed to Save",
                isPresented: Binding(
                    get: { submissionError != nil },
                    set: { if !$0 { submissionError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { submissionError = nil }
            } message: {
                Text(submissionError ?? "")
            }
        }
        .navigationViewStyle(.stack)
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
