//
//  LogDetailView.swift
//  CmTrace
//

import SwiftUI

/// Inspector content: all details of the selected log entry
struct LogDetailView: View {
    let item: LogItem?
    /// Shows only the entries around the given one
    var focusAround: (LogItem) -> Void = { _ in }

    private static let timestampFormat = Date.VerbatimFormatStyle(
        format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))",
        locale: .current,
        timeZone: .current,
        calendar: .current)

    var body: some View {
        if let item {
            VStack(alignment: .leading, spacing: 12) {
                SeverityBadge(level: item.logLevel)

                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                    row("Timestamp") {
                        if let timestamp = item.timestamp {
                            Text(timestamp, format: Self.timestampFormat).monospacedDigit()
                        } else {
                            Text("—")
                        }
                    }
                    row("Component") { Text(item.component ?? "—") }
                    row("Thread") {
                        if let threadId = item.threadId {
                            Text(threadId, format: .number.grouping(.never))
                        } else {
                            Text("—")
                        }
                    }
                    row("Context") { Text(item.context ?? "—") }
                    row("File") { Text(item.source.lastPathComponent) }
                }
                .textSelection(.enabled)

                if item.timestamp != nil {
                    Button("Show ±5 Minutes", systemImage: "clock.arrow.2.circlepath") { focusAround(item) }
                }

                if !item.errorCodes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Error codes").font(.headline)
                        ErrorCodeChips(codes: item.errorCodes)
                    }
                }

                Text("Message").font(.headline)
                ScrollView {
                    Text(item.message)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ContentUnavailableView("No Entry Selected", systemImage: "text.alignleft",
                                   description: Text("Select a row to see its details."))
        }
    }

    private func row<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            content()
        }
    }
}

/// A colored label for the severity of an entry
struct SeverityBadge: View {
    let level: LogLevel

    var body: some View {
        Text(title)
            .font(.callout.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(color, in: Capsule())
            .accessibilityLabel("Severity: \(title)")
    }

    private var title: LocalizedStringResource {
        switch level {
        case .information: "Information"
        case .warning: "Warning"
        case .error: "Error"
        case .unknown: "Unknown"
        }
    }

    private var color: Color {
        switch level {
        case .information: .blue
        case .warning: .yellow
        case .error: .red
        case .unknown: .gray
        }
    }
}

/// Buttons for the error codes of an entry; each opens a popover with the details
private struct ErrorCodeChips: View {
    let codes: [String]
    @State private var presented: String?

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(codes, id: \.self) { code in
                Button(code) { presented = code }
                    .accessibilityLabel("Error code \(code)")
                    .accessibilityHint("Shows the meaning of the error code")
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.body.monospaced())
                    .popover(isPresented: Binding(get: { presented == code },
                                                  set: { if !$0 && presented == code { presented = nil } })) {
                        ErrorCodePopover(code: code)
                    }
            }
        }
    }
}

/// Description and decomposition of one error code
struct ErrorCodePopover: View {
    let code: String

    var body: some View {
        let info = ErrorCodeCatalog.shared.info(for: code)
        VStack(alignment: .leading, spacing: 8) {
            Text(code).font(.headline.monospaced())
            if let name = info?.name { Text(name).font(.subheadline.monospaced()) }
            if let description = info?.description {
                Text(description)
            } else {
                Text("No description available").foregroundStyle(.secondary)
            }
            if let info {
                Divider()
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
                    GridRow {
                        Text("Severity").foregroundStyle(.secondary)
                        Text(info.isFailure ? "Failure" : "Success")
                    }
                    GridRow {
                        Text("Facility").foregroundStyle(.secondary)
                        Text(info.facilityName.map { "\($0) (\(info.facility))" } ?? "\(info.facility)")
                    }
                    GridRow {
                        Text("Code").foregroundStyle(.secondary)
                        Text(String(format: "0x%04X (%d)", info.code, info.code))
                    }
                    if let win32 = info.win32Code {
                        GridRow {
                            Text("Win32 error").foregroundStyle(.secondary)
                            Text([String(win32), info.win32Name].compactMap { $0 }.joined(separator: " – "))
                        }
                    }
                }
                .font(.callout)
            }
        }
        .textSelection(.enabled)
        .padding()
        .frame(maxWidth: 320, alignment: .leading)
    }
}

/// Lays out its subviews in rows, wrapping at the available width
private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: ProposedViewSize(width: bounds.width, height: nil), subviews: subviews)
        for (subview, origin) in zip(subviews, result.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x - spacing)
        }
        return (CGSize(width: usedWidth, height: y + rowHeight), origins)
    }
}

#Preview {
    LogDetailView(item: LogItem(id: 0, timestamp: .now, message: "Failed with 0x80070005\nsecond line",
                                component: "AppEnforce", threadId: 42, logLevel: .error,
                                source: URL(fileURLWithPath: "/tmp/a.log")))
        .frame(width: 320, height: 400)
}
