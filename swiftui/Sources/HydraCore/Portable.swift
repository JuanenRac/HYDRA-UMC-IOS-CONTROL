// HYDRA-UMC-IOS-CONTROL - the few things the rules need that the phone and the machine that tests them give differently, and two helpers for
// the trees the server sends.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import Foundation

/// Whether a number read from JSON was written as true or false.
func isJsonBool(_ number: NSNumber) -> Bool {
#if canImport(Darwin)
    return CFGetTypeID(number) == CFBooleanGetTypeID()
#else
    return String(cString: number.objCType) == "c"
#endif
}

/// The order a STOP took away before it could leave.
struct CommandDropped: Error {}

enum Tree {
    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        func text(_ value: Any) -> Data? { try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys]) }
        return text(a) == text(b)
    }

    /// Takes back what an order changed (`before` to `after`), field by field, only where the field still says what the order put there.
    static func undo(_ current: inout [String: Any], before: [String: Any], after: [String: Any]) {
        for key in Set(before.keys).union(after.keys) where !same(before[key], after[key]) {
            if let old = before[key] as? [String: Any], let new = after[key] as? [String: Any], var inner = current[key] as? [String: Any] {
                undo(&inner, before: old, after: new)
                current[key] = inner
            } else if same(current[key], after[key]) {
                current[key] = before[key]
            }
        }
    }
}
