import Foundation

/// One setting's value, as the defaults hold it.
public nonisolated enum SettingValue: Codable, Hashable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case strings([String])
    case map([String: String])

    /// A value from the defaults, if it is one of the kinds settings come in.
    public init?(_ object: Any?) {
        switch object {
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): self = .bool(number.boolValue)
        case let number as NSNumber where CFNumberIsFloatType(number): self = .double(number.doubleValue)
        case let number as NSNumber: self = .int(number.intValue)
        case let text as String: self = .string(text)
        case let list as [String]: self = .strings(list)
        case let map as [String: String]: self = .map(map)
        default: return nil
        }
    }

    public var object: Any {
        switch self {
        case .bool(let value): value
        case .int(let value): value
        case .double(let value): value
        case .string(let value): value
        case .strings(let value): value
        case .map(let value): value
        }
    }
}

/// What one device wrote of its settings for the others to read: the value of each and when it last changed.
nonisolated struct SettingsFile: Codable, Sendable {
    var format = 1
    var device: String
    var values: [String: SettingValue]
    var stamps: [String: Date]
}

/// What this device remembers of its settings at its last sync, to tell what it changed since.
public nonisolated struct SettingsLedger: Codable, Sendable {
    public var values: [String: SettingValue] = [:]
    public var stamps: [String: Date] = [:]

    public init() {}
}

/// Keeps the settings a listener chose the same on every device: the newest change of each wins. Only
/// a setting that was set counts, so an iPad that was never touched takes the phone's choices, and the
/// choices of a device are not undone by another's defaults.
public nonisolated enum SettingsSync {
    /// What to apply here, and the ledger to keep. Pure.
    static func merge(current: [String: SettingValue], ledger: SettingsLedger, remotes: [SettingsFile],
                      now: Date) -> (apply: [String: SettingValue], ledger: SettingsLedger) {
        var ledger = ledger
        for (key, value) in current where ledger.values[key] != value {
            ledger.values[key] = value
            ledger.stamps[key] = now
        }
        var apply: [String: SettingValue] = [:]
        for remote in remotes.sorted(by: { $0.device < $1.device }) {
            for (key, value) in remote.values {
                let theirs = remote.stamps[key] ?? .distantPast
                guard theirs > (ledger.stamps[key] ?? .distantPast) else { continue }
                ledger.values[key] = value
                ledger.stamps[key] = theirs
                apply[key] = value
            }
        }
        return (apply.filter { current[$0.key] != $0.value }, ledger)
    }

    /// Merge `current` with the other devices' files in `folder`, write this device's, and return what
    /// to apply and the ledger to keep. Blocking, for a background thread.
    public static func sync(current: [String: SettingValue], ledger: SettingsLedger, folder: URL, device: String,
                            now: Date = Date()) -> (apply: [String: SettingValue], ledger: SettingsLedger) {
        let place = folder.appending(path: "settings")
        let remotes = SyncFolder.read(SettingsFile.self, in: place, except: device).filter { $0.format == 1 }
        let result = merge(current: current, ledger: ledger, remotes: remotes, now: now)
        SyncFolder.write(SettingsFile(device: device, values: result.ledger.values, stamps: result.ledger.stamps), as: device, in: place)
        return result
    }
}
