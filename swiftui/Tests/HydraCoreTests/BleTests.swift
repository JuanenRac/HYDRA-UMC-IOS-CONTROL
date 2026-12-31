// HYDRA-UMC-IOS-CONTROL - Bluetooth LE: the frames, the client and its reconnection, against a simulated link. Nothing here ran on a real device.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import XCTest
@testable import HydraCore

final class BleFramingTests: XCTestCase {
    func testAMessageIsCutAndPutBackTogether() {
        let message = Array((0..<100).map { UInt8($0) })
        let frames = BleFraming.encode(message, mtu: 23)
        XCTAssertEqual(BleFraming.chunkSize(mtu: 23), 19)
        XCTAssertEqual(frames.count, 6)
        XCTAssertEqual(frames.first?.first, 0x01)
        XCTAssertEqual(frames.last?.first, 0x52)
        var reassembler = BleReassembler()
        var result = BleReassembly.pending
        for frame in frames { result = reassembler.push(frame) }
        XCTAssertEqual(result, .message(message))
    }

    func testASingleFrameIsFirstAndLast() {
        XCTAssertEqual(BleFraming.encode([7, 8], mtu: 247), [[0x03, 7, 8]])
        XCTAssertEqual(BleFraming.encode([], mtu: 23), [])
        XCTAssertEqual(BleFraming.encode(Array(repeating: 1, count: BleContract.maxMessageBytes + 1), mtu: 247), [])
        XCTAssertEqual(BleFraming.chunkSize(mtu: 1), 1)
    }

    func testTheSequenceWrapsAfterSixteenFrames() {
        let message = Array(repeating: UInt8(9), count: 40)
        let frames = BleFraming.encode(message, mtu: 5)   // one byte of message per frame
        XCTAssertEqual(frames.count, 40)
        XCTAssertEqual(frames[16].first.map { $0 >> 4 }, 0)
        var reassembler = BleReassembler()
        var last = BleReassembly.pending
        for frame in frames { last = reassembler.push(frame) }
        XCTAssertEqual(last, .message(message))
    }

    func testAFrameOutOfOrderOrWithoutAStartIsMalformed() {
        var reassembler = BleReassembler()
        XCTAssertEqual(reassembler.push([]), .malformed)
        XCTAssertEqual(reassembler.push([0x12, 1]), .malformed)          // not the first and nothing before it
        XCTAssertEqual(reassembler.push([0x01, 1]), .pending)
        XCTAssertEqual(reassembler.push([0x22, 2]), .malformed)          // sequence 2 where 1 was due
        XCTAssertEqual(reassembler.push([0x12, 2]), .malformed)          // and what was before is forgotten
        XCTAssertEqual(reassembler.push([0x03, 5]), .message([5]))       // a new first frame starts over
    }

    func testAMessageThatGrowsTooLargeIsRefused() {
        var reassembler = BleReassembler()
        XCTAssertEqual(reassembler.push([0x01] + Array(repeating: 0, count: BleContract.maxMessageBytes - 1)), .pending)
        XCTAssertEqual(reassembler.push([0x10, 0, 0]), .malformed)
    }

    func testTheReconnectionWaitsLongerEachTimeUpToACap() {
        let policy = BleReconnectPolicy()
        XCTAssertEqual((1...6).map { policy.delay(forAttempt: $0) }, [1, 2, 4, 8, 16, 16])
        XCTAssertTrue(policy.shouldRetry(attemptsDone: 4))
        XCTAssertFalse(policy.shouldRetry(attemptsDone: 5))
    }

    func testAnAcknowledgementNeedsAnOkAndKeepsWhatItSays() {
        XCTAssertEqual(BleCommands.parseAck(Array(#"{"id":"a","ok":true,"status":200,"code":"done"}"#.utf8)), BleAck(id: "a", ok: true, status: 200, code: "done", error: nil))
        XCTAssertEqual(BleCommands.parseAck(Array(#"{"ok":false,"error":""}"#.utf8))?.error, nil)
        XCTAssertEqual(BleCommands.parseAck(Array(#"{"ok":false,"error":"busy","status":409}"#.utf8))?.error, "busy")
        XCTAssertNil(BleCommands.parseAck(Array(#"{"id":"a"}"#.utf8)))
        XCTAssertNil(BleCommands.parseAck(Array("no".utf8)))
    }

    func testACommandCarriesItsTokenAndController() throws {
        let bytes = BleCommands.encode(id: "i-1", BleCommandRequest(robotId: 2, command: "stop", controllerId: "ios-0123456789ab", token: "tok"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any])
        XCTAssertEqual(json["id"] as? String, "i-1")
        XCTAssertEqual(json["robotId"] as? Int, 2)
        XCTAssertEqual(json["controllerId"] as? String, "ios-0123456789ab")
        let without = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(BleCommands.encode(id: "i-2", BleCommandRequest(robotId: 1, command: "stop", token: "t")))) as? [String: Any])
        XCTAssertNil(without["controllerId"])
    }

    func testEveryFailureHasItsText() {
        let kinds: [BleErrorKind] = [.bluetoothUnavailable, .bluetoothOff, .permissionDenied, .invalidAddress, .scanFailed, .connectFailed, .serviceDiscoveryFailed, .notAHydraDevice,
                                     .characteristicMissing, .notificationsFailed, .writeFailed, .notConnected, .messageTooLarge, .malformedFrame, .reconnectGaveUp]
        XCTAssertEqual(Set(kinds.map(\.textKey)).count, kinds.count)
        for language in Translator.languages {
            let table = Translator.load(language)
            for kind in kinds { XCTAssertFalse((table[kind.textKey] ?? "").isEmpty, "\(language) \(kind.textKey)") }
        }
    }
}

/// A device that is played by the test: what the client asks of it is recorded, and its answers come when the test says.
@MainActor
final class FakeGatt: BleGattConnector {
    final class Link: BleGattLink {
        var contract = BleContractLookup.found
        var hasAck = true
        var accepts = true
        var written: [[UInt8]] = []
        var closed = false
        var asked: [String] = []

        func requestMtu(_ mtu: Int) -> Bool { asked.append("mtu \(mtu)"); return accepts }
        func discoverServices() -> Bool { asked.append("discover"); return accepts }
        func findContract() -> BleContractLookup { contract }
        func enableStateNotifications() -> Bool { asked.append("state"); return accepts }
        func hasAckCharacteristic() -> Bool { hasAck }
        func enableAckNotifications() -> Bool { asked.append("ack"); return accepts }
        func writeCommand(_ frame: [UInt8]) -> Bool { written.append(frame); return accepts }
        func close() { closed = true }
    }

    var links: [Link] = []
    var events: BleGattEvents?
    var failToOpen: BleError?
    var template = Link()

    func open(deviceId: String, events: BleGattEvents) throws -> BleGattLink {
        if let failToOpen { throw failToOpen }
        self.events = events
        let link = Link()
        link.contract = template.contract
        link.hasAck = template.hasAck
        links.append(link)
        return link
    }

    /// The whole opening of a link as the phone does it, with a granted MTU.
    func bringUp(mtu: Int = 100) {
        events?.connectionState(connected: true, status: 0)
        events?.mtu(mtu, status: 0)
        events?.servicesDiscovered(status: 0)
        events?.notificationsEnabled(status: 0)
        if links.last?.hasAck == true { events?.ackNotificationsEnabled(status: 0) }
    }
}

@MainActor
final class BleClientTests: XCTestCase {
    private func make(_ gatt: FakeGatt, timers suppliedTimers: ManualTimers? = nil) -> (client: HydraBleClient, status: () -> [BleStatus], errors: () -> [BleError], settings: () -> [String]) {
        let timers = suppliedTimers ?? ManualTimers()
        let client = HydraBleClient(connector: gatt, deviceId: "device-1", schedule: { timers.add($0, $1) })
        var statuses: [BleStatus] = []
        var errors: [BleError] = []
        var settings: [String] = []
        client.onStatus = { statuses.append($0) }
        client.onError = { errors.append($0) }
        client.onSettings = { settings.append($0) }
        return (client, { statuses }, { errors }, { settings })
    }

    func testItConnectsAndReadsTheStateTheDeviceNotifies() async {
        let gatt = FakeGatt()
        let made = make(gatt)
        made.client.connect()
        XCTAssertEqual(made.status(), [.connecting])
        gatt.bringUp()
        XCTAssertEqual(made.status(), [.connecting, .connected])
        XCTAssertTrue(made.client.isReady)
        XCTAssertTrue(made.client.canSendCommands)
        XCTAssertEqual(gatt.links[0].asked, ["mtu 247", "discover", "state", "ack"])
        let frames = BleFraming.encode(Array(#"{"controllers":[]}"#.utf8), mtu: 8)
        for frame in frames { gatt.events?.stateFrame(frame) }
        XCTAssertEqual(made.settings(), [#"{"controllers":[]}"#])
    }

    func testADeviceWithoutTheAcknowledgementReadsButTakesNoCommands() async {
        let gatt = FakeGatt()
        gatt.template.hasAck = false
        let made = make(gatt)
        made.client.connect()
        gatt.bringUp()
        XCTAssertTrue(made.client.isReady)
        XCTAssertFalse(made.client.canSendCommands)
        var outcome: BleCommandOutcome?
        made.client.sendCommand(BleCommandRequest(robotId: 1, command: "stop", token: "t")) { outcome = $0 }
        XCTAssertEqual(outcome, .notAvailable)
        XCTAssertEqual(gatt.links[0].written, [])
    }

    func testAnotherDeviceOrAMissingCharacteristicEndsTheConnection() async {
        for (lookup, kind) in [(BleContractLookup.noService, BleErrorKind.notAHydraDevice), (.characteristicMissing, .characteristicMissing)] {
            let gatt = FakeGatt()
            gatt.template.contract = lookup
            let made = make(gatt)
            made.client.connect()
            gatt.events?.connectionState(connected: true, status: 0)
            gatt.events?.mtu(23, status: 0)
            gatt.events?.servicesDiscovered(status: 0)
            XCTAssertEqual(made.errors(), [BleError(kind)])
            XCTAssertEqual(made.status().last, .disconnected)
            XCTAssertTrue(gatt.links[0].closed)
            XCTAssertFalse(made.client.isReady)
        }
    }

    func testAConnectionThatCannotStartIsAnErrorAtOnce() async {
        let gatt = FakeGatt()
        gatt.failToOpen = BleError(.bluetoothOff)
        let made = make(gatt)
        made.client.connect()
        XCTAssertEqual(made.errors(), [BleError(.bluetoothOff)])
        XCTAssertEqual(made.status(), [.connecting, .disconnected])
    }

    func testALostLinkIsOpenedAgainWithGrowingPausesThenGivenUp() async {
        let gatt = FakeGatt()
        let timers = ManualTimers()
        let made = make(gatt, timers: timers)
        made.client.connect()
        gatt.bringUp()
        gatt.events?.connectionState(connected: false, status: 8)
        XCTAssertFalse(made.client.isReady)
        XCTAssertEqual(timers.waiting, [1])
        timers.fire { $0 == 1 }
        XCTAssertEqual(gatt.links.count, 2)
        // the device does not come back: four more attempts, then the app stops trying
        var pauses: [Double] = []
        for _ in 0..<5 {
            gatt.events?.connectionState(connected: false, status: 8)
            pauses.append(contentsOf: timers.waiting)
            timers.fire { _ in true }
        }
        XCTAssertEqual(pauses, [2, 4, 8, 16])
        XCTAssertEqual(made.errors().last, BleError(.reconnectGaveUp, 8))
        XCTAssertEqual(made.status().last, .disconnected)
        // a person who closed the link does not get it opened again
        made.client.disconnect()
        XCTAssertEqual(made.status().last, .disconnected)
    }

    func testClosingTheLinkStopsAnyReconnection() async {
        let gatt = FakeGatt()
        let timers = ManualTimers()
        let made = make(gatt, timers: timers)
        made.client.connect()
        gatt.bringUp()
        gatt.events?.connectionState(connected: false, status: 0)
        XCTAssertEqual(timers.waiting, [1])
        made.client.disconnect()
        timers.fire { _ in true }
        XCTAssertEqual(gatt.links.count, 1)
    }

    func testACommandWaitsForItsAcknowledgement() async throws {
        let gatt = FakeGatt()
        let timers = ManualTimers()
        let made = make(gatt, timers: timers)
        made.client.connect()
        gatt.bringUp(mtu: 247)
        var outcome: BleCommandOutcome?
        made.client.sendCommand(BleCommandRequest(robotId: 1, command: "stop", token: "t")) { outcome = $0 }
        XCTAssertEqual(gatt.links[0].written.count, 1)
        // the write goes out, and the client waits for the answer
        gatt.events?.writeDone(status: 0)
        var reassembler = BleReassembler()
        var message: [UInt8] = []
        for frame in gatt.links[0].written { if case .message(let bytes) = reassembler.push(frame) { message = bytes } }
        let id = try XCTUnwrap((JSONSerialization.jsonObject(with: Data(message)) as? [String: Any])?["id"] as? String)
        XCTAssertNil(outcome)
        for frame in BleFraming.encode(Array(#"{"id":"\#(id)","ok":true,"status":200,"code":"ok"}"#.utf8), mtu: 247) { gatt.events?.ackFrame(frame) }
        XCTAssertEqual(outcome, .acknowledged(BleAck(id: id, ok: true, status: 200, code: "ok", error: nil)))
        // the timer of that command is not left to fire an answer a second time
        timers.fire { _ in true }
        XCTAssertEqual(outcome, .acknowledged(BleAck(id: id, ok: true, status: 200, code: "ok", error: nil)))
    }

    func testACommandWithoutAnAnswerEndsAsNoAnswer() async {
        let gatt = FakeGatt()
        let timers = ManualTimers()
        let made = make(gatt, timers: timers)
        made.client.connect()
        gatt.bringUp()
        var outcomes: [BleCommandOutcome] = []
        made.client.sendCommand(BleCommandRequest(robotId: 1, command: "stop", token: "t")) { outcomes.append($0) }
        timers.fire { $0 == BleCommands.ackTimeoutSeconds }
        XCTAssertEqual(outcomes, [.noAnswer])
        // a second command that is pending when the link drops also ends
        made.client.sendCommand(BleCommandRequest(robotId: 1, command: "stop", token: "t")) { outcomes.append($0) }
        gatt.events?.connectionState(connected: false, status: 0)
        XCTAssertEqual(outcomes, [.noAnswer, .noAnswer])
    }

    func testAFailedWriteClearsWhatWasWaiting() async {
        let gatt = FakeGatt()
        let made = make(gatt)
        made.client.connect()
        gatt.bringUp(mtu: 5)
        XCTAssertTrue(made.client.send(String(repeating: "x", count: 10)))
        XCTAssertEqual(gatt.links[0].written.count, 1)   // one frame at a time
        gatt.events?.writeDone(status: 0)
        XCTAssertEqual(gatt.links[0].written.count, 2)
        gatt.events?.writeDone(status: 133)
        XCTAssertEqual(made.errors().last, BleError(.writeFailed, 133))
        XCTAssertEqual(gatt.links[0].written.count, 2)
    }

    func testNothingIsWrittenBeforeTheLinkIsReadyOrWhenTheMessageIsEmpty() async {
        let gatt = FakeGatt()
        let made = make(gatt)
        XCTAssertFalse(made.client.send("x"))
        XCTAssertEqual(made.errors(), [BleError(.notConnected)])
        made.client.connect()
        gatt.bringUp()
        XCTAssertFalse(made.client.send(""))
    }

    func testAMalformedFrameIsReportedAndTheNextMessageStillReads() async {
        let gatt = FakeGatt()
        let made = make(gatt)
        made.client.connect()
        gatt.bringUp()
        gatt.events?.stateFrame([0x12, 1])
        XCTAssertEqual(made.errors(), [BleError(.malformedFrame)])
        gatt.events?.stateFrame([0x03] + Array("{}".utf8))
        XCTAssertEqual(made.settings(), ["{}"])
        // what an old link says after it was closed is not heard
        made.client.disconnect()
        gatt.events?.stateFrame([0x03] + Array("{}".utf8))
        XCTAssertEqual(made.settings(), ["{}"])
    }
}
