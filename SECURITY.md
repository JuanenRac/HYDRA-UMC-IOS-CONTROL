# Security Policy 🔒 (HYDRA-UMC-IOS-CONTROL)

## Reporting a Vulnerability

Focus on **Keychain security** and **Secure Token storage** in the SwiftUI app.

Report privately to `electrohobby3d@gmail.com`.

## Credentials

The client never pre-populates a reusable administrator password. Operators
enter the credentials issued by their server bootstrap process; tokens are
stored through the platform's secure storage mechanism (the iOS Keychain,
this device only). The 3D view is a web page that keeps the session token in
a web storage that is never written to disk and is gone when the view closes.
