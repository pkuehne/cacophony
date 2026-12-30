# Cacophony

Host group games and decisions from one phone. Everyone else scans a QR code and plays in their
browser. No accounts, no internet, no app to install for guests.

Cacophony is the platform. Activities are self-contained web modules that plug into it.

**Install on Android:**
[cacophony.apk](https://github.com/pkuehne/cacophony/releases/latest/download/cacophony.apk)
([newest test build](https://github.com/pkuehne/cacophony/releases/tag/test-latest))

## Try it

1. Open the link above on an Android phone (7.0 or later) and allow your browser to install apps.
2. Connect the phone to Wi-Fi, or turn on its hotspot.
3. Create a room and scan the code with another phone on the same network.

## Get updates

[Obtainium](https://github.com/ImranR98/Obtainium) tells you about new versions and installs them:

1. Install Obtainium, then open **Add App**.
2. Paste `https://github.com/pkuehne/cacophony` as the source URL and tap **Add**.

Leave **Include prereleases** off, or you will be offered every test build.

## Layout

| Path | What it is |
|---|---|
| `host_app/lib/core/` | The platform in pure Dart: room, servers, protocol, storage. No Flutter imports. |
| `host_app/lib/ui/` | Native host screens and the WebView that runs a module's host page. |
| `participant_shell/` | What guests load: join, reconnect, follow the host. |
| `module_sdk/dist/` | `party-sdk.js` and the optional `party-ui.css`. |
| `modules/` | Bundled activities. Each folder with a `manifest.json` is picked up automatically. |
| `integration_tests/` | Browser end-to-end test. |

## Build

You need Flutter 3.50 or later, plus the Android SDK with Java 21, or Xcode.

```sh
cd host_app
dart run tool/bundle.dart   # packs the shell, SDK and modules; repeat after changing any of them
flutter run --release
```

iOS needs your own signing team: open `host_app/ios/Runner.xcworkspace`, choose it under
*Signing & Capabilities*, then use `flutter run --release`.

## Test

```sh
cd host_app
dart run tool/bundle.dart
flutter test                              # units, behaviour features, host screens
node ../integration_tests/e2e.cjs         # real modules in Chromium (needs Playwright)
flutter test integration_test             # on a connected device or emulator
```

The platform's behaviour is specified in [`host_app/test/features/`](host_app/test/features).

## Docs

- [Write a module](docs/MODULE_GUIDE.md)
- [Protocol](docs/PROTOCOL.md)
- [Testing, coverage and the physical-device checklist](docs/TESTING.md)
- [Known limitations](docs/LIMITATIONS.md)

## Release

Changes collect on `main` until there is enough for a release. Each merge there updates only the
[test build](https://github.com/pkuehne/cacophony/releases/tag/test-latest).

- **With each change** users would notice, add a line to `docs/releases/unreleased.md`. Leave the
  version alone.
- **To release,** open a pull request that moves those lines into `docs/releases/<version>.md`, sums
  them up for app stores in `fastlane/metadata/android/en-US/changelogs/<build number>.txt`, and
  sets `version` in `host_app/pubspec.yaml`. **Merging it publishes that version**, once CI passes.

The build number follows from the version, so that anyone can reproduce it: `1.2.3` is
`1.2.3+10203`. CI refuses anything else.

App stores read their listing from `fastlane/metadata/android/`. After changing how the app looks,
run the **Screenshots** workflow and copy its result there.

### Signing key

Android only installs an update signed with the same key as the version it replaces. **Losing the key
means nobody can update without uninstalling, which deletes their saved data.** Keep a copy of the
file and its password somewhere safe outside GitHub, such as a password manager.

To create it once, with a JDK installed. It asks you to choose a password:

```sh
keytool -genkeypair -keystore cacophony.p12 -storetype PKCS12 -alias cacophony \
  -keyalg RSA -keysize 4096 -validity 36500 -dname "CN=Cacophony"
base64 < cacophony.p12 | tr -d '\n' > cacophony.p12.txt
```

In **Settings → Secrets and variables → Actions**, add two repository secrets:

- `ANDROID_KEYSTORE_BASE64`: the contents of `cacophony.p12.txt`. Delete that file afterwards.
- `ANDROID_KEYSTORE_PASSWORD`: the password.

Without them, test builds use a throwaway key and publishing is refused.

## Licence

[Apache 2.0](LICENSE). Modules you write are yours, under any licence you like.
