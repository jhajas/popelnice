import SwiftUI

/// Second (and last) tap: five large buttons, one per fill level. Tapping one
/// submits the report, plays a haptic and closes the sheet.
struct QuickReportView: View {
    let bin: BinSummary
    @EnvironmentObject private var viewModel: WatchViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var submittingLevel: Int?
    @State private var errorMessage: String?

    private var color: Color { Color(hex: WasteType.hexColor(forTrashTypeId: bin.trashTypeId)) }

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text(bin.shortName)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("How full is it?")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                ForEach(BinSummary.quickReportLevels, id: \.self) { level in
                    Button {
                        submit(level)
                    } label: {
                        HStack {
                            Text(label(for: level))
                            Spacer()
                            if submittingLevel == level {
                                ProgressView().frame(width: 20, height: 20)
                            } else {
                                Text("\(level) %").monospacedDigit()
                            }
                        }
                        .font(.body.weight(.semibold))
                    }
                    .tint(level > 75 ? .red : color)
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(level > 75 || bin.trashTypeId == WasteType.multikomoditniSberId ? .black : .white)
                    .disabled(submittingLevel != nil)
                }

                if let errorMessage {
                    ErrorRow(message: errorMessage)
                        .padding(.top, 4)
                }
            }
        }
    }

    private func label(for level: Int) -> LocalizedStringKey {
        switch level {
        case 0: return "Empty"
        case 100: return "Full"
        case 75...: return "Almost full"
        case 50...: return "Half"
        default: return "A little"
        }
    }

    private func submit(_ level: Int) {
        submittingLevel = level
        errorMessage = nil
        Task {
            let error = await viewModel.report(fillLevel: level, for: bin)
            submittingLevel = nil
            if let error {
                errorMessage = error
            } else {
                dismiss()
            }
        }
    }
}
