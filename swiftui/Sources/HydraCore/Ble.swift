// HYDRA-UMC-IOS-CONTROL - Bluetooth LE to a HYDRA-UMC device: the contract, the cutting of messages into frames, and a client that reads the state the device
// notifies and sends commands with an acknowledgement. The link itself (CoreBluetooth) lives in the app; here it is a protocol, so every rule is tested
// against a simulated link. Experimental: nothing here has run against a real device.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import Foundation

public enum BleContract {
    /// The primary service a HYDRA-UMC device advertises.
    public static let serviceUuid = "48594452-0001-4000-8000-554D43000001"
    /// Robot state, notified by the device.
    public static let stateUuid = "48594452-0002-4000-8000-554D43000001"
    /// Commands written by the app.
    public static let commandUuid = "48594452-0003-4000-8000-554D43000001"
    /// Acknowledgements of the commands, notified by the device (absent on a device that takes no commands).
    public static let ackUuid = "48594452-0004-4000-8000-554D43000001"
    /// The MTU of a link nobody negotiated.
    public static let defaultMtu = 23
    /// The MTU the app asks for; the device may grant less.
    public static let preferredMtu = 247
    /// ATT header bytes inside an MTU.
    public static let attOverhead = 3
    /// The largest message accepted in either direction.
    public static let maxMessageBytes = 64 * 1024
}

public enum BleErrorKind: Equatable, Sendable {
    case bluetoothUnavailable, bluetoothOff, permissionDenied, invalidAddress, scanFailed, connectFailed, serviceDiscoveryFailed
    /// The device answers but has no HYDRA service: it is not a HYDRA-UMC device.
    case notAHydraDevice
    /// The service exists but a characteristic is missing or lacks the needed property.
    case characteristicMissing
    case notificationsFailed, writeFailed, notConnected, messageTooLarge, malformedFrame, reconnectGaveUp

    public var textKey: String {
        switch self {
        case .bluetoothUnavailable: return "bleErrorUnavailable"
        case .bluetoothOff: return "bleErrorOff"
        case .permissionDenied: return "blePermissionDenied"
        case .invalidAddress: return "bleErrorInvalidAddress"
        case .scanFailed: return "bleErrorScanFailed"
        case .connectFailed: return "bleErrorConnectFailed"
        case .serviceDiscoveryFailed: return "bleErrorDiscoveryFailed"
        case .notAHydraDevice: return "bleErrorNotHydra"
        case .characteristicMissing: return "bleErrorCharacteristic"
        case .notificationsFailed: return "bleErrorNotifications"
        case .writeFailed: return "bleErrorWriteFailed"
        case .notConnected: return "bleErrorNotConnected"
        case .messageTooLarge: return "bleErrorTooLarge"
        case .malformedFrame: return "bleErrorMalformed"
        case .reconnectGaveUp: return "bleErrorGaveUp"
        }
    }
}

public struct BleError: Equatable, Sendable {
    public var kind: BleErrorKind
    public var status: Int?

    public init(_ kind: BleErrorKind, _ status: Int? = nil) {
        self.kind = kind
        self.status = status
    }
}

/// A message is cut into frames of one header byte (sequence in the high four bits, first and last flags in the low two) and a piece of the message.
public enum BleFraming {
    public static let first: UInt8 = 0x01
    public static let last: UInt8 = 0x02

    /// The bytes of message that fit in one frame for this MTU.
    public static func chunkSize(mtu: Int) -> Int { max(1, mtu - BleContract.attOverhead - 1) }

    /// An empty or too large message gives no frame.
    public static func encode(_ message: [UInt8], mtu: Int) -> [[UInt8]] {
        guard !message.isEmpty, message.count <= BleContract.maxMessageBytes else { return [] }
        let chunk = chunkSize(mtu: mtu)
        let count = (message.count + chunk - 1) / chunk
        return (0..<count).map { index in
            let from = index * chunk
            let to = min(from + chunk, message.count)
            var header = UInt8((index & 0x0f) << 4)
            if index == 0 { header |= first }
            if index == count - 1 { header |= last }
            return [header] + message[from..<to]
        }
    }
}

public enum BleReassembly: Equatable, Sendable {
    case pending
    case message([UInt8])
    case malformed
}

public struct BleReassembler {
    private var buffer: [UInt8]?
    private var nextSequence = 0

    public init() {}

    /// Forgets a partial message (when the link drops).
    public mutating func reset() {
        buffer = nil
        nextSequence = 0
    }

    public mutating func push(_ frame: [UInt8]) -> BleReassembly {
        guard let header = frame.first else { return .malformed }
        let isFirst = header & BleFraming.first != 0
        let isLast = header & BleFraming.last != 0
        let sequence = Int(header >> 4)
        if isFirst {
            buffer = []
            nextSequence = 0
        }
        guard var out = buffer, sequence == nextSequence else {
            reset()
            return .malformed
        }
        if out.count + frame.count - 1 > BleContract.maxMessageBytes {
            reset()
            return .malformed
        }
        out += frame.dropFirst()
        nextSequence = (nextSequence + 1) & 0x0f
        if !isLast {
            buffer = out
            return .pending
        }
        reset()
        return .message(out)
    }
}

public struct BleReconnectPolicy: Equatable, Sendable {
    public var maxAttempts = 5
    public var baseDelay = 1.0
    public var maxDelay = 16.0

    public init() {}

    public func shouldRetry(attemptsDone: Int) -> Bool { attemptsDone < maxAttempts }

    /// The pause before attempt number `attempt` (1 is the first retry): the base, twice, four times... up to the cap.
    public func delay(forAttempt attempt: Int) -> Double { min(maxDelay, baseDelay * Double(1 << min(30, max(0, attempt - 1)))) }
}

public struct BleCommandRequest: Equatable, Sendable {
    public var robotId: Int
    public var command: String
    public var controllerId: String?
    public var token: String

    public init(robotId: Int, command: String, controllerId: String? = nil, token: String) {
        self.robotId = robotId
        self.command = command
        self.controllerId = controllerId
        self.token = token
    }
}

public struct BleAck: Equatable, Sendable {
    public var id: String?
    public var ok: Bool
    public var status: Int
    public var code: String
    public var error: String?
}

public enum BleCommandOutcome: Equatable, Sendable {
    case acknowledged(BleAck)
    case noAnswer
    case notAvailable
    case tooLarge
}

public enum BleCommands {
    public static let maxIdChars = 64
    public static let ackTimeoutSeconds = 4.0

    public static func encode(id: String, _ request: BleCommandRequest) -> [UInt8] {
        var body: [String: Any] = ["id": id, "robotId": request.robotId, "command": request.command, "params": [String: Any](), "token": request.token]
        if let controller = request.controllerId, !controller.isEmpty { body["controllerId"] = controller }
        return Array(HydraClient.json(body))
    }

    public static func parseAck(_ bytes: [UInt8]) -> BleAck? {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(bytes))) as? [String: Any], let ok = json["ok"] as? Bool else { return nil }
        let error = json["error"] as? String
        return BleAck(id: json["id"] as? String, ok: ok, status: (json["status"] as? NSNumber)?.intValue ?? 0, code: json["code"] as? String ?? "", error: error?.isEmpty == false ? error : nil)
    }
}

public enum BleContractLookup: Equatable, Sendable { case found, noService, characteristicMissing }

/// What the link tells the client. Every call comes on the main thread; the app hands them over from the Bluetooth queue.
@MainActor
public protocol BleGattEvents: AnyObject {
    func connectionState(connected: Bool, status: Int)
    func mtu(_ mtu: Int, status: Int)
    func servicesDiscovered(status: Int)
    func notificationsEnabled(status: Int)
    /// Only when the device has the acknowledgement characteristic.
    func ackNotificationsEnabled(status: Int)
    func stateFrame(_ frame: [UInt8])
    func ackFrame(_ frame: [UInt8])
    func writeDone(status: Int)
}

/// One open link to a device. Each call returns whether it started; its result comes through `BleGattEvents`.
@MainActor
public protocol BleGattLink: AnyObject {
    func requestMtu(_ mtu: Int) -> Bool
    func discoverServices() -> Bool
    func findContract() -> BleContractLookup
    func enableStateNotifications() -> Bool
    func hasAckCharacteristic() -> Bool
    func enableAckNotifications() -> Bool
    func writeCommand(_ frame: [UInt8]) -> Bool
    func close()
}

@MainActor
public protocol BleGattConnector: AnyObject {
    /// Starts the connection to a device; throws `BleError` when it cannot even start.
    func open(deviceId: String, events: BleGattEvents) throws -> BleGattLink
}

extension BleError: Error {}

public enum BleStatus: Equatable, Sendable { case connecting, connected, disconnected }

@MainActor
public final class HydraBleClient: BleGattEvents {
    private let connector: BleGattConnector
    public let deviceId: String
    private let schedule: Scheduler
    private let policy: BleReconnectPolicy
    private let preferredMtu: Int
    private let ackTimeout: Double

    public var onStatus: (BleStatus) -> Void = { _ in }
    /// The settings the device notifies, as the text of a JSON object.
    public var onSettings: (String) -> Void = { _ in }
    public var onError: (BleError) -> Void = { _ in }

    private var link: BleGattLink?
    private var userClosed = true
    private var ready = false
    private var ackReady = false
    private var mtuInUse = BleContract.defaultMtu
    private var attempts = 0
    private var cancelReconnect: (() -> Void)?
    private var state = BleReassembler()
    private var acks = BleReassembler()
    private var counter = 0
    private var pending: [String: (result: (BleCommandOutcome) -> Void, cancel: () -> Void)] = [:]
    private var queue: [[UInt8]] = []
    private var writing = false

    public init(connector: BleGattConnector, deviceId: String, schedule: @escaping Scheduler = standardScheduler, policy: BleReconnectPolicy = BleReconnectPolicy(),
                preferredMtu: Int = BleContract.preferredMtu, ackTimeout: Double = BleCommands.ackTimeoutSeconds) {
        self.connector = connector
        self.deviceId = deviceId
        self.schedule = schedule
        self.policy = policy
        self.preferredMtu = preferredMtu
        self.ackTimeout = ackTimeout
    }

    public var isReady: Bool { ready }
    public var canSendCommands: Bool { ready && ackReady }

    public func connect() {
        guard userClosed else { return }
        userClosed = false
        attempts = 0
        openLink()
    }

    public func disconnect() {
        userClosed = true
        cancelReconnect?()
        cancelReconnect = nil
        releaseLink()
        onStatus(.disconnected)
    }

    /// Writes text to the device, in frames.
    @discardableResult
    public func send(_ payload: String) -> Bool {
        guard ready else {
            onError(BleError(.notConnected))
            return false
        }
        let bytes = Array(payload.utf8)
        let frames = BleFraming.encode(bytes, mtu: mtuInUse)
        if frames.isEmpty {
            if !bytes.isEmpty { onError(BleError(.messageTooLarge)) }
            return false
        }
        queue += frames
        pumpWrites()
        return true
    }

    /// A command with an acknowledgement; the answer comes once, as an outcome. Without the acknowledgement characteristic nothing is sent.
    public func sendCommand(_ request: BleCommandRequest, result: @escaping (BleCommandOutcome) -> Void) {
        guard canSendCommands else {
            result(.notAvailable)
            return
        }
        counter += 1
        let id = String("i-\(counter)-\(String(Int(Date().timeIntervalSince1970 * 1000), radix: 36))".prefix(BleCommands.maxIdChars))
        let frames = BleFraming.encode(BleCommands.encode(id: id, request), mtu: mtuInUse)
        if frames.isEmpty {
            result(.tooLarge)
            return
        }
        let cancel = schedule(ackTimeout) { [weak self] in
            self?.pending.removeValue(forKey: id)?.result(.noAnswer)
        }
        pending[id] = (result, cancel)
        queue += frames
        pumpWrites()
    }

    private func failPending() {
        let all = pending.values
        pending = [:]
        for entry in all {
            entry.cancel()
            entry.result(.noAnswer)
        }
    }

    private func markConnected() {
        ready = true
        attempts = 0
        onStatus(.connected)
    }

    private func openLink() {
        onStatus(.connecting)
        do {
            link = try connector.open(deviceId: deviceId, events: self)
        } catch let error as BleError {
            link = nil
            failPermanently(error)
        } catch {
            link = nil
            failPermanently(BleError(.connectFailed))
        }
    }

    private func releaseLink() {
        let old = link
        link = nil
        ready = false
        ackReady = false
        mtuInUse = BleContract.defaultMtu
        queue = []
        writing = false
        state.reset()
        acks.reset()
        failPending()
        old?.close()
    }

    private func failPermanently(_ error: BleError) {
        userClosed = true
        releaseLink()
        onStatus(.disconnected)
        onError(error)
    }

    private func linkLost(_ error: BleError) {
        releaseLink()
        if userClosed { return }
        if policy.shouldRetry(attemptsDone: attempts) {
            attempts += 1
            onStatus(.connecting)
            cancelReconnect = schedule(policy.delay(forAttempt: attempts)) { [weak self] in
                guard let self, !self.userClosed else { return }
                self.openLink()
            }
        } else {
            userClosed = true
            onStatus(.disconnected)
            onError(BleError(.reconnectGaveUp, error.status))
        }
    }

    private func pumpWrites() {
        guard !writing, !queue.isEmpty else { return }
        let frame = queue.removeFirst()
        if link?.writeCommand(frame) == true {
            writing = true
        } else {
            queue = []
            onError(BleError(.writeFailed))
        }
    }

    private func startDiscovery() {
        if link?.discoverServices() != true { linkLost(BleError(.serviceDiscoveryFailed)) }
    }

    // MARK: - What the link tells

    public func connectionState(connected: Bool, status: Int) {
        guard link != nil else { return }
        if !connected {
            linkLost(BleError(.connectFailed, status == 0 ? nil : status))
        } else if link?.requestMtu(preferredMtu) != true {
            startDiscovery()
        }
    }

    public func mtu(_ mtu: Int, status: Int) {
        guard link != nil else { return }
        if status == 0, mtu > BleContract.attOverhead + 1 { mtuInUse = mtu }
        startDiscovery()
    }

    public func servicesDiscovered(status: Int) {
        guard link != nil else { return }
        if status != 0 {
            linkLost(BleError(.serviceDiscoveryFailed, status))
            return
        }
        switch link?.findContract() {
        case .found?:
            if link?.enableStateNotifications() != true { failPermanently(BleError(.notificationsFailed)) }
        case .noService?:
            failPermanently(BleError(.notAHydraDevice))
        default:
            failPermanently(BleError(.characteristicMissing))
        }
    }

    public func notificationsEnabled(status: Int) {
        guard link != nil else { return }
        if status != 0 {
            failPermanently(BleError(.notificationsFailed, status))
        } else if link?.hasAckCharacteristic() == true, link?.enableAckNotifications() == true {
            // the acknowledgement characteristic says when it is on; the link is ready then
        } else {
            markConnected()
        }
    }

    public func ackNotificationsEnabled(status: Int) {
        guard link != nil else { return }
        ackReady = status == 0
        markConnected()
    }

    public func ackFrame(_ frame: [UInt8]) {
        guard link != nil else { return }
        switch acks.push(frame) {
        case .message(let bytes):
            guard let ack = BleCommands.parseAck(bytes), let id = ack.id, let entry = pending.removeValue(forKey: id) else { return }
            entry.cancel()
            entry.result(.acknowledged(ack))
        case .malformed:
            onError(BleError(.malformedFrame))
        case .pending:
            break
        }
    }

    public func stateFrame(_ frame: [UInt8]) {
        guard link != nil else { return }
        switch state.push(frame) {
        case .message(let bytes):
            onSettings(String(decoding: bytes, as: UTF8.self))
        case .malformed:
            onError(BleError(.malformedFrame))
        case .pending:
            break
        }
    }

    public func writeDone(status: Int) {
        guard link != nil else { return }
        writing = false
        if status != 0 {
            queue = []
            onError(BleError(.writeFailed, status))
        } else {
            pumpWrites()
        }
    }
}
