import AppKit
import Combine
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private static let unitKey = "fahrenheit"

    private let sensors = Sensors()
    private let queue = DispatchQueue(label: "readings", qos: .userInitiated)
    private let alerts = Alerts()
    private let model = Model(
        history: History(file: URL.applicationSupportDirectory.appending(path: "MacTemp/history.csv")))
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var unitChange: AnyCancellable?
    private var clicks: Any?
    private var appSwitch: AnyCancellable?
    private var closed = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Start with the unit chosen in System Settings > Language & Region.
        UserDefaults.standard.register(defaults: [Self.unitKey: UnitTemperature(forLocale: .current) == .fahrenheit])
        model.fahrenheit = UserDefaults.standard.bool(forKey: Self.unitKey)
        unitChange = model.$fahrenheit.dropFirst().sink { [weak self] fahrenheit in
            UserDefaults.standard.set(fahrenheit, forKey: Self.unitKey)
            // This arrives just before the model changes.
            DispatchQueue.main.async { self?.updateIcon() }
        }
        model.onToggleLogin = { [weak self] in self?.toggleLogin() }
        model.onShowFile = { [weak self] in
            guard let self else { return }
            popover.performClose(nil)
            NSWorkspace.shared.activateFileViewerSelecting([model.history.file])
        }
        model.onQuitApp = { [weak self] app in
            // Asks nicely, so the app can still offer to save something.
            if !app.terminate() { NSSound.beep() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.takeReading() }
        }
        model.onAllowAlerts = { [weak self] in
            self?.popover.performClose(nil)
            self?.alerts.openSettings()
        }
        model.onQuit = { NSApp.terminate(nil) }
        alerts.onClick = { [weak self] in
            guard let self, !popover.isShown else { return }
            togglePopover()
        }
        alerts.start()

        // New icons go to the far left, which on a full menu bar means hidden. Ask for a spot 340 points from the
        // right edge the first time. After that macOS remembers wherever you ⌘-drag it. (The key is undocumented.)
        let position = "NSStatusItem Preferred Position MacTemp"
        if UserDefaults.standard.object(forKey: position) == nil { UserDefaults.standard.set(340, forKey: position) }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "MacTemp"
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        popover.behavior = .transient
        popover.delegate = self

        updateIcon()
        takeReading()
        let timer = Timer(timeInterval: History.interval, repeats: true) { [weak self] _ in self?.takeReading() }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Works in the background, because finding the busiest apps takes a moment. One at a time, so that readings
    /// stay in order.
    private func takeReading() {
        let showsApps = popover.isShown || model.busyApps.isEmpty
        queue.async { [weak self, sensors] in
            guard let chip = sensors.chip() else { return }
            var sample = Sample(time: .now, chip: chip, battery: sensors.battery(), pressure: sensors.pressure(),
                                isCharging: sensors.isCharging())
            let isHot = Sample.isHot(chip: chip, sample.pressure)
            let apps = isHot || showsApps ? BusyApp.top(3) : nil
            if isHot { sample.busiest = apps?.first?.name }
            DispatchQueue.main.async { self?.record(sample, apps) }
        }
    }

    private func record(_ sample: Sample, _ apps: [BusyApp]?) {
        model.history.add(sample)
        model.latest = sample
        if let apps {
            model.busyApps = apps
            model.running = apps.reduce(into: [:]) { $0[$1.name] = $1.running() }
        }
        updateIcon()
        if model.history.justOverheated { alerts.send(busiest: sample.busiest) }
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let overheating = model.latest?.pressure.isOverheating ?? false
        button.image = NSImage(systemSymbolName: overheating ? "exclamationmark.triangle.fill" : "thermometer.medium",
                               accessibilityDescription: overheating ? "Overheating" : "Temperature")
        button.title = model.history.steadyChip.map(model.degrees) ?? "–"
        button.toolTip = overheating ? "Mac Temp: macOS is slowing your Mac to cool it" : "Mac Temp"
    }

    // MARK: Popover

    @objc private func togglePopover() {
        if popover.isShown { return popover.performClose(nil) }
        // Pressing the icon can close the panel before this runs. Don't open it again right away.
        guard Date.now.timeIntervalSince(closed) > 0.3 else { return }
        guard let button = statusItem.button else { return }
        model.opensAtLogin = SMAppService.mainApp.status == .enabled
        alerts.checkIfBlocked { [weak self] in self?.model.alertsBlocked = $0 }
        // The panel only exists while it's open, so a closed one costs nothing.
        let controller = NSHostingController(rootView: Panel(model: model))
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        closeWhenLeaving()
        takeReading()
    }

    /// macOS closes a transient popover by itself, but only while its app is active, which it doesn't promise a
    /// menu bar app. So also close on any click in another app, and when switching apps with the keyboard.
    private func closeWhenLeaving() {
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.popover.performClose(nil)
        }
        appSwitch = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .filter { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication) != .current }
            .sink { [weak self] _ in self?.popover.performClose(nil) }
    }

    func popoverWillClose(_ notification: Notification) {
        closed = .now
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        appSwitch = nil
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }

    private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
        model.opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
