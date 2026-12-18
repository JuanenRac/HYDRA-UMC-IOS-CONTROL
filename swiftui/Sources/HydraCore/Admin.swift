// HYDRA-UMC-IOS-CONTROL - the pages of the account and of the administration: the second sign-in step, the access options of the server, the audit record,
// who connects, the ecosystem, the assistant and the check of the connection. The rules of the published app, without a screen.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D). GPL-3.0-or-later.
import Foundation
import CryptoKit

// MARK: - Why a read did not work

public extension ReadingProblem {
    /// The text of a failure of a page: `prefix` is `audit`, `connections` or `serverOptions`. A page without a word for a refusal says "other".
    func textKey(_ prefix: String, hasForbidden: Bool) -> String {
        switch self {
        case .off: return prefix + "FailureUnavailable"
        case .forbidden: return hasForbidden ? prefix + "FailureForbidden" : prefix + "FailureOther"
        case .session: return prefix + "FailureSession"
        case .unavailable: return prefix + "FailureOther"
        case .network: return prefix + "FailureNetwork"
        }
    }
}

// MARK: - Second step of the sign-in

/// Why a call of the second factor did not work, in terms a screen can translate.
public enum TotpFailure: Equatable, Sendable {
    /// The server has no such route.
    case unsupported
    case password
    case code
    case wait(seconds: Int)
    /// The second factor is already on.
    case already
    case forbidden
    case http(Int)
    /// The server could not be reached or its answer did not have the shape of the contract.
    case network

    public var textKey: String {
        switch self {
        case .unsupported: return "totpErrorUnsupported"
        case .password: return "totpErrorPassword"
        case .code: return "totpErrorCode"
        case .wait: return "totpErrorWait"
        case .already: return "totpErrorAlready"
        case .forbidden: return "totpErrorForbidden"
        case .http: return "totpErrorHttp"
        case .network: return "totpErrorNetwork"
        }
    }

    public var values: [String: String] {
        switch self {
        case .wait(let seconds): return ["seconds": String(seconds)]
        case .http(let status): return ["status": String(status)]
        default: return [:]
        }
    }
}

public struct TotpError: Error, Equatable {
    public var failure: TotpFailure
    public init(_ failure: TotpFailure) { self.failure = failure }
}

public struct TotpStatus: Equatable, Sendable {
    public var enabled: Bool
    public var recoveryLeft: Int
}

public struct TotpEnrolment: Equatable, Sendable {
    public var secret: String
    public var uri: String
}

public enum TotpRules {
    /// From this many recovery codes left down, the screen warns and offers new ones.
    public static let recoveryLow = 2
    public static let defaultWaitSeconds = 30

    public static func recoveryIsLow(_ left: Int) -> Bool { left <= recoveryLow }

    /// The key in groups of four letters, easier to read and type.
    public static func groupedKey(_ secret: String) -> String {
        stride(from: 0, to: secret.count, by: 4).map { start in
            let from = secret.index(secret.startIndex, offsetBy: start)
            let to = secret.index(from, offsetBy: min(4, secret.count - start))
            return String(secret[from..<to])
        }.joined(separator: " ")
    }

    /// The key hidden but for its length, for a screen that is not showing it.
    public static func maskedKey(_ secret: String) -> String { groupedKey(String(repeating: "\u{2022}", count: secret.count)) }

    /// The enrolment as the screen may draw it, or nil when its key or its address is not what the server contract describes.
    public static func checkedEnrolment(secret: String, uri: String) -> TotpEnrolment? {
        guard HostRules.matches(secret, "^[A-Z2-7]{16,128}$"), uri.hasPrefix("otpauth://totp/") else { return nil }
        return TotpEnrolment(secret: secret, uri: uri)
    }

    /// The recovery codes as the screen may draw them, or nil when the list is empty or one is not of the form the server makes.
    public static func checkedRecoveryCodes(_ codes: [String]) -> [String]? {
        guard !codes.isEmpty, codes.allSatisfy({ HostRules.matches($0, "^[0-9a-f]{5}-[0-9a-f]{5}$") }) else { return nil }
        return codes
    }

    /// `needsCodeIfPasswordRefused`: the password was checked before the code (turning it off, new recovery codes), so a 401 that says "code" is the code.
    public static func failure(status: Int?, totpRequired: Bool, retryAfter: Int?, needsCodeIfPasswordRefused: Bool = false, message: String? = nil) -> TotpFailure {
        guard let status else { return .network }
        switch status {
        case 404: return .unsupported
        case 403: return .forbidden
        case 429: return .wait(seconds: (retryAfter ?? 0) > 0 ? retryAfter! : defaultWaitSeconds)
        case 409: return .already
        case 401:
            if totpRequired { return .code }
            if needsCodeIfPasswordRefused, (message ?? "").lowercased().contains("code") { return .code }
            return .password
        case 400: return .code
        default: return .http(status)
        }
    }

    public static func failure(of error: Error, needsCodeIfPasswordRefused: Bool = false) -> TotpFailure {
        if let known = error as? TotpError { return known.failure }
        guard let api = error as? ApiError else { return .network }
        return failure(status: api.status, totpRequired: api.totpRequired, retryAfter: api.retryAfter, needsCodeIfPasswordRefused: needsCodeIfPasswordRefused, message: api.message)
    }
}

public extension HydraClient {
    private func totpCall<T>(needsCode: Bool = false, _ call: () async throws -> T) async throws -> T {
        do {
            return try await call()
        } catch let error as TotpError {
            throw error
        } catch {
            throw TotpError(TotpRules.failure(of: error, needsCodeIfPasswordRefused: needsCode))
        }
    }

    private func codes(_ body: [String: Any]) throws -> [String] {
        guard let raw = body["recoveryCodes"] as? [Any], let list = raw as? [String], let checked = TotpRules.checkedRecoveryCodes(list) else { throw TotpError(.network) }
        return checked
    }

    func totpStatus() async throws -> TotpStatus {
        try await totpCall {
            let body = try await authed(method: "GET", path: "/api/totp/status", timeout: 10)
            guard let enabled = body["enabled"] as? Bool else { throw TotpError(.network) }
            return TotpStatus(enabled: enabled, recoveryLeft: max(0, (body["recoveryLeft"] as? NSNumber)?.intValue ?? 0))
        }
    }

    /// A new key; it is not in force until a code made from it is confirmed.
    func totpBegin(password: String) async throws -> TotpEnrolment {
        try await totpCall {
            let body = try await authed(method: "POST", path: "/api/totp/begin", body: HydraClient.json(["password": password]), timeout: 10)
            guard let secret = body["secret"] as? String, let uri = body["uri"] as? String, let checked = TotpRules.checkedEnrolment(secret: secret, uri: uri) else { throw TotpError(.network) }
            return checked
        }
    }

    /// Turns the second factor on and gives the recovery codes, which are shown once.
    func totpConfirm(code: String) async throws -> [String] {
        try await totpCall {
            try codes(try await authed(method: "POST", path: "/api/totp/confirm", body: HydraClient.json(["code": TotpCode.normalize(code)]), timeout: 10))
        }
    }

    func totpDisable(password: String, code: String) async throws {
        try await totpCall(needsCode: true) {
            _ = try await authed(method: "POST", path: "/api/totp/disable", body: HydraClient.json(["password": password, "code": TotpCode.normalize(code)]), timeout: 10)
        }
    }

    /// Replaces the recovery codes; the old ones stop working.
    func totpNewRecoveryCodes(password: String, code: String) async throws -> [String] {
        try await totpCall(needsCode: true) {
            try codes(try await authed(method: "POST", path: "/api/totp/recovery-codes", body: HydraClient.json(["password": password, "code": TotpCode.normalize(code)]), timeout: 10))
        }
    }
}

// MARK: - Access options of the server

public enum OptionSource: Equatable, Sendable { case env, config, standard }

/// One switch as the server reports it. A value fixed by the environment of the server cannot be changed from here.
public struct ServerOption: Equatable, Sendable {
    public var value: Bool
    public var source: OptionSource
    public var locked: Bool { source == .env }
    public init(value: Bool, source: OptionSource) {
        self.value = value
        self.source = source
    }
}

public struct ServerSecurityOptions: Equatable, Sendable {
    public var healthOpen: ServerOption?
    public var publishGlobalStop: ServerOption?
    public var recordAddress: ServerOption?
    public var cameraOpen: ServerOption?
    public var wsQueryToken: ServerOption?
    public var logRedaction: ServerOption?
    public var voiceSignature: ServerOption?
    public var cameraCredentialsViaEnv: ServerOption?
    public var newInstallTls: ServerOption?
    /// `updateManifest.flashEnabled`: whether a firmware flash may be vouched for by a signed update manifest (off by default).
    public var manifestFlash: ServerOption?
    /// The recent sign-in the server asks for, used before `manifestFlash` is turned on.
    public var signInNeeds = SignInNeeds()

    public init() {}

    /// A server that predates every one of these options.
    public var isEmpty: Bool { ServerSecurity.fields.allSatisfy { self[keyPath: $0.option] == nil } }

    /// The values as the screen starts with them; an option the server does not report keeps its protective value.
    public func toValues() -> ServerSecurityValues {
        var values = ServerSecurityValues()
        for field in ServerSecurity.fields { values[keyPath: field.value] = self[keyPath: field.option]?.value ?? field.standard }
        return values
    }
}

public struct ServerSecurityValues: Equatable, Sendable {
    public var healthOpen = false
    public var publishGlobalStop = false
    public var recordAddress = false
    public var cameraOpen = false
    public var wsQueryToken = false
    public var logRedaction = true
    public var voiceSignature = false
    public var cameraCredentialsViaEnv = true
    public var newInstallTls = true
    public var manifestFlash = false

    public init() {}
}

/// The changes that lower the protection of the server; the screen has a sentence for each.
public enum ProtectionLowering: String, CaseIterable, Sendable {
    case healthOpen, recordAddress, cameraOpen, wsQueryToken, logRedactionOff, voiceSignatureOff, cameraCredentialsInArguments, newInstallTlsOff, manifestFlashOn

    public var textKey: String {
        switch self {
        case .healthOpen: return "serverOptionsHealthConfirm"
        case .recordAddress: return "serverOptionsAddressConfirm"
        case .cameraOpen: return "serverOptionsConfirmCamera"
        case .wsQueryToken: return "serverOptionsConfirmWs"
        case .logRedactionOff: return "serverOptionsConfirmLog"
        case .voiceSignatureOff: return "serverOptionsConfirmVoice"
        case .cameraCredentialsInArguments: return "serverOptionsConfirmCameraCredentials"
        case .newInstallTlsOff: return "serverOptionsConfirmInstallTls"
        case .manifestFlashOn: return "serverOptionsConfirmManifestFlash"
        }
    }
}

public enum ServerSecurity {
    public struct Field {
        public let group: String
        public let name: String
        public let option: WritableKeyPath<ServerSecurityOptions, ServerOption?>
        public let value: WritableKeyPath<ServerSecurityValues, Bool>
        /// The value that keeps the protection; nil for a switch whose change is never asked about.
        public let protective: Bool?
        public let standard: Bool
        public let lowering: ProtectionLowering?
        /// The server refuses turning this switch on without `confirm: true` in the same group.
        public var confirmWhenOn = false
        public let labelKey: String
        public let helpKey: String?
    }

    /// In the order of the screen and of the confirmation questions.
    public static let fields: [Field] = [
        Field(group: "health", name: "open", option: \.healthOpen, value: \.healthOpen, protective: false, standard: false, lowering: .healthOpen, labelKey: "serverOptionsHealthLabel", helpKey: "serverOptionsHealthHelp"),
        Field(group: "safety", name: "publishGlobalStop", option: \.publishGlobalStop, value: \.publishGlobalStop, protective: nil, standard: false, lowering: nil, labelKey: "serverOptionsStopLabel", helpKey: "serverOptionsStopHelp"),
        Field(group: "connections", name: "recordAddress", option: \.recordAddress, value: \.recordAddress, protective: false, standard: false, lowering: .recordAddress, labelKey: "serverOptionsAddressLabel", helpKey: "serverOptionsAddressHelp"),
        Field(group: "camera", name: "open", option: \.cameraOpen, value: \.cameraOpen, protective: false, standard: false, lowering: .cameraOpen, labelKey: "serverOptionsCameraLabel", helpKey: "serverOptionsExposureHelp"),
        Field(group: "websocket", name: "allowQueryToken", option: \.wsQueryToken, value: \.wsQueryToken, protective: false, standard: false, lowering: .wsQueryToken, labelKey: "serverOptionsWsLabel", helpKey: nil),
        Field(group: "logging", name: "redactSecrets", option: \.logRedaction, value: \.logRedaction, protective: true, standard: true, lowering: .logRedactionOff, labelKey: "serverOptionsLogLabel", helpKey: nil),
        Field(group: "voice", name: "requireSignature", option: \.voiceSignature, value: \.voiceSignature, protective: true, standard: false, lowering: .voiceSignatureOff, labelKey: "serverOptionsVoiceLabel", helpKey: nil),
        Field(group: "camera", name: "credentialsViaEnv", option: \.cameraCredentialsViaEnv, value: \.cameraCredentialsViaEnv, protective: true, standard: true, lowering: .cameraCredentialsInArguments, labelKey: "serverOptionsCameraCredentialsLabel", helpKey: nil),
        Field(group: "install", name: "newInstallTls", option: \.newInstallTls, value: \.newInstallTls, protective: true, standard: true, lowering: .newInstallTlsOff, labelKey: "serverOptionsInstallTlsLabel", helpKey: "serverOptionsInstallHelp"),
        Field(group: "updateManifest", name: "flashEnabled", option: \.manifestFlash, value: \.manifestFlash, protective: false, standard: false, lowering: .manifestFlashOn, confirmWhenOn: true, labelKey: "serverOptionsManifestFlashLabel", helpKey: "serverOptionsManifestFlashHelp"),
    ]

    private static func option(_ json: Any?) -> ServerOption? {
        guard let json = json as? [String: Any], let number = json["value"] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        let source: OptionSource
        switch json["source"] as? String {
        case "env": source = .env
        case "config": source = .config
        case "default": source = .standard
        default: return nil
        }
        return ServerOption(value: number.boolValue, source: source)
    }

    /// The answer of `GET /api/admin/server-config`; nil when it is not a JSON object.
    public static func parse(_ data: Data) -> ServerSecurityOptions? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var options = ServerSecurityOptions()
        for field in fields { options[keyPath: field.option] = option((root[field.group] as? [String: Any])?[field.name]) }
        options.signInNeeds = SignInNeeds.from(root)
        return options
    }

    /// The request body: only what changed, never an option the server fixes from its environment or does not report. nil when nothing would be sent.
    public static func patch(current: ServerSecurityOptions, next: ServerSecurityValues) -> [String: Any]? {
        var body: [String: [String: Any]] = [:]
        for field in fields {
            guard let option = current[keyPath: field.option], !option.locked, option.value != next[keyPath: field.value] else { continue }
            body[field.group, default: [:]][field.name] = next[keyPath: field.value]
            if field.confirmWhenOn, next[keyPath: field.value] { body[field.group, default: [:]]["confirm"] = true }
        }
        return body.isEmpty ? nil : (body as [String: Any])
    }

    /// True when the body turns the flash with a signed update manifest on: the change that needs a recent sign-in.
    public static func turnsManifestFlashOn(_ patch: [String: Any]) -> Bool {
        (patch["updateManifest"] as? [String: Any])?["flashEnabled"] as? Bool == true
    }

    /// The changes that lower the protection, in a fixed order. Turning a switch to its protective side never asks, and neither does the announcement of the global stop.
    public static func lowerings(current: ServerSecurityOptions, next: ServerSecurityValues) -> [ProtectionLowering] {
        fields.compactMap { field in
            guard let protective = field.protective, let lowering = field.lowering, let option = current[keyPath: field.option], !option.locked,
                  option.value == protective, next[keyPath: field.value] != protective else { return nil }
            return lowering
        }
    }
}

public extension HydraClient {
    /// Administrators only.
    func serverConfig() async throws -> ServerSecurityOptions {
        let data = try await authedBody(method: "GET", path: "/api/admin/server-config", timeout: 10)
        guard let options = ServerSecurity.parse(data) else { throw ApiError(status: 502, code: "not-json") }
        return options
    }

    /// Signs in again with the password and the code, throwing away the answer so the session in use is not touched; nil when accepted (or nothing is asked). Any doubt is a refusal.
    func proveRecentSignIn(_ needs: SignInNeeds, _ proof: SignInProof?) async -> SignInRefusal? {
        guard needs.any else { return nil }
        guard let proof, !proof.username.isEmpty, proof.complete(needs) else { return .missing }
        do {
            if needs.code {
                let status = try await totpStatus()
                if !status.enabled { return .noSecondFactor }
            }
            _ = try await login(username: proof.username, password: proof.password, totp: needs.code ? proof.code : nil)
            return nil
        } catch let second as SecondFactorRequired {
            return second.waitSeconds != nil ? .locked : .wrong
        } catch let error as ApiError {
            return error.status == 401 ? .wrong : error.status == 429 ? .locked : .failed
        } catch {
            return .failed
        }
    }

    /// Changes options of the server; the answer is the options as they are now. Turning the flash with a signed update manifest on sends nothing without a recent sign-in.
    func saveServerConfig(_ patch: [String: Any], needs: SignInNeeds = SignInNeeds(), proof: SignInProof? = nil) async throws -> ServerSecurityOptions {
        if ServerSecurity.turnsManifestFlashOn(patch), let refusal = await proveRecentSignIn(needs, proof) {
            throw SignInRefused(refusal: refusal)
        }
        let data = try await authedBody(method: "PUT", path: "/api/admin/server-config", body: HydraClient.json(patch), timeout: 10)
        guard let options = ServerSecurity.parse(data) else { throw ApiError(status: 502, code: "not-json") }
        return options
    }

    /// A request with the session whose answer is read as it came: the audit record is checked on its own text.
    func authedBody(method: String, path: String, headers: [String: String] = [:], body: Data? = nil, timeout: TimeInterval) async throws -> Data {
        func attempt() async throws -> Data {
            var all = clientHeaders.merging(headers) { _, new in new }.merging(authHeaders) { _, new in new }
            if body != nil { all["Content-Type"] = "application/json" }
            let response = try await send(HttpRequest(method: method, url: baseUrl + path, headers: all, body: body, timeout: timeout))
            guard (200..<300).contains(response.status) else { throw HydraClient.apiError(response) }
            return response.body
        }
        do {
            return try await attempt()
        } catch let error as ApiError where error.isSessionProblem {
            guard let renewer = tokenRenewer, let token = await renewer() else { throw error }
            authToken = token
            return try await attempt()
        }
    }
}

// MARK: - Audit record

public struct AuditLine: Equatable, Sendable {
    public var seq: Int64
    public var ts: String
    public var type: String
    public var outcome: String
    public var username: String?
    public var controllerId: String?
    public var ip: String?
    public var robotId: Int?
    public var detail: String
    public var prev: String
    public var hash: String
    /// The hash this phone computed from the text of the line; nil when the line could not be read as text of the form the server writes.
    public var hashed: String?
}

public struct AuditVerdict: Equatable, Sendable {
    public var ok: Bool
    public var entries: Int
    public var brokenAtSeq: Int64?
    public var reason: String?
}

public struct AuditRead: Equatable, Sendable {
    public var enabled: Bool
    public var lockedOff: Bool
    public var lines: [AuditLine]
    public var verification: AuditVerdict?
}

/// The outcome of checking the lines this phone was given. `reason` is "changed" or "link" when the chain is broken.
public struct ChainCheck: Equatable, Sendable {
    public var ok: Bool
    public var checked: Int
    public var links: Int
    public var gaps: Int
    public var unreadable: Int = 0
    public var brokenAtSeq: Int64?
    public var reason: String?
}

/// The audit record of the server is an append-only chain of SHA-256 hashes; the hash of a line is that of its text without its `hash` (the last key),
/// so the text is cut from the answer as it came and never written again.
public enum AuditRecord {
    public static let types = ["claim", "force-claim", "release", "force-release", "jog-arm", "safety-limits", "stop-all"]
    public static let limits = [50, 100, 250, 1000]

    private static let quote = UInt8(ascii: "\"")
    private static let backslash = UInt8(ascii: "\\")

    /// The end of the string that starts at `start` (a quote): the index just after its closing quote.
    private static func skipString(_ bytes: [UInt8], _ start: Int) -> (text: [UInt8], end: Int) {
        var text: [UInt8] = []
        var i = start + 1
        while i < bytes.count {
            let c = bytes[i]
            if c == backslash, i + 1 < bytes.count {
                text.append(bytes[i + 1])
                i += 2
                continue
            }
            if c == quote { return (text, i + 1) }
            text.append(c)
            i += 1
        }
        return (text, bytes.count)
    }

    private static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d }

    /// The text of each object of the top-level `entries` array, exactly as the server sent them.
    public static func splitEntries(_ bytes: [UInt8]) -> [[UInt8]] {
        let n = bytes.count
        var i = 0
        var depth = 0
        var lastKey: [UInt8]?
        var arrayStart = -1
        while i < n && arrayStart < 0 {
            let c = bytes[i]
            if c == quote {
                let (text, end) = skipString(bytes, i)
                var j = end
                while j < n && isSpace(bytes[j]) { j += 1 }
                if depth == 1, j < n, bytes[j] == UInt8(ascii: ":") { lastKey = text }
                i = end
                continue
            }
            switch c {
            case UInt8(ascii: "{"): depth += 1
            case UInt8(ascii: "["):
                if depth == 1, lastKey == Array("entries".utf8) { arrayStart = i } else { depth += 1 }
            case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
            default: break
            }
            i += 1
        }
        guard arrayStart >= 0 else { return [] }
        var out: [[UInt8]] = []
        i = arrayStart + 1
        var objectDepth = 0
        var objectStart = -1
        while i < n {
            let c = bytes[i]
            if c == quote {
                i = skipString(bytes, i).end
                continue
            }
            switch c {
            case UInt8(ascii: "{"):
                if objectDepth == 0 { objectStart = i }
                objectDepth += 1
            case UInt8(ascii: "}"):
                objectDepth -= 1
                if objectDepth == 0, objectStart >= 0 {
                    out.append(Array(bytes[objectStart...i]))
                    objectStart = -1
                }
            case UInt8(ascii: "["): objectDepth += 1
            case UInt8(ascii: "]"):
                if objectDepth == 0 { return out }
                objectDepth -= 1
            default: break
            }
            i += 1
        }
        return out
    }

    private static func sha256Hex(_ bytes: [UInt8]) -> String {
        SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
    }

    /// `,"hash":"<64 hex>"}` at the end of the text: the text before it, closed again, is what was hashed.
    private static func hashedText(_ raw: [UInt8]) -> [UInt8]? {
        let head = Array(",\"hash\":\"".utf8)
        let length = head.count + 64 + 2
        guard raw.count > length, !raw.contains(0x0a) else { return nil }
        let tail = Array(raw.suffix(length))
        guard Array(tail.prefix(head.count)) == head, Array(tail.suffix(2)) == Array("\"}".utf8) else { return nil }
        let digits = tail[head.count..<(head.count + 64)]
        guard digits.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else { return nil }
        return Array(raw.prefix(raw.count - length)) + [UInt8(ascii: "}")]
    }

    private static func describe(_ value: Any) -> String {
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "true" : "false") : number.stringValue
        }
        if let text = value as? String { return text }
        return "\(value)"
    }

    private static func text(_ json: [String: Any], _ name: String) -> String? {
        guard let value = json[name] as? String, !value.isEmpty else { return nil }
        return value
    }

    static func parseLine(_ raw: [UInt8]) -> AuditLine? {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(raw))) as? [String: Any],
              let hash = text(json, "hash"), let prev = text(json, "prev"), let seq = (json["seq"] as? NSNumber)?.int64Value else { return nil }
        let hashed = hashedText(raw).map(sha256Hex)
        var detailText = ""
        if let detail = json["detail"] as? [String: Any] {
            detailText = detail.keys.sorted().map { "\($0)=\(describe(detail[$0]!))" }.joined(separator: " ")
            if detailText.count > 120 { detailText = String(detailText.prefix(117)) + "..." }
        }
        return AuditLine(seq: seq, ts: text(json, "ts") ?? "", type: text(json, "type") ?? "", outcome: text(json, "outcome") ?? "ok", username: text(json, "username"),
                         controllerId: text(json, "controllerId"), ip: text(json, "ip"), robotId: (json["robotId"] as? NSNumber)?.intValue,
                         detail: detailText, prev: prev, hash: hash, hashed: hashed)
    }

    /// The answer of `GET /api/audit`: the lines, oldest first, and what the server says of the record.
    public static func parse(_ data: Data) -> AuditRead {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return AuditRead(enabled: true, lockedOff: false, lines: [], verification: nil) }
        var verdict: AuditVerdict?
        if let v = json["verification"] as? [String: Any] {
            verdict = AuditVerdict(ok: v["ok"] as? Bool ?? false, entries: (v["entries"] as? NSNumber)?.intValue ?? 0, brokenAtSeq: (v["brokenAtSeq"] as? NSNumber)?.int64Value, reason: text(v, "reason"))
        }
        return AuditRead(enabled: json["enabled"] as? Bool ?? true, lockedOff: json["lockedOff"] as? Bool ?? false,
                         lines: splitEntries(Array(data)).compactMap(parseLine), verification: verdict)
    }

    /// Checks the hash of every line and the link between lines that are neighbours (sequence numbers one apart).
    public static func checkChain(_ lines: [AuditLine]) -> ChainCheck {
        var links = 0
        var gaps = 0
        var unreadable = 0
        for (index, line) in lines.enumerated() {
            if let hashed = line.hashed {
                if hashed != line.hash { return ChainCheck(ok: false, checked: index, links: links, gaps: gaps, unreadable: unreadable, brokenAtSeq: line.seq, reason: "changed") }
            } else {
                unreadable += 1
            }
            if index == 0 { continue }
            let before = lines[index - 1]
            if line.seq == before.seq + 1 {
                links += 1
                if line.prev != before.hash { return ChainCheck(ok: false, checked: index + 1, links: links, gaps: gaps, unreadable: unreadable, brokenAtSeq: line.seq, reason: "link") }
            } else {
                gaps += 1
            }
        }
        return ChainCheck(ok: true, checked: lines.count, links: links, gaps: gaps, unreadable: unreadable)
    }

    /// The query of `GET /api/audit` for a filter (limit 1 to 1000).
    public static func query(limit: Int? = nil, type: String? = nil, robotId: Int? = nil, verify: Bool = false) -> String {
        var pairs: [String] = []
        if let limit { pairs.append("limit=\(min(1000, max(1, limit)))") }
        if let type, types.contains(type) { pairs.append("type=\(type)") }
        if let robotId { pairs.append("robotId=\(robotId)") }
        if verify { pairs.append("verify=1") }
        return pairs.isEmpty ? "" : "?" + pairs.joined(separator: "&")
    }

    public static func typeKey(_ type: String) -> String? {
        switch type {
        case "claim": return "auditTypeClaim"
        case "force-claim": return "auditTypeForceClaim"
        case "release": return "auditTypeRelease"
        case "force-release": return "auditTypeForceRelease"
        case "jog-arm": return "auditTypeJogArm"
        case "safety-limits": return "auditTypeSafetyLimits"
        case "stop-all": return "auditTypeStopAll"
        default: return nil
        }
    }

    public static func outcomeKey(_ outcome: String) -> String? {
        switch outcome {
        case "ok": return "auditOutcomeOk"
        case "refused": return "auditOutcomeRefused"
        case "failed": return "auditOutcomeFailed"
        default: return nil
        }
    }

    /// The lines as text to share, one per line, with nothing the server did not write.
    public static func shareText(_ lines: [AuditLine]) -> String {
        lines.map { line in
            [String(line.seq), line.ts, line.type, line.outcome, line.username ?? "-", line.robotId.map { "robot \($0)" } ?? "-", line.detail].joined(separator: "\t")
        }.joined(separator: "\n")
    }
}

public extension HydraClient {
    /// The audit record, for administrators.
    func audit(query: String) async throws -> AuditRead {
        AuditRecord.parse(try await authedBody(method: "GET", path: "/api/audit" + query, timeout: 15))
    }
}

// MARK: - Who connects

public let connectionKinds = ["studio", "suite", "android", "ios", "dsi", "watch", "voice", "other"]
public let connectionActions = ["first_seen", "login", "login_failed", "second_factor_failed", "logout", "session_ended", "session_expired"]

public struct ConnectionClient: Equatable, Sendable {
    public var id: String
    public var kind: String
    public var user: String?
    public var appVersion: String?
    /// "local" or "remote", or nil when the server did not say.
    public var origin: String?
    public var twoFactor: Bool?
    public var firstSeen: Date
    public var lastSeen: Date
    public var activeSessions: Int
    public var loginsOk: Int
    public var loginsFailed: Int
    public var ip: String?
}

public struct ConnectionEvent: Equatable, Sendable {
    public var id: Int64
    public var at: Date
    public var action: String
    public var kind: String
    public var user: String?
    public var appVersion: String?

    /// A refused sign-in or a wrong code of the second step: painted as a warning.
    public var isFailure: Bool { action == "login_failed" || action == "second_factor_failed" }
}

public enum ConnectionHistory {
    /// The date the server writes (`2026-01-02T03:04:05.678Z`); nil for anything else.
    static func date(_ text: String?) -> Date? {
        guard let text, text.hasSuffix("Z"), text.count >= 20 else { return nil }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let found = plain.date(from: text) { return found }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    private static func text(_ json: [String: Any], _ name: String) -> String? {
        guard let value = json[name] as? String, !value.isEmpty else { return nil }
        return value
    }

    private static func kind(_ text: String?) -> String { text.flatMap { connectionKinds.contains($0) ? $0 : nil } ?? "other" }

    static func parseClient(_ json: [String: Any]) -> ConnectionClient? {
        guard let id = text(json, "id"), HostRules.matches(id, "^[0-9a-f]{16}$"), let first = date(text(json, "first_seen_utc")), let last = date(text(json, "last_seen_utc")) else { return nil }
        func count(_ name: String) -> Int { max(0, (json[name] as? NSNumber)?.intValue ?? 0) }
        return ConnectionClient(id: id, kind: kind(text(json, "kind")), user: text(json, "user"), appVersion: text(json, "app_version"),
                                origin: text(json, "origin").flatMap { $0 == "local" || $0 == "remote" ? $0 : nil }, twoFactor: json["two_factor"] as? Bool,
                                firstSeen: first, lastSeen: last, activeSessions: count("active_sessions"), loginsOk: count("logins_ok"), loginsFailed: count("logins_failed"), ip: text(json, "ip"))
    }

    static func parseEvent(_ json: [String: Any]) -> ConnectionEvent? {
        guard let action = text(json, "action"), connectionActions.contains(action), let at = date(text(json, "at_utc")),
              let id = (json["id"] as? NSNumber)?.int64Value, id >= 1 else { return nil }
        return ConnectionEvent(id: id, at: at, action: action, kind: kind(text(json, "client_kind")), user: text(json, "user"), appVersion: text(json, "app_version"))
    }

    /// `{ "clients": [...] }`, the most recently seen first; what cannot be read is left out.
    public static func parseClients(_ body: [String: Any]) -> [ConnectionClient] {
        ((body["clients"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(parseClient) }.sorted { $0.lastSeen > $1.lastSeen }
    }

    /// `{ "events": [...] }`, newest first.
    public static func parseEvents(_ body: [String: Any]) -> [ConnectionEvent] {
        ((body["events"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(parseEvent) }.sorted { $0.id > $1.id }
    }

    /// How long ago, short enough for a line: the count and the key of its text.
    public static func ago(_ then: Date, now: Date) -> (count: Int, key: String) {
        let seconds = max(0, Int(now.timeIntervalSince(then)))
        switch seconds {
        case ..<60: return (seconds, "connectionsAgoSeconds")
        case ..<3600: return (seconds / 60, "connectionsAgoMinutes")
        case ..<(48 * 3600): return (seconds / 3600, "connectionsAgoHours")
        default: return (seconds / 86_400, "connectionsAgoDays")
        }
    }

    public static func kindKey(_ kind: String) -> String? {
        switch kind {
        case "studio": return "connectionsKindStudio"
        case "suite": return "connectionsKindSuite"
        case "android": return "connectionsKindAndroid"
        case "ios": return "connectionsKindIos"
        case "dsi": return "connectionsKindDsi"
        case "watch": return "connectionsKindWatch"
        default: return nil
        }
    }

    public static func actionKey(_ action: String) -> String {
        switch action {
        case "first_seen": return "connectionsActionFirstSeen"
        case "login": return "connectionsActionLogin"
        case "login_failed": return "connectionsActionLoginFailed"
        case "second_factor_failed": return "connectionsActionSecondFactorFailed"
        case "logout": return "connectionsActionLogout"
        case "session_ended": return "connectionsActionSessionEnded"
        default: return "connectionsActionSessionExpired"
        }
    }
}

public extension HydraClient {
    func connectionClients() async throws -> [ConnectionClient] {
        ConnectionHistory.parseClients(try await authed(method: "GET", path: "/api/connections/clients", timeout: 10))
    }

    func connectionEvents(limit: Int = 30) async throws -> [ConnectionEvent] {
        ConnectionHistory.parseEvents(try await authed(method: "GET", path: "/api/connections/events?limit=\(min(500, max(1, limit)))", timeout: 10))
    }
}

// MARK: - Ecosystem

public struct EcosystemProject: Equatable, Sendable {
    public var name: String
    public var role: String?
    public var stack: String?
    public var maturity: String?
    public var family: String?
    public var version: String?
    public var servicePort: Int?
    public var live: Bool?

    static func parse(_ json: [String: Any]) -> EcosystemProject? {
        func text(_ name: String) -> String? {
            guard let value = json[name] as? String, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return value
        }
        guard let name = text("name") else { return nil }
        let port = (json["servicePort"] as? NSNumber)?.intValue
        return EcosystemProject(name: name, role: text("role"), stack: text("stack"), maturity: text("maturity"), family: text("family"), version: text("version"),
                                servicePort: port.flatMap { (1...65535).contains($0) ? $0 : nil }, live: json["live"] as? Bool)
    }

    /// The line under the name: role, stack and version.
    public var detail: String { [role, stack, version.map { "v\($0)" }].compactMap { $0 }.joined(separator: " \u{00b7} ") }
}

public struct EcosystemStatus: Equatable, Sendable {
    public var available: Bool
    public var projects: [EcosystemProject]

    public static let unavailable = EcosystemStatus(available: false, projects: [])
    /// Two reads closer than this are one.
    public static let refreshMinSeconds = 3.0

    public init(available: Bool, projects: [EcosystemProject]) {
        self.available = available
        self.projects = projects
    }

    public init(json: [String: Any]) {
        let list = (json["projects"] as? [Any]) ?? []
        self.init(available: json["available"] as? Bool == true, projects: list.compactMap { ($0 as? [String: Any]).flatMap(EcosystemProject.parse) })
    }

    /// The projects by family, the families in the order they appear.
    public var byFamily: [EcosystemFamily] {
        var order: [String] = []
        var groups: [String: [EcosystemProject]] = [:]
        for project in projects {
            let family = project.family ?? "\u{2014}"
            if groups[family] == nil { order.append(family) }
            groups[family, default: []].append(project)
        }
        return order.map { EcosystemFamily(family: $0, projects: groups[$0] ?? []) }
    }
}

public struct EcosystemFamily: Equatable, Sendable {
    public var family: String
    public var projects: [EcosystemProject]
}

public extension HydraClient {
    func ecosystemStatus() async throws -> EcosystemStatus {
        EcosystemStatus(json: try await authed(method: "GET", path: "/api/ecosystem/status", timeout: 10))
    }
}

// MARK: - Assistant

/// The answer of the assistant: text and status. It never carries a command and nothing of it is read as one.
public struct AssistantReply: Equatable, Sendable {
    public var requestId: String
    public var text: String
    public var level: String
    public var speak: Bool
    public var requiresConfirmation: Bool

    public init?(json: [String: Any]) {
        guard json["type"] as? String == "assistant_reply", let requestId = json["requestId"] as? String, let text = json["text"] as? String,
              let level = json["level"] as? String, let speak = json["speak"] as? Bool, let confirm = json["requiresConfirmation"] as? Bool else { return nil }
        self.requestId = requestId
        self.text = text
        self.level = level
        self.speak = speak
        requiresConfirmation = confirm
    }
}

public extension HydraClient {
    /// Sends what the person typed or dictated. The reply is only text.
    func voiceTurn(_ transcript: String, locale: String, requestId: String) async throws -> AssistantReply {
        let payload: [String: Any] = ["type": "voice_turn", "requestId": requestId, "transcript": transcript, "locale": locale]
        let body = try await authed(method: "POST", path: "/api/voice/turn", body: HydraClient.json(payload), timeout: 15)
        guard let reply = AssistantReply(json: body) else { throw ApiError(status: 502, code: "not-reply") }
        return reply
    }

    /// One timed read of `GET /api/hydra-info` on the scheme in use, for the check of the connection. It never throws and does not change the scheme.
    func probeInfo(timeout: TimeInterval = 1.5) async -> InfoProbe {
        let started = Date()
        guard let response = try? await send(HttpRequest(method: "GET", url: baseUrl + "/api/hydra-info", headers: clientHeaders, timeout: timeout)), response.status == 200 else { return InfoProbe() }
        let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
        let json = HydraClient.object(response.body)
        return InfoProbe(milliseconds: milliseconds, apiVersion: (json?["remoteApiVersion"] as? NSNumber)?.intValue, serverVersion: json?["version"] as? String)
    }
}

// MARK: - Check of the connection

public struct InfoProbe: Equatable, Sendable {
    public var milliseconds: Int?
    public var apiVersion: Int?
    public var serverVersion: String?

    public init(milliseconds: Int? = nil, apiVersion: Int? = nil, serverVersion: String? = nil) {
        self.milliseconds = milliseconds
        self.apiVersion = apiVersion
        self.serverVersion = serverVersion
    }
}

public enum TrustMode: Equatable, Sendable { case plain, pinned, customAuthority, system }

/// What the check of the connection found.
public struct ConnectionDiagnosis: Equatable, Sendable {
    public var address: String
    public var trust: TrustMode
    public var fingerprint: String?
    public var apiVersion: Int?
    public var serverVersion: String?
    public var client: String
    public var averageMs: Int?
    public var lost: Int
    public var probes: Int
    public var link: LinkLevel
    public var liveLink: Bool
    public var savedData: Bool

    /// The probes, in milliseconds or nil for one that did not answer, become the line of latency and the level of the link.
    public static func summarize(_ results: [InfoProbe]) -> (averageMs: Int?, lost: Int, link: LinkLevel) {
        var health = LinkHealth()
        var times: [Int] = []
        var lost = 0
        for probe in results {
            if let ms = probe.milliseconds {
                health.record(ms)
                times.append(ms)
            } else {
                health.recordFailure()
                lost += 1
            }
        }
        return (times.isEmpty ? nil : times.reduce(0, +) / times.count, lost, health.level())
    }

    public static func linkKey(_ level: LinkLevel) -> String {
        switch level {
        case .unknown: return "diagLinkUnknown"
        case .good: return "diagLinkGood"
        case .poor: return "diagLinkPoor"
        case .bad: return "diagLinkBad"
        case .lost: return "diagLinkLost"
        }
    }

    public static func trustKey(_ mode: TrustMode) -> String {
        switch mode {
        case .plain: return "diagTrustPlain"
        case .pinned: return "diagTrustPinned"
        case .customAuthority: return "diagTrustCustom"
        case .system: return "diagTrustSystem"
        }
    }

    /// The report as lines of text to copy: `text` gives the words of the language of the app. It shows the address, as the screen does: the person copies it.
    public func report(_ text: (String, [String: String]) -> String) -> String {
        func line(_ key: String, _ value: String) -> String { text(key, [:]) + ": " + value }
        var lines = [line("diagTrust", text(ConnectionDiagnosis.trustKey(trust), [:]))]
        lines.insert(address, at: 0)
        if let fingerprint { lines.append(line("diagFingerprint", Fingerprint.display(fingerprint))) }
        lines.append(line("diagServerApi", apiVersion.map(String.init) ?? text("diagUnknown", [:])))
        lines.append(line("diagServerApp", serverVersion ?? text("diagUnknown", [:])))
        lines.append(line("diagClient", client))
        lines.append(line("diagLatency", averageMs.map { "\($0) ms" } ?? text("diagUnknown", [:])))
        if lost > 0 { lines.append(text("diagProbesLost", ["count": String(lost)])) }
        lines.append(line("diagLink", text(ConnectionDiagnosis.linkKey(link), [:])))
        lines.append(line("diagWebsocket", liveLink ? "on" : "off"))
        if savedData { lines.append(text("diagSavedData", [:])) }
        return lines.joined(separator: "\n")
    }
}

public extension HydraController {
    /// The client of the session in use, for the pages of the account and of the administration; nil outside a session.
    var adminClient: HydraClient? { screen == .main ? client : nil }

    /// A page found that the session is over (the server refused it twice): the app returns to the sign-in.
    func apiSessionEnded() { sessionEnded() }

    /// Five timed reads of the server and what the app knows of the way it talks to it.
    func diagnoseConnection(probes: Int = 5) async -> ConnectionDiagnosis? {
        guard let client = adminClient else { return nil }
        var results: [InfoProbe] = []
        for _ in 0..<max(1, probes) {
            results.append(await client.probeInfo())
            guard client === self.client else { return nil }
        }
        let summary = ConnectionDiagnosis.summarize(results)
        let answered = results.first { $0.apiVersion != nil }
        let pin = tlsSettings.pin(for: client.address)
        let trust: TrustMode = !client.usesTls ? .plain : pin != nil ? .pinned : tlsSettings.customCa(for: client.address) != nil ? .customAuthority : .system
        return ConnectionDiagnosis(address: client.address.key, trust: trust, fingerprint: pin, apiVersion: answered?.apiVersion, serverVersion: answered?.serverVersion,
                                   client: HydraClient.clientHeaderValue(appVersion), averageMs: summary.averageMs, lost: summary.lost, probes: results.count, link: summary.link,
                                   liveLink: link == .connected, savedData: showingSavedData)
    }
}

// MARK: - Log of the session

/// One line of what the app did in this run. Kept in memory only, never with an address, a name, a token or a password.
public struct TelemetryLine: Equatable, Sendable {
    public var at: Date
    public var text: String
}

public extension HydraController {
    static let telemetryLimit = 200

    func logTelemetry(_ text: String) {
        var next = telemetry
        next.append(TelemetryLine(at: now(), text: String(text.prefix(160))))
        if next.count > HydraController.telemetryLimit { next.removeFirst(next.count - HydraController.telemetryLimit) }
        telemetry = next
    }

    func clearTelemetry() { telemetry = [] }
}

// MARK: - The lock of the saved session, dictation

public extension HydraController {
    /// The saved session is kept where only Face ID or Touch ID opens it.
    var strictBiometric: Bool { prefs.bool(PrefKey.strictBiometric) }

    /// Changes where the saved session is kept. The person proves who they are first; a store that cannot do it leaves the switch as it was and says why.
    func setStrictBiometric(_ on: Bool, reason: String) async {
        guard on != strictBiometric else { return }
        guard auth.isAvailable else {
            message = Message("settingsStrongBiometricFailed")
            return
        }
        guard await auth.authenticate(reason: reason) else {
            message = Message("biometricAuthFailed")
            return
        }
        do {
            // the store changes first; it leaves everything as it was when it cannot
            try secrets.setStrict(on)
            prefs.set(on, PrefKey.strictBiometric)
            message = nil
            logTelemetry(on ? "strict lock on" : "strict lock off")
        } catch {
            message = Message("settingsStrongBiometricFailed")
        }
        changed()
    }

    /// A microphone button in the assistant. Off by default.
    var dictationEnabled: Bool {
        get { prefs.bool(PrefKey.dictation) }
        set {
            prefs.set(newValue, PrefKey.dictation)
            if !newValue { prefs.set(false, PrefKey.dictationOnline) }
            changed()
        }
    }

    /// Lets Apple's online recognition be used when the phone cannot do it by itself. Off by default.
    var dictationOnline: Bool {
        get { prefs.bool(PrefKey.dictationOnline) }
        set {
            prefs.set(newValue, PrefKey.dictationOnline)
            changed()
        }
    }
}
