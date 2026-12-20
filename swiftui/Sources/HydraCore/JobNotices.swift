// HYDRA-UMC-IOS-CONTROL - the notification the phone itself raises when a job finishes: off until the person turns it on, rationed, and only
// information. The phone sees a job end only while the app is running, so this is not a promise to tell from the background.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import Foundation

@MainActor
public protocol LocalNotifier: AnyObject {
    /// Asks the system for permission; false when the person refused.
    func allow() async -> Bool
    /// Shows one notification. It carries no action: nothing can be commanded from it.
    func post(id: String, title: String, body: String)
}

@MainActor
public final class NoLocalNotifier: LocalNotifier {
    public nonisolated init() {}
    public func allow() async -> Bool { false }
    public func post(id: String, title: String, body: String) {}
}

/// Which finished jobs are told: the same robot not twice within the dedupe window, and a few per minute.
public struct JobNoticeRation {
    public static let idPrefix = "hydra-local-job-"
    public static let dedupeWindow: TimeInterval = 30
    public static let maxPerMinute = 3

    private var lastByRobot: [String: Date] = [:]
    private var sent: [Date] = []

    public init() {}

    public mutating func take(_ robot: String, at time: Date) -> Bool {
        if let last = lastByRobot[robot], time.timeIntervalSince(last) < JobNoticeRation.dedupeWindow { return false }
        sent.removeAll { time.timeIntervalSince($0) >= 60 }
        if sent.count >= JobNoticeRation.maxPerMinute { return false }
        lastByRobot[robot] = time
        sent.append(time)
        return true
    }
}

extension PrefKey {
    static let jobNotifications = "hydra_job_notifications"
}

public extension HydraController {
    /// The switch of the person. It stays off when the system refuses the permission.
    func setJobNotifications(_ on: Bool) async {
        jobNotificationsRefused = false
        if on {
            let allowed = await localNotifier.allow()
            jobNotificationsEnabled = allowed
            jobNotificationsRefused = !allowed
        } else {
            jobNotificationsEnabled = false
        }
        prefs.set(jobNotificationsEnabled, PrefKey.jobNotifications)
    }

    internal func tellFinishedJob(_ robot: String) {
        guard jobNotificationsEnabled, jobNoticeRation.take(robot, at: now()) else { return }
        let translator = Translator(language: Translator.resolve(chosen: chosenLanguage, preferred: Locale.preferredLanguages))
        localNotifier.post(id: JobNoticeRation.idPrefix + robot, title: "HYDRA-UMC", body: translator("noticesJobDone", ["robot": robot]))
    }
}
