// HYDRA-UMC-IOS-CONTROL - what happens when an answer is late or fails: a STOP during a renewal, a refused diagonal, newer data from the
// server, a safe mode order without answer, a renewal with no network, a work being loaded and the texts of safe mode.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import XCTest
@testable import HydraCore

/// Holds an answer of the pretend server back until the test lets it go (or two seconds pass).
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpenNow = false
    private var someoneWaits = false

    var isOpen: Bool { lock.lock(); defer { lock.unlock() }; return isOpenNow }
    var arrived: Bool { lock.lock(); defer { lock.unlock() }; return someoneWaits }

    func open() { lock.lock(); isOpenNow = true; lock.unlock() }
    private func arrive() { lock.lock(); someoneWaits = true; lock.unlock() }

    func pass() async {
        arrive()
        for _ in 0..<400 where !isOpen {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}

@Sendable private func orderName(_ request: HttpRequest) -> String {
    guard request.url.hasSuffix("/command"), let body = request.body else { return "" }
    return HydraClient.object(body)?["command"] as? String ?? ""
}

@MainActor
final class SafetyRaceTests: XCTestCase {
    private func signedIn(_ answer: @escaping @Sendable (HttpRequest) async throws -> HttpResponse) async -> Rig {
        let rig = Rig(answer)
        await rig.signIn()
        rig.controller.control.retryPauseNanoseconds = 1_000_000
        rig.controller.control.debounceSeconds = 0.02
        return rig
    }

    private func sent(_ rig: Rig) -> [String] { rig.transport.requests.map { orderName($0) }.filter { !$0.isEmpty } }

    func testAPlayThatWaitsForANewSessionIsNotRepeatedAfterAStop() async {
        let server = CellServer()
        let gate = Gate()
        let rig = await signedIn { request in
            if request.url.hasSuffix("/api/refresh") {
                await gate.pass()
                return reply(200, #"{"success":true,"token":"t2","refreshToken":"r2"}"#)
            }
            if orderName(request) == "play" && !gate.isOpen { return reply(401) }
            return try await server.answer(request)
        }
        let play = rig.controller.control.play()
        await until { gate.arrived }
        XCTAssertTrue(gate.arrived)
        await rig.controller.control.stopRobot()?.value
        gate.open()
        await play?.value
        XCTAssertEqual(sent(rig), ["play", "stop"])
    }

    func testARefusedDiagonalLeavesThePositionAsItWas() async {
        for model in ["", Parol6.modelName] {
            let server = CellServer()
            if !model.isEmpty { server.model = model }
            server.commandStatus = 409
            server.commandBody = #"{"error":"no","code":"other-account"}"#
            let rig = await ControlRig(server)
            let dy = model.isEmpty ? 1 : 0
            let tasks = rig.control.jogXYZ(.robot, dx: 1, dy: dy, dz: 1 - dy, step: 10)
            XCTAssertEqual(tasks.count, 2, model)
            for task in tasks { await task.value }
            XCTAssertEqual(rig.robot.x, 200, model)
            XCTAssertEqual(rig.robot.y, 0, model)
            XCTAssertEqual(rig.robot.z, 0, model)
            let joints = rig.controller.cell.robot(1)?.raw["joints"] as? [String: Any]
            XCTAssertEqual((joints?["j2"] as? NSNumber)?.doubleValue, -25, model)
        }
    }

    func testAFailedOrderDoesNotUndoWhatTheServerSaidMeanwhile() async {
        let server = CellServer()
        server.commandStatus = 409
        server.commandBody = #"{"error":"no","code":"other-account"}"#
        let gate = Gate()
        let rig = await signedIn { request in
            if orderName(request) == "jog" { await gate.pass() }
            return try await server.answer(request)
        }
        let tasks = rig.controller.control.jog(.robot, axis: "x", amount: 5)
        await until { gate.arrived }
        rig.sockets.last.say(#"{"type":"delta","schema":2,"controllerId":"c1","robotId":1,"patch":{"enabled":false}}"#)
        XCTAssertEqual(rig.controller.robots.first?.enabled, false)
        gate.open()
        for task in tasks { await task.value }
        XCTAssertEqual(rig.controller.robots.first?.enabled, false)
        XCTAssertEqual(rig.controller.robots.first?.x, 200)
    }

    func testASafeModeOrderWithoutAnAnswerIsRepeatedAndSaidNotConfirmed() async {
        let server = CellServer()
        server.silent = ["disable"]
        let rig = await ControlRig(server)
        await rig.control.disable()?.value
        XCTAssertGreaterThan(rig.names.count, 1)
        XCTAssertEqual(Set(rig.names), ["disable"])
        XCTAssertEqual(rig.error, "errDisableNotConfirmed")
    }

    func testARenewalWithoutNetworkKeepsTheSessionAndTheStop() async {
        let expired = Gate()
        let rig = await signedIn { request in
            if expired.isOpen {
                if request.url.hasSuffix("/api/refresh") { throw TransportError.unreachable }
                if request.url.hasSuffix("/api/settings") || request.url.hasSuffix("/api/stop-all") { return reply(401) }
            }
            return try await healthy(request)
        }
        expired.open()
        await rig.controller.refresh()
        XCTAssertEqual(rig.controller.screen, .main)
        XCTAssertFalse(rig.secrets.stored("hydra_token").isEmpty)
        await rig.controller.stopAll()
        XCTAssertEqual(rig.controller.screen, .main)
        XCTAssertTrue(rig.controller.showsStop)
        XCTAssertTrue(rig.controller.stopUnconfirmed)
    }

    func testPlayWaitsForTheWorkBeingLoadedAndTheNameForTheAnswer() async {
        let server = CellServer()
        let gate = Gate()
        let rig = await signedIn { request in
            if orderName(request) == "trajectory" { await gate.pass() }
            return try await server.answer(request)
        }
        let control = rig.controller.control
        let load = Task { @MainActor in await control.loadWork(1, file: "a.json") }
        await until { gate.arrived }
        XCTAssertTrue(gate.arrived)
        XCTAssertNil(control.play())
        XCTAssertEqual(control.selectedWork(1), "")
        gate.open()
        await load.value
        XCTAssertEqual(control.selectedWork(1), "a.json")
        XCTAssertEqual(sent(rig), ["trajectory"])
    }

    /// With the server read only, or listen only on, STOP and putting the robot in safe mode go through: no text may say that leaving safe mode does.
    func testTheTextsSayThatPuttingInSafeModeGoesThrough() async throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/HydraCore/Resources/i18n")
        let wrong = ["en": "safe-mode disable", "es": "desactivación del modo seguro", "de": "Abschalten des sicheren Modus",
                     "fr": "désactivation du mode sûr", "it": "disattivazione della modalità sicura", "ja": "セーフモードの解除",
                     "pt": "desativação do modo seguro", "zh": "安全模式的解除"]
        for (language, phrase) in wrong {
            let data = try Data(contentsOf: folder.appendingPathComponent("\(language).json"))
            let texts = try XCTUnwrap(HydraClient.object(data))
            for key in ["errServerReadOnly", "settingsListenOnlyServerSubtitle"] {
                let text = try XCTUnwrap(texts[key] as? String, "\(language) \(key)")
                XCTAssertTrue(text.contains("STOP"), "\(language) \(key)")
                XCTAssertFalse(text.contains(phrase), "\(language) \(key)")
                // the Chinese sentence of the second text left out one character
                if language == "zh" { XCTAssertFalse(text.contains("安全模式解除"), "\(language) \(key)") }
            }
        }
    }
}
