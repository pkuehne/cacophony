# Protocol, version 1

Module authors use the SDK and don't need this. It documents what is on the wire.

## Listeners

| Listener | Bound to | Serves |
|---|---|---|
| LAN | One Wi-Fi or hotspot IPv4 address, port 8787 if free | `/` shell, `/ws`, `/m/<capability>/…` participant files |
| Host | `127.0.0.1`, random port | `/h/<capability>/…` host files, `/h/<capability>/ws`, `/h/<capability>/~asset/<id>` |

The two share no routes. Room administration has no network interface at all: it is Dart calls from
the native UI. Both listeners require an exact `Host` header, and both WebSockets an exact `Origin`.

**Secrets**, all random and gone when the room ends:

| Secret | Grants |
|---|---|
| Invitation (in the URL fragment) | Asking to join. The host can replace it. |
| Participant credential | Resuming as one participant. Revoked on removal. |
| `/m/` capability | One participant's files for one launch. |
| `/h/` capability | One launch's host API. Only the WebView has it. |

## Envelope

```json
{
  "protocolVersion": 1,
  "sessionId": "…",
  "activityInstanceId": "…",
  "type": "module.action",
  "messageId": "…",
  "payload": {}
}
```

Off-schema messages get `server.error` with code `bad_message`; the fifth closes the connection.
So does exceeding the rate or size limit.

## Participant → server

| Type | Payload |
|---|---|
| `client.join` | `invite`, `name`, `joinKey` (random; makes a repeated join safe) |
| `client.resume` | `credential` |
| `client.leave`, `client.ping` | none |
| `module.action` | `type`, `payload`, `requestId`. Needs the current `sessionId` and `activityInstanceId`. |

## Server → participant

| Type | Payload |
|---|---|
| `session.pending` | `name` |
| `session.admitted` | `participantId`, `name`, `title`; `credential` after a join |
| `session.denied` | `code`: `bad_invite`, `locked`, `full`, `rejected`, `removed`, `bad_credential`, `replaced`, `ended`. The connection then closes. |
| `session.renamed` | `name` |
| `session.lobby` | `waitingFor` if an activity is running without them |
| `activity.start` | `module`, `url`, `phase`, `shared`, `private`. Sent again on resume. |
| `activity.phase`, `activity.end` | `phase` / none |
| `module.state` | `scope` (`shared` or `private`), `revision`, `state` |
| `module.message` | `type`, `payload` |
| `module.ack` | `requestId`, `ok`, `result` or `error` |
| `server.error` | `code`, `message`. `invalid_name` and `name_taken` leave the connection open to try again. |
| `server.pong` | none |

## Host page ⇄ server

The page opens with `host.hello { pageId }`, a random value per page load. After a dropped
connection the same `pageId` resumes. A different one during a running activity means the page
reloaded and lost its state: it gets `host.refused` and the activity pauses.

To the page: `host.init`, `host.lifecycle`, `host.participant`, `host.action`,
`host.storageResult`, `host.ping`. From it: `host.ready`, `host.complete`, `host.ack`,
`host.sendTo`, `host.broadcast`, `host.publishShared`, `host.publishPrivate`, `host.expose`,
`host.storage`, `host.pong`.

## Guarantees

- Messages on one connection arrive in order. Snapshot revisions only increase within a launch.
- Clients resend unanswered actions after reconnecting. The server remembers each participant's
  last 256 request ids per launch, so a repeat gets the original answer and is not run again.
- If the host page fails while handling an action, the sender gets `unavailable`.
- A client that can't keep up is disconnected, then recovers from snapshots.
- Clients ping every 4 seconds. Either side treats a long silence as a lost connection.

## Compatibility

`protocolVersion` and `sdkVersion` must match exactly. The shell, SDK and server ship together in
the app, so the protocol can change freely with a release; `sdkVersion` is the contract with
modules. Adding an SDK member doesn't change it. Removing or changing one does.
