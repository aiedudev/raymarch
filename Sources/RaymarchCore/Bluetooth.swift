import Foundation
import CoreFoundation

public enum Bluetooth {
    public struct Device: Sendable {
        public let address: String
        public let name: String
        public let connected: Bool
        public let symbol: String

        public init(address: String, name: String, connected: Bool, major: Int, minor: Int) {
            self.address = address
            self.name = name
            self.connected = connected
            self.symbol = Bluetooth.symbol(major: major, minor: minor)
        }
    }

    public static let defaultSymbol = "antenna.radiowaves.left.and.right"

    /// Class of Device values from the Bluetooth Assigned Numbers.
    private static func symbol(major: Int, minor: Int) -> String {
        switch major {
        case 0x01: return minor == 0x03 ? "laptopcomputer" : "desktopcomputer"
        case 0x02: return "iphone"
        case 0x04:
            switch minor {
            case 0x01, 0x02, 0x06: return "headphones"
            case 0x04: return "mic"
            case 0x0C, 0x0D: return "camera"
            default: return "speaker.wave.2"
            }
        case 0x05:
            switch minor & 0x30 {
            case 0x10, 0x30: return "keyboard"
            case 0x20: return "computermouse"
            default: return [0x01, 0x02].contains(minor & 0x0F) ? "gamecontroller" : defaultSymbol
            }
        case 0x06:
            if minor & 0x20 != 0 { return "printer" }
            if minor & 0x08 != 0 { return "camera" }
            if minor & 0x04 != 0 { return "display" }
            return defaultSymbol
        case 0x07 where minor == 0x01: return "applewatch"
        default: return defaultSymbol
        }
    }

    public static func sorted(_ devices: [Device]) -> [Device] {
        devices.sorted { a, b in
            if a.connected != b.connected { return a.connected }
            let order = a.name.localizedStandardCompare(b.name)
            if order != .orderedSame { return order == .orderedAscending }
            return a.address < b.address
        }
    }

    public static func addressKey(_ address: String) -> String? {
        let key = address.filter { $0 != ":" && $0 != "-" }.uppercased()
        guard key.utf8.count == 12, UInt64(key, radix: 16) != nil else { return nil }
        return key
    }

    /// Battery readings from `system_profiler -json SPBluetoothDataType`, keyed by device address.
    public static func batteryLabels(from data: Data) -> [String: String] {
        guard let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = report["SPBluetoothDataType"] as? [[String: Any]] else { return [:] }
        var labels: [String: String] = [:]
        for controller in controllers {
            guard let devices = controller["device_connected"] as? [[String: Any]] else { continue }
            for device in devices {
                // Each entry is keyed by its display name. Names need not be unique.
                for case let info as [String: Any] in device.values {
                    guard let address = info["device_address"] as? String,
                          let key = addressKey(address), let label = batteryLabel(info) else { continue }
                    labels[key] = label
                }
            }
        }
        return labels
    }

    private static func batteryLabel(_ info: [String: Any]) -> String? {
        var parts: [String] = []
        if let main = percent(info["device_batteryLevelMain"]) { parts.append("\(main)%") }
        for part in [("Left", "L"), ("Right", "R"), ("Case", "Case")] {
            if let level = percent(info["device_batteryLevel\(part.0)"]) {
                parts.append("\(part.1) \(level)%")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func percent(_ value: Any?) -> Int? {
        let number: Int?
        switch value {
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            number = Int(trimmed.hasSuffix("%") ? String(trimmed.dropLast()) : trimmed)
        case let value as NSNumber where CFGetTypeID(value) != CFBooleanGetTypeID():
            number = Int(value.stringValue)
        default:
            number = nil
        }
        guard let number, (0...100).contains(number) else { return nil }
        return number
    }
}
