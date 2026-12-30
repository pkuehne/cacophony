# Writing a module

A module is a folder of static web files with two pages: one for the host, one for participants.
The platform handles joining, identity, reconnection and storage. The module owns its rules, state
and screens. Adding one changes no platform code.

## Quick start

```text
modules/mygame/
  manifest.json
  dist/
    host.html          runs in the host app; holds the authoritative state
    host.js
    participant.html   runs in each guest's browser
    participant.js
```

`dist/` may be hand-written, as in the bundled modules, or the output of any framework build.

```sh
cd host_app
dart run tool/bundle.dart       # validates and packs every module
dart run tool/dev_server.dart   # open the printed console URL
```

The console runs the real platform on your computer, with the host page in a frame and
participants in browser tabs. Add `--lan` to join from real phones. Re-run both commands after a
change. When it works there, `flutter run` includes it in the app.

`modules/taprace` is the smallest complete example. `modules/voting` adds storage, private state
and host participation. `modules/picker` tells some people something the others don't see.
`modules/nominations` collects free text and keeps results private until the host shows them.

## Manifest

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Stable reverse-DNS id. Also names the storage area, so never change it. |
| `name`, `version`, `description` | yes | Shown to the host. `version` is semantic. |
| `sdkVersion` | yes | `1`. Other versions are refused. |
| `hostEntry`, `participantEntry` | yes | `.html` paths inside `dist/`. |
| `participantAssets` | no | Files, or folders ending in `/`, that guests may load. **Anything not listed is host-only.** |
| `icon` | no | One emoji. |
| `minParticipants`, `maxParticipants` | no | Default 1 and 30. The host counts towards the minimum if it can participate. |
| `supportsLateJoin` | no | Default `false`: late arrivals wait in the lobby. |
| `supportsHostParticipation` | no | Default `false`. |
| `storage` | no | `{ "persistent": true, "schemaVersion": 1 }` to use storage. |

## Host page

```html
<link rel="stylesheet" href="party-ui.css">  <!-- optional -->
<script src="party-sdk.js"></script>
<script src="host.js"></script>
```

Both platform files are served next to your own. Do not copy them into `dist/`.

```js
const party = await PartySDK.host();
```

| Member | Purpose |
|---|---|
| `party.phase` | `preparing`, `running`, `paused` or `ended`. |
| `party.roster` | `[{ id, name, connected }]`, kept up to date. |
| `party.setReady(ready, reason)` | Enables the native Start button, or explains what is missing. **Nothing can start until you call this.** |
| `party.onLifecycle(({ phase }) => …)` | The host pressed Start, Pause, Resume or End. |
| `party.onParticipantEvent(({ event, participant }) => …)` | `join`, `disconnect`, `reconnect`, `rename`, `remove`. |
| `party.onAction(({ participant, type, payload }) => …)` | One handler. Return a value to answer; throw `new PartySDK.PartyError(code, message)` to refuse. |
| `party.publishSharedState(state)` | Replaces what everyone sees, including people who reconnect later. |
| `party.publishPrivateState(id, state)` | The same for one person. Nobody else ever receives it. |
| `party.broadcast(type, payload)`, `party.sendTo(id, type, payload)` | One-off messages. Not replayed after a reconnect. |
| `party.complete()` | Suggests that the activity is over. The host decides. |
| `party.storage` | `list(prefix)`, `get(key)` → `{ value, schemaVersion, updatedAt }` or `null`, `put(key, value)`, `delete(key)`, `usage()`. |
| `party.assets` | `put(id, blob)`, `url(id)`, `delete(id)`, `expose(id)` to let participants load it. |

`participant` is supplied by the platform from the connection. Never trust an identity in a payload.

## Participant page

```js
const party = await PartySDK.participant();
party.onState((shared, mine) => render());
await party.sendAction('castVote', { optionId });
```

| Member | Purpose |
|---|---|
| `party.participant` | Own `{ id, name }`. |
| `party.shared`, `party.private` | Latest snapshots, or `null`. |
| `party.onState(fn)` | Called at once if there is state, then on every change. |
| `party.sendAction(type, payload)` | Resolves with the host's answer, or rejects with a `PartyError`. Retried across reconnects and delivered at most once. |
| `party.onMessage(({ type, payload }) => …)` | Broadcasts and direct messages. |
| `party.onLifecycle(({ phase, connected, participant }) => …)` | Pauses, connection changes, renames. |
| `party.getAsset(id)`, `party.assetUrl(id)` | An asset the host page exposed. |

`PartyError.code` for a failed action is `paused`, `unavailable` (the host page failed; the outcome
is unknown), `stale_activity`, `not_eligible`, `busy`, or the message your handler threw.

## Rules that will otherwise surprise you

- **Prefer state to messages.** People refresh and reconnect all the time. If they need it to
  continue, publish it as state.
- **Shared state is public.** Never put hidden roles or unfinished results there, even if the page
  doesn't display them.
- **No inline scripts and nothing from the internet.** The content policy blocks both. Inline
  styles are fine.
- **Participant pages are sandboxed.** `localStorage`, cookies and `alert()` don't work there.
- **Guests are on plain HTTP.** Browsers withhold APIs that need a secure context, such as the
  camera, service workers and `crypto.randomUUID`.
- **State lives in the host page.** If it reloads, the activity is over and the host is offered a
  fresh start.
- **Limits:** 32 KB per participant message, 30 messages a second (bursts of 60), 256 KB per
  snapshot or document, 5 MB per asset, 25 MB of storage per module.

## Changing what you store

`storage.schemaVersion` is saved with each document. When you change your format, raise it, and
convert older documents when you read them. Write the new version only once conversion succeeds.
