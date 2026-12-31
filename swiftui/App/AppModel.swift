// HYDRA-UMC-IOS-CONTROL - what the screens observe: the controller of HydraCore, the language, the search of servers and the haptic of the STOP.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import SwiftUI
import UIKit
import HydraCore

@MainActor
final class AppModel: ObservableObject {
    let controller: HydraController
    @Published private(set) var translator: Translator
    @Published var selectedTab: MainTab = .home
    @Published private(set) var found: [FoundServer] = []
    @Published private(set) var searching = false
    /// The address the sign-in form starts with.
    @Published var formHost = ""
    @Published var formPort = String(ServerAddress.defaultPort)
    /// What the first-use screen asked the sign-in to open.
    @Published var loginAction: LoginAction?
    /// STOP was touched on the lock screen: it asks before it is sent.
    @Published var askLockedStop = false
    private var announced = ""

    enum LoginAction { case search, scan }

    let stopWindows = StopWindows()
    /// The microphone of the assistant: one at a time, whichever sheet asks.
    let dictation = Dictation()
    let cameraStreams: CameraStreamTransport
    /// The certificate rules for the 3D viewer; nil with the pretend server.
    var viewerTrust: TrustDelegate? { transport?.trust }
    private let transport: UrlSessionTransport?
    private let bonjour = BonjourSearch()
    private var search: Task<Void, Never>?
    private var started = false
    private var shownPairing: ServerAddress?

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0" }

    init() {
        let made: HydraController
        var real: UrlSessionTransport?
        let streams: CameraStreamTransport
        #if DEBUG
        if Demo.screen != nil {
            let transport = DemoTransport()
            streams = DemoCameraStreams()
            made = HydraController(transport: transport, discoveryTransport: transport, secrets: DemoSecrets(), prefs: DemoPrefs(), auth: PhoneAuth(), appVersion: AppModel.version, sockets: DemoSockets(), cache: DemoCache())
        } else {
            let transport = UrlSessionTransport()
            real = transport
            streams = PhoneCameraStreams(trust: transport.trust)
            made = HydraController(transport: transport, discoveryTransport: UrlSessionTransport(acceptAnyCertificate: true), secrets: KeychainSecrets(), prefs: DefaultsPrefs(), auth: PhoneAuth(), appVersion: AppModel.version, sockets: PhoneSockets(trust: transport.trust), cache: FileCacheStore(), push: FirebasePush.shared, localNotifier: PhoneNotifier.shared, background: PhoneBackground())
        }
        #else
        let transport = UrlSessionTransport()
        real = transport
        streams = PhoneCameraStreams(trust: transport.trust)
        made = HydraController(transport: transport, discoveryTransport: UrlSessionTransport(acceptAnyCertificate: true), secrets: KeychainSecrets(), prefs: DefaultsPrefs(), auth: PhoneAuth(), appVersion: AppModel.version, sockets: PhoneSockets(trust: transport.trust), cache: FileCacheStore(), push: FirebasePush.shared, localNotifier: PhoneNotifier.shared, background: PhoneBackground())
        #endif
        cameraStreams = streams
        controller = made
        self.transport = real
        translator = Translator(language: Translator.resolve(chosen: nil, preferred: Locale.preferredLanguages))
        made.onChange = { [weak self] in self?.controllerChanged() }
        PushInbox.connect { [weak made] title, body, once in made?.serverMessage(title: title, body: body, once: once) }
    }

    private var appliedTls: TlsSettings?

    private func controllerChanged() {
        if appliedTls != controller.tlsSettings {
            appliedTls = controller.tlsSettings
            transport?.apply(controller.tlsSettings)
        }
        let language = Translator.resolve(chosen: controller.chosenLanguage, preferred: Locale.preferredLanguages)
        if language != translator.language { translator = Translator(language: language) }
        if let paired = controller.pairedAddress, paired != shownPairing {
            shownPairing = paired
            fill(paired)
        }
        objectWillChange.send()
        stopWindows.update()
        announceStop()
    }

    /// The screen reader says every change of what became of a STOP, and every message.
    private func announceStop() {
        var parts: [String] = []
        if controller.stopUnconfirmed || !controller.control.unconfirmedStops.isEmpty {
            parts.append(tr("errStopNotConfirmed"))
        } else if let result = controller.stopResult {
            parts.append(tr("stopAllSummary", ["stopped": String(result.stoppedCount), "failed": String(result.failedCount)]))
        }
        if let message = controller.message, message.key != "errStopNotConfirmed" { parts.append(text(message)) }
        let now = parts.joined(separator: ". ")
        guard now != announced else { return }
        announced = now
        if !now.isEmpty { UIAccessibility.post(notification: .announcement, argument: now) }
    }

    func tr(_ key: String, _ values: [String: String] = [:]) -> String { translator(key, values) }

    func text(_ message: Message) -> String { translator(message.key, message.values) }

    func start() async {
        guard !started else { return }
        started = true
        await controller.start()
        #if DEBUG
        if let demo = Demo.screen {
            if demo != "welcome" { controller.finishFirstRun() }
            if demo == "main" {
                await controller.login(host: "192.168.1.50", port: "3000", username: "demo", password: "demo", code: "")
                controller.serverMessage(title: "Job finished", body: "Robot A1", once: true)
            }
        }
        #endif
        if formHost.isEmpty, let server = controller.server ?? controller.savedServers.first { fill(server.address) }
    }

    func fill(_ address: ServerAddress) {
        formHost = address.host
        formPort = String(address.port)
    }

    func becameActive() {
        Task { await controller.resumeLive() }
    }

    func enteredBackground() {
        stopSearch()
        controller.pause()
    }

    /// A time of day as the language of the app writes it.
    func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: translator.language == "pt" ? "pt_PT" : translator.language)
        formatter.dateStyle = Calendar.current.isDateInToday(date) ? .none : .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    func stopAll() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        // without unlocking anything, but not by the touch of a pocket either
        if controller.screen == .locked {
            askLockedStop = true
            return
        }
        Task { await controller.stopAll() }
    }

    func stopAllFromLock() {
        Task { await controller.stopAll() }
    }

    // MARK: - Search of servers

    func startSearch() {
        stopSearch()
        found = []
        searching = true
        let add: @MainActor (FoundServer) -> Void = { [weak self] server in
            guard let self, !self.found.contains(where: { $0.id == server.id }) else { return }
            self.found.append(server)
        }
        bonjour.start { [weak self] host, port in
            Task { @MainActor in
                if let server = await self?.controller.probe(host: host, port: port) { add(server) }
            }
        }
        let prefixes = Discovery.prefixes(interfaces: NetworkInterfaces.ipv4(), lastHost: formHost.isEmpty ? nil : formHost, skipMobileAndVpn: controller.skipMobileAndVpn)
        let controller = self.controller
        search = Task { [weak self] in
            await Discovery.scan(hosts: prefixes.flatMap(Discovery.hosts), probe: { await controller.probe(host: $0) }, found: add)
            if !Task.isCancelled { self?.searching = false }
        }
    }

    func stopSearch() {
        search?.cancel()
        search = nil
        bonjour.stop()
        searching = false
    }
}
