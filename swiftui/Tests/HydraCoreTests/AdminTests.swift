// HYDRA-UMC-IOS-CONTROL - the second step of the sign-in, the options of the server, the audit record, who connects, the ecosystem, the assistant and the check of the connection.
// All data is invented.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import XCTest
#if canImport(CryptoKit)
import CryptoKit
#endif
@testable import HydraCore

final class AdminRulesTests: XCTestCase {
    func testTheKeyIsShownInGroupsAndHiddenByItsLength() {
        XCTAssertEqual(TotpRules.groupedKey("ABCDEFGHIJ"), "ABCD EFGH IJ")
        XCTAssertEqual(TotpRules.maskedKey("ABCDEF"), "\u{2022}\u{2022}\u{2022}\u{2022} \u{2022}\u{2022}")
        XCTAssertEqual(TotpRules.groupedKey(""), "")
    }

    func testAnEnrolmentAndRecoveryCodesMustHaveTheShapeOfTheContract() {
        let secret = String(repeating: "ABCD2345", count: 2)
        XCTAssertNotNil(TotpRules.checkedEnrolment(secret: secret, uri: "otpauth://totp/x?secret=\(secret)"))
        XCTAssertNil(TotpRules.checkedEnrolment(secret: secret, uri: "https://example.invalid"))
        XCTAssertNil(TotpRules.checkedEnrolment(secret: "abcdefgh12345678", uri: "otpauth://totp/x"))
        XCTAssertNil(TotpRules.checkedEnrolment(secret: "ABCD", uri: "otpauth://totp/x"))
        XCTAssertEqual(TotpRules.checkedRecoveryCodes(["0a1b2-c3d4e"]), ["0a1b2-c3d4e"])
        XCTAssertNil(TotpRules.checkedRecoveryCodes([]))
        XCTAssertNil(TotpRules.checkedRecoveryCodes(["0a1b2-c3d4e", "ZZZZZ-00000"]))
        XCTAssertTrue(TotpRules.recoveryIsLow(2))
        XCTAssertFalse(TotpRules.recoveryIsLow(3))
    }

    func testARefusalIsToldApart() {
        func failure(_ status: Int?, totp: Bool = false, wait: Int? = nil, needsCode: Bool = false, message: String? = nil) -> TotpFailure {
            TotpRules.failure(status: status, totpRequired: totp, retryAfter: wait, needsCodeIfPasswordRefused: needsCode, message: message)
        }
        XCTAssertEqual(failure(nil), .network)
        XCTAssertEqual(failure(404), .unsupported)
        XCTAssertEqual(failure(403), .forbidden)
        XCTAssertEqual(failure(429, wait: 12), .wait(seconds: 12))
        XCTAssertEqual(failure(429), .wait(seconds: 30))
        XCTAssertEqual(failure(429, wait: 0), .wait(seconds: 30))
        XCTAssertEqual(failure(409), .already)
        XCTAssertEqual(failure(401, totp: true), .code)
        XCTAssertEqual(failure(401), .password)
        XCTAssertEqual(failure(401, needsCode: true, message: "Wrong code"), .code)
        XCTAssertEqual(failure(401, needsCode: true, message: "Wrong password"), .password)
        XCTAssertEqual(failure(400), .code)
        XCTAssertEqual(failure(500), .http(500))
        XCTAssertEqual(TotpFailure.wait(seconds: 9).values, ["seconds": "9"])
        XCTAssertEqual(TotpFailure.http(502).values, ["status": "502"])
        XCTAssertEqual(TotpRules.failure(of: TransportError.timeout), .network)
    }

    private func option(_ value: Bool, _ source: String) -> String { #"{"value":\#(value),"source":"\#(source)"}"# }

    private var configJson: String {
        """
        {"health":{"open":\(option(false, "default"))},"safety":{"publishGlobalStop":\(option(false, "config"))},
         "connections":{"recordAddress":\(option(false, "default"))},"camera":{"open":\(option(false, "env")),"credentialsViaEnv":\(option(true, "default"))},
         "websocket":{"allowQueryToken":\(option(false, "default"))},"logging":{"redactSecrets":\(option(true, "default"))},
         "voice":{"requireSignature":\(option(true, "config"))}}
        """
    }

    func testTheOptionsOfTheServerAreReadTolerantly() throws {
        let options = try XCTUnwrap(ServerSecurity.parse(Data(configJson.utf8)))
        XCTAssertEqual(options.healthOpen, ServerOption(value: false, source: .standard))
        XCTAssertEqual(options.cameraOpen?.locked, true)
        XCTAssertNil(options.newInstallTls)
        XCTAssertFalse(options.isEmpty)
        // an option the server does not report keeps its protective value
        let values = options.toValues()
        XCTAssertTrue(values.newInstallTls)
        XCTAssertTrue(values.logRedaction)
        XCTAssertFalse(values.healthOpen)
        XCTAssertTrue(try XCTUnwrap(ServerSecurity.parse(Data("{}".utf8))).isEmpty)
        XCTAssertNil(ServerSecurity.parse(Data("[1]".utf8)))
        XCTAssertNil(ServerSecurity.parse(Data("no".utf8)))
        // a value that is not a boolean or has an unknown source is not an option
        let bad = try XCTUnwrap(ServerSecurity.parse(Data(#"{"health":{"open":{"value":1,"source":"config"}},"logging":{"redactSecrets":{"value":true,"source":"x"}}}"#.utf8)))
        XCTAssertTrue(bad.isEmpty)
    }

    func testOnlyWhatChangedAndIsNotLockedIsSent() throws {
        let current = try XCTUnwrap(ServerSecurity.parse(Data(configJson.utf8)))
        var next = current.toValues()
        XCTAssertNil(ServerSecurity.patch(current: current, next: next))
        next.healthOpen = true
        next.cameraOpen = true        // fixed by the environment of the server
        next.newInstallTls = false    // the server does not report it
        next.logRedaction = false
        let patch = try XCTUnwrap(ServerSecurity.patch(current: current, next: next))
        let text = String(decoding: HydraClient.json(patch), as: UTF8.self)
        XCTAssertEqual(text, #"{"health":{"open":true},"logging":{"redactSecrets":false}}"#)
    }

    func testOnlyAChangeThatLowersTheProtectionIsAskedAbout() throws {
        let current = try XCTUnwrap(ServerSecurity.parse(Data(configJson.utf8)))
        var next = current.toValues()
        XCTAssertEqual(ServerSecurity.lowerings(current: current, next: next), [])
        next.publishGlobalStop = true     // the announcement of the stop is the safe direction
        next.voiceSignature = false
        next.healthOpen = true
        next.cameraOpen = true            // locked
        next.newInstallTls = false        // not reported
        XCTAssertEqual(ServerSecurity.lowerings(current: current, next: next), [.healthOpen, .voiceSignatureOff])
        // going back to the protective side never asks
        var opened = current
        opened.healthOpen = ServerOption(value: true, source: .config)
        XCTAssertEqual(ServerSecurity.lowerings(current: opened, next: opened.toValues().withHealth(false)), [])
        for lowering in ProtectionLowering.allCases { XCTAssertFalse(lowering.textKey.isEmpty) }
    }

    private let manifestOff = #"{"updateManifest":{"flashEnabled":{"value":false,"source":"default"},"trustedKeysFile":{"configured":false}}}"#

    func testTheFlashWithAManifestIsReadOffByDefaultAndAnOlderServerDoesNotShowIt() throws {
        let options = try XCTUnwrap(ServerSecurity.parse(Data(manifestOff.utf8)))
        XCTAssertEqual(options.manifestFlash, ServerOption(value: false, source: .standard))
        XCTAssertFalse(options.isEmpty)
        XCTAssertFalse(options.toValues().manifestFlash)
        let old = try XCTUnwrap(ServerSecurity.parse(Data(configJson.utf8)))
        XCTAssertNil(old.manifestFlash)
        var next = old.toValues()
        XCTAssertFalse(next.manifestFlash)
        next.manifestFlash = true
        XCTAssertNil(ServerSecurity.patch(current: old, next: next))
        XCTAssertEqual(ServerSecurity.lowerings(current: old, next: next), [])
        let wrong = try XCTUnwrap(ServerSecurity.parse(Data(#"{"updateManifest":{"flashEnabled":{"value":"yes","source":"default"}}}"#.utf8)))
        XCTAssertNil(wrong.manifestFlash)
    }

    func testTurningTheFlashWithAManifestOnSendsTheConfirmationAndAsksFirst() throws {
        let current = try XCTUnwrap(ServerSecurity.parse(Data(manifestOff.utf8)))
        var next = current.toValues()
        next.manifestFlash = true
        let patch = try XCTUnwrap(ServerSecurity.patch(current: current, next: next))
        XCTAssertEqual(String(decoding: HydraClient.json(patch), as: UTF8.self), #"{"updateManifest":{"confirm":true,"flashEnabled":true}}"#)
        XCTAssertEqual(ServerSecurity.lowerings(current: current, next: next), [.manifestFlashOn])
        XCTAssertEqual(ProtectionLowering.manifestFlashOn.textKey, "serverOptionsConfirmManifestFlash")
    }

    func testTurningTheFlashWithAManifestOffSendsNoConfirmationAndDoesNotAsk() throws {
        let on = try XCTUnwrap(ServerSecurity.parse(Data(#"{"updateManifest":{"flashEnabled":{"value":true,"source":"config"}}}"#.utf8)))
        var next = on.toValues()
        XCTAssertTrue(next.manifestFlash)
        next.manifestFlash = false
        let patch = try XCTUnwrap(ServerSecurity.patch(current: on, next: next))
        XCTAssertEqual(String(decoding: HydraClient.json(patch), as: UTF8.self), #"{"updateManifest":{"flashEnabled":false}}"#)
        XCTAssertEqual(ServerSecurity.lowerings(current: on, next: next), [])
    }

    func testTheFlashWithAManifestIsNeitherSentNorAskedAboutWhenUntouchedOrFixedByTheServerEnvironment() throws {
        let current = try XCTUnwrap(ServerSecurity.parse(Data(manifestOff.utf8)))
        XCTAssertNil(ServerSecurity.patch(current: current, next: current.toValues()))
        let fixed = try XCTUnwrap(ServerSecurity.parse(Data(#"{"updateManifest":{"flashEnabled":{"value":true,"source":"env"}}}"#.utf8)))
        XCTAssertEqual(fixed.manifestFlash?.locked, true)
        var next = fixed.toValues()
        next.manifestFlash = false
        XCTAssertNil(ServerSecurity.patch(current: fixed, next: next))
        XCTAssertEqual(ServerSecurity.lowerings(current: fixed, next: next), [])
        // another change in the same save never carries the confirmation of this switch
        var other = current.toValues()
        other.healthOpen = true
        let both = try XCTUnwrap(ServerSecurity.parse(Data(#"{"health":{"open":{"value":false,"source":"default"}},"updateManifest":{"flashEnabled":{"value":false,"source":"default"}}}"#.utf8)))
        let patch = try XCTUnwrap(ServerSecurity.patch(current: both, next: other))
        XCTAssertEqual(String(decoding: HydraClient.json(patch), as: UTF8.self), #"{"health":{"open":true}}"#)
    }

    // MARK: - Audit

    /// A line as the server writes it: the hash is that of the text without its last key.
    private func line(_ seq: Int, prev: String, detail: String = #"{"note":"a } and a ] and a \" inside"}"#, tamper: Bool = false) -> (text: String, hash: String) {
        let body = #"{"seq":\#(seq),"ts":"2026-01-01T00:00:0\#(seq)Z","type":"claim","outcome":"ok","username":"operator","robotId":2,"detail":\#(detail),"prev":"\#(prev)"}"#
        let hash = SHA256.hash(data: Data(body.utf8)).map { String(format: "%02x", $0) }.joined()
        let shown = tamper ? body.replacingOccurrences(of: "operator", with: "intruder") : body
        return (String(shown.dropLast()) + #","hash":"\#(hash)"}"#, hash)
    }

    private func record(_ lines: [String], extra: String = "") -> Data {
        Data(#"{"enabled":true,"lockedOff":false,\#(extra)"entries":[\#(lines.joined(separator: ","))]}"#.utf8)
    }

    func testAChainOfLinesIsReadAndItsHashesAreChecked() {
        let zero = String(repeating: "0", count: 64)
        let first = line(1, prev: zero)
        let second = line(2, prev: first.hash)
        let third = line(3, prev: second.hash)
        let read = AuditRecord.parse(record([first.text, second.text, third.text]))
        XCTAssertEqual(read.lines.map(\.seq), [1, 2, 3])
        XCTAssertEqual(read.lines[0].username, "operator")
        XCTAssertEqual(read.lines[0].robotId, 2)
        XCTAssertTrue(read.lines[0].detail.hasPrefix("note="))
        XCTAssertEqual(read.lines.map(\.hashed), read.lines.map { $0.hash })
        XCTAssertEqual(AuditRecord.checkChain(read.lines), ChainCheck(ok: true, checked: 3, links: 2, gaps: 0))
    }

    func testAChangedLineAndABrokenLinkAreFound() {
        let zero = String(repeating: "0", count: 64)
        let first = line(1, prev: zero)
        let second = line(2, prev: first.hash, tamper: true)
        let changed = AuditRecord.checkChain(AuditRecord.parse(record([first.text, second.text])).lines)
        XCTAssertFalse(changed.ok)
        XCTAssertEqual(changed.reason, "changed")
        XCTAssertEqual(changed.brokenAtSeq, 2)
        let wrong = line(2, prev: String(repeating: "1", count: 64))
        let linked = AuditRecord.checkChain(AuditRecord.parse(record([first.text, wrong.text])).lines)
        XCTAssertFalse(linked.ok)
        XCTAssertEqual(linked.reason, "link")
        // lines that are not neighbours are counted, not compared
        let far = line(3, prev: String(repeating: "2", count: 64))
        let gap = AuditRecord.checkChain(AuditRecord.parse(record([first.text, far.text])).lines)
        XCTAssertTrue(gap.ok)
        XCTAssertEqual(gap.gaps, 1)
    }

    func testTheVerdictOfTheServerAndTheLockedOffRecordAreRead() {
        let zero = String(repeating: "0", count: 64)
        let read = AuditRecord.parse(record([line(1, prev: zero).text], extra: #""verification":{"ok":false,"entries":4,"brokenAtSeq":3,"reason":"hash"},"#))
        XCTAssertEqual(read.verification, AuditVerdict(ok: false, entries: 4, brokenAtSeq: 3, reason: "hash"))
        let off = AuditRecord.parse(Data(#"{"enabled":false,"lockedOff":true,"entries":[]}"#.utf8))
        XCTAssertFalse(off.enabled)
        XCTAssertTrue(off.lockedOff)
        XCTAssertEqual(off.lines, [])
        XCTAssertEqual(AuditRecord.parse(Data("no".utf8)).lines, [])
    }

    func testTheQueryOfTheAuditRecordIsClosed() {
        XCTAssertEqual(AuditRecord.query(), "")
        XCTAssertEqual(AuditRecord.query(limit: 5000, type: "stop-all", robotId: 3, verify: true), "?limit=1000&type=stop-all&robotId=3&verify=1")
        XCTAssertEqual(AuditRecord.query(limit: 0, type: "anything"), "?limit=1")
        for type in AuditRecord.types { XCTAssertNotNil(AuditRecord.typeKey(type)) }
        XCTAssertNil(AuditRecord.typeKey("x"))
        XCTAssertEqual(AuditRecord.outcomeKey("refused"), "auditOutcomeRefused")
    }

    // MARK: - Connections, ecosystem, assistant

    func testTheClientsAndEventsAreReadAndSorted() {
        let rows: [[String: Any]] = [
            ["id": "0123456789abcdef", "kind": "ios", "user": "operator", "app_version": "0.0.1", "origin": "local", "two_factor": true,
             "first_seen_utc": "2026-01-01T00:00:00.000Z", "last_seen_utc": "2026-01-02T00:00:00Z", "active_sessions": 2, "logins_ok": 5, "logins_failed": 1],
            ["id": "fedcba9876543210", "kind": "robot-x", "first_seen_utc": "2026-01-01T00:00:00Z", "last_seen_utc": "2026-01-03T00:00:00.5Z"],
            ["id": "bad", "first_seen_utc": "2026-01-01T00:00:00Z", "last_seen_utc": "2026-01-03T00:00:00Z"],
            ["id": "0000000000000000", "first_seen_utc": "yesterday", "last_seen_utc": "2026-01-03T00:00:00Z"],
        ]
        let clients = ConnectionHistory.parseClients(["clients": rows])
        XCTAssertEqual(clients.map(\.id), ["fedcba9876543210", "0123456789abcdef"])
        XCTAssertEqual(clients[0].kind, "other")
        XCTAssertEqual(clients[1].origin, "local")
        XCTAssertEqual(clients[1].activeSessions, 2)
        XCTAssertEqual(clients[1].twoFactor, true)
        let eventRows: [[String: Any]] = [
            ["id": 4, "at_utc": "2026-01-01T00:00:00Z", "action": "login_failed", "client_kind": "ios"],
            ["id": 7, "at_utc": "2026-01-01T00:00:01Z", "action": "logout"],
            ["id": 9, "at_utc": "2026-01-01T00:00:01Z", "action": "unknown"],
            ["id": 0, "at_utc": "2026-01-01T00:00:01Z", "action": "login"],
        ]
        let events = ConnectionHistory.parseEvents(["events": eventRows])
        XCTAssertEqual(events.map(\.id), [7, 4])
        XCTAssertTrue(events[1].isFailure)
        XCTAssertFalse(events[0].isFailure)
        XCTAssertEqual(ConnectionHistory.parseClients([:]), [])
    }

    func testHowLongAgoIsShortEnoughForALine() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func ago(_ seconds: Double) -> (Int, String) { let value = ConnectionHistory.ago(now.addingTimeInterval(-seconds), now: now); return (value.count, value.key) }
        XCTAssertTrue(ago(30) == (30, "connectionsAgoSeconds"))
        XCTAssertTrue(ago(120) == (2, "connectionsAgoMinutes"))
        XCTAssertTrue(ago(7200) == (2, "connectionsAgoHours"))
        XCTAssertTrue(ago(3 * 86_400) == (3, "connectionsAgoDays"))
        XCTAssertTrue(ago(-50) == (0, "connectionsAgoSeconds"))
        XCTAssertEqual(ConnectionHistory.kindKey("ios"), "connectionsKindIos")
        XCTAssertNil(ConnectionHistory.kindKey("other"))
        XCTAssertEqual(ConnectionHistory.actionKey("logout"), "connectionsActionLogout")
    }

    func testTheEcosystemIsGroupedByFamilyInTheOrderItComes() {
        let rows: [[String: Any]] = [
            ["name": "HYDRA-UMC-SERVER", "family": "server", "role": "api", "stack": "node", "version": "1.2.3", "servicePort": 3000, "live": true, "maturity": "established"],
            ["name": "HYDRA-UMC-STUDIO", "family": "studio", "servicePort": 70000],
            ["name": "HYDRA-UMC-DOCS", "family": "server"],
            ["name": "  "],
            ["role": "no name"],
        ]
        let status = EcosystemStatus(json: ["available": true, "projects": rows])
        XCTAssertTrue(status.available)
        XCTAssertEqual(status.projects.count, 3)
        XCTAssertEqual(status.byFamily.map(\.family), ["server", "studio"])
        XCTAssertEqual(status.byFamily[0].projects.map(\.name), ["HYDRA-UMC-SERVER", "HYDRA-UMC-DOCS"])
        XCTAssertEqual(status.projects[0].detail, "api \u{00b7} node \u{00b7} v1.2.3")
        XCTAssertNil(status.projects[1].servicePort)
        XCTAssertEqual(EcosystemStatus(json: [:]), EcosystemStatus.unavailable)
        XCTAssertFalse(EcosystemStatus(json: ["available": "yes"]).available)
    }

    func testTheReplyOfTheAssistantMustHaveTheShapeOfTheContract() {
        let good: [String: Any] = ["type": "assistant_reply", "requestId": "r1", "text": "Hello", "level": "info", "speak": false, "requiresConfirmation": true]
        XCTAssertEqual(AssistantReply(json: good)?.text, "Hello")
        XCTAssertEqual(AssistantReply(json: good)?.requiresConfirmation, true)
        var wrongType = good
        wrongType["type"] = "command"
        XCTAssertNil(AssistantReply(json: wrongType))
        var missing = good
        missing["speak"] = nil
        XCTAssertNil(AssistantReply(json: missing))
    }

    func testTheCheckOfTheConnectionSumsTheProbes() {
        let none = ConnectionDiagnosis.summarize([InfoProbe(), InfoProbe()])
        XCTAssertNil(none.averageMs)
        XCTAssertEqual(none.lost, 2)
        XCTAssertEqual(none.link, .lost)
        let fine = ConnectionDiagnosis.summarize([InfoProbe(milliseconds: 20), InfoProbe(milliseconds: 40), InfoProbe()])
        XCTAssertEqual(fine.averageMs, 30)
        XCTAssertEqual(fine.lost, 1)
        for level in [LinkLevel.unknown, .good, .poor, .bad, .lost] { XCTAssertFalse(ConnectionDiagnosis.linkKey(level).isEmpty) }
        for mode in [TrustMode.plain, .pinned, .customAuthority, .system] { XCTAssertFalse(ConnectionDiagnosis.trustKey(mode).isEmpty) }
    }

    func testTheReportOfTheCheckListsEveryFact() {
        let diagnosis = ConnectionDiagnosis(address: "host:3000", trust: .pinned, fingerprint: String(repeating: "ab", count: 32), apiVersion: 2, serverVersion: "1.0.0", client: "ios/0.0.1",
                                            averageMs: 12, lost: 1, probes: 5, link: .good, liveLink: true, savedData: true)
        let text = diagnosis.report { key, values in values.isEmpty ? key : key + "(" + values.map { "\($0.key)=\($0.value)" }.joined() + ")" }
        for expected in ["host:3000", "diagTrust: diagTrustPinned", "diagFingerprint: AB:AB", "diagServerApi: 2", "diagServerApp: 1.0.0", "diagClient: ios/0.0.1",
                         "diagLatency: 12 ms", "diagProbesLost(count=1)", "diagLink: diagLinkGood", "diagWebsocket: on", "diagSavedData"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
    }

    func testAnOldSavedTlsSettingStillReads() throws {
        let old = Data(#"{"allowPlainHttp":true,"allowPlainRemote":false,"pins":{"a:1":"x"}}"#.utf8)
        let read = try JSONDecoder().decode(TlsSettings.self, from: old)
        XCTAssertTrue(read.allowPlainHttp)
        XCTAssertFalse(read.allowPlainWithPin)
        XCTAssertEqual(read.customCas, [:])
        let again = try JSONDecoder().decode(TlsSettings.self, from: JSONEncoder().encode(read))
        XCTAssertEqual(again, read)
    }
}

private func pathOf(_ request: HttpRequest) -> String { URL(string: request.url)?.path ?? "" }

private extension ServerSecurityValues {
    func withHealth(_ on: Bool) -> ServerSecurityValues {
        var copy = self
        copy.healthOpen = on
        return copy
    }
}

@MainActor
final class AdminClientTests: XCTestCase {
    private func makeRig(_ extra: @escaping @Sendable (HttpRequest) -> HttpResponse?) -> Rig {
        Rig { request in
            if let answer = extra(request) { return answer }
            return try await healthy(request)
        }
    }

    func testTheStatusOfTheSecondStepIsRead() async throws {
        let rig = makeRig { request in
            pathOf(request) == "/api/totp/status" ? reply(200, #"{"enabled":true,"recoveryLeft":1}"#) : nil
        }
        await rig.signIn()
        let status = try await XCTUnwrap(rig.controller.adminClient).totpStatus()
        XCTAssertEqual(status, TotpStatus(enabled: true, recoveryLeft: 1))
    }

    func testAnAnswerWithoutTheShapeIsANetworkFailure() async throws {
        let rig = makeRig { request in
            pathOf(request) == "/api/totp/begin" ? reply(200, #"{"secret":"short","uri":"otpauth://totp/x"}"#) : nil
        }
        await rig.signIn()
        do {
            _ = try await XCTUnwrap(rig.controller.adminClient).totpBegin(password: "sample-pass")
            XCTFail("a key of another shape must be refused")
        } catch let error as TotpError {
            XCTAssertEqual(error.failure, .network)
        }
    }

    func testTheKeyAndTheRecoveryCodesComeBackAsGiven() async throws {
        let secret = "ABCDEFGH23456723"
        let rig = makeRig { request in
            switch pathOf(request) {
            case "/api/totp/begin": return reply(200, #"{"secret":"\#(secret)","uri":"otpauth://totp/demo?secret=\#(secret)"}"#)
            case "/api/totp/confirm": return reply(200, #"{"recoveryCodes":["0a1b2-c3d4e","11111-22222"]}"#)
            default: return nil
            }
        }
        await rig.signIn()
        let client = try XCTUnwrap(rig.controller.adminClient)
        let enrolment = try await client.totpBegin(password: "sample-pass")
        XCTAssertEqual(enrolment.secret, secret)
        let codes = try await client.totpConfirm(code: "123 456")
        XCTAssertEqual(codes, ["0a1b2-c3d4e", "11111-22222"])
        let sent = rig.transport.requests.first { pathOf($0) == "/api/totp/confirm" }
        XCTAssertEqual(String(decoding: sent?.body ?? Data(), as: UTF8.self), #"{"code":"123456"}"#)
    }

    func testAWrongPasswordAndAWaitAreToldApart() async throws {
        let rig = makeRig { request in
            switch pathOf(request) {
            case "/api/totp/disable": return reply(401, #"{"error":"Wrong password"}"#)
            case "/api/totp/recovery-codes": return reply(429, #"{"error":"slow down"}"#, headers: ["retry-after": "12"])
            case "/api/refresh": return reply(401)
            default: return nil
            }
        }
        await rig.signIn()
        let client = try XCTUnwrap(rig.controller.adminClient)
        do {
            try await client.totpDisable(password: "x", code: "123456")
            XCTFail("a refusal must be thrown")
        } catch let error as TotpError {
            XCTAssertEqual(error.failure, .password)
        }
        do {
            _ = try await client.totpNewRecoveryCodes(password: "x", code: "123456")
            XCTFail("a refusal must be thrown")
        } catch let error as TotpError {
            XCTAssertEqual(error.failure, .wait(seconds: 12))
        }
    }

    func testTheOptionsAreSavedWithAPutOfWhatChanged() async throws {
        let rig = makeRig { request in
            guard pathOf(request) == "/api/admin/server-config" else { return nil }
            return reply(200, request.method == "GET" ? #"{"health":{"open":{"value":false,"source":"default"}}}"# : #"{"health":{"open":{"value":true,"source":"config"}}}"#)
        }
        await rig.signIn()
        let client = try XCTUnwrap(rig.controller.adminClient)
        let current = try await client.serverConfig()
        var next = current.toValues()
        next.healthOpen = true
        let patch = try XCTUnwrap(ServerSecurity.patch(current: current, next: next))
        let saved = try await client.saveServerConfig(patch)
        XCTAssertEqual(saved.healthOpen?.value, true)
        let put = rig.transport.requests.last { pathOf($0) == "/api/admin/server-config" }
        XCTAssertEqual(put?.method, "PUT")
        XCTAssertEqual(String(decoding: put?.body ?? Data(), as: UTF8.self), #"{"health":{"open":true}}"#)
    }

    func testTheAuditRecordIsCheckedOnTheTextTheServerSent() async throws {
        let first = #"{"seq":1,"type":"stop-all","prev":"0"}"#
        let hash = SHA256.hash(data: Data(first.utf8)).map { String(format: "%02x", $0) }.joined()
        let line = String(first.dropLast()) + #","hash":"\#(hash)"}"#
        let rig = makeRig { request in
            pathOf(request) == "/api/audit" ? reply(200, #"{"entries":[\#(line)]}"#) : nil
        }
        await rig.signIn()
        let read = try await XCTUnwrap(rig.controller.adminClient).audit(query: AuditRecord.query(limit: 50, verify: true))
        XCTAssertEqual(read.lines.count, 1)
        XCTAssertTrue(AuditRecord.checkChain(read.lines).ok)
        XCTAssertEqual(rig.transport.requests.last { pathOf($0) == "/api/audit" }?.url.hasSuffix("/api/audit?limit=50&verify=1"), true)
    }

    func testTheAssistantAnswersWithTextOnly() async throws {
        let rig = makeRig { request in
            pathOf(request) == "/api/voice/turn"
                ? reply(200, #"{"type":"assistant_reply","requestId":"q1","text":"All quiet","level":"info","speak":true,"requiresConfirmation":false}"#) : nil
        }
        await rig.signIn()
        let answer = try await XCTUnwrap(rig.controller.adminClient).voiceTurn("status", locale: "en", requestId: "q1")
        XCTAssertEqual(answer.text, "All quiet")
        let sent = rig.transport.requests.last { pathOf($0) == "/api/voice/turn" }
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(sent?.body)) as? [String: Any])
        XCTAssertEqual(body["type"] as? String, "voice_turn")
        XCTAssertEqual(body["transcript"] as? String, "status")
    }

    func testTheCheckOfTheConnectionNeedsASessionAndNamesNobody() async throws {
        let rig = makeRig { request in
            pathOf(request) == "/api/hydra-info" ? reply(200, #"{"remoteApiVersion":2,"version":"1.4.0"}"#) : nil
        }
        let before = await rig.controller.diagnoseConnection(probes: 2)
        XCTAssertNil(before)
        await rig.signIn()
        let result = await rig.controller.diagnoseConnection(probes: 3)
        let found = try XCTUnwrap(result)
        XCTAssertEqual(found.apiVersion, 2)
        XCTAssertEqual(found.serverVersion, "1.4.0")
        XCTAssertEqual(found.probes, 3)
        XCTAssertEqual(found.lost, 0)
        XCTAssertEqual(found.trust, .system)
        XCTAssertEqual(found.client, "ios/0.0.1")
    }

    func testTheLogOfTheSessionKeepsTheLastLinesAndNoSecrets() async {
        let rig = Rig()
        await rig.signIn()
        XCTAssertTrue(rig.controller.telemetry.contains { $0.text == "sign-in accepted" })
        for index in 0..<(HydraController.telemetryLimit + 20) { rig.controller.logTelemetry("line \(index)") }
        XCTAssertEqual(rig.controller.telemetry.count, HydraController.telemetryLimit)
        XCTAssertEqual(rig.controller.telemetry.last?.text, "line \(HydraController.telemetryLimit + 19)")
        XCTAssertFalse(rig.controller.telemetry.contains { $0.text.contains("sample-pass") || $0.text.contains("192.168") })
        rig.controller.clearTelemetry()
        XCTAssertEqual(rig.controller.telemetry, [])
    }

    func testAnAuthorityIsKeptOnlyAsOneCertificateInDate() async {
        func shell(from: String, to: String) -> Data {
            func element(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] { [tag, UInt8(content.count)] + content }
            let validity = element(0x30, element(0x17, Array(from.utf8)) + element(0x17, Array(to.utf8)))
            let tbs = element(0x30, element(0xa0, element(0x02, [2])) + element(0x02, [1]) + element(0x30, []) + element(0x30, []) + validity)
            return Data(element(0x30, tbs))
        }
        func pem(_ der: Data) -> String { "-----BEGIN CERTIFICATE-----\n" + der.base64EncodedString() + "\n-----END CERTIFICATE-----" }
        let inDate = Date(timeIntervalSince1970: 1_780_000_000)
        // part of this test reads the real clock, so the end of the window has to stay far ahead
        let good = pem(shell(from: "260101000000Z", to: "491231235959Z"))
        XCTAssertNotNil(CertificateAuthority.der(fromPem: good, now: inDate))
        XCTAssertNil(CertificateAuthority.der(fromPem: pem(shell(from: "200101000000Z", to: "210101000000Z")), now: inDate))
        XCTAssertNil(CertificateAuthority.der(fromPem: good + "\n" + good, now: inDate))
        XCTAssertNil(CertificateAuthority.der(fromPem: "not a certificate", now: inDate))
        XCTAssertNil(CertificateAuthority.der(fromPem: "-----BEGIN CERTIFICATE-----\n!!!\n-----END CERTIFICATE-----", now: inDate))
        let address = ServerAddress(host: "192.168.1.50", port: 3000)
        let settings = TlsSettings().withCa(good, for: address)
        XCTAssertEqual(settings?.customCa(for: address), good)
        XCTAssertNil(TlsSettings().withCa("garbage", for: address))
        XCTAssertNil(settings?.withCa("  ", for: address)?.customCa(for: address))
    }
}

/// A store that can be told to keep things behind the biometric lock, or to fail at it.
final class StrictSecrets: SecretStore {
    var strict = false
    var failsToChange = false
    private var values: [String: String] = [:]

    func write(_ key: String, _ value: String) throws { values[key] = value }
    func read(_ key: String) throws -> String? { values[key] }
    func delete(_ key: String) throws { values[key] = nil }
    func deleteAll() throws { values = [:] }
    func setStrict(_ on: Bool) throws {
        if failsToChange { throw MemorySecrets.Failure() }
        strict = on
    }
}

@MainActor
final class AccountSwitchTests: XCTestCase {
    private func controller(_ secrets: StrictSecrets, auth: FakeAuth = FakeAuth(), prefs: MemoryPrefs = MemoryPrefs()) -> HydraController {
        let transport = FakeTransport(healthy)
        prefs.values[PrefKey.rememberMe] = "1"
        return HydraController(transport: transport, discoveryTransport: transport, secrets: secrets, prefs: prefs, auth: auth, appVersion: "0.0.1",
                               sockets: FakeSockets(), cache: MemoryCache())
    }

    func testTheStrictLockChangesTheStoreOnlyAfterTheBiometricCheck() async {
        let secrets = StrictSecrets()
        let auth = FakeAuth()
        let prefs = MemoryPrefs()
        let app = controller(secrets, auth: auth, prefs: prefs)
        XCTAssertFalse(app.strictBiometric)
        await app.setStrictBiometric(true, reason: "test")
        XCTAssertTrue(secrets.strict)
        XCTAssertTrue(app.strictBiometric)
        XCTAssertEqual(auth.asked, 1)
        XCTAssertNil(app.message)
        await app.setStrictBiometric(true, reason: "test")   // already on: nothing to ask
        XCTAssertEqual(auth.asked, 1)
        await app.setStrictBiometric(false, reason: "test")
        XCTAssertFalse(secrets.strict)
        XCTAssertFalse(app.strictBiometric)
    }

    func testAFailedCheckOrAFailedStoreLeavesTheLockAsItWas() async {
        let secrets = StrictSecrets()
        let auth = FakeAuth()
        auth.succeeds = false
        let app = controller(secrets, auth: auth)
        await app.setStrictBiometric(true, reason: "test")
        XCTAssertFalse(secrets.strict)
        XCTAssertFalse(app.strictBiometric)
        XCTAssertEqual(app.message, Message("biometricAuthFailed"))
        auth.succeeds = true
        secrets.failsToChange = true
        await app.setStrictBiometric(true, reason: "test")
        XCTAssertFalse(app.strictBiometric)
        XCTAssertEqual(app.message, Message("settingsStrongBiometricFailed"))
        auth.isAvailable = false
        secrets.failsToChange = false
        await app.setStrictBiometric(true, reason: "test")
        XCTAssertFalse(secrets.strict)
        XCTAssertEqual(app.message, Message("settingsStrongBiometricFailed"))
    }

    func testDictationAndItsOnlineWayStartOffAndOnlineFollowsTheSwitch() async {
        let prefs = MemoryPrefs()
        let app = controller(StrictSecrets(), prefs: prefs)
        XCTAssertFalse(app.dictationEnabled)
        XCTAssertFalse(app.dictationOnline)
        app.dictationEnabled = true
        app.dictationOnline = true
        XCTAssertTrue(controller(StrictSecrets(), prefs: prefs).dictationOnline)
        app.dictationEnabled = false
        XCTAssertFalse(app.dictationOnline)
        XCTAssertFalse(controller(StrictSecrets(), prefs: prefs).dictationOnline)
    }
}
