import AIDReportKit
import Foundation

/// What the looping app tells Nightscout about itself and its devices: the report header for a
/// follower such as LoopFollow, which cannot ask the app. Each part is `nil` when the site does
/// not carry it; nothing is guessed.
public struct NightscoutDeviceInfo: Hashable, Sendable {
    /// The looping app and its version, from the newest device status Loop or Trio wrote.
    public var appName: String?
    public var appVersion: String?
    /// The pump, e.g. "Omnipod DASH". Loop uploads it; Trio does not.
    public var pump: String?
    /// The CGM, from the newest glucose entry, when its uploader names one.
    public var cgm: String?
    /// The loop mode in the app's own terms: Loop's closed loop and dosing strategy (from the
    /// profile), or Trio's dosing mode (from the device status).
    public var settings: [ReportMetadata.Item]

    public init(appName: String? = nil, appVersion: String? = nil, pump: String? = nil, cgm: String? = nil,
                settings: [ReportMetadata.Item] = [])
    {
        self.appName = appName
        self.appVersion = appVersion
        self.pump = pump
        self.cgm = cgm
        self.settings = settings
    }

    /// The report header: the looping app when it is known, otherwise `follower` (the app making
    /// the report, which the header then names instead).
    public func metadata(follower: String, followerVersion: String?) -> ReportMetadata {
        ReportMetadata(
            appName: appName ?? follower,
            appVersion: appName == nil ? followerVersion : appVersion,
            cgm: cgm,
            pump: pump,
            settings: settings
        )
    }
}

extension NightscoutTherapyDataSource {
    /// The looping app, its pump and CGM and its loop mode, as the site has them now: the newest
    /// device status, the newest glucose entry and the current profile, three small requests.
    public func deviceInfo(now: Date = Date()) async throws -> NightscoutDeviceInfo {
        let status = try await get("api/v1/devicestatus.json", query: [("count", "20")])
        let entries = try? await get("api/v1/entries.json", query: [("find[type]", "sgv"), ("count", "1")])
        let profile = try? await currentProfile(now: now)
        return NightscoutParser.deviceInfo(deviceStatus: status, entries: entries, profile: profile)
    }
}

extension NightscoutParser {
    /// Combines the newest device status written by a looping app (`devicestatus.json`, newest
    /// first), the newest entry's `device` and the profile's `loopSettings`.
    static func deviceInfo(deviceStatus: Data, entries: Data?, profile: Data?) -> NightscoutDeviceInfo {
        var info = NightscoutDeviceInfo()
        let records = (try? JSONSerialization.jsonObject(with: deviceStatus) as? [[String: Any]]) ?? []
        // Other uploaders (a CGM bridge, a phone's battery) write device status too.
        let looping = records.first { $0["loop"] is [String: Any] || $0["openaps"] is [String: Any] }

        if let loop = looping?["loop"] as? [String: Any] {
            info.appName = text(loop["name"]) ?? "Loop"
            info.appVersion = text(loop["version"])
            if let pump = looping?["pump"] as? [String: Any] {
                info.pump = pumpName(manufacturer: text(pump["manufacturer"]), model: text(pump["model"]))
            }
            if let settings = (profile.flatMap { firstRecord(of: $0) })?["loopSettings"] as? [String: Any] {
                info.settings = loopSettings(settings)
            }
        } else if let openaps = looping?["openaps"] as? [String: Any] {
            // Trio names itself in `device`; another OpenAPS uploader may write a phone's name there.
            if let device = text(looping?["device"]), !device.contains("://") {
                info.appName = device
            }
            info.appVersion = text(openaps["version"])
            if let mode = text(openaps["dosingMode"]) {
                info.settings = [ReportMetadata.Item(Labels.dosingMode, dosingModeName(mode))]
            }
        }

        let entry = entries.flatMap { firstRecord(of: $0) }
        info.cgm = text(entry?["device"]).flatMap(cgmName)
        return info
    }

    /// Loop's `loopSettings`: closed loop on or off, and the dosing strategy, named as Loop's own
    /// report header names them.
    static func loopSettings(_ settings: [String: Any]) -> [ReportMetadata.Item] {
        var items: [ReportMetadata.Item] = []
        if let enabled = settings["dosingEnabled"] as? Bool {
            items.append(ReportMetadata.Item(Labels.closedLoop, enabled ? Labels.on : Labels.off))
        }
        if let strategy = text(settings["dosingStrategy"]) {
            let name: String
            switch strategy {
            case "automaticBolus":
                name = String(localized: "Automatic Bolus", bundle: .module, comment: "Report header: Loop's dosing strategy that gives automatic boluses")
            case "tempBasalOnly":
                name = String(localized: "Temp Basal Only", bundle: .module, comment: "Report header: Loop's dosing strategy that only sets temp basals")
            default:
                name = strategy
            }
            items.append(ReportMetadata.Item(Labels.dosingStrategy, name))
        }
        return items
    }

    /// Trio's dosing mode, uploaded as its raw value, by Trio's own name for it.
    static func dosingModeName(_ raw: String) -> String {
        switch raw {
        case "closed": return Labels.closedLoop
        case "open": return String(localized: "Open Loop", bundle: .module, comment: "Report header: Trio's dosing mode")
        case "lowGlucoseSuspend": return String(localized: "Low Glucose Suspend", bundle: .module, comment: "Report header: Trio's dosing mode")
        case "basalTesting": return String(localized: "Basal Testing", bundle: .module, comment: "Report header: Trio's dosing mode")
        default: return raw
        }
    }

    /// The pump as people call it: Insulet's pods are "Omnipod" with their model ("Omnipod
    /// DASH"); others are manufacturer and model ("Medtronic 722").
    static func pumpName(manufacturer: String?, model: String?) -> String? {
        if manufacturer?.lowercased() == "insulet" || model?.lowercased().contains("omnipod") == true {
            guard let model, !model.lowercased().contains("omnipod") else { return model ?? "Omnipod" }
            return "Omnipod \(model.lowercased() == "dash" ? "DASH" : model)"
        }
        switch (manufacturer, model) {
        case let (manufacturer?, model?): return model.hasPrefix(manufacturer) ? model : "\(manufacturer) \(model)"
        case let (manufacturer?, nil): return manufacturer
        case let (nil, model?): return model
        case (nil, nil): return nil
        }
    }

    /// The CGM from an entry's `device`, or `nil` when it names an app or a bridge rather than a
    /// sensor. Loop writes "<manufacturer> <model> <sensor name>"; only the first two are kept for
    /// a Dexcom, so no transmitter or sensor serial is printed.
    static func cgmName(_ device: String) -> String? {
        let words = device.split(separator: " ").map(String.init)
        guard let first = words.first, !device.contains("://") else { return nil }
        let apps: Set = ["loop", "trio", "iaps", "androidaps", "aaps", "openaps", "nightscout", "share2", "xdrip", "xdrip4ios", "spike", "juggluco"]
        if words.count == 1, apps.contains(first.lowercased()) { return nil }
        if first == "Dexcom", words.count >= 2 { return words[0 ... 1].joined(separator: " ") }
        // xDrip reports the source after a dash: "xDrip-DexcomG6".
        if first.lowercased().hasPrefix("xdrip-") {
            let source = String(first.dropFirst("xdrip-".count))
            return source.hasPrefix("Dexcom") && source.count > 6 ? "Dexcom \(source.dropFirst(6))" : source
        }
        return device
    }

    private static func firstRecord(of data: Data) -> [String: Any]? {
        let json = try? JSONSerialization.jsonObject(with: data)
        return (json as? [[String: Any]])?.first ?? json as? [String: Any]
    }

    private static func text(_ value: Any?) -> String? {
        guard let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty else { return nil }
        return string
    }

    private enum Labels {
        static var closedLoop: String {
            String(localized: "Closed Loop", bundle: .module, comment: "Report header: the label of Loop's closed loop setting, and Trio's closed loop dosing mode")
        }
        static var dosingStrategy: String { String(localized: "Dosing Strategy", bundle: .module, comment: "Report header label: Loop's dosing strategy") }
        static var dosingMode: String { String(localized: "Dosing Mode", bundle: .module, comment: "Report header label: Trio's dosing mode") }
        static var on: String { String(localized: "On", bundle: .module, comment: "Report header: a setting that is on") }
        static var off: String { String(localized: "Off", bundle: .module, comment: "Report header: a setting that is off") }
    }
}
