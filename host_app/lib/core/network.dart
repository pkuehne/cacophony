import 'dart:io';

class LanAddress {
  const LanAddress(this.interfaceName, this.ip, this.rank);
  final String interfaceName;
  final String ip;
  final int rank;

  bool get isHotspot => rank == 1;

  @override
  bool operator ==(Object other) => other is LanAddress && other.ip == ip;
  @override
  int get hashCode => ip.hashCode;
  @override
  String toString() => '$ip ($interfaceName)';
}

/// Classifies an interface: lower is better, null is never used.
///
/// Cellular, VPN and other tunnel interfaces are excluded by name because a
/// carrier may hand out private (10.x) addresses that look like a LAN.
LanAddress? classifyAddress(String name, String ip) {
  final n = name.toLowerCase();
  const never = [
    'rmnet', 'ccmni', 'pdp_ip', 'wwan', 'v4-rmnet', 'clat', 'seth', // cellular
    'tun', 'tap', 'utun', 'ppp', 'ipsec', 'wg', 'awdl', 'llw', 'lo', // tunnels etc.
    'docker', 'veth', 'virbr', 'dummy', 'p2p-dev', 'radio', 'epdg',
  ];
  if (never.any(n.startsWith) || !isPrivateIPv4(ip)) return null;
  final int rank;
  if (RegExp(r'^(ap\d|swlan|softap|bridge\d|wlan1|wigig)').hasMatch(n)) {
    rank = 1; // This device's own hotspot.
  } else if (RegExp(r'^(wlan|en\d|wl)').hasMatch(n)) {
    rank = 0; // Wi-Fi.
  } else {
    rank = 2; // Ethernet adapters, emulators, desktop development.
  }
  return LanAddress(name, ip, rank);
}

bool isPrivateIPv4(String ip) {
  final parts = ip.split('.').map(int.tryParse).toList();
  if (parts.length != 4 || parts.any((x) => x == null || x < 0 || x > 255)) return false;
  final a = parts[0]!, b = parts[1]!;
  return a == 10 || (a == 172 && b >= 16 && b < 32) || (a == 192 && b == 168);
}

/// Usable LAN addresses, best first.
Future<List<LanAddress>> findLanAddresses() async {
  final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
  final found = <LanAddress>[
    for (final i in interfaces)
      for (final a in i.addresses) ?classifyAddress(i.name, a.address),
  ];
  found.sort((a, b) => a.rank != b.rank ? a.rank - b.rank : a.ip.compareTo(b.ip));
  return found;
}
