import SwiftUI

/// Main (and only) watch screen: plastic containers on top, one tap away from
/// reporting; every other container below with its fill level.
struct BinListView: View {
    @EnvironmentObject private var viewModel: WatchViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var reportingBin: BinSummary?
    @State private var isChoosingLocation = false

    var body: some View {
        NavigationStack {
            List {
                locationButton
                switch viewModel.state {
                case .failed(let message) where viewModel.bins.isEmpty:
                    Section { ErrorRow(message: message) }
                case .loading where viewModel.bins.isEmpty, .idle:
                    Section { ProgressView().frame(maxWidth: .infinity) }
                default:
                    content
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await viewModel.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(Text("Refresh"))
                    .disabled(viewModel.state == .loading)
                }
            }
            .sheet(item: $reportingBin) { bin in
                QuickReportView(bin: bin)
            }
            .sheet(isPresented: $isChoosingLocation) {
                LocationListView()
            }
        }
        .task { await viewModel.refresh() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, isStale else { return }
            Task { await viewModel.refresh() }
        }
    }

    /// Shows the full name of the location (a title would cut off the house
    /// number) and opens the list to switch to another one.
    private var locationButton: some View {
        Button { isChoosingLocation = true } label: {
            Label {
                viewModel.shownLocation.map { Text($0.displayName) } ?? Text("Here")
            } icon: {
                Image(systemName: "mappin.and.ellipse")
            }
            .font(.footnote.weight(.semibold))
        }
        .listRowBackground(Color.clear)
        .accessibilityHint(Text("Choose Location"))
    }

    /// Data older than 5 minutes is refreshed when the app comes to the front.
    private var isStale: Bool {
        guard let lastUpdated = viewModel.lastUpdated else { return true }
        return Date().timeIntervalSince(lastUpdated) > 5 * 60
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.bins.isEmpty {
            Section {
                Text("No containers found nearby.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        if !viewModel.plasticBins.isEmpty {
            Section {
                ForEach(viewModel.plasticBins) { bin in
                    Button { reportingBin = bin } label: {
                        BinRow(bin: bin, showsReportHint: true)
                    }
                }
            } header: {
                Text("Plastic – tap to report")
            }
        }

        if !viewModel.otherBins.isEmpty {
            Section {
                ForEach(viewModel.otherBins) { bin in
                    BinRow(bin: bin, showsReportHint: false)
                }
            } header: {
                Text("Other containers")
            }
        }

        if case .failed(let message) = viewModel.state {
            Section { ErrorRow(message: message) }
        }
    }
}

// MARK: - Location list

/// Watched locations from the iPhone plus the current position; tap to switch.
struct LocationListView: View {
    @EnvironmentObject private var viewModel: WatchViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(viewModel.watched.all) { location in
                row(Text(location.displayName), isShown: viewModel.shownLocation == location) {
                    viewModel.show(location)
                }
            }
            row(Text("Here"), isShown: viewModel.shownLocation == nil) {
                viewModel.showCurrentPosition()
            }
            if viewModel.watched.all.isEmpty {
                Text("Add locations in the iPhone app.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ title: Text, isShown: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack {
                title
                Spacer()
                if isShown { Image(systemName: "checkmark") }
            }
        }
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}

// MARK: - Row

struct BinRow: View {
    let bin: BinSummary
    let showsReportHint: Bool

    private var color: Color { Color(hex: WasteType.hexColor(forTrashTypeId: bin.trashTypeId)) }

    var body: some View {
        HStack(spacing: 8) {
            FillGauge(level: bin.displayedFill?.level, tint: color)

            VStack(alignment: .leading, spacing: 1) {
                Text(bin.shortName)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                subtitle
                if let nextPick = bin.nextPick {
                    Label(WatchFormat.day(nextPick), systemImage: "truck.box")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .labelStyle(.titleAndIcon)
                }
            }

            Spacer(minLength: 0)

            if showsReportHint {
                Image(systemName: "hand.tap")
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var subtitle: some View {
        if let fill = bin.displayedFill {
            HStack(spacing: 3) {
                if fill.source == .community {
                    Image(systemName: "person.2.fill")
                        .accessibilityLabel(Text("Reported by users"))
                }
                if let date = fill.date {
                    Text(WatchFormat.relative(date))
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        } else {
            Text(bin.isPlastic ? "No reports yet" : "No sensor")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

/// Circular fill gauge with the percentage in the middle; red above 75 %.
struct FillGauge: View {
    let level: Int?
    let tint: Color

    var body: some View {
        Gauge(value: Double(level ?? 0), in: 0...100) {
            EmptyView()
        } currentValueLabel: {
            Text(level.map { "\($0)" } ?? "–")
                .font(.system(.caption, design: .rounded).weight(.semibold))
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint((level ?? 0) > 75 ? .red : tint)
        .opacity(level == nil ? 0.4 : 1)
        .frame(width: 40, height: 40)
        .accessibilityLabel(Text(level.map { "\($0) %" } ?? String(localized: "Unknown")))
    }
}

struct ErrorRow: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(.orange)
    }
}

// MARK: - Formatting

enum WatchFormat {
    private static let locale = Locale(identifier: "cs_CZ")

    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    /// "dnes", "zítra" or e.g. "po 24. 11.".
    static func day(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Prague") ?? .current
        if calendar.isDateInToday(date) { return String(localized: "today") }
        if calendar.isDateInTomorrow(date) { return String(localized: "tomorrow") }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE d. M."
        return formatter.string(from: date)
    }
}
