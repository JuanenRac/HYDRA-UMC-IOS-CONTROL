// HYDRA-UMC-IOS-CONTROL - what keeps a movement from happening when it must not: STOP ahead of what waits, data that is not live, a lost
// answer, a paused run, combined robots, the lock screen and leaving with a STOP without confirmation.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import XCTest
@testable import HydraCore

@MainActor
final class SafetyFlowTests: XCTestCase {
    func testPlayIsNotSentWhilePausedAndStartingOverIsItsOwnOrder() async {
        let server = CellServer()
        server.playing = true
        server.paused = true
        let rig = await ControlRig(server)
        XCTAssertNil(rig.control.play())
        XCTAssertTrue(rig.commands.isEmpty)
        await rig.control.restartFromFirstPoint()?.value
        XCTAssertEqual(rig.names, ["play"])
    }

    func testASecondTouchOfPauseSendsNothing() async {
        let server = CellServer()
        server.playing = true
        let rig = await ControlRig(server)
        let first = rig.control.togglePause()
        XCTAssertNil(rig.control.togglePause())
        await first?.value
        XCTAssertEqual(rig.names, ["pause"])
    }

    func testCombinedRobotsAreNamed() async {
        let server = CellServer()
        server.combined = "[2]"
        let rig = await ControlRig(server)
        XCTAssertEqual(rig.control.movingRobotNames(1), ["A1", "A2"])
    }

    func testAMissingJointIsNeverTakenAsZero() async {
        let server = CellServer()
        server.joints = #"{"j1":0}"#
        let rig = await ControlRig(server)
        XCTAssertNil(rig.control.jogBase(direction: 1, step: 5))
        XCTAssertEqual(rig.error, "homeResetBlockedNoPose")
        XCTAssertTrue(rig.commands.isEmpty)
    }

    func testFromOutsideTheRangeTheBaseOnlyGoesBack() async {
        let server = CellServer()
        server.model = "UR5 (6-DOF)"
        server.joints = #"{"j1":200,"j2":0,"j3":0,"j4":0,"j5":0,"j6":0}"#
        let rig = await ControlRig(server)
        XCTAssertNil(rig.control.jogBase(direction: 1, step: 5))
        XCTAssertEqual(rig.error, "errJointOutsideRange")
        XCTAssertTrue(rig.commands.isEmpty)
    }

    func testTheBaseRangeOfEachModel() async {
        XCTAssertEqual(JogPlanner.baseRange("UR5e (6-DOF)").high, 360)
        XCTAssertEqual(JogPlanner.baseRange("AR4 (6-DOF)").high, 170)
        XCTAssertEqual(JogPlanner.baseRange("something else").high, 180)
    }

    func testNothingMovesOnDataThatIsNotLive() async {
        let rig = await ControlRig()
        rig.rig.sockets.last.end()
        XCTAssertNil(rig.control.play())
        XCTAssertEqual(rig.error, "errStaleData")
        XCTAssertTrue(rig.control.jog(.robot, axis: "x", amount: 5).isEmpty)
        XCTAssertTrue(rig.commands.isEmpty)
        await rig.control.stopRobot()?.value
        XCTAssertEqual(rig.names, ["stop"])
    }

    func testAStopDropsWhatWasWaitingForTheSameRobot() async {
        let rig = await ControlRig()
        rig.control.debounceSeconds = 0.2
        let waiting = rig.control.setSpeed(30, acceleration: 30)
        let stop = rig.control.stopRobot()
        await stop?.value
        await waiting?.value
        await rig.settle()
        XCTAssertEqual(rig.names, ["stop"])
    }

    func testARobotIsNotShownStoppedUntilTheServerSaysSo() async {
        let server = CellServer()
        server.playing = true
        server.silent = ["stop"]
        let rig = await ControlRig(server)
        await rig.control.stopRobot()?.value
        XCTAssertTrue(rig.robot.isPlaying)
        XCTAssertEqual(rig.control.unconfirmedStops, [1])
        XCTAssertEqual(rig.error, "errStopNotConfirmed")
        XCTAssertNil(rig.control.play())
        server.silent = []
        await rig.control.stopRobot()?.value
        XCTAssertTrue(rig.control.unconfirmedStops.isEmpty)
    }

    func testALostAnswerToAMovementIsSaidAndTheServerIsReadAgain() async {
        let server = CellServer()
        server.silent = ["jog"]
        let rig = await ControlRig(server)
        let before = rig.requests("/api/settings").count
        await rig.control.jog(.robot, axis: "x", amount: 5).first?.value
        XCTAssertEqual(rig.error, "errOutcomeUnknown")
        XCTAssertGreaterThan(rig.requests("/api/settings").count, before)
        XCTAssertEqual(rig.names, ["jog"])
    }

    func testAChosenRobotThatGoesAwayIsNotReplacedByAnother() async {
        let rig = await ControlRig()
        rig.control.select(2)
        rig.rig.sockets.last.say(#"{"type":"settings","payload":{"controllers":[{"id":"c1","robots":[{"id":1,"name":"A1","online":true}]}]}}"#)
        XCTAssertNil(rig.control.selected)
        XCTAssertTrue(rig.control.selectedGone)
    }

    func testOneRobotThatDidNotStopKeepsTheStopUnconfirmed() async {
        let rig = Rig({ request in
            guard URL(string: request.url)?.path == "/api/stop-all" else { return try await healthy(request) }
            return reply(200, #"{"success":false,"stoppedCount":1,"failedCount":1,"persisted":true,"robots":[{"robotId":1,"stopped":true},{"robotId":2,"stopped":false}]}"#)
        })
        await rig.signIn()
        await rig.controller.stopAll()
        XCTAssertTrue(rig.controller.stopUnconfirmed)
        XCTAssertNotNil(rig.controller.stopResult)
    }

    func testLeavingWithAStopWithoutConfirmationAsksTwice() async {
        let rig = Rig({ request in
            guard URL(string: request.url)?.path == "/api/stop-all" else { return try await healthy(request) }
            throw TransportError.unreachable
        })
        await rig.signIn()
        await rig.controller.stopAll()
        rig.controller.logout()
        XCTAssertEqual(rig.controller.screen, .main)
        XCTAssertEqual(rig.controller.message?.key, "errStopPendingLeave")
        rig.controller.logout()
        XCTAssertEqual(rig.controller.screen, .login)
    }

    func testTheLockComesBackAfterTimeAwayAndKeepsTheStop() async {
        let rig = Rig()
        await rig.signIn()
        await rig.controller.setBiometric(true, reason: "test")
        rig.controller.pause()
        rig.clock.time += 10
        await rig.controller.resumeLive()
        XCTAssertEqual(rig.controller.screen, .main)
        rig.controller.pause()
        rig.clock.time += Double(HydraController.relockDefault)
        await rig.controller.resumeLive()
        XCTAssertEqual(rig.controller.screen, .locked)
        XCTAssertTrue(rig.controller.showsStop)
        await rig.controller.stopAll()
        XCTAssertNotNil(rig.controller.stopResult)
    }

    func testABusyServerIsNotReportedAsAWrongPassword() async {
        for (status, key) in [(429, "errLoginWait"), (503, "errServerError"), (401, "errLoginFailed")] {
            let rig = Rig({ request in
                guard URL(string: request.url)?.path == "/api/login" else { return try await healthy(request) }
                return reply(status, "{}", headers: ["retry-after": "30"])
            })
            await rig.signIn()
            XCTAssertEqual(rig.controller.message?.key, key, String(status))
        }
    }

    func testTheContinuousJogIsOnlyOfferedWhenTheServerSaysItHoldsIt() async {
        let server = CellServer()
        server.continuousJog = false
        let rig = await ControlRig(server)
        XCTAssertFalse(rig.control.continuousJogOffered)
    }

    func testTheGlobalStopOfTheServerIsSeen() async {
        let rig = await ControlRig()
        rig.rig.sockets.last.say(#"{"type":"stop-state","schema":2,"state":{"software":"stopped"}}"#)
        XCTAssertTrue(rig.controller.globalStopLatched)
        rig.rig.sockets.last.say(#"{"type":"stop-state","schema":2,"state":{"software":"ready"}}"#)
        XCTAssertFalse(rig.controller.globalStopLatched)
    }

    /// From the real HOME pose of a Parol6 one step of 10 mm swings no joint by more than a few degrees.
    func testAStepFromTheHomePoseIsASmallMovement() async {
        for (dx, dy) in [(1, 0), (0, 1)] {
            let server = CellServer()
            server.model = Parol6.modelName
            let rig = await ControlRig(server)
            for task in rig.control.jogXYZ(.robot, dx: dx, dy: dy, dz: 0, step: 10) { await task.value }
            let sent = (rig.commands.first?["params"] as? [String: Any])?["joints"] as? [String: Double]
            XCTAssertNotNil(sent)
            for (index, start) in [0.0, -25, 20, 0, 0, 0].enumerated() {
                XCTAssertEqual(sent?["j\(index + 1)"] ?? 999, start, accuracy: 10, "j\(index + 1)")
            }
        }
    }

    func testTheSecondAxisOfAStepIsNotSentWhenTheFirstOneFails() async {
        let server = CellServer()
        server.model = Parol6.modelName
        server.commandStatus = 409
        server.commandBody = #"{"error":"no","code":"other-account"}"#
        let rig = await ControlRig(server)
        let tasks = rig.control.jogXYZ(.robot, dx: 1, dy: 0, dz: 1, step: 10)
        XCTAssertEqual(tasks.count, 2)
        for task in tasks { await task.value }
        XCTAssertEqual(rig.names, ["jog"])
    }

    func testEveryPermissionTextExistsInEveryLanguage() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let project = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        let keys = project.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("NS") && $0.contains("UsageDescription:") }.map { String($0.prefix { $0 != ":" }) }
        XCTAssertEqual(keys.count, 6)
        for language in ["en", "es", "de", "fr", "it", "ja", "zh-Hans", "pt-PT"] {
            let text = try String(contentsOf: root.appendingPathComponent("App/Resources/\(language).lproj/InfoPlist.strings"), encoding: .utf8)
            for key in keys { XCTAssertTrue(text.contains("\"\(key)\""), "\(language) lacks \(key)") }
        }
    }
}
