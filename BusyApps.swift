import Foundation

struct BusyApp: Equatable {
    var name: String
    /// As in Activity Monitor, 100 is one CPU core kept fully busy.
    var percent: Double

    /// The apps using the most CPU right now, which is usually what's heating the Mac. Takes a moment.
    static func top(_ count: Int) -> [BusyApp] {
        let ps = Process(), pipe = Pipe()
        ps.executableURL = URL(filePath: "/bin/ps")
        ps.arguments = ["-Aeo", "pcpu=,comm="]
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return [] }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        return top(count, from: String(decoding: output, as: UTF8.self))
    }

    static func top(_ count: Int, from output: String) -> [BusyApp] {
        var totals: [String: Double] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 1)
            guard fields.count == 2, let percent = Double(fields[0]) else { continue }
            totals[name(String(fields[1])), default: 0] += percent
        }
        return totals.map { BusyApp(name: $0.key, percent: $0.value) }
            .filter { $0.percent >= 1 }
            .sorted { ($0.percent, $1.name) > ($1.percent, $0.name) }
            .prefix(count).map { $0 }
    }

    /// Browsers and the like run as dozens of helper processes inside one app, so count them as that app.
    private static func name(_ path: String) -> String {
        let parts = path.split(separator: "/")
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        return String(parts.last ?? "Unknown")
    }
}
