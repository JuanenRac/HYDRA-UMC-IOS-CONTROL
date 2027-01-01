// HYDRA-UMC-IOS-CONTROL - the safety limits of the server: the reading of the answer, the body of a change, the changes that ask first and the reinforced confirmation.
// All data is invented.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import XCTest
@testable import HydraCore

final class SafetyLimitsTests: XCTestCase {
    private let answer = """
    {"limits":{
      "jog":{"armRequired":true,"armTtlMs":30000,"default":{"maxAmount":100,"maxAbsolute":1000},"models":{"Parol6 (6-DOF)":{"maxAmount":50}}},
      "temperature":{"default":{"bedMaxC":110},"models":{"parol6":{"bedMaxC":90}}},
      "claims":{"requireControllerId":true},
      "audit":{"motionIntervalSeconds":10},
      "motion":{"enabled":false,"maxPreset":"slow","defaultPreset":"slow","allowedTypes":["joint","jog","bogus"],
        "presets":{"slow":{"tcp_speed_limit_mm_s":50},"medium":{"tcp_speed_limit_mm_s":150},"fast":{"tcp_speed_limit_mm_s":999}}}},
     "defaults":{"jog":{"armRequired":false,"armTtlMs":60000,"default":{"maxAmount":100,"maxAbsolute":1000}}},
     "hardLimits":{"jogMaxAmount":1000,"jogMaxAbsolute":10000,"armTtlMs":{"min":1000,"max":600000},"bedMaxC":300,"auditMotionIntervalSeconds":{"min":0,"max":3600}}}
    """

    private func state() throws -> SafetyLimitsState { try XCTUnwrap(SafetyLimitsAdmin.parse(Data(answer.utf8))) }
    private func form() throws -> SafetyForm { SafetyLimitsAdmin.formOf(try state().limits) }
    private func text(_ patch: [String: Any]) -> String { String(decoding: HydraClient.json(patch), as: UTF8.self) }

    func testTheAnswerIsReadAndAValueItDoesNotUnderstandKeepsTheConservativeOne() throws {
        let limits = try state().limits
        XCTAssertTrue(limits.armRequired)
        XCTAssertEqual(limits.armTtlMs, 30_000)
        XCTAssertEqual(limits.jogModels["parol6"]?.maxAmount, 50)
        XCTAssertEqual(limits.bedModels["parol6"], 90)
        XCTAssertTrue(limits.requireControllerId)
        XCTAssertFalse(limits.motion.enabled)
        XCTAssertEqual(limits.motion.allowedTypes, ["joint", "jog"])
        // the fast ceiling is above the hard 250: it is not used
        XCTAssertEqual(limits.motion.tcpSpeedMmS["fast"], 250)
        XCTAssertEqual(try state().hard.jogMaxAbsolute, 10000)
    }

    func testATextThatIsNotAnObjectOrAServerWithoutTheMotionSectionGivesTheDefaults() throws {
        XCTAssertNil(SafetyLimitsAdmin.parse(Data("no".utf8)))
        XCTAssertNil(SafetyLimitsAdmin.parse(Data("[1]".utf8)))
        let old = try XCTUnwrap(SafetyLimitsAdmin.parse(Data(#"{"limits":{"jog":{"armRequired":false}}}"#.utf8)))
        XCTAssertFalse(old.limits.motion.enabled)
        XCTAssertEqual(old.hard, SafetyLimitsAdmin.fallbackHard)
    }

    func testAFormThatIsNotTouchedSendsNothing() throws {
        let result = SafetyLimitsAdmin.patchFor(try state(), try form())
        XCTAssertTrue(result.ok)
        XCTAssertTrue(result.patch?.isEmpty ?? false)
    }

    func testOnlyWhatChangedIsSentAndTheMotionSectionTravelsUnderItsOwnKey() throws {
        var f = try form()
        f.auditMotionSeconds = "30"
        XCTAssertEqual(text(try XCTUnwrap(SafetyLimitsAdmin.patchFor(try state(), f).patch)), #"{"audit":{"motionIntervalSeconds":30}}"#)
        var m = try form()
        m.motion.enabled = true
        XCTAssertEqual(text(try XCTUnwrap(SafetyLimitsAdmin.patchFor(try state(), m).patch)), #"{"motion":{"enabled":true}}"#)
    }

    func testNumbersAreCheckedAgainstTheCeilingsTheServerReported() throws {
        let hard = try state().hard
        func problem(_ change: (inout SafetyForm) -> Void) throws -> SafetyProblem? {
            var f = try form()
            change(&f)
            return SafetyLimitsAdmin.buildPatch(f, hard: hard).problem
        }
        XCTAssertEqual(try problem { $0.defaultMaxAmount = "abc" }, .number)
        XCTAssertEqual(try problem { $0.defaultMaxAmount = "1001" }, .range)
        XCTAssertEqual(try problem { $0.defaultBedMaxC = "0" }, .range)
        XCTAssertEqual(try problem { $0.armTtlSeconds = "0.5" }, .range)
        XCTAssertEqual(try problem { $0.auditMotionSeconds = "3601" }, .rangeFromZero)
        XCTAssertEqual(try problem { $0.auditMotionSeconds = "1.5" }, .number)
        var empty = try form()
        empty.defaultMaxAmount = ""
        XCTAssertEqual(SafetyLimitsAdmin.buildPatch(empty, hard: hard).field, "defaultMaxAmount")
    }

    func testThePerModelRowsMustHaveANameBeUniqueAndStayInsideTheCeilings() throws {
        let hard = try state().hard
        var named = try form()
        named.rows.append(SafetyModelRow(model: " ", maxAmount: "1"))
        XCTAssertEqual(SafetyLimitsAdmin.buildPatch(named, hard: hard).problem, .model)
        var twice = try form()
        twice.rows.append(SafetyModelRow(model: "Parol6 (x)", maxAmount: "1"))
        XCTAssertEqual(SafetyLimitsAdmin.buildPatch(twice, hard: hard).problem, .duplicate)
        var high = try form()
        high.rows = [SafetyModelRow(model: "faze4", maxAmount: "5000")]
        XCTAssertEqual(SafetyLimitsAdmin.buildPatch(high, hard: hard).problem, .range)
        var removed = try form()
        removed.rows = [SafetyModelRow(model: "parol6")]
        let patch = try XCTUnwrap(SafetyLimitsAdmin.buildPatch(removed, hard: hard).patch)
        XCTAssertEqual(((patch["jog"] as? [String: Any])?["models"] as? [String: Any])?.count, 0)
        XCTAssertEqual(((patch["temperature"] as? [String: Any])?["models"] as? [String: Any])?.count, 0)
    }

    func testTheMotionCeilingsAreAbove0AtMost250AndNeverLowerForAFasterPreset() throws {
        let base = try form().motion
        func built(slow: String = "50", medium: String = "150", fast: String = "250", max: String = "slow", standard: String = "slow") -> SafetyPatchResult {
            var m = base
            m.tcp = ["slow": slow, "medium": medium, "fast": fast]
            m.maxPreset = max
            m.defaultPreset = standard
            return SafetyLimitsAdmin.buildMotionPatch(m)
        }
        XCTAssertTrue(built().ok)
        XCTAssertEqual(built(fast: "251").problem, .range)
        XCTAssertEqual(built(slow: "0").problem, .range)
        XCTAssertEqual(built(medium: "").problem, .number)
        XCTAssertEqual(built(slow: "200", medium: "100").problem, .motionOrder)
        XCTAssertEqual(built(max: "slow", standard: "fast").problem, .motionDefaultAboveMax)
        let body = try XCTUnwrap(built(max: "medium", standard: "slow").patch)
        XCTAssertEqual(body["maxPreset"] as? String, "medium")
        XCTAssertEqual(body["enabled"] as? Bool, false)
    }

    func testWhatLowersAProtectionIsListedAndWhatTightensOneIsNot() throws {
        let before = try form()
        func lowers(_ change: (inout SafetyForm) -> Void) -> [SafetyLowering] {
            var after = before
            change(&after)
            return SafetyLimitsAdmin.lowerings(before, after)
        }
        XCTAssertEqual(SafetyLimitsAdmin.lowerings(before, before), [])
        XCTAssertEqual(lowers { $0.armRequired = false }, [.jogArmOff])
        XCTAssertEqual(lowers { $0.requireControllerId = false }, [.controllerIdOff])
        XCTAssertEqual(lowers { $0.armTtlSeconds = "40" }, [.armTtlRaised])
        XCTAssertEqual(lowers { $0.auditMotionSeconds = "20" }, [.auditLessOften])
        XCTAssertEqual(lowers { $0.defaultMaxAmount = "200" }, [.jogLimitRaised])
        XCTAssertEqual(lowers { $0.defaultBedMaxC = "120" }, [.bedLimitRaised])
        // removing the limit of a model falls back to the default, which may be higher
        XCTAssertEqual(lowers { $0.rows = [] }, [.jogLimitRaised, .bedLimitRaised])
        // a new row may raise what one model had through the default
        XCTAssertEqual(lowers { $0.rows.append(SafetyModelRow(model: "ar4", maxAmount: "1000")) }, [.jogLimitRaised])
        XCTAssertEqual(lowers { $0.rows.append(SafetyModelRow(model: "ur5", bedMaxC: "200")) }, [.bedLimitRaised])
        // tightening asks nothing
        XCTAssertEqual(lowers { $0.armTtlSeconds = "10"; $0.auditMotionSeconds = "5"; $0.defaultMaxAmount = "50"; $0.defaultBedMaxC = "100" }, [])
        for lowering in SafetyLowering.allCases { XCTAssertFalse(lowering.textKey.isEmpty) }
    }

    func testTheMotionSectionLowersAProtectionWhenItIsTurnedOnRaisedOrWidened() throws {
        let before = try form()
        func lowers(_ change: (inout SafetyForm) -> Void) -> [SafetyLowering] {
            var after = before
            change(&after)
            return SafetyLimitsAdmin.lowerings(before, after)
        }
        XCTAssertEqual(lowers { $0.motion.enabled = true }, [.motionOn])
        XCTAssertEqual(lowers { $0.motion.maxPreset = "fast" }, [.motionPresetRaised])
        XCTAssertEqual(lowers { _ = $0.motion.allowedTypes.insert("home") }, [.motionTypeAdded])
        XCTAssertEqual(lowers { $0.motion.tcp["slow"] = "60" }, [.motionTcpRaised])
        // turning it off, a lower preset, one type fewer or a lower ceiling ask nothing
        var on = before
        on.motion.enabled = true
        on.motion.maxPreset = "fast"
        XCTAssertEqual(SafetyLimitsAdmin.lowerings(on, before), [])
    }

    func testTheSectionsNamedOnThePhoneNeverCarryAValue() {
        XCTAssertEqual(SafetyLimitsAdmin.sectionsOf(["motion": ["enabled": true], "audit": ["motionIntervalSeconds": 5]]), "audit, motion")
    }

    func testAModelNameIsTheSameWithOrWithoutItsParenthesisAndCase() throws {
        XCTAssertEqual(SafetyLimitsAdmin.modelKey("Parol6 (6-DOF)"), "parol6")
        XCTAssertEqual(SafetyLimitsAdmin.modelKey(nil), "")
        XCTAssertNotNil(try state().limits.jogModels["parol6"])
    }

    func testTheReinforcedConfirmationAsksOnlyForAChangeThatLowersAProtection() {
        XCTAssertFalse(SafetyConfirmation.needed([]))
        XCTAssertTrue(SafetyConfirmation.needed([.motionOn]))
        XCTAssertEqual(SafetyConfirmation.steps([], deviceLockAvailable: true), [])
        XCTAssertEqual(SafetyConfirmation.steps([.motionOn], deviceLockAvailable: true), [.word, .deviceLock])
        XCTAssertEqual(SafetyConfirmation.steps([.motionOn], deviceLockAvailable: false), [.word])
        XCTAssertTrue(SafetyConfirmation.wordMatches("  confirm ", "CONFIRM"))
        XCTAssertFalse(SafetyConfirmation.wordMatches("confirma", "CONFIRM"))
        XCTAssertFalse(SafetyConfirmation.wordMatches("", ""))
    }
}

private func pathOf(_ request: HttpRequest) -> String { URL(string: request.url)?.path ?? "" }

@MainActor
final class SafetyLimitsClientTests: XCTestCase {
    private func makeRig(_ extra: @escaping @Sendable (HttpRequest) -> HttpResponse?) -> Rig {
        Rig { request in
            if let answer = extra(request) { return answer }
            return try await healthy(request)
        }
    }

    func testTheLimitsAreSavedWithAPutOfWhatChanged() async throws {
        let rig = makeRig { request in
            guard pathOf(request) == "/api/admin/safety-limits" || pathOf(request) == "/api/safety-limits" else { return nil }
            return reply(200, request.method == "GET" ? #"{"limits":{"audit":{"motionIntervalSeconds":10}}}"# : #"{"limits":{"audit":{"motionIntervalSeconds":30}}}"#)
        }
        await rig.signIn()
        let client = try XCTUnwrap(rig.controller.adminClient)
        let current = try await client.safetyLimits()
        var next = SafetyLimitsAdmin.formOf(current.limits)
        next.auditMotionSeconds = "30"
        let patch = try XCTUnwrap(SafetyLimitsAdmin.patchFor(current, next).patch)
        let saved = try await client.saveSafetyLimits(patch)
        XCTAssertEqual(saved.limits.auditMotionSeconds, 30)
        let put = rig.transport.requests.last { pathOf($0) == "/api/admin/safety-limits" }
        XCTAssertEqual(put?.method, "PUT")
        XCTAssertEqual(String(decoding: put?.body ?? Data(), as: UTF8.self), #"{"audit":{"motionIntervalSeconds":30}}"#)
    }
}
