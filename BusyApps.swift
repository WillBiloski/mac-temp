import AppKit

struct BusyApp: Equatable {
    var name: String
    /// As in Activity Monitor, 100 is one CPU core kept fully busy.
    var percent: Double
    var processes: [pid_t]

    /// The apps using the most CPU right now, which is usually what's heating the Mac. Takes a moment.
    static func top(_ count: Int) -> [BusyApp] {
        let ps = Process(), pipe = Pipe()
        ps.executableURL = URL(filePath: "/bin/ps")
        ps.arguments = ["-Aeo", "pid=,pcpu=,comm="]
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return [] }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        return top(count, from: String(decoding: output, as: UTF8.self))
    }

    static func top(_ count: Int, from output: String) -> [BusyApp] {
        var apps: [String: BusyApp] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 2)
            guard fields.count == 3, let process = pid_t(fields[0]), let percent = Double(fields[1]) else { continue }
            let name = name(String(fields[2]))
            apps[name, default: BusyApp(name: name, percent: 0, processes: [])].percent += percent
            apps[name]?.processes.append(process)
        }
        return apps.values
            .filter { $0.percent >= 1 }
            .sorted { ($0.percent, $1.name) > ($1.percent, $0.name) }
            .prefix(count).map { $0 }
    }

    /// Browsers and the like run as dozens of helper processes inside one app, so count them as that app. The apps
    /// that Xcode keeps in an Applications folder of its own, such as the simulator, are separate ones.
    private static func name(_ path: String) -> String {
        let parts = path.split(separator: "/")
        let apps = parts.indices.filter { parts[$0].hasSuffix(".app") }
        if let app = apps.last(where: { $0 == apps[0] || parts[$0 - 1] == "Applications" }) {
            return String(parts[app].dropLast(4))
        }
        return String(parts.last ?? "Unknown")
    }

    /// The app to ask if you want to quit it. Nil for anything that isn't a normal app with a Dock icon, such as
    /// macOS's own background tasks, and for Finder, which is meant to always run.
    func running() -> NSRunningApplication? {
        processes.lazy.compactMap { NSRunningApplication(processIdentifier: $0) }.first {
            $0.activationPolicy == .regular && $0.bundleIdentifier != "com.apple.finder"
                && $0.bundleURL?.deletingPathExtension().lastPathComponent == name
        }
    }
}
