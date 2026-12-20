// HYDRA-UMC-IOS-CONTROL - the notice of a newer version, and the version the native app declares.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import XCTest
@testable import HydraCore

private final class MapPrefs: PrefsStore {
    var values: [String: String] = [:]
    func string(_ key: String) -> String? { values[key] }
    func set(_ value: String?, _ key: String) { values[key] = value }
}

private final class OneAnswer: HttpTransport, @unchecked Sendable {
    let status: Int
    let body: String
    private(set) var asked: [HttpRequest] = []
    init(_ status: Int, _ body: String) { self.status = status; self.body = body }
    func send(_ request: HttpRequest) async throws -> HttpResponse {
        asked.append(request)
        if status == 0 { throw URLError(.notConnectedToInternet) }
        return HttpResponse(status: status, body: Data(body.utf8))
    }
}

final class UpdatesTests: XCTestCase {
    private func feed(_ tag: String, extra: String = "") -> String { "{\"tag_name\":\"\(tag)\"\(extra)}" }

    func testTheSwitchIsOffAtFirstAndKept() {
        let prefs = MapPrefs()
        XCTAssertFalse(Updates.isOn(prefs))
        Updates.setOn(true, prefs)
        XCTAssertTrue(Updates.isOn(prefs))
    }

    func testOnlyTheLatestReleaseOfThisAppIsAsked() async {
        let transport = OneAnswer(200, feed("v9.0.0"))
        let notice = await Updates.check(installed: "1.0.0", transport: transport)
        XCTAssertEqual(notice, .available("9.0.0"))
        XCTAssertEqual(transport.asked.map(\.method), ["GET"])
        XCTAssertEqual(transport.asked.first?.url, "https://api.github.com/repos/JuanenRac/HYDRA-UMC-IOS-CONTROL/releases/latest")
        XCTAssertEqual(transport.asked.first?.headers["User-Agent"], "HYDRA-UMC-IOS-CONTROL/1.0.0")
        XCTAssertNil(transport.asked.first?.headers["Authorization"])
    }

    func testNewerSameAndOlder() {
        XCTAssertEqual(Updates.read(Data(feed("v0.3.10").utf8), installed: "0.3.9"), .available("0.3.10"))
        XCTAssertEqual(Updates.read(Data(feed("v0.8.0.1").utf8), installed: "0.8.0"), .available("0.8.0.1"))
        XCTAssertEqual(Updates.read(Data(feed("v0.3.9").utf8), installed: "0.3.9"), .upToDate)
        XCTAssertEqual(Updates.read(Data(feed("v0.3.8").utf8), installed: "0.3.9"), .upToDate)
    }

    func testWhatCannotBeTrustedIsAFailure() async {
        for body in ["not json", "[]", "{}", feed("v1.0.0-rc1"), feed("latest"), feed("v1..0"), feed("v9.0.0", extra: ",\"draft\":true"),
                     feed("v9.0.0", extra: ",\"prerelease\":true")] {
            XCTAssertEqual(Updates.read(Data(body.utf8), installed: "0.3.9"), .failed, body)
        }
        for transport in [OneAnswer(403, "{}"), OneAnswer(0, "")] {
            let notice = await Updates.check(installed: "0.3.9", transport: transport)
            XCTAssertEqual(notice, .failed)
        }
    }

    /// The native app declares the version of the repository, so that the notice compares what is really installed.
    func testTheProjectDeclaresTheVersionOfTheRepository() throws {
        let swiftui = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try Data(contentsOf: swiftui.deletingLastPathComponent().appendingPathComponent("hydra-umc.project.json"))
        let version = try XCTUnwrap((JSONSerialization.jsonObject(with: manifest) as? [String: Any])?["version"] as? String)
        let project = try String(contentsOf: swiftui.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(project.contains("CFBundleShortVersionString: \"\(version)\""))
        XCTAssertTrue(project.contains("MARKETING_VERSION: \"\(version)\""))
    }
}
