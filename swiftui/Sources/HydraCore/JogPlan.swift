// HYDRA-UMC-IOS-CONTROL - what a jog of the arm has to send, worked out from the joints it has now.

/// The outcome of planning one jog step.
public enum JogPlan: Equatable {
    /// The joints to send and, for each axis whose stored value changes, the absolute value it ends at.
    case send(joints: [Double], axes: [String], values: [Double])
    case outOfReach
    /// One step would swing a joint further than `JogPlanner.maxJointDelta`.
    case swing
}

public enum JogPlanner {
    /// The largest swing of one joint a single step may ask for, in degrees (the limit of HYDRA-UMC-STUDIO).
    public static let maxJointDelta = 20.0
    public static let axes = ["x", "y", "z", "a", "b", "c"]

    /// The models that need kinematics of their own: the server cannot solve a jog for them.
    private static let withOwnKinematics: Set<String> = [
        "parol6 (6-dof)", "faze4 (6-dof)", "ar3 (6-dof)", "ar4 (6-dof)", "ur3e (6-dof)", "ur5e (6-dof)", "ur10e (6-dof)",
        "ur16e (6-dof)", "ur20 (6-dof)", "xarm6 (6-dof)", "lite 6 (6-dof)", "e.do (6-dof)", "gen3 lite (6-dof)",
        "m-710ic (6-dof)", "so-arm100 (5-dof)", "gen2 (6-dof)", "piper (6-dof)", "z1 (6-dof)", "viperx 300 (6-dof)",
        "widowx 250 (6-dof)", "koch v1.1 (5-dof)", "ur3 (6-dof)", "ur5 (6-dof)", "ur10 (6-dof)",
    ]

    public static func needsOwnKinematics(_ model: String) -> Bool { withOwnKinematics.contains(model.lowercased()) }

    /// The range of the base (J1) in degrees. The models the server holds with another range than -180 to 180; the Parol6 keeps the narrower one of the arm.
    private static let baseRanges: [String: Double] = [
        "ar4 (6-dof)": 170, "ur3e (6-dof)": 360, "ur5e (6-dof)": 360, "ur10e (6-dof)": 360, "ur16e (6-dof)": 360, "ur20 (6-dof)": 360,
        "xarm6 (6-dof)": 360, "lite 6 (6-dof)": 360, "gen3 lite (6-dof)": 154.1, "piper (6-dof)": 150,
    ]

    public static func baseRange(_ model: String) -> (low: Double, high: Double) {
        if model == Parol6.modelName { return Parol6.limits["j1"]! }
        let limit = baseRanges[model.lowercased()] ?? 180
        return (-limit, limit)
    }

    /// A Parol6 step of `delta` (axis to millimetres or degrees) from `joints`; `stored` is the position the server has.
    /// The start is where the joints put the tool, never `stored`.
    public static func parol6(_ joints: [Double], delta: [String: Double], stored: (String) -> Double) -> JogPlan {
        let from = Parol6.cartesian(joints)
        let to = axes.indices.map { from[$0] + (delta[axes[$0]] ?? 0) }
        guard let next = Parol6.jointsOrNil(x: to[0], y: to[1], z: to[2], a: to[3], b: to[4], c: to[5]) else { return .outOfReach }
        if next.indices.contains(where: { abs(next[$0] - joints[$0]) > maxJointDelta }) { return .swing }
        return changed(next, to, moved: Set(delta.keys), stored: stored)
    }

    /// After the base turned: the joints with the axes of `stored` that no longer say where the tool of a Parol6 is.
    public static func parol6Position(_ joints: [Double], stored: (String) -> Double) -> JogPlan {
        changed(joints, Parol6.cartesian(joints), moved: [], stored: stored)
    }

    private static func changed(_ joints: [Double], _ to: [Double], moved: Set<String>, stored: (String) -> Double) -> JogPlan {
        let kept = axes.indices.filter { moved.contains(axes[$0]) || abs(to[$0] - stored(axes[$0])) > 0.5 }
        return .send(joints: joints, axes: kept.map { axes[$0] }, values: kept.map { to[$0] })
    }
}
