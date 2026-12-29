// HYDRA-UMC-IOS-CONTROL - a jog starts where the joints put the tool, not at the position the server happens to hold.
import XCTest
@testable import HydraCore

final class JogPlanTests: XCTestCase {
    private let home = [0.0, -25, 20, 0, 0, 0]

    func testTheFirstStepAfterHomeIsSmallEvenWithAStoredPositionOfZero() {
        for axis in ["x", "y", "z"] {
            guard case let .send(joints, _, _) = JogPlanner.parol6(home, delta: [axis: 10], stored: { _ in 0 }) else { return XCTFail(axis) }
            for i in 0..<6 { XCTAssertLessThanOrEqual(abs(joints[i] - home[i]), JogPlanner.maxJointDelta, "\(axis) j\(i + 1)") }
        }
    }

    func testAStepAfterTurningTheBaseKeepsTheBaseWhereItIs() {
        var turned = home
        turned[0] = 90
        guard case let .send(joints, _, _) = JogPlanner.parol6(turned, delta: ["x": 1], stored: { _ in 0 }) else { return XCTFail("no plan") }
        XCTAssertEqual(joints[0], 90, accuracy: 2)
    }

    func testOnlyAGenericArmIsLeftToTheServer() {
        XCTAssertTrue(JogPlanner.needsOwnKinematics("UR5e (6-DOF)"))
        XCTAssertTrue(JogPlanner.needsOwnKinematics(Parol6.modelName))
        XCTAssertFalse(JogPlanner.needsOwnKinematics("Generic (6-DOF)"))
    }
}
