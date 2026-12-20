// HYDRA-UMC-IOS-CONTROL - the notice of a newer version: off by default, asked by the person, nothing downloaded or installed.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import Foundation

public enum VersionNotice: Equatable, Sendable {
    case available(String)
    case upToDate
    case failed
}

public enum Updates {
    public static let repository = "JuanenRac/HYDRA-UMC-IOS-CONTROL"
    public static let latestReleaseUrl = "https://api.github.com/repos/\(repository)/releases/latest"
    private static let prefsKey = "hydra_update_notice"

    public static func isOn(_ prefs: PrefsStore) -> Bool { prefs.bool(prefsKey) }

    public static func setOn(_ on: Bool, _ prefs: PrefsStore) { prefs.set(on, prefsKey) }

    /// The numbers of a version such as "v0.3.9" or "0.8.1.0"; nil for anything else (a pre-release tag included).
    public static func numbers(_ version: String) -> [Int]? {
        let text = version.hasPrefix("v") ? String(version.dropFirst()) : version
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 || parts.count == 4 else { return nil }
        var out: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 6, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part) else { return nil }
            out.append(value)
        }
        while out.count < 4 { out.append(0) }
        return out
    }

    /// What the public description of the latest release says about the installed version.
    public static func read(_ body: Data, installed: String) -> VersionNotice {
        guard let feed = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              feed["draft"] as? Bool != true, feed["prerelease"] as? Bool != true,
              let tag = feed["tag_name"] as? String,
              let latest = numbers(tag), let mine = numbers(installed) else { return .failed }
        if mine.lexicographicallyPrecedes(latest) {
            return .available(tag.hasPrefix("v") ? String(tag.dropFirst()) : tag)
        }
        return .upToDate
    }

    /// Asks for the latest release of this app. `transport` must trust only what the system trusts, never a server of the person.
    public static func check(installed: String, transport: HttpTransport) async -> VersionNotice {
        let request = HttpRequest(method: "GET", url: latestReleaseUrl,
                                  headers: ["Accept": "application/vnd.github+json", "User-Agent": "HYDRA-UMC-IOS-CONTROL/\(installed)"],
                                  body: nil, timeout: 15)
        guard let answer = try? await transport.send(request), answer.status == 200 else { return .failed }
        return read(answer.body, installed: installed)
    }
}

@MainActor
public extension HydraController {
    /// The switch of the notice of a newer version, off until the person turns it on.
    var updateNoticeOn: Bool {
        get { Updates.isOn(prefs) }
        set { Updates.setOn(newValue, prefs) }
    }
}
