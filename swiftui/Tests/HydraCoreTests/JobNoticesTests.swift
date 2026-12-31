// HYDRA-UMC-IOS-CONTROL - the notification of a finished job: off as shipped, refused permission keeps it off, and rationed.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import XCTest
@testable import HydraCore

@MainActor
private final class FakeNotifier: LocalNotifier {
    var granted = true
    var posted: [String] = []
    func allow() async -> Bool { granted }
    func post(id: String, title: String, body: String) { posted.append(id) }
}

@MainActor
final class JobNoticesTests: XCTestCase {
    func testTheSwitchShipsOffAndStaysOffWhenThePermissionIsRefused() async {
        let phone = FakeNotifier()
        let rig = Rig(localNotifier: phone)
        XCTAssertFalse(rig.controller.jobNotificationsEnabled)
        rig.controller.tellFinishedJob("A")
        XCTAssertEqual(phone.posted, [])
        phone.granted = false
        await rig.controller.setJobNotifications(true)
        XCTAssertFalse(rig.controller.jobNotificationsEnabled)
        XCTAssertTrue(rig.controller.jobNotificationsRefused)
        phone.granted = true
        await rig.controller.setJobNotifications(true)
        rig.controller.tellFinishedJob("A")
        XCTAssertEqual(phone.posted, [JobNoticeRation.idPrefix + "A"])
        await rig.controller.setJobNotifications(false)
        rig.controller.tellFinishedJob("B")
        XCTAssertEqual(phone.posted.count, 1)
    }

    func testTheSameRobotIsNotToldTwiceInTheWindow() async {
        var ration = JobNoticeRation()
        let start = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(ration.take("A", at: start))
        XCTAssertFalse(ration.take("A", at: start.addingTimeInterval(29)))
        XCTAssertTrue(ration.take("A", at: start.addingTimeInterval(31)))
    }

    func testOnlyAFewAreToldPerMinute() async {
        var ration = JobNoticeRation()
        let start = Date(timeIntervalSince1970: 1000)
        for index in 0..<JobNoticeRation.maxPerMinute { XCTAssertTrue(ration.take("R\(index)", at: start)) }
        XCTAssertFalse(ration.take("other", at: start.addingTimeInterval(59)))
        XCTAssertTrue(ration.take("other", at: start.addingTimeInterval(60)))
    }
}
