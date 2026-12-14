import AIDReportKit
@testable import AIDReportNightscout
import XCTest

/// The report header a follower reads from Nightscout: what Loop and Trio upload, and what is
/// left out when the site does not say.
final class NightscoutDeviceInfoTests: XCTestCase {
    private func json(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value) }

    /// As Loop uploads them (NightscoutService's `deviceStatus` and `StoredSettings`), newest first,
    /// with a battery-only record from another uploader on top.
    private let loopStatus: [[String: Any]] = [
        ["device": "xDrip4iOS", "uploader": ["battery": 80]],
        ["device": "loop://Alex's iPhone",
         "loop": ["name": "Loop", "version": "3.4.4 (57)", "iob": ["iob": 1.2]],
         "pump": ["manufacturer": "Insulet", "model": "Dash", "pumpID": "1F0B3A21", "reservoir": 50],
         "uploader": ["name": "Alex's iPhone", "battery": 64]],
    ]
    private let loopProfile: [[String: Any]] = [
        ["defaultProfile": "Default", "store": ["Default": [:]],
         "loopSettings": ["dosingEnabled": true, "dosingStrategy": "automaticBolus", "maximumBolus": 10]],
    ]

    func testLoopNamesItsAppPumpCGMAndMode() throws {
        let info = NightscoutParser.deviceInfo(deviceStatus: try json(loopStatus),
                                               entries: try json([["device": "Dexcom G7 DXCMAB12", "sgv": 110]]),
                                               profile: try json(loopProfile))
        XCTAssertEqual(info, NightscoutDeviceInfo(
            appName: "Loop", appVersion: "3.4.4 (57)", pump: "Omnipod DASH", cgm: "Dexcom G7",
            settings: [.init("Closed Loop", "On"), .init("Dosing Strategy", "Automatic Bolus")]
        ))
        // Neither the phone's name nor a pump or sensor serial reaches the header.
        let metadata = info.metadata(follower: "LoopFollow", followerVersion: "9.0.3")
        XCTAssertEqual(metadata.softwareItems.map(\.value), ["Loop", "3.4.4 (57)"])
        XCTAssertFalse("\(metadata)".contains("Alex"))
        XCTAssertFalse("\(metadata)".contains("1F0B3A21"))
        XCTAssertFalse("\(metadata)".contains("DXCMAB12"))
    }

    func testLoopOpenLoopWithTempBasalOnly() throws {
        let profile: [[String: Any]] = [["loopSettings": ["dosingEnabled": false, "dosingStrategy": "tempBasalOnly"]]]
        let info = NightscoutParser.deviceInfo(deviceStatus: try json(loopStatus), entries: nil, profile: try json(profile))
        XCTAssertEqual(info.settings, [.init("Closed Loop", "Off"), .init("Dosing Strategy", "Temp Basal Only")])
        XCTAssertNil(info.cgm)
    }

    func testTrioNamesItsAppAndDosingMode() throws {
        let status: [[String: Any]] = [
            ["device": "Trio", "openaps": ["version": "0.6.0", "dosingMode": "lowGlucoseSuspend", "iob": ["iob": 0.4]],
             "pump": ["reservoir": 80, "bolusIncrement": 0.05], "uploader": ["battery": 50]],
        ]
        let info = NightscoutParser.deviceInfo(deviceStatus: try json(status), entries: try json([["device": "Trio"]]), profile: nil)
        XCTAssertEqual(info, NightscoutDeviceInfo(appName: "Trio", appVersion: "0.6.0", settings: [.init("Dosing Mode", "Low Glucose Suspend")]))

        // An older Trio uploads no dosing mode: none is guessed.
        let older: [[String: Any]] = [["device": "Trio", "openaps": ["version": "0.2.5"]]]
        XCTAssertEqual(NightscoutParser.deviceInfo(deviceStatus: try json(older), entries: nil, profile: nil).settings, [])
    }

    func testEveryTrioDosingModeHasItsName() {
        XCTAssertEqual(["closed", "open", "lowGlucoseSuspend", "basalTesting", "future"].map(NightscoutParser.dosingModeName),
                       ["Closed Loop", "Open Loop", "Low Glucose Suspend", "Basal Testing", "future"])
    }

    func testWithoutALoopingAppTheFollowerNamesItself() throws {
        let info = NightscoutParser.deviceInfo(deviceStatus: try json([["uploader": ["battery": 50]]]), entries: nil, profile: nil)
        XCTAssertEqual(info, NightscoutDeviceInfo())
        let metadata = info.metadata(follower: "LoopFollow", followerVersion: "9.0.3")
        XCTAssertEqual(metadata.softwareItems.map(\.value), ["LoopFollow", "9.0.3"])
        XCTAssertTrue(metadata.hardwareItems.isEmpty)
        XCTAssertTrue(metadata.settings.isEmpty)
    }

    func testPumpNames() {
        XCTAssertEqual(NightscoutParser.pumpName(manufacturer: "Insulet", model: "Dash"), "Omnipod DASH")
        XCTAssertEqual(NightscoutParser.pumpName(manufacturer: "Insulet", model: "Eros"), "Omnipod Eros")
        XCTAssertEqual(NightscoutParser.pumpName(manufacturer: "Insulet", model: "Omnipod DASH"), "Omnipod DASH")
        XCTAssertEqual(NightscoutParser.pumpName(manufacturer: "Insulet", model: nil), "Omnipod")
        XCTAssertEqual(NightscoutParser.pumpName(manufacturer: "Medtronic", model: "722"), "Medtronic 722")
        XCTAssertEqual(NightscoutParser.pumpName(manufacturer: "Sooil", model: "Sooil Dana-i"), "Sooil Dana-i")
        XCTAssertNil(NightscoutParser.pumpName(manufacturer: nil, model: nil))
    }

    func testCGMNames() {
        XCTAssertEqual(NightscoutParser.cgmName("Dexcom G7 DXCMAB12"), "Dexcom G7")
        XCTAssertEqual(NightscoutParser.cgmName("Dexcom G6 8G1234"), "Dexcom G6")
        XCTAssertEqual(NightscoutParser.cgmName("xDrip-DexcomG6"), "Dexcom G6")
        XCTAssertEqual(NightscoutParser.cgmName("xDrip-LibreReceiver"), "LibreReceiver")
        XCTAssertEqual(NightscoutParser.cgmName("Abbott FreeStyle Libre 2"), "Abbott FreeStyle Libre 2")
        for app in ["share2", "Trio", "Loop", "xDrip4iOS", "loop://iPhone", "openaps://Pixel 7"] {
            XCTAssertNil(NightscoutParser.cgmName(app), app)
        }
    }

    func testDeviceInfoAsksForTheNewestStatusEntryAndProfile() async throws {
        let paths = PathLog()
        let status = try json(loopStatus)
        let entries = try json([["device": "Dexcom G7 DXCMAB12"]])
        let profile = try json(loopProfile)
        let site = NightscoutTherapyDataSource(
            configuration: NightscoutConfiguration(baseURL: URL(string: "https://ns.example.test")!),
            transport: { request in
                let path = request.url?.path ?? ""
                await paths.append(path)
                let body = path.contains("devicestatus") ? status : path.contains("entries") ? entries : profile
                return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        )
        let info = try await site.deviceInfo()
        XCTAssertEqual(info.pump, "Omnipod DASH")
        XCTAssertEqual(info.settings.count, 2)
        let asked = await paths.paths
        XCTAssertEqual(asked, ["/api/v1/devicestatus.json", "/api/v1/entries.json", "/api/v1/profiles.json"])
    }
}

private actor PathLog {
    var paths: [String] = []
    func append(_ path: String) { paths.append(path) }
}
