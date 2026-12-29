# Known limitations

- **Not encrypted.** Guests connect over plain HTTP. Anyone technical on the same network could
  read or alter traffic. Don't use it for sensitive votes or on networks you don't trust.
- **The app must stay open.** Android and iOS suspend apps in the background. Guests reconnect when
  the host returns, unless the system has killed the app, which ends the room.
- **Some networks block it.** Guest, hotel and office Wi-Fi often stop devices reaching each other.
  Use the phone's hotspot.
- **A new address means scanning again.** Browsers tie a guest's identity to the address, so when
  the host changes network, people rejoin. The host may need to remove their old entries.
- **A crashed WebView process on Android** may close the whole app: the WebView plugin offers no way
  to recover from it. On iOS the host is offered a fresh start.
- **A Play services restart on Android** can close the app if it happens in the first seconds after an
  activity opens. The WebView asks it for fonts, and Android closes apps that are still connected.
- **Android 17:** the app targets API 36. Targeting 37 makes `ACCESS_LOCAL_NETWORK` a runtime
  permission that must be requested before opening a room. It is declared but not yet requested.
- **iOS has only been compiled**, never run. The loopback WebView, local-network prompt and hotspot
  detection still need checking on a real iPhone.
- **IPv4 only**, one room and one activity at a time.
- **Modules are trusted code.** The sandbox around participant pages is defence in depth, not a
  basis for running modules from strangers.
- **Releases are signed with a temporary key** kept in the CI cache. When it changes, Android refuses
  to update the app until the old version is uninstalled, which deletes saved data. A permanent
  signing key is needed before wider distribution or a store listing.
