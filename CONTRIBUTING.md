# Contributing to HYDRA-UMC-IOS-CONTROL 📱

## Technology Stack
- **Language and UI**: Swift 5.9 and SwiftUI, iOS 16 or newer.
- **Rules**: the Swift package `HydraCore` (no UIKit, no SwiftUI), tested with `swift test`.

## Guidelines
1. **Rules in the package**: what decides whether something is sent lives in `HydraCore`, with its tests; the screens only show it.
2. **The STOP first**: nothing may block, delay or cover the global STOP.
3. **Safe Area**: respect the Dynamic Island and the bottom notch in all layouts.
4. **I18n**: update the eight language tables of `swiftui/Sources/HydraCore/Resources/i18n` for any new text.
