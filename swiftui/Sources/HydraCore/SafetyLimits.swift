// HYDRA-UMC-IOS-CONTROL - the safety limits of the server an administrator can read and change.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
//
// The limits every client is held to (GET /api/safety-limits, changed by an administrator with PUT /api/admin/safety-limits): the size of a jog, the
// arming of the jog, the hottest bed, the controller id of a reservation, how often a stream of jogs is audited and the motion request of version 2.0
// with its presets (off as shipped). This file reads the answer tolerantly (a server that predates a section keeps the conservative defaults), turns the
// form of the page into a request that carries only what changed, and says which changes lower the protection so the page can ask first with a
// reinforced confirmation. The server checks everything again. Evidence: simulator for the motion section; nothing here has moved a real robot.
import Foundation

/// The three presets of the motion request, from the slowest to the fastest.
public let motionPresets = ["slow", "medium", "fast"]
/// The motion types the server can take.
public let motionTypes = ["joint", "jog", "home", "stop_ramp"]
/// The ceiling of the speed of the tool that no file and no request can pass (mm/s).
public let motionTcpHardMmS: Double = 250

public struct JogBounds: Equatable, Sendable {
    public var maxAmount: Double?
    public var maxAbsolute: Double?
    public init(maxAmount: Double?, maxAbsolute: Double?) {
        self.maxAmount = maxAmount
        self.maxAbsolute = maxAbsolute
    }
}

/// The motion request of version 2.0 as the server reports it.
public struct MotionSettings: Equatable, Sendable {
    public var enabled: Bool
    public var maxPreset: String
    public var defaultPreset: String
    public var allowedTypes: [String]
    public var tcpSpeedMmS: [String: Double]
}

/// The `limits` (or `defaults`) object of the answer.
public struct SafetyLimitsConfig: Equatable, Sendable {
    public var armRequired: Bool
    public var armTtlMs: Int
    public var jogDefault: JogBounds
    public var jogModels: [String: JogBounds]
    public var bedDefaultC: Double
    public var bedModels: [String: Double]
    public var requireControllerId: Bool
    public var auditMotionSeconds: Int
    public var motion: MotionSettings
}

/// The ceilings no limit can pass.
public struct SafetyHardLimits: Equatable, Sendable {
    public var jogMaxAmount: Double
    public var jogMaxAbsolute: Double
    public var armTtlMinMs: Int
    public var armTtlMaxMs: Int
    public var bedMaxC: Double
    public var auditMin: Int
    public var auditMax: Int
}

public struct SafetyLimitsState: Equatable, Sendable {
    public var limits: SafetyLimitsConfig
    public var defaults: SafetyLimitsConfig
    public var hard: SafetyHardLimits
}

/// One row of the table by model, as typed. An empty value falls back to the default.
public struct SafetyModelRow: Equatable, Sendable {
    public var model: String
    public var maxAmount: String
    public var maxAbsolute: String
    public var bedMaxC: String
    public init(model: String, maxAmount: String = "", maxAbsolute: String = "", bedMaxC: String = "") {
        self.model = model
        self.maxAmount = maxAmount
        self.maxAbsolute = maxAbsolute
        self.bedMaxC = bedMaxC
    }
}

/// The motion section as typed.
public struct MotionForm: Equatable, Sendable {
    public var enabled: Bool
    public var maxPreset: String
    public var defaultPreset: String
    public var allowedTypes: Set<String>
    public var tcp: [String: String]
}

/// The whole page as typed (text, so a half-typed number is not lost).
public struct SafetyForm: Equatable, Sendable {
    public var armRequired: Bool
    public var armTtlSeconds: String
    public var requireControllerId: Bool
    public var auditMotionSeconds: String
    public var defaultMaxAmount: String
    public var defaultMaxAbsolute: String
    public var defaultBedMaxC: String
    public var rows: [SafetyModelRow]
    public var motion: MotionForm
}

/// Why the form cannot be sent; the page has a sentence for each.
public enum SafetyProblem: String, Sendable {
    case number, range, rangeFromZero, model, duplicate, motionOrder, motionDefaultAboveMax

    public var textKey: String {
        switch self {
        case .number: return "safetyLimitsProblemNumber"
        case .range: return "safetyLimitsProblemRange"
        case .rangeFromZero: return "safetyLimitsProblemRangeFromZero"
        case .model: return "safetyLimitsProblemModel"
        case .duplicate: return "safetyLimitsProblemDuplicate"
        case .motionOrder: return "safetyLimitsProblemMotionOrder"
        case .motionDefaultAboveMax: return "safetyLimitsProblemMotionDefault"
        }
    }
}

public struct SafetyPatchResult {
    public var patch: [String: Any]?
    public var problem: SafetyProblem?
    public var field: String?
    public var ok: Bool { patch != nil }
}

/// The changes that lower the protection; the page has a sentence for each.
public enum SafetyLowering: String, CaseIterable, Sendable {
    case jogArmOff, controllerIdOff, armTtlRaised, auditLessOften, jogLimitRaised, bedLimitRaised, motionOn, motionPresetRaised, motionTypeAdded, motionTcpRaised

    public var textKey: String {
        switch self {
        case .jogArmOff: return "safetyLimitsLoweringArmOff"
        case .controllerIdOff: return "safetyLimitsLoweringControllerOff"
        case .armTtlRaised: return "safetyLimitsLoweringArmTtl"
        case .auditLessOften: return "safetyLimitsLoweringAudit"
        case .jogLimitRaised: return "safetyLimitsLoweringJog"
        case .bedLimitRaised: return "safetyLimitsLoweringBed"
        case .motionOn: return "safetyLimitsLoweringMotionOn"
        case .motionPresetRaised: return "safetyLimitsLoweringMotionPreset"
        case .motionTypeAdded: return "safetyLimitsLoweringMotionType"
        case .motionTcpRaised: return "safetyLimitsLoweringMotionTcp"
        }
    }
}

public enum SafetyLimitsAdmin {
    public static let fallbackHard = SafetyHardLimits(jogMaxAmount: 1000, jogMaxAbsolute: 10000, armTtlMinMs: 1000, armTtlMaxMs: 600_000, bedMaxC: 300, auditMin: 0, auditMax: 3600)

    public static let fallbackMotion = MotionSettings(enabled: false, maxPreset: "slow", defaultPreset: "slow", allowedTypes: motionTypes,
                                                      tcpSpeedMmS: ["slow": 50, "medium": 150, "fast": 250])

    public static let fallback = SafetyLimitsConfig(armRequired: false, armTtlMs: 60_000, jogDefault: JogBounds(maxAmount: 100, maxAbsolute: 1000), jogModels: [:],
                                                    bedDefaultC: 110, bedModels: [:], requireControllerId: false, auditMotionSeconds: 10, motion: fallbackMotion)

    /// "Parol6 (6-DOF)" and "parol6" name the same model.
    public static func modelKey(_ model: String?) -> String {
        (model ?? "").components(separatedBy: "(").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
    }

    private static func isBool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, isJsonBool(number) else { return nil }
        return number.boolValue
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, !isJsonBool(number) else { return nil }
        let d = number.doubleValue
        return d.isFinite ? d : nil
    }

    private static func positive(_ value: Any?) -> Double? {
        guard let d = number(value), d > 0 else { return nil }
        return d
    }

    private static func whole(_ value: Any?, _ min: Int, _ max: Int) -> Int? {
        guard let d = number(value), d == d.rounded(), d >= Double(min), d <= Double(max) else { return nil }
        return Int(d)
    }

    private static func jogBounds(_ json: Any?) -> JogBounds? {
        guard let o = json as? [String: Any] else { return nil }
        return JogBounds(maxAmount: positive(o["maxAmount"]), maxAbsolute: positive(o["maxAbsolute"]))
    }

    private static func readMotion(_ raw: Any?, _ fallback: MotionSettings) -> MotionSettings {
        guard let raw = raw as? [String: Any] else { return fallback }
        let presets = raw["presets"] as? [String: Any]
        var tcp = fallback.tcpSpeedMmS
        for name in motionPresets {
            if let value = positive((presets?[name] as? [String: Any])?["tcp_speed_limit_mm_s"]), value <= motionTcpHardMmS { tcp[name] = value }
        }
        func preset(_ value: Any?, _ keep: String) -> String {
            if let text = value as? String, motionPresets.contains(text) { return text }
            return keep
        }
        var types = fallback.allowedTypes
        if let list = raw["allowedTypes"] as? [Any] {
            var seen = Set<String>()
            types = list.compactMap { $0 as? String }.filter { motionTypes.contains($0) && seen.insert($0).inserted }
        }
        return MotionSettings(enabled: isBool(raw["enabled"]) ?? false, maxPreset: preset(raw["maxPreset"], fallback.maxPreset),
                              defaultPreset: preset(raw["defaultPreset"], fallback.defaultPreset), allowedTypes: types, tcpSpeedMmS: tcp)
    }

    private static func readConfig(_ raw: Any?, _ fallback: SafetyLimitsConfig) -> SafetyLimitsConfig {
        guard let raw = raw as? [String: Any] else { return fallback }
        let jog = raw["jog"] as? [String: Any]
        let temperature = raw["temperature"] as? [String: Any]
        let claims = raw["claims"] as? [String: Any]
        let audit = raw["audit"] as? [String: Any]
        var jogModels: [String: JogBounds] = [:]
        for (key, entry) in (jog?["models"] as? [String: Any]) ?? [:] {
            let k = modelKey(key)
            if !k.isEmpty, let bounds = jogBounds(entry) { jogModels[k] = bounds }
        }
        var bedModels: [String: Double] = [:]
        for (key, entry) in (temperature?["models"] as? [String: Any]) ?? [:] {
            let k = modelKey(key)
            if !k.isEmpty, let bed = positive((entry as? [String: Any])?["bedMaxC"]) { bedModels[k] = bed }
        }
        let defaultJog = jogBounds(jog?["default"])
        return SafetyLimitsConfig(
            armRequired: isBool(jog?["armRequired"]) ?? fallback.armRequired,
            armTtlMs: positive(jog?["armTtlMs"]).map { Int($0) } ?? fallback.armTtlMs,
            jogDefault: JogBounds(maxAmount: defaultJog?.maxAmount ?? fallback.jogDefault.maxAmount, maxAbsolute: defaultJog?.maxAbsolute ?? fallback.jogDefault.maxAbsolute),
            jogModels: jogModels,
            bedDefaultC: positive((temperature?["default"] as? [String: Any])?["bedMaxC"]) ?? fallback.bedDefaultC,
            bedModels: bedModels,
            requireControllerId: isBool(claims?["requireControllerId"]) ?? fallback.requireControllerId,
            auditMotionSeconds: whole(audit?["motionIntervalSeconds"], 0, 3600) ?? fallback.auditMotionSeconds,
            motion: readMotion(raw["motion"], fallback.motion))
    }

    /// The answer of `GET /api/safety-limits` (or of the PUT, which carries the same fields); nil when it is not a JSON object.
    public static func parse(_ data: Data) -> SafetyLimitsState? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let hard = root["hardLimits"] as? [String: Any]
        let arm = hard?["armTtlMs"] as? [String: Any]
        let audit = hard?["auditMotionIntervalSeconds"] as? [String: Any]
        return SafetyLimitsState(
            limits: readConfig(root["limits"], fallback),
            defaults: readConfig(root["defaults"], fallback),
            hard: SafetyHardLimits(
                jogMaxAmount: positive(hard?["jogMaxAmount"]) ?? fallbackHard.jogMaxAmount,
                jogMaxAbsolute: positive(hard?["jogMaxAbsolute"]) ?? fallbackHard.jogMaxAbsolute,
                armTtlMinMs: positive(arm?["min"]).map { Int($0) } ?? fallbackHard.armTtlMinMs,
                armTtlMaxMs: positive(arm?["max"]).map { Int($0) } ?? fallbackHard.armTtlMaxMs,
                bedMaxC: positive(hard?["bedMaxC"]) ?? fallbackHard.bedMaxC,
                auditMin: whole(audit?["min"], 0, 3600) ?? fallbackHard.auditMin,
                auditMax: whole(audit?["max"], 0, 3600) ?? fallbackHard.auditMax))
    }

    // MARK: the form

    /// A number as the person would type it: 100 and not 100.0.
    public static func show(_ value: Double?) -> String {
        guard let value else { return "" }
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }

    public static func motionFormOf(_ m: MotionSettings) -> MotionForm {
        var tcp: [String: String] = [:]
        for name in motionPresets { tcp[name] = show(m.tcpSpeedMmS[name]) }
        return MotionForm(enabled: m.enabled, maxPreset: m.maxPreset, defaultPreset: m.defaultPreset, allowedTypes: Set(m.allowedTypes), tcp: tcp)
    }

    public static func formOf(_ limits: SafetyLimitsConfig) -> SafetyForm {
        let keys = Set(limits.jogModels.keys).union(limits.bedModels.keys).sorted()
        return SafetyForm(
            armRequired: limits.armRequired,
            armTtlSeconds: String(Int((Double(limits.armTtlMs) / 1000).rounded())),
            requireControllerId: limits.requireControllerId,
            auditMotionSeconds: String(limits.auditMotionSeconds),
            defaultMaxAmount: show(limits.jogDefault.maxAmount),
            defaultMaxAbsolute: show(limits.jogDefault.maxAbsolute),
            defaultBedMaxC: show(limits.bedDefaultC),
            rows: keys.map { SafetyModelRow(model: $0, maxAmount: show(limits.jogModels[$0]?.maxAmount), maxAbsolute: show(limits.jogModels[$0]?.maxAbsolute), bedMaxC: show(limits.bedModels[$0])) },
            motion: motionFormOf(limits.motion))
    }

    private enum Parsed {
        case value(Double)
        case bad(SafetyProblem)
    }

    private static func parseField(_ raw: String, _ max: Double) -> Parsed {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let value = Double(text), value.isFinite else { return .bad(.number) }
        if value <= 0 || value > max { return .bad(.range) }
        return .value(value)
    }

    private static func fail(_ problem: SafetyProblem, _ field: String) -> SafetyPatchResult { SafetyPatchResult(patch: nil, problem: problem, field: field) }

    private static func rank(_ preset: String) -> Int { motionPresets.firstIndex(of: preset) ?? 0 }

    /// The `motion` part of the request: a ceiling is a number above 0 and at most 250, and a faster preset never has a lower ceiling than a slower one.
    public static func buildMotionPatch(_ form: MotionForm) -> SafetyPatchResult {
        var tcp: [String: Double] = [:]
        for name in motionPresets {
            switch parseField(form.tcp[name] ?? "", motionTcpHardMmS) {
            case .bad(let problem): return fail(problem, "motion.\(name)")
            case .value(let value): tcp[name] = value
            }
        }
        if tcp["slow"]! > tcp["medium"]! || tcp["medium"]! > tcp["fast"]! { return fail(.motionOrder, "motion.tcp") }
        if rank(form.defaultPreset) > rank(form.maxPreset) { return fail(.motionDefaultAboveMax, "motion.defaultPreset") }
        var presets: [String: Any] = [:]
        for name in motionPresets { presets[name] = ["tcp_speed_limit_mm_s": tcp[name]!] }
        let patch: [String: Any] = ["enabled": form.enabled, "maxPreset": form.maxPreset, "defaultPreset": form.defaultPreset,
                                    "allowedTypes": motionTypes.filter { form.allowedTypes.contains($0) }, "presets": presets]
        return SafetyPatchResult(patch: patch, problem: nil, field: nil)
    }

    /// The body of `PUT /api/admin/safety-limits` from the form, with every number checked against the ceilings the server reported.
    public static func buildPatch(_ form: SafetyForm, hard: SafetyHardLimits) -> SafetyPatchResult {
        let ttlText = form.armTtlSeconds.trimmingCharacters(in: .whitespaces)
        guard !ttlText.isEmpty, let ttl = Double(ttlText), ttl.isFinite else { return fail(.number, "armTtl") }
        let ttlMs = Int((ttl * 1000).rounded())
        if ttlMs < hard.armTtlMinMs || ttlMs > hard.armTtlMaxMs { return fail(.range, "armTtl") }
        let auditText = form.auditMotionSeconds.trimmingCharacters(in: .whitespaces)
        guard !auditText.isEmpty, let audit = Double(auditText), audit.isFinite, audit == audit.rounded() else { return fail(.number, "auditMotionSeconds") }
        if audit < Double(hard.auditMin) || audit > Double(hard.auditMax) { return fail(.rangeFromZero, "auditMotionSeconds") }
        func need(_ raw: String, _ max: Double, _ field: String) -> (Double?, SafetyPatchResult?) {
            switch parseField(raw, max) {
            case .bad(let problem): return (nil, fail(problem, field))
            case .value(let value): return (value, nil)
            }
        }
        let dAmount = need(form.defaultMaxAmount, hard.jogMaxAmount, "defaultMaxAmount")
        if let failure = dAmount.1 { return failure }
        let dAbsolute = need(form.defaultMaxAbsolute, hard.jogMaxAbsolute, "defaultMaxAbsolute")
        if let failure = dAbsolute.1 { return failure }
        let dBed = need(form.defaultBedMaxC, hard.bedMaxC, "defaultBedMaxC")
        if let failure = dBed.1 { return failure }

        var jogModels: [String: Any] = [:]
        var tempModels: [String: Any] = [:]
        var seen = Set<String>()
        for row in form.rows {
            let key = modelKey(row.model)
            if key.isEmpty { return fail(.model, "model") }
            if !seen.insert(key).inserted { return fail(.duplicate, key) }
            let amount = row.maxAmount.trimmingCharacters(in: .whitespaces)
            let absolute = row.maxAbsolute.trimmingCharacters(in: .whitespaces)
            let bed = row.bedMaxC.trimmingCharacters(in: .whitespaces)
            if !amount.isEmpty || !absolute.isEmpty {
                var entry: [String: Any] = [:]
                if !amount.isEmpty {
                    let r = need(amount, hard.jogMaxAmount, "\(key).maxAmount")
                    if let failure = r.1 { return failure }
                    entry["maxAmount"] = r.0!
                }
                if !absolute.isEmpty {
                    let r = need(absolute, hard.jogMaxAbsolute, "\(key).maxAbsolute")
                    if let failure = r.1 { return failure }
                    entry["maxAbsolute"] = r.0!
                }
                jogModels[key] = entry
            }
            if !bed.isEmpty {
                let r = need(bed, hard.bedMaxC, "\(key).bedMaxC")
                if let failure = r.1 { return failure }
                tempModels[key] = ["bedMaxC": r.0!]
            }
        }
        let motion = buildMotionPatch(form.motion)
        guard let motionPatch = motion.patch else { return motion }
        let patch: [String: Any] = [
            "jog": ["armRequired": form.armRequired, "armTtlMs": ttlMs, "default": ["maxAmount": dAmount.0!, "maxAbsolute": dAbsolute.0!], "models": jogModels] as [String: Any],
            "temperature": ["default": ["bedMaxC": dBed.0!], "models": tempModels] as [String: Any],
            "claims": ["requireControllerId": form.requireControllerId],
            "audit": ["motionIntervalSeconds": Int(audit)],
            "motion": motionPatch,
        ]
        return SafetyPatchResult(patch: patch, problem: nil, field: nil)
    }

    private static func canonical(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject([value]), let data = try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys]) else { return "\(value)" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Only what differs from `base` (the patch of the values the server reported). The `models` maps go whole when anything in them changed. Empty when nothing changed.
    public static func changedOnly(_ base: [String: Any], _ next: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in next {
            if let inner = value as? [String: Any], let before = base[key] as? [String: Any], key != "models" {
                let diff = changedOnly(before, inner)
                if !diff.isEmpty { out[key] = diff }
            } else if base[key] == nil || canonical(base[key]!) != canonical(value) {
                out[key] = value
            }
        }
        return out
    }

    /// The request for a save: the whole form against what the server reported. A nil patch is a problem of the form; an empty one is nothing to save.
    public static func patchFor(_ current: SafetyLimitsState, _ form: SafetyForm) -> SafetyPatchResult {
        let built = buildPatch(form, hard: current.hard)
        guard let patch = built.patch else { return built }
        let read = buildPatch(formOf(current.limits), hard: current.hard)
        let changed = read.patch.map { changedOnly($0, patch) } ?? patch
        return SafetyPatchResult(patch: changed, problem: nil, field: nil)
    }

    private static func raised(_ before: String, _ after: String) -> Bool {
        let b = before.trimmingCharacters(in: .whitespaces)
        let a = after.trimmingCharacters(in: .whitespaces)
        if b.isEmpty || b == a { return false }
        if a.isEmpty { return true }
        guard let nb = Double(b), let na = Double(a) else { return false }
        return na > nb
    }

    /// The changes of `after` against `before` that lower the protection, in a fixed order (empty when none does).
    public static func lowerings(_ before: SafetyForm, _ after: SafetyForm) -> [SafetyLowering] {
        var out: [SafetyLowering] = []
        if before.armRequired && !after.armRequired { out.append(.jogArmOff) }
        if before.requireControllerId && !after.requireControllerId { out.append(.controllerIdOff) }
        if raised(before.armTtlSeconds, after.armTtlSeconds) { out.append(.armTtlRaised) }
        if raised(before.auditMotionSeconds, after.auditMotionSeconds) { out.append(.auditLessOften) }
        var jogRaised = raised(before.defaultMaxAmount, after.defaultMaxAmount) || raised(before.defaultMaxAbsolute, after.defaultMaxAbsolute)
        var bedRaised = raised(before.defaultBedMaxC, after.defaultBedMaxC)
        // for every model named before or after: the limit that was really applied (its own, or the general one) against the one that will be
        func effective(_ form: SafetyForm, _ key: String, _ value: (SafetyModelRow) -> String, _ general: String) -> String {
            guard let row = form.rows.first(where: { modelKey($0.model) == key }) else { return general }
            let own = value(row).trimmingCharacters(in: .whitespaces)
            return own.isEmpty ? general : own
        }
        for key in Set((before.rows + after.rows).map { modelKey($0.model) }) where !key.isEmpty {
            if raised(effective(before, key, { $0.maxAmount }, before.defaultMaxAmount), effective(after, key, { $0.maxAmount }, after.defaultMaxAmount))
                || raised(effective(before, key, { $0.maxAbsolute }, before.defaultMaxAbsolute), effective(after, key, { $0.maxAbsolute }, after.defaultMaxAbsolute)) {
                jogRaised = true
            }
            if raised(effective(before, key, { $0.bedMaxC }, before.defaultBedMaxC), effective(after, key, { $0.bedMaxC }, after.defaultBedMaxC)) { bedRaised = true }
        }
        if jogRaised { out.append(.jogLimitRaised) }
        if bedRaised { out.append(.bedLimitRaised) }
        let m0 = before.motion
        let m1 = after.motion
        if !m0.enabled && m1.enabled { out.append(.motionOn) }
        if rank(m1.maxPreset) > rank(m0.maxPreset) { out.append(.motionPresetRaised) }
        if !m1.allowedTypes.isSubset(of: m0.allowedTypes) { out.append(.motionTypeAdded) }
        if motionPresets.contains(where: { (Double(m1.tcp[$0]?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0) > (Double(m0.tcp[$0]?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0) }) {
            out.append(.motionTcpRaised)
        }
        return out
    }

    /// The names of the sections a request touches, for the line the phone keeps about the change (never the values).
    public static func sectionsOf(_ patch: [String: Any]) -> String { patch.keys.sorted().joined(separator: ", ") }
}

/// The reinforced confirmation of a change that lowers the protection: the person types a word that is not on the button they pressed (so a stray tap
/// cannot confirm it) and, when the phone has a lock, unlocks the phone once more. A save that does not lower anything asks nothing.
public enum SafetyConfirmation {
    public enum Step: String, Sendable { case word, deviceLock }

    public static func wordMatches(_ typed: String, _ word: String) -> Bool {
        let w = word.trimmingCharacters(in: .whitespaces)
        return !w.isEmpty && typed.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(w) == .orderedSame
    }

    public static func needed(_ lowerings: [SafetyLowering]) -> Bool { !lowerings.isEmpty }

    /// The steps still to take: the typed word first, then the unlock of the phone when it can be asked.
    public static func steps(_ lowerings: [SafetyLowering], deviceLockAvailable: Bool) -> [Step] {
        if lowerings.isEmpty { return [] }
        return deviceLockAvailable ? [.word, .deviceLock] : [.word]
    }
}

public extension HydraClient {
    /// Every account can read the limits; the answer carries what the screen of the administrator needs.
    func safetyLimits() async throws -> SafetyLimitsState {
        let data = try await authedBody(method: "GET", path: "/api/safety-limits", timeout: 10)
        guard let state = SafetyLimitsAdmin.parse(data) else { throw ApiError(status: 502, code: "not-json") }
        return state
    }

    /// Changes the limits (administrators only); the answer carries the limits as they are now.
    func saveSafetyLimits(_ patch: [String: Any]) async throws -> SafetyLimitsState {
        let data = try await authedBody(method: "PUT", path: "/api/admin/safety-limits", body: HydraClient.json(patch), timeout: 10)
        guard let state = SafetyLimitsAdmin.parse(data) else { throw ApiError(status: 502, code: "not-json") }
        return state
    }
}
