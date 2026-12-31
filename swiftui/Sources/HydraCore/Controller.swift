// HYDRA-UMC-IOS-CONTROL - the state of the app and what changes it: first use, sign-in, the saved session and its lock, pairing and the global STOP. No screen here.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import Foundation

/// Face ID or Touch ID. Biometrics only: there is no passcode way around the lock, as in the published app.
public protocol DeviceAuth {
    var isAvailable: Bool { get }
    func authenticate(reason: String) async -> Bool
}

public enum AppScreen: Equatable {
    case starting, welcome, locked, login, main
}

/// How a renewal of the session ended.
public enum Renewal: Equatable, Sendable {
    case renewed(String)
    /// The server does not accept this session any more.
    case refused
    /// The server could not be asked: the session is kept.
    case unreachable
}

/// Asks the system for a little more time, so that a STOP on its way is not cut when the person leaves the app. The closure gives it back.
@MainActor
public protocol BackgroundKeeper: AnyObject {
    func begin() -> () -> Void
}

@MainActor
public final class NoBackgroundKeeper: BackgroundKeeper {
    public nonisolated init() {}
    public func begin() -> () -> Void { {} }
}

public enum SecondFactorStep: Equatable {
    case none, needed, wrong
    case wait(seconds: Int)
}

/// A text of the catalog to show, with its values.
public struct Message: Equatable {
    public var key: String
    public var values: [String: String]

    public init(_ key: String, _ values: [String: String] = [:]) {
        self.key = key
        self.values = values
    }
}

public enum PrefKey {
    public static let server = "hydra_server"
    public static let username = "hydra_last_username"
    public static let savedServers = "hydra_saved_servers"
    public static let tls = "hydra_tls"
    public static let pairing = "hydra_pairing"
    public static let biometric = "hydra_biometric"
    public static let rememberMe = "hydra_remember_me"
    public static let language = "hydra_language"
    public static let controllerId = "hydra_controller_id"
    public static let firstRunDone = "hydra_first_run_done"
    public static let skipMobileVpn = "hydra_scan_skip_mobile_vpn"
    /// The saved session sits in a Keychain item that only Face ID or Touch ID opens. The Keychain store reads it too.
    public static let strictBiometric = "hydra_strict_biometric"
    public static let dictation = "hydra_dictation"
    public static let dictationOnline = "hydra_dictation_online"
    /// Seconds away from the app after which the lock comes back.
    public static let relockSeconds = "hydra_relock_seconds"
}

@MainActor
public final class HydraController {
    private let transport: HttpTransport
    private let discoveryTransport: HttpTransport
    let prefs: PrefsStore
    let secrets: SecretStore
    let push: PushPlatform
    /// What the phone saw and received, the newest first. Kept between runs.
    public internal(set) var notices: [Notice] = [] {
        didSet {
            if notices != oldValue {
                prefs.set(Notices.encode(notices), PrefKey.notices)
                changed()
            }
        }
    }
    var alertRules = AlertRules()
    public internal(set) var serverReading: ServerReading? { didSet { changed() } }
    public internal(set) var readingServer = false { didSet { changed() } }
    /// What the app did in this run (kept in memory only); see `logTelemetry`.
    public internal(set) var telemetry: [TelemetryLine] = [] { didSet { changed() } }
    public internal(set) var pushEnabled = false { didSet { changed() } }
    public internal(set) var pushState = PushState.off { didSet { changed() } }
    /// One session per server, by `ServerAddress.key`.
    private var stores: [String: SessionStore] = [:]
    let auth: DeviceAuth
    let appVersion: String
    let sequence = CommandSequence()

    /// What the Control screen does; made when it is first used.
    public private(set) lazy var control: RobotControl = RobotControl(app: self, prefs: prefs)

    /// Called after every change of the state below.
    public var onChange: (() -> Void)?

    public private(set) var screen: AppScreen = .starting { didSet { changed() } }
    public private(set) var server: SavedServer? { didSet { changed() } }
    public private(set) var savedServers: [SavedServer] = [] { didSet { changed() } }
    public private(set) var signingIn = false { didSet { changed() } }
    public private(set) var secondFactor: SecondFactorStep = .none { didSet { changed() } }
    public var message: Message? { didSet { changed() } }
    /// The live link. `linkOk` is true only while the server is sending.
    public private(set) var link: LinkStatus = .disconnected { didSet { changed() } }
    public var linkOk: Bool { link == .connected }
    public private(set) var cell = CellState() {
        didSet {
            robots = cell.robots
            changed()
        }
    }
    public private(set) var robots: [RobotInfo] = []
    /// Every robot of every controller, which the STOP needs if the global route is not available.
    public var roster: [RosterRobot] { cell.roster }
    /// When what is on screen was read from the server.
    public private(set) var stateTime: Date? { didSet { changed() } }
    /// What is on screen is the copy saved on the phone: nothing was read from the server since it was opened.
    public private(set) var showingSavedData = false { didSet { changed() } }
    /// Robots are shown and nothing is feeding them.
    public var isStale: Bool { !robots.isEmpty && link != .connected }
    public private(set) var metrics: SystemMetrics? { didSet { changed() } }
    public private(set) var canOta: CanOtaProgress? { didSet { changed() } }

    public private(set) var stopsInFlight = 0 { didSet { changed() } }
    /// A STOP got no answer (until a later one does): the robots may still be moving.
    public private(set) var stopUnconfirmed = false {
        didSet {
            if !stopUnconfirmed { leaveWarned = false }
            changed()
        }
    }
    /// The server says a global stop holds every robot back.
    public private(set) var globalStopLatched = false { didSet { changed() } }
    public private(set) var releasingGlobalStop = false { didSet { changed() } }
    /// Seconds away from the app after which the lock comes back (0: at once).
    public private(set) var relockSeconds = HydraController.relockDefault { didSet { changed() } }
    public static let relockDefault = 60
    public static let relockChoices = [0, 60, 300]
    private var leftAt: Date?
    /// The person was already told that a STOP has no confirmation and asked to leave anyway.
    private var leaveWarned = false
    private var cancelRenewRetry: (() -> Void)?
    private let background: BackgroundKeeper
    public private(set) var stopResult: StopAllResult? { didSet { changed() } }

    public private(set) var tlsSettings = TlsSettings() { didSet { changed() } }
    public private(set) var pairingEnabled = false { didSet { changed() } }
    public private(set) var pendingPairing: PairingOffer? { didSet { changed() } }
    /// The address a confirmed pairing leaves for the sign-in form.
    public private(set) var pairedAddress: ServerAddress? { didSet { changed() } }
    public private(set) var biometricEnabled = false { didSet { changed() } }
    /// "Remember me" of the sign-in screen, off until the person ticks it: only then is the session kept in the Keychain.
    public var rememberMe = false { didSet { prefs.set(rememberMe, PrefKey.rememberMe); changed() } }
    public private(set) var chosenLanguage: String? { didSet { changed() } }
    /// The notification of this phone when a job finishes (JobNotices.swift), off until turned on.
    let localNotifier: LocalNotifier
    public internal(set) var jobNotificationsEnabled = false { didSet { changed() } }
    public internal(set) var jobNotificationsRefused = false { didSet { changed() } }
    var jobNoticeRation = JobNoticeRation()

    private(set) var client: HydraClient?
    private let socket: LiveSocket
    private let cache: StateCache
    private let schedule: Scheduler
    let now: () -> Date
    private var cancelSave: (() -> Void)?
    private var cancelMetrics: (() -> Void)?
    var budget = RenewalBudget()
    private var renewingSocket = false
    /// The renewal on its way and the client it belongs to: its token never goes to another one.
    private var renewal: (client: HydraClient, task: Task<Renewal, Never>)?
    /// Rises with every sign-in and sign-out: an answer of an earlier session is dropped.
    private var generation = 0
    /// The app is in the background: no socket is opened until it comes back.
    private(set) var paused = false

    public init(transport: HttpTransport, discoveryTransport: HttpTransport, secrets: SecretStore, prefs: PrefsStore, auth: DeviceAuth, appVersion: String,
                sockets: LiveSocketTransport, cache: CacheStore, schedule: @escaping Scheduler = standardScheduler, now: @escaping () -> Date = Date.init, push: PushPlatform = NoPush(),
                localNotifier: LocalNotifier = NoLocalNotifier(), background: BackgroundKeeper = NoBackgroundKeeper()) {
        self.background = background
        self.push = push
        self.localNotifier = localNotifier
        self.socket = LiveSocket(transport: sockets, schedule: schedule)
        self.cache = StateCache(store: cache)
        self.schedule = schedule
        self.now = now
        self.transport = transport
        self.discoveryTransport = discoveryTransport
        self.prefs = prefs
        self.secrets = secrets
        self.auth = auth
        self.appVersion = appVersion
        socket.onStatus = { [weak self] status in self?.linkChanged(status) }
        socket.onMessage = { [weak self] message in self?.received(message) }
        socket.onAuthRejected = { [weak self] in self?.socketRefused() }
        // read at once: a message received before start() must not write over them
        notices = Notices.decode(prefs.string(PrefKey.notices) ?? "[]")
        rememberMe = prefs.bool(PrefKey.rememberMe)
    }

    func changed() { onChange?() }

    /// A text of the catalog in the language of the app.
    func translate(_ key: String, _ values: [String: String] = [:]) -> String {
        Translator(language: Translator.resolve(chosen: chosenLanguage, preferred: Locale.preferredLanguages))(key, values)
    }

    /// Keeps the app alive until this send ends, and tells on the phone if it ended with a STOP without confirmation while nobody was looking.
    @discardableResult
    func holdBackground(_ task: Task<Void, Never>?) -> Task<Void, Never>? {
        guard let task else { return nil }
        let end = background.begin()
        return Task { @MainActor in
            await task.value
            self.tellUnconfirmedInBackground()
            end()
        }
    }

    private func tellUnconfirmedInBackground() {
        guard paused, stopUnconfirmed || !control.unconfirmedStops.isEmpty else { return }
        localNotifier.post(id: "hydra-stop-unconfirmed", title: "HYDRA-UMC", body: translate("errStopNotConfirmed"))
    }

    /// A STOP is on its way or has no confirmation.
    public var stopPending: Bool { stopsInFlight > 0 || stopUnconfirmed || control.stopPendingOnARobot }

    public func setRelockSeconds(_ seconds: Int) {
        relockSeconds = max(0, seconds)
        prefs.set(String(relockSeconds), PrefKey.relockSeconds)
    }

    /// Changes what is shown of the cell, without saying it came from the server.
    func changeCell(_ change: (inout CellState) -> Void) {
        var next = cell
        change(&next)
        cell = next
    }

    func sessionEnded() { dropSession(Message("errSessionEnded")) }

    /// The user of the session in use.
    public var sessionUser: String { client.flatMap { sessions($0.address).username } ?? "" }

    /// The key of the server in use, or of the one the app would use.
    public var serverKey: String? { client?.address.key ?? server?.address.key }

    private func sessions(_ address: ServerAddress) -> SessionStore {
        if let kept = stores[address.key] { return kept }
        let made = SessionStore(secrets: secrets, prefs: prefs, scope: address.key)
        stores[address.key] = made
        return made
    }

    /// Whether this phone holds a session of that server.
    public func hasSession(_ saved: SavedServer) -> Bool { sessions(saved.address).token != nil }

    public var biometricAvailable: Bool { auth.isAvailable }
    public var lastUsername: String { prefs.string(PrefKey.username) ?? "" }
    public var signedIn: Bool { screen == .main }
    /// The STOP exists only with a session: before it there is no server to stop. It stays on the lock screen, where it asks before it is sent.
    public var showsStop: Bool { screen == .main || (screen == .locked && client != nil) }

    public var skipMobileAndVpn: Bool {
        get { prefs.bool(PrefKey.skipMobileVpn) }
        set { prefs.set(newValue, PrefKey.skipMobileVpn); changed() }
    }

    /// The id of this installation (`ios-` and twelve hexadecimal digits, as the published app writes it): made once and kept.
    private var controllerId: String {
        if let kept = prefs.string(PrefKey.controllerId), kept.range(of: "^ios-[0-9a-f]{12}$", options: .regularExpression) != nil { return kept }
        let digits = Array("0123456789abcdef")
        let made = "ios-" + String((0..<12).map { _ in digits[Int.random(in: 0..<digits.count)] })
        prefs.set(made, PrefKey.controllerId)
        return made
    }

    private func makeClient(_ address: ServerAddress, useTls: Bool, transport: HttpTransport) -> HydraClient {
        HydraClient(address: address, transport: transport, tlsSettings: { [weak self] in self?.tlsSettings ?? TlsSettings() },
                    appVersion: appVersion, controllerId: controllerId, useTls: useTls)
    }

    private func bind(_ made: HydraClient) {
        made.tokenRenewer = { [weak self, weak made] in
            guard let self, let made else { return .refused }
            return await self.renew(made)
        }
        made.listenOnly = { [weak self] in self?.control.listenOnly ?? false }
        made.motionPreset = { [weak self] in
            guard let control = self?.control, control.motionV2 else { return nil }
            return control.motionPreset
        }
        client = made
    }

    // MARK: - Start, lock

    public func start() async {
        SessionStore.purgeOnFirstRun(secrets: secrets, prefs: prefs)
        tlsSettings = prefs.codable(TlsSettings.self, PrefKey.tls) ?? TlsSettings()
        pairingEnabled = prefs.bool(PrefKey.pairing)
        biometricEnabled = prefs.bool(PrefKey.biometric)
        rememberMe = prefs.bool(PrefKey.rememberMe)
        chosenLanguage = prefs.string(PrefKey.language)
        relockSeconds = prefs.string(PrefKey.relockSeconds).flatMap { Int($0) }.map { max(0, $0) } ?? HydraController.relockDefault
        savedServers = prefs.codable([SavedServer].self, PrefKey.savedServers) ?? []
        pushEnabled = prefs.bool(PrefKey.push)
        jobNotificationsEnabled = prefs.bool(PrefKey.jobNotifications)
        server = prefs.codable(SavedServer.self, PrefKey.server)
        guard let server, let token = sessions(server.address).token else {
            screen = prefs.bool(PrefKey.firstRunDone) || server != nil ? .login : .welcome
            return
        }
        await open(server, token: token)
    }

    /// Takes the saved session of a server into use, behind the lock when it is on.
    private func open(_ server: SavedServer, token: String) async {
        let made = makeClient(server.address, useTls: server.useTls, transport: transport)
        made.authToken = token
        bind(made)
        if biometricEnabled {
            if auth.isAvailable {
                screen = .locked
                return
            }
            // The lock is on and cannot be shown: it fails closed, the saved session is dropped.
            dropSession()
            return
        }
        await enterMain()
    }

    /// Uses the session this phone keeps of a saved server, without the password.
    public func resume(_ saved: SavedServer) async {
        guard screen == .login, !signingIn, let token = sessions(saved.address).token else { return }
        generation += 1
        message = nil
        secondFactor = .none
        server = saved
        prefs.setCodable(saved, PrefKey.server)
        await open(saved, token: token)
    }

    /// Goes back to the sign-in keeping this server's session, to use another one. Refused while a STOP is on its way or without answer.
    @discardableResult
    public func leaveServer() -> Bool {
        guard screen == .main else { return false }
        guard !stopPending else {
            message = Message("errStopNotConfirmed")
            return false
        }
        closeConnection()
        message = nil
        screen = .login
        return true
    }

    private func closeConnection() {
        generation += 1
        pauseLive()
        // a stop of a held jog still has to leave with the token it was held with
        release(client)
        control.reset()
        client = nil
        cell = CellState()
        stateTime = nil
        showingSavedData = false
        metrics = nil
        serverReading = nil
        pushState = .off
        stopResult = nil
        stopUnconfirmed = false
        globalStopLatched = false
        releasingGlobalStop = false
        leftAt = nil
        secondFactor = .none
    }

    /// Takes the token away from a client, after the jog stops on their way left.
    private func release(_ leaving: HydraClient?) {
        guard let leaving else { return }
        control.interrupt()
        let runner = control.deadMan
        guard runner.stopping else {
            leaving.authToken = nil
            return
        }
        Task { @MainActor in
            await runner.waitStops()
            leaving.authToken = nil
        }
    }

    private func keep(_ entry: SavedServer) {
        let before = savedServers
        savedServers = SavedServer.remember(entry, in: savedServers)
        // a server that falls off the list takes its session with it
        for old in before where !savedServers.contains(where: { $0.id == old.id }) { discard(old.address) }
        prefs.setCodable(savedServers, PrefKey.savedServers)
    }

    /// Forgets the session of a server and the copy of its state.
    private func discard(_ address: ServerAddress) {
        forgetPush(address.key, client: nil)
        let kept = sessions(address)
        if let user = kept.username { cache.clear(scope: StateCache.scope(address: address, username: user)) }
        kept.clear()
    }

    public func finishFirstRun() {
        prefs.set(true, PrefKey.firstRunDone)
        screen = .login
    }

    public func unlock(reason: String) async {
        guard screen == .locked else { return }
        if await auth.authenticate(reason: reason) {
            message = nil
            await enterMain()
        } else {
            message = Message("biometricAuthFailed")
        }
    }

    public func setBiometric(_ on: Bool, reason: String) async {
        if on {
            guard auth.isAvailable else { message = Message("biometricNeedsSetup"); return }
            guard await auth.authenticate(reason: reason) else { message = Message("biometricAuthFailed"); return }
        }
        biometricEnabled = on
        prefs.set(on, PrefKey.biometric)
    }

    private func enterMain() async {
        screen = .main
        alertRules = AlertRules()
        showSavedState()
        if pushEnabled { Task { await self.syncPush() } }
        await connect()
    }

    // MARK: - Live state

    private var cacheScope: String? {
        guard let address = client?.address, let user = sessions(address).username else { return nil }
        return StateCache.scope(address: address, username: user)
    }

    private func showSavedState() {
        guard let scope = cacheScope, let saved = cache.load(scope: scope) else { return }
        showingSavedData = true
        cell = CellState(saved.state)
        stateTime = saved.savedAt
        control.adoptSelection()
    }

    /// Reads the state and opens the live link. Also what "Try again" does.
    public func connect() async {
        guard screen == .main, client != nil else { return }
        let mine = generation
        socket.disconnect()
        link = .connecting
        await refresh()
        guard mine == generation, screen == .main, !paused, let client, let token = client.authToken else {
            if mine == generation { link = .disconnected }
            return
        }
        socket.connect(address: client.address, tls: client.usesTls, token: token)
        startMetrics()
        if !client.infoRead {
            _ = await client.hydraInfo()
            if mine == generation { changed() }
        }
    }

    /// The app went to the background: nothing is left to a connection the system may suspend.
    public func pause() {
        paused = true
        guard screen == .main else { return }
        leftAt = now()
        // leaving the app ends a held jog, and the system is asked for the time its stop needs
        control.interrupt()
        let runner = control.deadMan
        if runner.stopping { holdBackground(Task { @MainActor in await runner.waitStops() }) }
        flushCache()
        pauseLive()
    }

    /// The app came back to the front.
    public func resumeLive() async {
        paused = false
        guard screen == .main, link == .disconnected else { return }
        let away = leftAt.map { now().timeIntervalSince($0) }
        leftAt = nil
        if let away, biometricEnabled, auth.isAvailable, away >= Double(relockSeconds) {
            message = nil
            screen = .locked
            return
        }
        await connect()
    }

    private func pauseLive() {
        socket.disconnect()
        link = .disconnected
        cancelMetrics?()
        cancelMetrics = nil
        cancelSave?()
        cancelSave = nil
        cancelRenewRetry?()
        cancelRenewRetry = nil
        canOta = nil
    }

    private func linkChanged(_ status: LinkStatus) {
        if status != link { logTelemetry("live link: \(status)") }
        link = status
        // the progress of a flash is only true while the server is sending it
        if status == .disconnected {
            canOta = nil
            // a held jog must not outlive the connection
            control.linkLost()
        }
    }

    private func live(_ state: CellState) {
        let before = showingSavedData ? [] : robots
        cell = state
        noticeFinishedJobs(before: before, after: robots)
        stateTime = now()
        showingSavedData = false
        control.stateArrived()
        scheduleSave()
    }

    private func received(_ message: LiveMessage) {
        guard screen == .main else { return }
        switch message {
        case .settings(let payload):
            live(CellState(payload))
        case .delta(let delta):
            var next = cell
            if next.apply(delta: delta) {
                live(next)
            } else {
                Task { [weak self] in await self?.refresh() }
            }
        case .claims(let report):
            control.claimsPushed(report)
        case .canOtaProgress(let report):
            if let progress = CanOtaProgress(message: report) { canOta = progress }
        case .stopState(let latched):
            globalStopSeen(latched: latched)
        }
    }

    func globalStopSeen(latched: Bool) {
        if globalStopLatched != latched { globalStopLatched = latched }
    }

    /// Lets the robots move again after a global stop. The screen asks before; the server takes it from an administrator only.
    public func releaseGlobalStop() async {
        guard screen == .main, let client, globalStopLatched, !releasingGlobalStop, control.role == "admin" else { return }
        let mine = generation
        releasingGlobalStop = true
        defer { releasingGlobalStop = false }
        do {
            try await client.releaseStopAll()
            guard mine == generation else { return }
            globalStopSeen(latched: false)
            message = Message("globalStopReleased")
            await refresh()
        } catch {
            guard mine == generation else { return }
            message = Message("errGlobalStopRelease")
        }
    }

    private func socketRefused() {
        guard screen == .main, let client, !renewingSocket else { return }
        guard budget.tryAcquire(now: now()) else {
            dropSession(Message("errSessionEnded"))
            return
        }
        renewingSocket = true
        let mine = generation
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.renew(client)
            self.renewingSocket = false
            guard mine == self.generation, self.screen == .main else { return }
            switch outcome {
            case .renewed(let token):
                if !self.paused { self.socket.connect(address: client.address, tls: client.usesTls, token: token) }
            case .refused:
                self.dropSession(Message("errSessionEnded"))
            case .unreachable:
                // nothing was refused: the session is kept and asked again later
                self.budget.reset()
                self.retryRenewal()
            }
        }
    }

    private func retryRenewal() {
        cancelRenewRetry?()
        cancelRenewRetry = schedule(LiveSocket.maxDelay) { [weak self] in
            guard let self, !self.paused else { return }
            self.cancelRenewRetry = nil
            self.socketRefused()
        }
    }

    /// The copy is written one second after the last change, not once for every change.
    private func scheduleSave() {
        cancelSave?()
        cancelSave = schedule(1) { [weak self] in self?.flushCache() }
    }

    private func flushCache() {
        cancelSave?()
        cancelSave = nil
        guard !showingSavedData, let at = stateTime, let scope = cacheScope else { return }
        cache.save(cell.raw, scope: scope, at: at)
    }

    private func startMetrics() {
        cancelMetrics?()
        cancelMetrics = schedule(5) { [weak self] in
            Task { @MainActor in
                guard let self, self.cancelMetrics != nil else { return }
                await self.pollMetrics()
                if self.screen == .main, self.cancelMetrics != nil { self.startMetrics() }
            }
        }
    }

    /// A missed reading keeps the last one.
    public func pollMetrics() async {
        guard screen == .main, let client else { return }
        let mine = generation
        guard let json = try? await client.metrics(), mine == generation else { return }
        metrics = SystemMetrics(json: json)
    }

    // MARK: - Sign-in and sign-out

    public func login(host: String, port: String, username: String, password: String, code: String) async {
        guard !signingIn else { return }
        guard let address = ServerAddress.parse(host: host, port: port) else { message = Message("errBadAddress"); return }
        signingIn = true
        defer { signingIn = false }
        message = nil
        generation += 1
        let mine = generation
        // A server that already answered over TLS is not asked in the clear again.
        let knownTls = (savedServers + [server].compactMap { $0 }).contains { $0.address.key == address.key && $0.useTls }
        let made = makeClient(address, useTls: knownTls, transport: transport)
        do {
            let user = username.trimmingCharacters(in: .whitespaces)
            let grant = try await made.login(username: user, password: password, totp: secondFactor == .none ? nil : code)
            guard mine == generation else { return }
            made.authToken = grant.token
            bind(made)
            sessions(address).save(token: grant.token, username: user, refreshToken: grant.refreshToken, replaceRefreshToken: true, persist: rememberMe)
            logTelemetry("sign-in accepted")
            budget.reset()
            let known = savedServers.first { $0.address.key == address.key }
            let entry = SavedServer(address: address, name: known?.name ?? address.host, useTls: made.usesTls)
            server = entry
            keep(entry)
            prefs.setCodable(entry, PrefKey.server)
            prefs.set(user, PrefKey.username)
            prefs.set(true, PrefKey.firstRunDone)
            secondFactor = .none
            await enterMain()
        } catch let need as SecondFactorRequired {
            logTelemetry("sign-in needs the code of the second step")
            if let seconds = need.waitSeconds {
                secondFactor = .wait(seconds: seconds)
            } else {
                secondFactor = need.wrongCode ? .wrong : .needed
            }
        } catch TransportError.tls {
            message = Message("errTlsFailed")
        } catch let error as ApiError {
            logTelemetry("sign-in refused")
            if error.isRateLimited {
                message = Message("errLoginWait", ["seconds": String(error.retryAfter ?? TotpCode.defaultWaitSeconds)])
            } else if error.status == 401 || error.status == 403 {
                message = Message("errLoginFailed")
            } else {
                message = Message("errServerError", ["status": String(error.status)])
            }
        } catch {
            message = Message("errNoAnswer")
        }
    }

    /// Takes a server off the list, with its session.
    public func forget(_ saved: SavedServer) {
        discard(saved.address)
        savedServers.removeAll { $0.id == saved.id }
        prefs.setCodable(savedServers, PrefKey.savedServers)
        if server?.id == saved.id {
            server = nil
            prefs.set(nil, PrefKey.server)
        }
    }

    public func logout() {
        if warnBeforeLeaving() { return }
        let leaving = client
        let refresh = leaving.flatMap { sessions($0.address).refreshToken }
        dropSession()
        if let leaving, let refresh {
            Task { await leaving.logoutRemote(refresh) }
        }
    }

    /// With a STOP without confirmation, the first order to leave only says so; the second one is obeyed.
    private func warnBeforeLeaving() -> Bool {
        guard stopPending, !leaveWarned else { return false }
        leaveWarned = true
        message = Message("errStopPendingLeave")
        return true
    }

    private func dropSession(_ given: Message? = nil) {
        // a session that ends by itself never hides that a STOP has no confirmation
        let reason = given != nil && stopPending ? Message("errStopSessionEnded") : given
        logTelemetry("session closed")
        if let address = client?.address {
            // while the client still has its token
            forgetPush(address.key, client: client)
            sessions(address).clear()
            cache.clear()   // the copy belongs to that session
        }
        closeConnection()
        message = reason
        screen = .login
    }

    func renew(_ of: HydraClient) async -> Renewal {
        if let renewal, renewal.client === of { return await renewal.task.value }
        let task = Task { [weak self] () -> Renewal in
            guard let self, of === self.client else { return .refused }
            let kept = self.sessions(of.address)
            guard let refresh = kept.refreshToken, let user = kept.username else { return .refused }
            let mine = self.generation
            do {
                let grant = try await of.refresh(refresh)
                guard mine == self.generation else { return .refused }
                of.authToken = grant.token
                kept.save(token: grant.token, username: user, refreshToken: grant.refreshToken, replaceRefreshToken: false)
                return .renewed(grant.token)
            } catch let error as ApiError where error.status == 401 || error.status == 403 {
                return .refused
            } catch {
                return .unreachable
            }
        }
        renewal = (of, task)
        let outcome = await task.value
        if renewal?.client === of { renewal = nil }
        return outcome
    }

    // MARK: - Reading

    /// Reads the state of the installation (the robots, which the STOP needs if the global route is not available).
    /// A read that fails keeps what is on screen.
    public func refresh() async {
        guard screen == .main, let client else { return }
        let mine = generation
        do {
            let settings = try await client.settings()
            guard mine == generation else { return }
            live(CellState(settings))
        } catch let error as ApiError where error.isSessionProblem {
            guard mine == generation else { return }
            dropSession(Message("errSessionEnded"))
        } catch {
            // what is on screen stays; the live link says whether the server is there
        }
    }

    // MARK: - STOP

    /// Stops every robot at once. One tap, no confirmation; a second tap while one is on the way sends another.
    public func stopAll() async {
        guard showsStop, let client else { return }
        let mine = generation
        // the global STOP ends any held jog first: its own stop goes out before and together with this one, and nothing that waits leaves after it
        control.interrupt()
        control.dropAllWaiting()
        let end = background.begin()
        leaveWarned = false
        stopsInFlight += 1
        noticesTick()
        defer {
            stopsInFlight -= 1
            noticesTick()
            tellUnconfirmedInBackground()
            end()
        }
        let outcome = await GlobalStop.run(client: client, roster: roster, sequence: sequence)
        guard mine == generation else { return }
        if case .answered = outcome { logTelemetry("STOP answered") } else { logTelemetry("STOP not confirmed") }
        switch outcome {
        case .answered(let result):
            // one robot that did not confirm is a STOP without confirmation
            stopUnconfirmed = result.failedCount > 0
            stopResult = result
            control.stoppedAll(result)   // the server disarms every jog on a global stop
            var next = cell
            for entry in result.robots where entry.stopped {
                if let robotId = entry.robotId { next.markStopped(controllerId: entry.controllerId, robotId: robotId) }
            }
            cell = next
            await refresh()
        case .unconfirmed(let sessionEnded):
            if sessionEnded {
                dropSession(Message("errStopSessionEnded"))
            } else {
                stopResult = nil
                stopUnconfirmed = true
            }
        }
    }

    public func dismissStopResult() { stopResult = nil }

    // MARK: - Settings of the connection, pairing, language

    public func setTls(_ value: TlsSettings) {
        var clean = value
        if !clean.allowPlainHttp { clean.allowPlainRemote = false }
        tlsSettings = clean
        prefs.setCodable(clean, PrefKey.tls)
    }

    public func setPairing(_ on: Bool) {
        pairingEnabled = on
        prefs.set(on, PrefKey.pairing)
        if !on { pendingPairing = nil }
    }

    /// A pairing link that was pasted, scanned or opened. Nothing is read while pairing is off, and nothing is kept before the person says yes.
    public func receivePairing(_ text: String) {
        guard pairingEnabled else { return }
        switch PairingLink.parse(text) {
        case .success(let offer):
            message = nil
            pendingPairing = offer
        case .failure(let problem):
            message = Message(problem.textKey)
        }
    }

    public func confirmPairing() {
        guard let offer = pendingPairing else { return }
        pendingPairing = nil
        // a paired server is reached over TLS and must present this certificate
        // a session given before this certificate was named is not sent to it: the person signs in again
        if signedIn, client?.address.key == offer.address.key {
            if warnBeforeLeaving() {
                pendingPairing = offer
                return
            }
            dropSession()
        }
        discard(offer.address)
        setTls(tlsSettings.withPin(offer.fingerprint, for: offer.address))
        keep(SavedServer(address: offer.address, name: offer.name, useTls: true))
        prefs.set(true, PrefKey.firstRunDone)
        pairedAddress = offer.address
        if screen == .welcome { screen = .login }
    }

    public func dismissPairing() { pendingPairing = nil }

    public func setLanguage(_ code: String?) {
        chosenLanguage = code
        prefs.set(code, PrefKey.language)
    }

    // MARK: - Discovery

    /// Asks one host whether it is a HYDRA-UMC server. No session travels with the question.
    public func probe(host: String, port: Int = ServerAddress.defaultPort) async -> FoundServer? {
        let address = ServerAddress(host: host, port: port)
        let asker = makeClient(address, useTls: false, transport: discoveryTransport)
        guard let info = await asker.hydraInfo().info else { return nil }
        return FoundServer(address: address, info: info, useTls: asker.usesTls)
    }
}
