// The recent sign-in asked before the flash with a signed update manifest is turned on.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D). GPL-3.0-or-later.
import XCTest
@testable import HydraCore

final class RecentSignInTests: XCTestCase {
    func testTheNeedsFollowTheSwitchesAndAMissingSwitchCountsAsOn() {
        XCTAssertEqual(SignInNeeds.from([:]), SignInNeeds())
        XCTAssertEqual(SignInNeeds.from(["maintenance": ["requireTotp": ["value": false]]]), SignInNeeds(password: true, code: false))
        XCTAssertEqual(SignInNeeds.from(["maintenance": ["requireReauth": ["value": false]]]), SignInNeeds(password: true, code: true))
        XCTAssertEqual(SignInNeeds.from(["maintenance": ["requireReauth": ["value": false], "requireTotp": ["value": false]]]), SignInNeeds(password: false, code: false))
    }

    func testAProofIsCompleteOnlyWithEveryFieldAsked() {
        XCTAssertTrue(SignInProof(username: "a", password: "p", code: "123456").complete(SignInNeeds()))
        XCTAssertFalse(SignInProof(username: "a", password: "", code: "123456").complete(SignInNeeds()))
        XCTAssertFalse(SignInProof(username: "a", password: "p", code: "12").complete(SignInNeeds()))
        XCTAssertTrue(SignInProof(username: "a", password: "p", code: "").complete(SignInNeeds(password: true, code: false)))
    }

    func testOnlyTurningTheFlashOnNeedsTheProof() {
        XCTAssertTrue(ServerSecurity.turnsManifestFlashOn(["updateManifest": ["flashEnabled": true, "confirm": true]]))
        XCTAssertFalse(ServerSecurity.turnsManifestFlashOn(["updateManifest": ["flashEnabled": false]]))
        XCTAssertFalse(ServerSecurity.turnsManifestFlashOn(["health": ["open": true]]))
    }

    func testTheRefusalsHaveTheirOwnWords() {
        XCTAssertEqual(SignInRefusal.wrong.textKey, "serverOptionsSignInWrong")
        XCTAssertEqual(SignInRefusal.noSecondFactor.textKey, "serverOptionsSignInNoSecondFactor")
    }
}
