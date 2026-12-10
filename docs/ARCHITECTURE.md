# HYDRA-UMC iOS Control - Architecture

## 1. What this app is

An iPhone and iPad app, written in SwiftUI, that controls the robots of a [HYDRA-UMC](https://github.com/JuanenRac/HYDRA-UMC) platform through its
[HYDRA-UMC-SERVER](https://github.com/JuanenRac/HYDRA-UMC-SERVER) over the local network. It is a client like HYDRA-UMC-STUDIO, HYDRA-UMC SUITE and HYDRA-UMC-ANDROID-CONTROL,
and speaks the same contract ([`REMOTE_API.md`](https://github.com/JuanenRac/HYDRA-UMC-SERVER/blob/main/docs/REMOTE_API.md)). It is not a safety device.

## 2. The two layers

- **`swiftui/Sources/HydraCore`** is a Swift package with no UIKit and no SwiftUI: the calls to the server (`Api.swift`), certificate trust (`Tls.swift`), the session and what is kept
  on the phone (`Storage.swift`), the global STOP (`Stop.swift`), the live link (`LiveSocket.swift`), the rules of control (`ControlRules.swift`, `Control.swift`, `DeadMan.swift`),
  pairing, discovery (Bonjour and a scan of the local network), cameras, notices and the eight language tables. `swift test` runs it on a Mac without a phone, against the pretend server of `swiftui/bench`.
- **`swiftui/App`** is the SwiftUI app: screens, theme, the windows of the STOP (drawn above alerts and sheets, so a press is never taken by a dialog) and what needs the phone
  (Keychain, Face ID, camera stream, Bluetooth, push, dictation). The interface tests of `swiftui/Tests/HydraControlUITests` run it on an iPhone simulator.

The Xcode project is not kept in the repository: [XcodeGen](https://github.com/yonaskolb/XcodeGen) makes it from `swiftui/project.yml`.

## 3. Contracts shared with the other clients

- `docs/robot_command_contract.json` (an identical copy of the file of the Android app): the names and limits of the commands. The unit tests compare the constants of the app with it.
- `docs/rest_routes.json`: the routes the app calls, checked against the server contract of the SDK by `tools/check_rest_routes.py`.
- `test/fixtures/`: the answers of the server and the stand-in server of the SDK, kept identical by `tools/sync_sdk_answers.py`.

## 4. What the app does not have

The Live Activity and the Apple Watch companion are sources in `swiftui/Extensions` that no target builds yet. There is no shortcut for Siri or the Shortcuts app.
Nothing has run on a real iPhone or iPad.
