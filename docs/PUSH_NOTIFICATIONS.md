# Push notifications from the server

HYDRA-UMC-SERVER can tell this iPhone, even with the app closed, when a job finishes, when a global stop is issued and when the
heartbeat of an operator is lost. They travel through Firebase Cloud Messaging, which delivers them with the Apple Push
Notification service.

**They only inform.** A notification carries a title and a sentence. The app registers no category and no action: nothing can
be stopped, moved or confirmed from it, and tapping it only opens the app.

## The Firebase configuration of the build

The configuration file is not kept in the repository. The build copies `swiftui/GoogleService-Info.plist` into the app when
it is there (Git ignores it).

It must be the file of an Apple app registered in the Firebase project with the bundle id `com.hydraumc.hydraUmcControl.native`.

Without it (a clone of the repository) the app builds and works the same, with push off.

## What is still missing to receive one on an iPhone

1. An Apple Developer Program membership (paid). The push service is not available to a free account.
2. An APNs authentication key (`.p8`) of that account, uploaded to the Firebase project (Project settings, Cloud Messaging).
3. The Push Notifications capability in the App ID and a provisioning profile with it, to sign the app, and the entitlement
   added to `swiftui/project.yml`.
4. The server: push switched on and the key of the Firebase service account in place (see `docs/PUSH_NOTIFICATIONS.md` of
   HYDRA-UMC-SERVER).

None of the first three exists yet.

## What is tested, and what is not

The registration, its removal and a build without the configuration are covered by tests against a simulated server and a
simulated system. No notification has been received on a real iPhone.
