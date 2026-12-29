# Testing

| Layer | Where | What it uses |
|---|---|---|
| Behaviour (BDD) | `host_app/test/features/*.feature` | Gherkin against the real room, servers and sockets, with synthetic modules |
| Units | `host_app/test/unit/` | Names, manifests, storage, network choice, protocol, log |
| Host screens | `host_app/test/host_ui_test.dart` | Real widgets, room and guests; the WebView is replaced |
| Browser | `integration_tests/e2e.cjs` | Real shell, SDK and modules in Chromium |
| Device | `host_app/integration_test/` | Android emulator in CI: real WebView, network and storage |
| Guest from outside | `.github/scripts/lan-test.sh` | The release APK on Android 17, reached from outside the emulator |

CI runs all of them on every push, and compiles the iOS app.

## Behaviour features

Scenarios carry the requirement ids they cover as tags, so `grep -rn "FR-05.7" host_app/test`
finds the evidence for one. Step definitions are in `behaviour_test.dart`, the actors in
`support/world.dart`. A step that is undefined, ambiguous or unused fails the run.

To add behaviour, write the scenario first, then run:

```sh
flutter test test/behaviour_test.dart --plain-name "part of the scenario name"
```

`11_scale.feature` is the reproducible 30-client test. It measures the platform over loopback, not
a real Wi-Fi network.

## Physical-device checklist

Emulators can't answer these. **None has been done yet.** Record device, OS version and result.

| # | Check | Covers | Result |
|---|---|---|---|
| 1 | Android host; iPhone Safari and Android Chrome scan, join and vote | AC-01, NFR-05 | |
| 2 | iPhone host; the same | AC-01, NFR-01 | |
| 3 | Unplug the router's internet and repeat 1 | AC-02, NFR-06 | |
| 4 | Host on its own hotspot; the address shown works | FR-01.5 | |
| 5 | Mobile data left on: the code still shows the Wi-Fi address | FR-01.5 | |
| 6 | Guest locks their phone for a minute, unlocks: back in place | AC-07 | |
| 7 | Host switches app for 5 and 60 seconds: guests return, activity continues | AC-11 | |
| 8 | Host leaves Wi-Fi and comes back mid-vote | AC-11 | |
| 9 | Screen stays awake while hosting, and sleeps normally afterwards | FR-01.7 | |
| 10 | Save a question, force-quit, reopen: it's still there | AC-09 | |
| 11 | TalkBack or VoiceOver through join, vote and host controls | NFR-07 | |
| 12 | Ten or more real phones, voting at once | NFR-03, NFR-04 | |
| 13 | Rename someone with the phone's own keyboard: the new name is used | FR-03.2 | |
