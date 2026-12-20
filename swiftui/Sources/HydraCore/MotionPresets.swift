// HYDRA-UMC-IOS-CONTROL - the client side of the motion request of version 2.0 (POST /api/robot/{id}/motion): what each command becomes.
// Off by default: a move goes out in this form only when the person turned it on AND the server announces it (GET /api/motion/capability, motion_v2).
// Only the moves the request carries exactly are translated (the joints, a plain jog, a jog of amount zero that only carries the joints and the reset
// of the arm); a jog that moves an axis and carries joints solved by this phone and the moves of the XY table keep using version 1, and STOP never goes
// through here. The server clips the request to the presets of the machine; nothing is clipped here. The same rules as the Android app and STUDIO.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import Foundation

public enum MotionPresets {
    public static let presets = ["slow", "medium", "fast"]
    private static let joints = ["j1", "j2", "j3", "j4", "j5", "j6"]
    private static let axes: Set<String> = ["x", "y", "z", "a", "b", "c"]

    public static func clean(_ value: String?) -> String {
        guard let value, presets.contains(value) else { return "slow" }
        return value
    }

    private static func only(_ values: [String: Any], _ allowed: Set<String>) -> Bool { values.keys.allSatisfy(allowed.contains) }

    /// A number that is finite and not a boolean.
    private static func finite(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
        return number.doubleValue.isFinite
    }

    private static func jointMove(_ value: Any?) -> (String, [String: Any])? {
        guard let map = value as? [String: Any], only(map, Set(joints)), joints.allSatisfy({ finite(map[$0]) }) else { return nil }
        return ("joint", ["joints": map])
    }

    private static func translate(_ command: String, _ params: [String: Any]) -> (String, [String: Any])? {
        if command == "joints" { return only(params, ["joints"]) ? jointMove(params["joints"]) : nil }
        if command == "jog" {
            guard only(params, ["axis", "amount", "absolute", "target", "joints"]) else { return nil }
            if let target = params["target"], target as? String != "robot" { return nil }
            let amount = params["amount"]
            let absolute = params["absolute"] as? Bool == true
            if params["joints"] != nil {
                // A jog of amount zero with all the joints only moves the joints: the server does the same with a joint move.
                guard finite(amount), (amount as? NSNumber)?.doubleValue == 0, !absolute else { return nil }
                return jointMove(params["joints"])
            }
            guard let axis = params["axis"] as? String, axes.contains(axis), let amount, finite(amount) else { return nil }
            var target: [String: Any] = ["axis": axis, "amount": amount]
            if absolute { target["absolute"] = true }
            return ("jog", target)
        }
        // The joints a reset carries are only the picture of this phone: the server takes the home pose of the model itself.
        if command == "reset", only(params, ["target", "joints"]), params["target"] as? String == "robot" { return ("home", [:]) }
        return nil
    }

    /// The version 2.0 request that says exactly what a version 1 `payload` (`command`, `params`) says; nil when it cannot say it.
    /// The number of the command (`seq`) goes with it.
    public static func request(for payload: [String: Any], preset: String) -> [String: Any]? {
        guard let command = payload["command"] as? String,
              let (type, target) = translate(command, payload["params"] as? [String: Any] ?? [:]) else { return nil }
        var request: [String: Any] = ["schema_version": "2.0", "motion_type": type, "target": target, "preset": clean(preset)]
        if let seq = payload["seq"] { request["seq"] = seq }
        return request
    }
}
