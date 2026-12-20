# Tillpy

A Flutter app for iOS and Android. Website: [tillpy.com](https://tillpy.com).

An independent, open-source mobile app for self-hosted project management servers. The first
supported server is **Plane Community Edition**.

- Connects straight to your server with a personal access token. No account, no middle server.
- Several servers at once, each synced on its own.
- Data is cached on the device; lists, filters and search work from the local copy.
- Works with home servers on plain http inside your network, after an explicit warning.

Status: preparing the first store release (phase 4 of 5).

This project is not affiliated with Plane Software, Inc. "Plane" is used only to name the server
software the app is compatible with.

## Build

Requirements: Flutter (stable), Xcode for iOS, Android SDK with JDK 17 for Android.

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter test
flutter run
```

## Live check against your own Plane server

Read-only, runs on a simulator or device so the platform's network rules apply:

```bash
flutter test integration_test/plane_live_test.dart -d <device-id> \
  --dart-define=PLANE_URL=http://192.168.1.10:8088/your-workspace \
  --dart-define=PLANE_TOKEN=<personal access token>
```

Write check, limited to one project made for testing (it creates tasks and comments there):

```bash
flutter test integration_test/plane_sandbox_test.dart -d <device-id> \
  --dart-define=PLANE_URL=http://192.168.1.10:8088/your-workspace \
  --dart-define=PLANE_TOKEN=<personal access token> \
  --dart-define=PLANE_SANDBOX_PROJECT=<project id>
```

## Try without a server

On the empty home screen choose "Try with demo data". It adds two sample connections with
projects and tasks; remove them in Connections.

## Release builds

- Android: the upload keystore lives outside the repo; `android/key.properties` (gitignored) points to
  it. Without the file, release builds are signed with the debug key.
- iOS: automatic signing with the team set in the Xcode project.
- App icon: `flutter test tool/generate_icons_test.dart` redraws every size.

## Privacy

Tokens are stored in the iOS Keychain / Android Keystore. Project data stays on your device and your
server. The app has no analytics and no crash reporting SDK.

## License

[Apache License 2.0](LICENSE).
