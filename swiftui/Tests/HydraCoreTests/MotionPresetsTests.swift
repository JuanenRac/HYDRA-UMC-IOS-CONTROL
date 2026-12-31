// HYDRA-UMC-IOS-CONTROL - the motion request of version 2.0: what each command becomes, and that it is only sent with the option on and the capability
// announced. The same cases as the Android app.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import XCTest
@testable import HydraCore

/// Whether the scripted server announces the capability and what its motion route answers.
final class MotionServer: @unchecked Sendable {
    var announces = false
    var motionStatus = 200
    var motionBody = #"{"success":true}"#
}

@MainActor
final class MotionPresetsTests: XCTestCase {
    private let joints: [String: Any] = ["j1": 1.0, "j2": 2.0, "j3": 3.0, "j4": 4.0, "j5": 5.0, "j6": 6.0]

    private func payload(_ command: String, _ params: [String: Any]) -> [String: Any] { ["command": command, "params": params] }

    private func type(_ payload: [String: Any], _ preset: String = "slow") -> String? {
        MotionPresets.request(for: payload, preset: preset)?["motion_type"] as? String
    }

    func testItTranslatesOnlyWhatItCanSayExactly() async {
        let jog = payload("jog", ["axis": "x", "amount": 5.0, "target": "robot"])
        XCTAssertEqual(type(jog), "jog")
        XCTAssertEqual(MotionPresets.request(for: jog, preset: "medium")?["preset"] as? String, "medium")
        XCTAssertEqual(type(payload("jog", ["axis": "x", "amount": 0.0, "joints": joints])), "joint")
        XCTAssertEqual(type(payload("reset", ["target": "robot"])), "home")
        XCTAssertNil(type(payload("jog", ["axis": "x", "amount": 5.0, "joints": joints])))
        XCTAssertNil(type(payload("jog", ["axis": "tx", "amount": 5.0])))
        XCTAssertNil(type(payload("jog", ["axis": "x", "amount": 5.0, "target": "xytable"])))
        XCTAssertNil(type(payload("reset", ["target": "xytable"])))
        XCTAssertNil(type(["command": "stop"]))
        XCTAssertEqual(MotionPresets.clean("warp"), "slow")
    }

    private func client(_ server: MotionServer) -> (HydraClient, FakeTransport) {
        let transport = FakeTransport { request in
            switch URL(string: request.url)?.path {
            case "/api/motion/capability": return server.announces ? reply(200, #"{"motion_v2":true}"#) : reply(404)
            case "/api/robot/1/motion": return reply(server.motionStatus, server.motionBody)
            default: return reply(200, #"{"success":true}"#)
            }
        }
        let made = HydraClient(address: ServerAddress.parse(host: "192.168.1.50", port: "3000")!, transport: transport, tlsSettings: { TlsSettings() },
                               appVersion: "0.0.1", controllerId: "phone", useTls: true)
        return (made, transport)
    }

    func testTheMotionRouteIsUsedOnlyWhenOnAndAnnounced() async throws {
        let server = MotionServer()
        let (made, transport) = client(server)
        var jog = payload("jog", ["axis": "x", "amount": 1.0, "target": "robot"])
        jog["seq"] = 7
        func send() async throws { _ = try await made.robotCommand(1, jog, ifMatch: nil, urgent: false) }

        // off (the default): version 1, whatever the server says
        server.announces = true
        try await made.refreshMotionCapability()
        try await send()
        XCTAssertEqual(transport.paths().last, "/api/robot/1/command")

        // on, but not announced
        made.motionPreset = { "fast" }
        server.announces = false
        let none = try await made.refreshMotionCapability()
        XCTAssertFalse(none)
        try await send()
        XCTAssertEqual(transport.paths().last, "/api/robot/1/command")

        // on and announced
        server.announces = true
        let announced = try await made.refreshMotionCapability()
        XCTAssertTrue(announced)
        try await send()
        let sent = transport.requests.last!
        XCTAssertEqual(URL(string: sent.url)?.path, "/api/robot/1/motion")
        XCTAssertEqual(sent.headers["X-Controller-Id"], "phone")
        let body = sent.body.flatMap { HydraClient.object($0) } ?? [:]
        XCTAssertNil(body["controllerId"])
        XCTAssertEqual(body["preset"] as? String, "fast")
        XCTAssertEqual(body["schema_version"] as? String, "2.0")
        XCTAssertEqual((body["seq"] as? NSNumber)?.intValue, 7)

        // switched off on the server: the refusal is told and the next command is version 1
        server.motionStatus = 404
        server.motionBody = #"{"error":"off","code":"motion-v2-disabled"}"#
        do {
            try await send()
            XCTFail("the refusal has to reach the caller")
        } catch let error as ApiError {
            XCTAssertEqual(error.code, "motion-v2-disabled")
        }
        XCTAssertFalse(made.motionAnnounced)
        try await send()
        XCTAssertEqual(transport.paths().last, "/api/robot/1/command")
    }

    func testTheOptionIsOffByDefaultAndKept() async {
        let prefs = MemoryPrefs()
        let rig = await ControlRig(prefs: prefs)
        XCTAssertFalse(rig.control.motionV2)
        XCTAssertEqual(rig.control.motionPreset, "slow")
        rig.control.setMotionV2(true)
        rig.control.setMotionPreset("medium")
        let again = await ControlRig(prefs: prefs)
        XCTAssertTrue(again.control.motionV2)
        XCTAssertEqual(again.control.motionPreset, "medium")
    }
}
