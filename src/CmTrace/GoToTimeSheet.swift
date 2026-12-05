//
//  GoToTimeSheet.swift
//  CmTrace
//

import SwiftUI

/// Asks for a point in time and reports it back
struct GoToTimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var seconds: Int

    let go: (Date) -> Void

    init(initial: Date, go: @escaping (Date) -> Void) {
        _date = State(initialValue: initial)
        _seconds = State(initialValue: Calendar.current.component(.second, from: initial))
        self.go = go
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Go to Time").font(.headline)
            DatePicker("Date and time", selection: $date, displayedComponents: [.date, .hourAndMinute])
            Stepper("Seconds: \(seconds)", value: $seconds, in: 0...59)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Go") {
                    go(Self.date(date, withSecond: seconds))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 320)
    }

    /// `date` with its seconds replaced
    static func date(_ date: Date, withSecond second: Int, calendar: Calendar = .current) -> Date {
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        components.second = second
        return calendar.date(from: components) ?? date
    }
}
