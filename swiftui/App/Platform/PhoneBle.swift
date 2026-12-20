// HYDRA-UMC-IOS-CONTROL - Bluetooth LE of the phone (CoreBluetooth): the search of HYDRA-UMC devices and the link the client of HydraCore talks through.
// Experimental: it has been written against the contract and the simulated link of HydraCore, and has not run against a real device.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import CoreBluetooth
import Foundation
import HydraCore

/// What a search found.
struct BleFound: Identifiable, Equatable {
    let id: String
    let name: String
    let rssi: Int
}

/// The callbacks of CoreBluetooth, which come on the main queue, handed over as plain values.
private final class BleCallbacks: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    var stateChanged: ((CBManagerState) -> Void)?
    var discovered: ((CBPeripheral, Int) -> Void)?
    var connected: ((CBPeripheral) -> Void)?
    var disconnected: ((CBPeripheral, Int) -> Void)?
    var failedToConnect: ((CBPeripheral, Int) -> Void)?
    var servicesFound: ((CBPeripheral, Int) -> Void)?
    var characteristicsFound: ((CBPeripheral, Int) -> Void)?
    var notificationState: ((CBCharacteristic, Int) -> Void)?
    var valueUpdated: ((CBCharacteristic, [UInt8]) -> Void)?
    var written: ((Int) -> Void)?

    private func code(_ error: Error?) -> Int { (error as NSError?)?.code ?? 0 }

    func centralManagerDidUpdateState(_ central: CBCentralManager) { stateChanged?(central.state) }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        discovered?(peripheral, RSSI.intValue)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) { connected?(peripheral) }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) { disconnected?(peripheral, code(error)) }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { failedToConnect?(peripheral, max(1, code(error))) }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) { servicesFound?(peripheral, code(error)) }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) { characteristicsFound?(peripheral, code(error)) }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) { notificationState?(characteristic, code(error)) }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value else { return }
        valueUpdated?(characteristic, [UInt8](value))
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) { written?(code(error)) }
}

@MainActor
final class PhoneBle: ObservableObject, BleGattConnector {
    @Published private(set) var found: [BleFound] = []
    @Published private(set) var scanning = false
    /// Why the search or the link cannot work (Bluetooth off, not allowed...).
    @Published private(set) var problem: BleError?

    private let callbacks = BleCallbacks()
    private var central: CBCentralManager?
    private var known: [String: CBPeripheral] = [:]
    private var wantScan = false
    private var link: PhoneBleLink?

    init() {
        callbacks.stateChanged = { [weak self] state in Task { @MainActor in self?.stateChanged(state) } }
        callbacks.discovered = { [weak self] peripheral, rssi in Task { @MainActor in self?.discovered(peripheral, rssi) } }
        callbacks.connected = { [weak self] peripheral in Task { @MainActor in self?.link?.didConnect(peripheral) } }
        callbacks.disconnected = { [weak self] peripheral, code in Task { @MainActor in self?.link?.didDisconnect(peripheral, code) } }
        callbacks.failedToConnect = { [weak self] peripheral, code in Task { @MainActor in self?.link?.didDisconnect(peripheral, code) } }
        callbacks.servicesFound = { [weak self] peripheral, status in Task { @MainActor in self?.link?.servicesFound(peripheral, status) } }
        callbacks.characteristicsFound = { [weak self] peripheral, status in Task { @MainActor in self?.link?.characteristicsFound(peripheral, status) } }
        callbacks.notificationState = { [weak self] characteristic, status in Task { @MainActor in self?.link?.notificationState(characteristic, status) } }
        callbacks.valueUpdated = { [weak self] characteristic, bytes in Task { @MainActor in self?.link?.valueUpdated(characteristic, bytes) } }
        callbacks.written = { [weak self] status in Task { @MainActor in self?.link?.written(status) } }
    }

    /// The system asks for permission the first time the central is made.
    private func ensureCentral() -> CBCentralManager {
        if let central { return central }
        let made = CBCentralManager(delegate: callbacks, queue: .main)
        central = made
        return made
    }

    private func check(_ state: CBManagerState) -> BleError? {
        switch state {
        case .poweredOn: return nil
        case .poweredOff: return BleError(.bluetoothOff)
        case .unauthorized: return BleError(.permissionDenied)
        case .unsupported: return BleError(.bluetoothUnavailable)
        default: return nil   // unknown and resetting: the next update says
        }
    }

    private func stateChanged(_ state: CBManagerState) {
        problem = check(state)
        if state == .poweredOn, wantScan { beginScan() }
        if state != .poweredOn, state != .unknown, state != .resetting { scanning = false }
    }

    func startScan() {
        wantScan = true
        found = []
        let manager = ensureCentral()
        if manager.state == .poweredOn { beginScan() } else { problem = check(manager.state) }
    }

    private func beginScan() {
        guard let central, central.state == .poweredOn else { return }
        central.scanForPeripherals(withServices: [CBUUID(string: BleContract.serviceUuid)], options: nil)
        scanning = true
    }

    func stopScan() {
        wantScan = false
        central?.stopScan()
        scanning = false
    }

    private func discovered(_ peripheral: CBPeripheral, _ rssi: Int) {
        let id = peripheral.identifier.uuidString
        known[id] = peripheral
        let entry = BleFound(id: id, name: peripheral.name ?? String(id.prefix(8)), rssi: rssi)
        if let index = found.firstIndex(where: { $0.id == id }) { found[index] = entry } else { found.append(entry) }
    }

    // MARK: - BleGattConnector

    func open(deviceId: String, events: BleGattEvents) throws -> BleGattLink {
        let manager = ensureCentral()
        if let failure = check(manager.state) { throw failure }
        guard UUID(uuidString: deviceId) != nil else { throw BleError(.invalidAddress) }
        guard let peripheral = known[deviceId] ?? manager.retrievePeripherals(withIdentifiers: [UUID(uuidString: deviceId)!]).first else { throw BleError(.invalidAddress) }
        stopScan()
        let made = PhoneBleLink(central: manager, peripheral: peripheral, callbacks: callbacks, events: events)
        link?.close()
        link = made
        made.start()
        return made
    }
}

/// One open link. The answers of the system are given to the client of HydraCore, which decides what comes next.
@MainActor
final class PhoneBleLink: BleGattLink {
    private let central: CBCentralManager
    private let peripheral: CBPeripheral
    private weak var events: BleGattEvents?
    private var service: CBService?
    private var state: CBCharacteristic?
    private var command: CBCharacteristic?
    private var ack: CBCharacteristic?
    private var closed = false

    init(central: CBCentralManager, peripheral: CBPeripheral, callbacks: CBPeripheralDelegate, events: BleGattEvents) {
        self.central = central
        self.peripheral = peripheral
        self.events = events
        peripheral.delegate = callbacks
    }

    func start() { central.connect(peripheral, options: nil) }

    // from the system
    func didConnect(_ connected: CBPeripheral) {
        guard !closed, connected === peripheral else { return }
        events?.connectionState(connected: true, status: 0)
    }

    func didDisconnect(_ gone: CBPeripheral, _ status: Int) {
        guard !closed, gone === peripheral else { return }
        events?.connectionState(connected: false, status: status)
    }

    func servicesFound(_ from: CBPeripheral, _ status: Int) {
        guard !closed, from === peripheral else { return }
        if status != 0 {
            events?.servicesDiscovered(status: status)
            return
        }
        service = peripheral.services?.first { $0.uuid == CBUUID(string: BleContract.serviceUuid) }
        guard let service else {
            events?.servicesDiscovered(status: 0)
            return
        }
        // the characteristics are asked for next; the client is told when they are known
        peripheral.discoverCharacteristics([CBUUID(string: BleContract.stateUuid), CBUUID(string: BleContract.commandUuid), CBUUID(string: BleContract.ackUuid)], for: service)
    }

    func characteristicsFound(_ from: CBPeripheral, _ status: Int) {
        guard !closed, from === peripheral else { return }
        for characteristic in service?.characteristics ?? [] {
            switch characteristic.uuid {
            case CBUUID(string: BleContract.stateUuid): state = characteristic
            case CBUUID(string: BleContract.commandUuid): command = characteristic
            case CBUUID(string: BleContract.ackUuid): ack = characteristic
            default: break
            }
        }
        events?.servicesDiscovered(status: status)
    }

    func notificationState(_ characteristic: CBCharacteristic, _ status: Int) {
        guard !closed else { return }
        if characteristic === ack {
            events?.ackNotificationsEnabled(status: status)
        } else if characteristic === state {
            events?.notificationsEnabled(status: status)
        }
    }

    func valueUpdated(_ characteristic: CBCharacteristic, _ bytes: [UInt8]) {
        guard !closed else { return }
        if characteristic === state { events?.stateFrame(bytes) } else if characteristic === ack { events?.ackFrame(bytes) }
    }

    func written(_ status: Int) {
        guard !closed else { return }
        events?.writeDone(status: status)
    }

    // from the client
    func requestMtu(_ mtu: Int) -> Bool {
        // iOS negotiates the size itself; what it grants is what a write can carry
        let granted = peripheral.maximumWriteValueLength(for: .withResponse) + BleContract.attOverhead
        events?.mtu(granted, status: 0)
        return true
    }

    func discoverServices() -> Bool {
        peripheral.discoverServices([CBUUID(string: BleContract.serviceUuid)])
        return true
    }

    func findContract() -> BleContractLookup {
        guard service != nil else { return .noService }
        guard state != nil, command != nil else { return .characteristicMissing }
        return .found
    }

    func enableStateNotifications() -> Bool {
        guard let state else { return false }
        peripheral.setNotifyValue(true, for: state)
        return true
    }

    func hasAckCharacteristic() -> Bool { ack != nil }

    func enableAckNotifications() -> Bool {
        guard let ack else { return false }
        peripheral.setNotifyValue(true, for: ack)
        return true
    }

    func writeCommand(_ frame: [UInt8]) -> Bool {
        guard let command, !closed else { return false }
        peripheral.writeValue(Data(frame), for: command, type: .withResponse)
        return true
    }

    func close() {
        guard !closed else { return }
        closed = true
        central.cancelPeripheralConnection(peripheral)
    }
}
