import 'package:cacophony/core/network.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Wi-Fi is preferred over hotspot over anything else', () {
    expect(classifyAddress('wlan0', '192.168.1.5')!.rank, 0);
    expect(classifyAddress('en0', '192.168.1.5')!.rank, 0);
    expect(classifyAddress('swlan0', '192.168.43.1')!.isHotspot, isTrue);
    expect(classifyAddress('ap0', '192.168.43.1')!.isHotspot, isTrue);
    expect(classifyAddress('bridge100', '172.20.10.1')!.isHotspot, isTrue);
    expect(classifyAddress('eth0', '10.0.2.15')!.rank, 2);
  });
  test('cellular, VPN and loopback are never used, even with private addresses', () {
    for (final n in ['rmnet_data0', 'ccmni1', 'pdp_ip0', 'v4-rmnet_data0', 'tun0', 'utun3', 'ppp0', 'lo']) {
      expect(classifyAddress(n, '10.20.30.40'), isNull, reason: n);
    }
  });
  test('public addresses are never used', () {
    for (final ip in ['8.8.8.8', '172.32.0.1', '100.64.0.1', '169.254.1.1', '192.169.0.1', 'junk']) {
      expect(classifyAddress('wlan0', ip), isNull, reason: ip);
    }
  });
}
