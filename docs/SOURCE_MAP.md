# Source map

The files of the app with a line on what each does.

```text
swiftui/Sources/HydraCore/
    Admin.swift                the pages of the account and of the administration: the second sign-in step, the access options of the server, the audit record,
    Api.swift                  the calls to HYDRA-UMC-SERVER: scheme, sign-in, session renewal, global stop
    Ble.swift                  Bluetooth LE to a HYDRA-UMC device: the contract, the cutting of messages into frames, and a client that reads the state the device
    Cameras.swift              the live camera picture: which camera belongs to a robot, the frames of the MJPEG stream and the player that
    Cell.swift                 the state of the cell as the server tells it: the settings tree (kept as it came), what is read from it, the copy
    Control.swift              what the Control screen does: the commands of a robot, its reservation, the jog (by steps and held), HOME/RESET and the works
    Controller.swift           the state of the app and what changes it: first use, sign-in, the saved session and its lock, pairing and the global STOP
    ControlRules.swift         the rules of control: what may be sent, when and with which limits
    DeadMan.swift              the continuous jog held by a dead-man: jogStart, a heartbeat while the control is held, jogStop on release
    Discovery.swift            looking for servers on the local network: which subnets to walk, and the walk
    Help.swift                 the help by topic and level with its search, and the diagnostic report a person can share
    JobNotices.swift           the notification the phone itself raises when a job finishes: off until the person turns it on, rationed, and only
    Kinematics.swift           the kinematics of the Parol6 arm, as the studio and the published app solve a Cartesian jog
    LiveSocket.swift           the live link (`/ws`): the token travels as a subprotocol, a lost link is retried with growing pauses and a refused
    MotionPresets.swift        the motion request of version 2.0: which commands it can say, off by default and only when the server announces it
    Navigation.swift           the bottom bar of the app (the same five places as the Android app) and the geometry of the STOP
    Notices.swift              the notices of the phone (what it saw while open and the messages it received), and the fault record and board
    Pairing.swift              the pairing link of the admin page of the server (hydra-umc://pair?host=..&port=..&fp=..&name=..)
    Phase4.swift               what the app does for the Cameras and Alerts pages, the 3D viewer and the push notifications of a server
    SafetyLimits.swift         the safety limits of the server an administrator can read and change
    Server.swift               what a server is: its address, and what the app keeps about the ones it used
    Stop.swift                 the global STOP: one tap, no confirmation, every robot
    Storage.swift              what is kept on the phone
    Tls.swift                  how the app reaches the server and what it trusts: HTTPS first, plain HTTP only when allowed, and certificate fingerprints kept per server
    Tr.swift                   the texts of the app in eight languages (one JSON table each, with the same keys)
    Updates.swift              the notice of a newer version: off by default, asked by the person, nothing downloaded or installed
swiftui/App/
    AppModel.swift             what the screens observe: the controller of HydraCore, the language, the search of servers and the haptic of the STOP
    HydraApp.swift             the iPhone and iPad app of HYDRA-UMC
    Theme.swift                the look: near-black backdrop, raised cards with a thin border, the metallic blue of HYDRA-UMC, amber and red only for attention
swiftui/App/Platform/
    CameraStream.swift         the camera stream of the phone, with the same certificate rules as the requests and no redirect followed
    Demo.swift                 a pretend server and phone for the interface tests and the screenshots
    Dictation.swift            dictation for the assistant: what is said is written into the text box, on the device unless the person allows Apple's online recognition
    LiveServices.swift         the live link of the phone (a WebSocket with the same certificate rules as the requests) and the file of the saved state
    PhoneBle.swift             Bluetooth LE of the phone (CoreBluetooth): the search of HYDRA-UMC devices and the link the client of HydraCore talks through
    Push.swift                 the push notifications of a server (Firebase Cloud Messaging over APNs)
    SystemServices.swift       what needs the phone: HTTP with the certificate rules, the Keychain, the preferences, Face ID / Touch ID and the network interfaces
swiftui/App/Screens/
    AdminScreens.swift         the pages of the account and of the administration, opened from More: second sign-in step, options of the server, audit record, who connects,
    AlertsScreen.swift         the Alerts page: what the phone saw and received, and the fault record and board health of the server
    CamerasScreen.swift        the Cameras page: the robot, the switch of its camera and the live picture
    ControlScreen.swift        the Control page: one robot, its run and safe mode, its reservation, the jog by steps and held, HOME/RESET, speed, outputs and works
    EntryScreens.swift         what is seen before the app is in use: start, first use, the lock and the sign-in
    HomeScreen.swift           Home: one line that says how the cell is, two figures, the next steps, the robots and the load of the server
    MainScreens.swift          the app in use: the header (with the place of the STOP), the bottom bar and the pages
    SecretField.swift          the field for a password, PIN or key: hidden at first, with an eye to show what was typed and hide it again
    Sheets.swift               the sheets: search of servers, pairing, security of the connection, help and about
    ViewerScreen.swift         the 3D viewer of the server (STUDIO's) for one robot
swiftui/App/Stop/
    StopViews.swift            the global STOP as it is drawn: the one at the top (on every screen), the round one of Control, and its answer
    StopWindows.swift          the STOP lives in windows of its own, above alerts, sheets, menus and full-screen pages, so a press is never taken by a dialog
swiftui/Extensions/
    HydraLiveActivity/         the Live Activity of a running trajectory (not built yet)
    HydraWatch/                the Apple Watch companion (not built yet)
    Strings/                   their texts in eight languages
```
