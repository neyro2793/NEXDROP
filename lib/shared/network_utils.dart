import 'dart:io';

import 'platform_bridge.dart';

class LocalInterfaceCandidate {
  const LocalInterfaceCandidate({
    required this.address,
    required this.interfaceName,
    required this.isWifiOrHotspot,
    required this.isHotspot,
  });

  final InternetAddress address;
  final String interfaceName;
  final bool isWifiOrHotspot;
  final bool isHotspot;
}

class NetworkUtils {
  NetworkUtils._();

  static Future<LocalInterfaceCandidate?> findLocalWifiOrHotspotInterface() async {
    // 1. Prefer native Android ConnectivityManager / NetworkInterface lookup
    final native = await PlatformBridge.getWifiIpAddress();
    if (native != null) {
      final parsed = InternetAddress.tryParse(native.ip);
      if (parsed != null && !parsed.isLoopback && !parsed.isLinkLocal) {
        return LocalInterfaceCandidate(
          address: parsed,
          interfaceName: native.interfaceName,
          isWifiOrHotspot: native.isWifi || native.isHotspot,
          isHotspot: native.isHotspot,
        );
      }
    }

    // 2. Fallback to Dart NetworkInterface inspection (useful in tests & non-standard Android devices)
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );

      final ranked = <LocalInterfaceCandidate>[];
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (_isExcludedInterface(name)) continue;

        for (final addr in iface.addresses) {
          if (addr.isLoopback || addr.isLinkLocal) continue;
          if (!_isPrivateIpv4(addr.address)) continue;

          final isHotspot = name.startsWith('ap') ||
              name.startsWith('swlan') ||
              name.contains('hotspot');
          final isWifi = name.startsWith('wlan') ||
              name.startsWith('wifi') ||
              isHotspot;

          ranked.add(
            LocalInterfaceCandidate(
              address: addr,
              interfaceName: iface.name,
              isWifiOrHotspot: isWifi,
              isHotspot: isHotspot,
            ),
          );
        }
      }

      if (ranked.isEmpty) return null;
      ranked.sort((a, b) {
        if (a.isWifiOrHotspot != b.isWifiOrHotspot) {
          return a.isWifiOrHotspot ? -1 : 1;
        }
        return a.interfaceName.compareTo(b.interfaceName);
      });
      return ranked.first;
    } catch (_) {
      return null;
    }
  }

  static bool _isExcludedInterface(String name) {
    return name.startsWith('tun') ||
        name.startsWith('ppp') ||
        name.startsWith('rmnet') ||
        name.startsWith('ccmni') ||
        name.startsWith('lo') ||
        name.startsWith('dummy');
  }

  static bool _isPrivateIpv4(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final a = int.tryParse(parts[0]);
    final b = int.tryParse(parts[1]);
    if (a == null || b == null) return false;
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    return false;
  }
}
