// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// GPL-3.0-or-later - see LICENSE
import Foundation

#if canImport(ActivityKit)
import ActivityKit

/// What the Live Activity of a running trajectory shows. The app has to start and update it (not written yet in the SwiftUI app);
/// the widget extension that draws it on the lock screen and in the Dynamic Island (HydraLiveActivity.swift) shares this file.
@available(iOS 16.1, *)
struct HydraJobAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    var robotName: String
    /// running, paused, finished, stopped, offline, safeMode or idle.
    var status: String
    /// The step being run, counted from 1 (0 when none), and the number of steps of the trajectory.
    var step: Int
    var total: Int
  }

  /// A fixed part is not needed: the robot name can change between jobs, so it lives in the content state.
  var title: String = "HYDRA-UMC"
}
#endif
