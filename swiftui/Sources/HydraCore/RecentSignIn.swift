// The recent sign-in asked before the flash with a signed update manifest is turned on: the password and a one-time code, as the web app asks.
// What is asked follows the switches of the server (maintenance.requireReauth / requireTotp, both on when the server does not say).
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D). GPL-3.0-or-later.
import Foundation

public struct SignInNeeds: Equatable, Sendable {
    public var password: Bool
    public var code: Bool

    public init(password: Bool = true, code: Bool = true) {
        self.password = password
        self.code = code
    }

    public var any: Bool { password || code }

    /// From the answer of `GET /api/admin/server-config`; a switch the server does not report counts as on.
    public static func from(_ root: [String: Any]) -> SignInNeeds {
        let maintenance = root["maintenance"] as? [String: Any]
        func on(_ name: String) -> Bool { (maintenance?[name] as? [String: Any])?["value"] as? Bool ?? true }
        let code = on("requireTotp")
        return SignInNeeds(password: code || on("requireReauth"), code: code)
    }
}

public struct SignInProof: Equatable, Sendable, CustomStringConvertible {
    public var username: String
    public var password: String
    public var code: String

    public init(username: String, password: String, code: String) {
        self.username = username
        self.password = password
        self.code = code
    }

    public func complete(_ needs: SignInNeeds) -> Bool {
        (!needs.password || !password.isEmpty) && (!needs.code || code.trimmingCharacters(in: .whitespaces).count >= 6)
    }

    public var description: String { "SignInProof(username: \(username))" }
}

public enum SignInRefusal: Equatable, Sendable {
    case missing, noSecondFactor, wrong, locked, failed

    public var textKey: String {
        switch self {
        case .missing: return "serverOptionsSignInHint"
        case .noSecondFactor: return "serverOptionsSignInNoSecondFactor"
        case .wrong: return "serverOptionsSignInWrong"
        case .locked: return "serverOptionsSignInLocked"
        case .failed: return "serverOptionsSignInFailed"
        }
    }
}

public struct SignInRefused: Error, Equatable {
    public var refusal: SignInRefusal
    public init(refusal: SignInRefusal) { self.refusal = refusal }
}
