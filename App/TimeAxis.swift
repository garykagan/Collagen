import SwiftUI
import Charts

/// Times on the graph and in the card. With the cook's start time they are
/// clock times (6:30 PM). Without it, for cooks saved before it was kept, they
/// are hours and minutes since the probe left its charger (2:30). Ticks fall on
/// round times either way.
///
/// When the graph crosses midnight, times also say their day: "11:30 PM
/// yesterday" in the card, and the weekday under the first tick of each new
/// day on the axis.
struct TimeAxis: Equatable {
    /// The clock time of sample time 0.
    let start: Date?
    /// What the graph shows, in hours since sample time 0.
    let range: ClosedRange<Double>
    var calendar = Calendar.current

    private func date(_ hours: Double) -> Date? { start?.addingTimeInterval(hours * 3600) }

    /// Whether the graph shows more than one calendar day.
    var crossesDays: Bool {
        guard let first = date(range.lowerBound), let last = date(range.upperBound) else { return false }
        return !calendar.isDate(first, inSameDayAs: last)
    }

    /// For the card: "6:12 PM", or "6:12 PM yesterday" on a cook that crosses midnight.
    func label(_ hours: Double, now: Date = .now) -> String {
        guard let d = date(hours) else { return Self.elapsed(hours) }
        return crossesDays ? Units.clock(d, now: now, calendar: calendar) : time(d)
    }

    private func time(_ d: Date) -> String {
        d.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: calendar.timeZone))
    }

    private static func elapsed(_ hours: Double) -> String {
        let minutes = Int((hours * 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// One tick's label: the time, and the weekday under the first tick of a new day.
    func tickLabel(at index: Int, of ticks: [Double]) -> (time: String, day: String?) {
        guard let d = date(ticks[index]) else { return (Self.elapsed(ticks[index]), nil) }
        let previous = index > 0 ? date(ticks[index - 1]) : date(range.lowerBound)
        let newDay = crossesDays && previous.map { !calendar.isDate($0, inSameDayAs: d) } ?? false
        return (time(d), newDay ? d.formatted(Date.FormatStyle(timeZone: calendar.timeZone).weekday(.abbreviated)) : nil)
    }

    func marks() -> some AxisContent {
        let ticks = ticks()
        return AxisMarks(values: ticks) { value in
            AxisGridLine()
            AxisValueLabel {
                let label = tickLabel(at: value.index, of: ticks)
                VStack(alignment: .leading, spacing: 0) {
                    Text(label.time)
                    if let day = label.day { Text(day).fontWeight(.semibold) }
                }
            }
        }
    }

    /// At most about 4 ticks, so clock times have room.
    func ticks() -> [Double] {
        let (lower, upper) = (range.lowerBound, range.upperBound)
        let steps: [Double] = [1, 2, 5, 10, 15, 30, 60, 120, 180, 240, 360, 720]
        let step = (steps.first { (upper - lower) * 60 / $0 <= 4 } ?? 1440) * 60
        // Where time 0 falls past midnight, so clock ticks land on the hour.
        let offset = start.map { $0.timeIntervalSince(calendar.startOfDay(for: $0)) } ?? 0
        let first = ((lower * 3600 + offset) / step).rounded(.up) * step - offset
        return stride(from: first, through: upper * 3600, by: step).map { $0 / 3600 }
    }
}
