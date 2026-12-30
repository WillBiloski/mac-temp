import Foundation

/// How hard macOS is working against heat.
enum Pressure: Int, Comparable {
    case normal, warm, slowed, critical
    static func < (a: Pressure, b: Pressure) -> Bool { a.rawValue < b.rawValue }

    /// From here on, macOS slows the Mac down to cool it.
    var isOverheating: Bool { self >= .slowed }
}

/// One reading. Temperatures are always °C here and in the file.
struct Sample: Equatable {
    var time: Date
    var chip: Double
    var battery: Double?
    var pressure: Pressure
}

/// The stretches of time the chart can show.
enum Span: String, CaseIterable {
    case hour = "Hour", day = "Day", week = "Week"

    var length: TimeInterval {
        switch self {
        case .hour: 3600
        case .day: 24 * 3600
        case .week: 7 * 24 * 3600
        }
    }

    /// Each point on the chart covers this much time, which keeps every chart at 120 to 170 points.
    var slot: TimeInterval {
        switch self {
        case .hour: 30
        case .day: 600
        case .week: 3600
        }
    }
}

/// A point on the chart: the hottest reading in its slot, so that zooming out never hides a spike.
struct Point: Equatable {
    var slot: Date
    var hottest: Sample
    var pressure: Pressure
    /// Goes up by one after every gap, such as while the Mac slept. The line is broken there.
    var run: Int
}

/// The last week of readings, in memory and in a CSV file.
final class History {
    static let interval: TimeInterval = 10
    private static let header = "time,chip_celsius,battery_celsius,heat_pressure\n"

    let file: URL
    private(set) var samples: [Sample] = []

    init(file: URL, now: Date = .now) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return }
        samples = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap(Self.parse)
        samples.sort { $0.time < $1.time }
        prune(now)
        save()
    }

    func add(_ sample: Sample) {
        // If the clock was set back, drop what is now in the future, so that time only ever goes forward.
        let rewound = samples.last.map { $0.time > sample.time } ?? false
        if rewound { samples.removeAll { $0.time > sample.time } }
        samples.append(sample)
        // Rewriting the file is only worth it once a day.
        let stale = samples[0].time < sample.time - Span.week.length - 24 * 3600
        if stale { prune(sample.time) }
        if rewound || stale || !append(Self.line(sample)) { save() }
    }

    // MARK: For the chart

    func samples(in span: Span, until now: Date) -> ArraySlice<Sample> {
        let start = now - span.length
        return samples[(samples.firstIndex { $0.time >= start } ?? samples.endIndex)...]
    }

    func points(in span: Span, until now: Date) -> [Point] {
        var points: [Point] = []
        var previous: Date?
        for sample in samples(in: span, until: now) {
            let slot = Date(timeIntervalSince1970: (sample.time.timeIntervalSince1970 / span.slot).rounded(.down) * span.slot)
            if let last = points.last, last.slot == slot {
                if sample.chip > last.hottest.chip { points[points.count - 1].hottest = sample }
                points[points.count - 1].pressure = max(last.pressure, sample.pressure)
            } else {
                let gap = previous.map { sample.time.timeIntervalSince($0) > max(60, span.slot) } ?? false
                points.append(Point(slot: slot, hottest: sample, pressure: sample.pressure,
                                    run: (points.last?.run ?? 0) + (gap ? 1 : 0)))
            }
            previous = sample.time
        }
        return points
    }

    /// How long macOS was slowing the Mac down to cool it.
    func overheated(in span: Span, until now: Date) -> TimeInterval {
        let samples = samples(in: span, until: now)
        let ends = samples.dropFirst().map(\.time) + [now]
        return zip(samples, ends).reduce(0) { total, pair in
            // A reading stands for the time until the next one, unless the Mac slept in between.
            pair.0.pressure.isOverheating
                ? total + min(pair.1.timeIntervalSince(pair.0.time), Self.interval * 2) : total
        }
    }

    // MARK: File

    private func prune(_ now: Date) {
        samples.removeAll { $0.time < now - Span.week.length || $0.time > now }
    }

    private func append(_ line: String) -> Bool {
        guard let handle = try? FileHandle(forWritingTo: file) else { return false }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
            return true
        } catch { return false }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((Self.header + samples.map(Self.line).joined()).utf8).write(to: file, options: .atomic)
        } catch { NSLog("Mac Temp: couldn't save the history: %@", error.localizedDescription) }
    }

    private static func line(_ sample: Sample) -> String {
        let battery = sample.battery.map { String(format: "%.1f", $0) } ?? ""
        return "\(sample.time.formatted(.iso8601)),\(String(format: "%.1f", sample.chip)),\(battery),\(sample.pressure.rawValue)\n"
    }

    /// Nil for the header, and for a line cut short by a crash.
    private static func parse(_ line: Substring) -> Sample? {
        let fields = line.split(separator: ",", omittingEmptySubsequences: false)
        guard fields.count == 4, let time = try? Date(String(fields[0]), strategy: .iso8601), let chip = Double(fields[1]),
              let pressure = Int(fields[3]).flatMap(Pressure.init) else { return nil }
        return Sample(time: time, chip: chip, battery: Double(fields[2]), pressure: pressure)
    }
}
