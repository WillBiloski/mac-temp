import Charts
import SwiftUI

/// What the panel shows. The app delegate keeps it up to date.
final class Model: ObservableObject {
    @Published var latest: Sample?
    @Published var busyApps: [BusyApp] = []
    @Published var span = Span.hour
    @Published var fahrenheit = false
    @Published var opensAtLogin = false
    let history: History

    var onToggleLogin: () -> Void = {}
    var onShowFile: () -> Void = {}
    var onQuit: () -> Void = {}

    init(history: History) { self.history = history }

    func convert(_ celsius: Double) -> Double { fahrenheit ? celsius * 1.8 + 32 : celsius }
    func degrees(_ celsius: Double) -> String { "\(Int(convert(celsius).rounded()))°" }
}

struct Panel: View {
    @ObservedObject var model: Model
    @State private var hovered: Date?
    @Environment(\.colorScheme) private var scheme

    private var chipColor: Color { scheme == .dark ? Color(hex: 0x338CED) : Color(hex: 0x257DE0) }
    private var batteryColor: Color { scheme == .dark ? Color(hex: 0xE76624) : Color(hex: 0xF47230) }
    private let overheatColor = Color(hex: 0xDC3C3D)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let latest = model.latest {
                let points = model.history.points(in: model.span, until: latest.time)
                header(latest)
                status(latest.pressure)
                Picker("Time range", selection: $model.span) {
                    ForEach(Span.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                chart(points, until: latest.time)
                summary(points, until: latest.time)
                if !model.busyApps.isEmpty {
                    Divider()
                    busiest
                }
            } else {
                HStack(alignment: .top) {
                    Text("Couldn't read this Mac's temperature sensors. Mac Temp needs a Mac with Apple silicon.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    settings
                }
            }
        }
        .padding(16)
        .frame(width: 360)
        .onChange(of: model.span) { hovered = nil }
    }

    // MARK: Now

    /// The two numbers double as the chart's legend.
    private func header(_ latest: Sample) -> some View {
        HStack(alignment: .top, spacing: 28) {
            reading("Chip", latest.chip, chipColor)
                .help("The hottest spot on the chip. Apps that show an average read lower.")
            if let battery = latest.battery { reading("Battery", battery, batteryColor) }
            Spacer()
            settings
        }
    }

    private func reading(_ name: String, _ celsius: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Capsule().fill(color).frame(width: 14, height: 3)
                Text(name).foregroundStyle(.secondary)
            }
            Text(model.degrees(celsius) + (model.fahrenheit ? "F" : "C")).font(.system(size: 30, weight: .semibold))
        }
        .accessibilityElement(children: .combine)
    }

    private func status(_ pressure: Pressure) -> some View {
        let (icon, color, title, detail): (String, Color, String, String) = switch pressure {
        case .normal: ("checkmark.circle.fill", Color(hex: 0x0AAC23), "Not overheating", "macOS isn't slowing your Mac.")
        case .warm: ("thermometer.medium", Color(hex: 0xFBB315), "Getting warm", "macOS has started managing heat.")
        case .slowed: ("exclamationmark.triangle.fill", overheatColor, "Overheating", "macOS is slowing your Mac.")
        case .critical: ("flame.fill", overheatColor, "Overheating badly", "Close heavy apps and let it cool.")
        }
        return HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(color).accessibilityHidden(true)
            Text(title).fontWeight(.semibold)
            Text(detail).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    // MARK: Chart

    private func chart(_ points: [Point], until now: Date) -> some View {
        // A fixed scale, so that a high line always means hot. It only stretches for readings that wouldn't fit.
        let low = min(20, (points.compactMap(\.hottest.battery).min() ?? 20) - 3)
        let high = max(105, (points.map(\.hottest.chip).max() ?? 0) + 5)
        let selected = hovered.flatMap { time in
            points.min { abs($0.hottest.time.timeIntervalSince(time)) < abs($1.hottest.time.timeIntervalSince(time)) }
        }
        let lonely = Dictionary(grouping: points, by: \.run).values.filter { $0.count == 1 }.map { $0[0] }

        return Chart {
            ForEach(points.filter(\.pressure.isOverheating), id: \.slot) { point in
                RectangleMark(xStart: .value("Start", max(point.slot, now - model.span.length)),
                              xEnd: .value("End", min(point.slot + model.span.slot, now)))
                    .foregroundStyle(overheatColor.opacity(0.22))
                    .accessibilityHidden(true)
            }
            ForEach(points, id: \.slot) { point in
                line("Chip", point, point.hottest.chip, chipColor)
                if let battery = point.hottest.battery { line("Battery", point, battery, batteryColor) }
            }
            // A line needs two points. Until there are, show a dot.
            ForEach(lonely, id: \.slot) { dots($0) }
            if let selected {
                RuleMark(x: .value("Time", selected.hottest.time))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.secondary)
                    // Beside the line, on the roomier side, so it never covers the point it describes.
                    .annotation(position: selected.hottest.time < now - model.span.length / 2 ? .trailing : .leading,
                                alignment: .top, spacing: 8) { tooltip(selected) }
                dots(selected)
            }
        }
        .chartXScale(domain: (now - model.span.length)...now)
        .chartYScale(domain: model.convert(low)...model.convert(high))
        .chartXAxis {
            let ticks = ticks(until: now)
            AxisMarks(values: ticks) { _ in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)) }
            // The name of a day goes in the middle of it, between two midnights.
            AxisMarks(preset: .aligned, values: model.span == .week ? ticks.map { $0 + 12 * 3600 }.filter { $0 < now } : ticks) { value in
                AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
                    if let time = value.as(Date.self) { Text(time, format: tickFormat) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: .stride(by: model.fahrenheit ? 50 : 20)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel { if let degrees = value.as(Double.self) { Text("\(Int(degrees))°") } }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                    if case .active(let location) = phase, let plot = proxy.plotFrame {
                        hovered = proxy.value(atX: location.x - geometry[plot].minX)
                    } else {
                        hovered = nil
                    }
                }
            }
        }
        .overlay {
            if let first = model.history.samples.first, now.timeIntervalSince(first.time) < 120 {
                Text("The line grows while Mac Temp is running.").foregroundStyle(.secondary)
            }
        }
        .frame(height: 180)
        .accessibilityLabel("Chip and battery temperature, last \(model.span.rawValue.lowercased())")
    }

    private func line(_ name: String, _ point: Point, _ celsius: Double, _ color: Color) -> some ChartContent {
        LineMark(x: .value("Time", point.hottest.time), y: .value("Temperature", model.convert(celsius)),
                 series: .value("Part", "\(name) \(point.run)"))
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .accessibilityLabel("\(name), \(point.hottest.time.formatted(date: .abbreviated, time: .shortened))")
            .accessibilityValue(model.degrees(celsius))
    }

    @ChartContentBuilder private func dots(_ point: Point) -> some ChartContent {
        PointMark(x: .value("Time", point.hottest.time), y: .value("Temperature", model.convert(point.hottest.chip)))
            .foregroundStyle(chipColor).symbolSize(50)
        if let battery = point.hottest.battery {
            PointMark(x: .value("Time", point.hottest.time), y: .value("Temperature", model.convert(battery)))
                .foregroundStyle(batteryColor).symbolSize(50)
        }
    }

    private func tooltip(_ point: Point) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(clock(point.hottest.time)).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Capsule().fill(chipColor).frame(width: 10, height: 2)
                Text(model.degrees(point.hottest.chip)).fontWeight(.semibold)
                if let battery = point.hottest.battery {
                    Capsule().fill(batteryColor).frame(width: 10, height: 2).padding(.leading, 4)
                    Text(model.degrees(battery)).fontWeight(.semibold)
                }
            }
            if point.pressure.isOverheating { Text("Overheating") }
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
    }

    /// Round times: every quarter of an hour, every 6 hours, or every midnight.
    private func ticks(until now: Date) -> [Date] {
        let calendar = Calendar.current, start = now - model.span.length
        let hour = calendar.dateInterval(of: .hour, for: start)?.start ?? start
        let midnight = calendar.startOfDay(for: start)
        return (0...8).compactMap { step in
            switch model.span {
            case .hour: calendar.date(byAdding: .minute, value: step * 15, to: hour)
            case .day: calendar.date(byAdding: .hour, value: step * 6, to: midnight)
            case .week: calendar.date(byAdding: .day, value: step, to: midnight)
            }
        }.filter { $0 >= start && $0 <= now }
    }

    private var tickFormat: Date.FormatStyle {
        switch model.span {
        case .hour: .dateTime.hour().minute()
        case .day: .dateTime.hour()
        case .week: .dateTime.weekday(.abbreviated)
        }
    }

    private func clock(_ time: Date) -> String {
        model.span == .week
            ? time.formatted(.dateTime.month(.abbreviated).day().hour().minute())
            : time.formatted(date: .omitted, time: .shortened)
    }

    // MARK: Below the chart

    private func summary(_ points: [Point], until now: Date) -> some View {
        let overheated = model.history.overheated(in: model.span, until: now)
        return VStack(alignment: .leading, spacing: 4) {
            if let hottest = points.max(by: { $0.hottest.chip < $1.hottest.chip })?.hottest {
                row("Hottest", "\(model.degrees(hottest.chip)) \(model.span == .week ? "on" : "at") \(clock(hottest.time))")
            }
            HStack(spacing: 6) {
                if overheated > 0 {
                    RoundedRectangle(cornerRadius: 2).fill(overheatColor.opacity(0.45)).frame(width: 12, height: 12)
                }
                row("Overheated", overheated == 0 ? "None recorded" : "For \(duration(overheated))")
            }
        }
    }

    private func duration(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "less than a minute"
            : Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2))
    }

    private var busiest: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Using the most CPU now").fontWeight(.semibold)
            ForEach(model.busyApps, id: \.name) { row($0.name, "\(Int($0.percent.rounded()))%") }
        }
        .help("Same scale as Activity Monitor: 100% is one CPU core kept fully busy.")
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Text(value).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var settings: some View {
        Menu {
            Picker("Temperature Unit", selection: $model.fahrenheit) {
                Text("Fahrenheit (°F)").tag(true)
                Text("Celsius (°C)").tag(false)
            }
            .pickerStyle(.inline)
            Toggle("Open at Login", isOn: Binding(get: { model.opensAtLogin }, set: { _ in model.onToggleLogin() }))
            Button("Show History File", action: model.onShowFile)
            Divider()
            Button("Quit Mac Temp", action: model.onQuit).keyboardShortcut("q")
        } label: {
            Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}
