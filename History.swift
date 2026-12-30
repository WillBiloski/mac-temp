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
    var isCharging = false
    /// The app using the most CPU. Only looked up while the Mac is hot, to be able to say later what caused it.
    var busiest: String?

    static func isHot(chip: Double, _ pressure: Pressure) -> Bool { pressure >= .warm || chip >= 90 }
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
    var isCharging: Bool
    /// How many of its readings each app was the busiest in.
    var apps: [String: Int] = [:]
    /// Goes up by one after every gap, such as while the Mac slept. The line is broken there.
    var run: Int

    /// The app that was the busiest for most of the slot, if the Mac was hot.
    var busiest: String? { apps.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
}

/// The last week of readings, in memory and in a CSV file.
final class History {
    static let interval: TimeInterval = 10
    private static let header = "time,chip_celsius,battery_celsius,heat_pressure,charging,busiest_app\n"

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

    // MARK: Now

    /// The chip's average over the last half minute. A single reading can be 50°F off from the one before.
    var steadyChip: Double? {
        guard let last = samples.last else { return nil }
        // A little over 30 seconds, so that it's always the same number of readings.
        let recent = samples.reversed().prefix { $0.time > last.time - 35 }
        return recent.map(\.chip).reduce(0, +) / Double(recent.count)
    }

    /// Whether the Mac started overheating with the last reading. Going in and out of it within 10 minutes counts
    /// as the same episode.
    var justOverheated: Bool {
        guard let last = samples.last, last.pressure.isOverheating else { return false }
        return !samples.dropLast().reversed().prefix { $0.time > last.time - 600 }.contains { $0.pressure.isOverheating }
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
                points[points.count - 1].isCharging = last.isCharging || sample.isCharging
            } else {
                let gap = previous.map { sample.time.timeIntervalSince($0) > max(60, span.slot) } ?? false
                points.append(Point(slot: slot, hottest: sample, pressure: sample.pressure, isCharging: sample.isCharging,
                                    run: (points.last?.run ?? 0) + (gap ? 1 : 0)))
            }
            if let app = sample.busiest { points[points.count - 1].apps[app, default: 0] += 1 }
            previous = sample.time
        }
        return points
    }

    /// How long something was the case, such as overheating.
    func time(in span: Span, until now: Date, where matches: (Sample) -> Bool) -> TimeInterval {
        let samples = samples(in: span, until: now)
        let ends = samples.dropFirst().map(\.time) + [now]
        return zip(samples, ends).reduce(0) { total, pair in
            // A reading stands for the time until the next one, unless the Mac slept in between.
            matches(pair.0)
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
        return "\(sample.time.formatted(.iso8601)),\(String(format: "%.1f", sample.chip)),\(battery),"
            + "\(sample.pressure.rawValue),\(sample.isCharging ? 1 : 0),\(quoted(sample.busiest ?? ""))\n"
    }

    /// An app can have a comma or a quote in its name.
    private static func quoted(_ name: String) -> String {
        let name = name.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard name.contains(where: { ",\"".contains($0) }) else { return name }
        return "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func unquoted(_ field: Substring) -> String {
        guard field.count >= 2, field.hasPrefix("\""), field.hasSuffix("\"") else { return String(field) }
        return field.dropFirst().dropLast().replacingOccurrences(of: "\"\"", with: "\"")
    }

    /// Nil for the header, and for a line cut short by a crash.
    private static func parse(_ line: Substring) -> Sample? {
        // The app's name comes last, so any commas in it stay together. The first version only had four columns.
        let fields = line.split(separator: ",", maxSplits: 5, omittingEmptySubsequences: false)
        guard fields.count >= 4, let time = try? Date(String(fields[0]), strategy: .iso8601), let chip = Double(fields[1]),
              let pressure = Int(fields[3]).flatMap(Pressure.init) else { return nil }
        let app = fields.count > 5 ? unquoted(fields[5]) : ""
        return Sample(time: time, chip: chip, battery: Double(fields[2]), pressure: pressure,
                      isCharging: fields.count > 4 && fields[4] == "1", busiest: app.isEmpty ? nil : app)
    }
}
