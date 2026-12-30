import Foundation
import IOKit
import IOKit.ps
import notify

/// Reads temperatures from the SMC, the controller that manages the Mac's power and heat. Needs no admin rights.
final class Sensors {
    /// The layout the AppleSMC driver expects: 80 bytes, in this order. (It's undocumented but has long been stable.)
    private struct Message {
        var key: UInt32 = 0
        var version: (UInt8, UInt8, UInt8, UInt8, UInt16) = (0, 0, 0, 0, 0)
        var limits: (UInt16, UInt16, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0)
        var size: UInt32 = 0
        var type: UInt32 = 0
        var attributes: UInt8 = 0
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var command: UInt8 = 0
        var index: UInt32 = 0
        var value: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0, 0, 0, 0)
    }
    private enum Command { static let read: UInt8 = 5, keyAtIndex: UInt8 = 8, info: UInt8 = 9 }

    private var connection: io_connect_t = 0
    private var chipKeys: [UInt32] = []
    private var batteryKeys: [UInt32] = []
    private var pressureToken: Int32 = 0

    init() {
        notify_register_check("com.apple.system.thermalpressurelevel", &pressureToken)

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return }

        // Sensor names differ between chips, so look for them by prefix: Tp, Te and Tf are CPU cores, Tg the
        // graphics cores, TB the battery.
        for key in allKeys() {
            switch Self.name(key).prefix(2) {
            case "Tp", "Te", "Tf", "Tg": if isTemperature(key) { chipKeys.append(key) }
            case "TB": if isTemperature(key) { batteryKeys.append(key) }
            default: break
            }
        }
    }

    /// The hottest spot on the chip, in °C.
    func chip() -> Double? { hottest(chipKeys) }

    /// The hottest part of the battery, in °C. Nil on a Mac without one.
    func battery() -> Double? { hottest(batteryKeys) }

    /// How hard macOS says it is working against heat. This, not the temperature, is what tells you a Mac is
    /// overheating: chips are built to run hot. ProcessInfo.thermalState is the better known way to ask, but it
    /// reports "fair" both when a Mac is just warm and when it's already being slowed down.
    func pressure() -> Pressure {
        var level: UInt64 = 0
        guard notify_get_state(pressureToken, &level) == NOTIFY_STATUS_OK else { return .normal }
        return Pressure(rawValue: Int(min(level, 3))) ?? .normal
    }

    /// Whether the battery is charging, which warms it. Being plugged in with a full battery doesn't count.
    func isCharging() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        return sources.contains {
            let source = IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
            return source?[kIOPSIsChargingKey] as? Bool ?? false
        }
    }

    // MARK: SMC

    private func hottest(_ keys: [UInt32]) -> Double? {
        // A sensor that is switched off reads zero or nonsense.
        keys.compactMap(temperature).filter { $0 > 1 && $0 < 150 }.max()
    }

    private func temperature(_ key: UInt32) -> Double? {
        var message = Message()
        message.key = key
        message.size = 4
        message.command = Command.read
        return send(message).map { Double(Float(bitPattern: $0.value.0)) }
    }

    private func isTemperature(_ key: UInt32) -> Bool {
        var message = Message()
        message.key = key
        message.command = Command.info
        guard let info = send(message) else { return false }
        return info.size == 4 && Self.name(info.type) == "flt "
    }

    private func allKeys() -> [UInt32] {
        var message = Message()
        message.key = Self.code("#KEY")
        message.size = 4
        message.command = Command.read
        guard let count = send(message)?.value.0.byteSwapped else { return [] }
        return (0..<count).compactMap { index in
            var message = Message()
            message.command = Command.keyAtIndex
            message.index = index
            return send(message)?.key
        }
    }

    private func send(_ message: Message) -> Message? {
        var input = message, output = Message()
        var size = MemoryLayout<Message>.stride
        let status = IOConnectCallStructMethod(connection, 2, &input, size, &output, &size)
        return status == kIOReturnSuccess && output.result == 0 ? output : nil
    }

    /// Keys and types are four letters packed into a number.
    private static func code(_ name: String) -> UInt32 { name.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static func name(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }
}
