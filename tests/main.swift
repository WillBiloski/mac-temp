import Foundation

var failures = 0
func check(_ passed: Bool, _ what: String) {
    print(passed ? "ok    \(what)" : "FAIL  \(what)")
    if !passed { failures += 1 }
}

let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
defer { try? FileManager.default.removeItem(at: folder) }
var files = 0
func newFile() -> URL { files += 1; return folder.appending(path: "\(files)/history.csv") }
func text(_ file: URL) -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

let start = Date(timeIntervalSince1970: 1_800_000_000) // On the hour, so it's also the start of a slot.
func sample(_ seconds: TimeInterval, _ chip: Double = 50, _ pressure: Pressure = .normal, battery: Double? = 30) -> Sample {
    Sample(time: start + seconds, chip: chip, battery: battery, pressure: pressure)
}
func history(_ samples: [Sample]) -> History {
    let history = History(file: newFile())
    samples.forEach(history.add)
    return history
}

// Saving
do {
    let samples = [sample(0, 50.5), sample(10, 99.9, .critical), sample(20, 60, .warm, battery: nil)]
    let first = history(samples)
    check(first.samples == samples, "keeps readings in order")
    check(History(file: first.file, now: start + 30).samples == samples, "reads its own file back, even without a battery")
    check(text(first.file).hasPrefix("time,chip_celsius,battery_celsius,heat_pressure\n2027-01-15T08:00:00Z,50.5,30.0,0\n"),
          "the file is a plain CSV")

    try! (text(first.file) + "2027-01-15T08:00:30Z,5").write(to: first.file, atomically: true, encoding: .utf8)
    let second = History(file: first.file, now: start + 60)
    check(second.samples == samples, "ignores a line cut short by a crash")
    second.add(sample(60))
    check(History(file: first.file, now: start + 60).samples == samples + [sample(60)], "and carries on cleanly after it")

    try! FileManager.default.removeItem(at: first.file)
    second.add(sample(70))
    check(History(file: first.file, now: start + 70).samples.count == 5, "writes everything again if the file was deleted")
}

// Forgetting
do {
    let day: TimeInterval = 24 * 3600
    let old = history([sample(0), sample(5 * day), sample(8 * day + 10)])
    check(old.samples == [sample(5 * day), sample(8 * day + 10)], "forgets readings older than a week")
    check(History(file: old.file, now: start + 8 * day + 10).samples.count == 2, "in the file too")
    let rewound = history([sample(0), sample(1000), sample(2000), sample(500)])
    check(rewound.samples == [sample(0), sample(500)], "stays in order when the clock is set back")
}

// Chart
do {
    let spike = history([sample(0, 50), sample(10, 90, .slowed), sample(20, 55), sample(30, 60)])
    let points = spike.points(in: .hour, until: start + 30)
    check(points.map(\.hottest.chip) == [90, 60], "a point is the hottest reading in its slot")
    check(points.map(\.pressure) == [.slowed, .normal], "and remembers overheating")
    check(points.map(\.run) == [0, 0], "an unbroken line without gaps")

    let slept = history([sample(0), sample(10), sample(40), sample(1000), sample(1010)])
    check(slept.points(in: .hour, until: start + 1010).map(\.run) == [0, 0, 1], "the line breaks where the Mac slept")
    check(history([]).points(in: .day, until: start).isEmpty, "an empty history has no points")

    let steady = history(stride(from: 0, through: 7200, by: 10).map { sample($0) })
    check(steady.points(in: .hour, until: start + 7200).count == 121, "an hour shows only the last hour")
    check(Set(steady.points(in: .day, until: start + 7200).map(\.run)) == [0], "zooming out doesn't add gaps")
}

// Overheating
do {
    let hot = history([sample(0, 99, .slowed), sample(10, 99, .critical), sample(20, 90, .warm), sample(30)])
    check(hot.overheated(in: .hour, until: start + 30) == 20, "adds up time spent overheating")
    let slept = history([sample(0, 99, .slowed), sample(3000)])
    check(slept.overheated(in: .hour, until: start + 3000) == 20, "but doesn't count sleep")
}

// Busiest apps
do {
    let output = """
     30.0 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
     25.5 /Applications/Google Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Google Chrome Helper
     40.0 /usr/libexec/diagnosticd
      0.2 /sbin/launchd
      5.0 (exiting)
    """
    check(BusyApp.top(2, from: output) == [BusyApp(name: "Google Chrome", percent: 55.5), BusyApp(name: "diagnosticd", percent: 40)],
          "counts helpers as part of their app")
    check(BusyApp.top(9, from: output).count == 3, "leaves out idle processes")
    check(BusyApp.top(3).count <= 3, "asks ps without crashing")
}

// A full week must load quickly.
do {
    let week = newFile()
    let full = History(file: week)
    full.add(sample(0))
    let lines = (1..<60480).map { "\((start + Double($0) * 10).formatted(.iso8601)),55.5,30.1,0\n" }.joined()
    try! (text(week) + lines).write(to: week, atomically: true, encoding: .utf8)
    let began = Date.now
    let loaded = History(file: week, now: start + 604_790)
    let load = Date.now.timeIntervalSince(began)
    let points = loaded.points(in: .week, until: start + 604_790).count
    let total = Date.now.timeIntervalSince(began)
    check(loaded.samples.count == 60480 && points == 168, "loads a full week")
    print(String(format: "      in %.2f s, plus %.3f s to chart it (unoptimized build)", load, total - load))
}

print(failures == 0 ? "\nAll good." : "\n\(failures) failed.")
exit(failures == 0 ? 0 : 1)
