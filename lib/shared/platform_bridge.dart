import 'package:flutter/services.dart';

class StorageInfoData {
  const StorageInfoData({
    required this.availableBytes,
    required this.totalBytes,
  });

  final int availableBytes;
  final int totalBytes;

  int get usedBytes => (totalBytes - availableBytes).clamp(0, totalBytes);
  double get usedFraction => totalBytes > 0 ? usedBytes / totalBytes : 0.0;
}

class SavedFileResult {
  const SavedFileResult({
    required this.uri,
    required this.savedName,
    required this.displayPath,
  });

  final String uri;
  final String savedName;
  final String displayPath;
}

class NativeNetworkInfo {
  const NativeNetworkInfo({
    required this.ip,
    required this.interfaceName,
    required this.isWifi,
    required this.isHotspot,
  });

  final String ip;
  final String interfaceName;
  final bool isWifi;
  final bool isHotspot;
}

class DirectHotspotInfo {
  const DirectHotspotInfo({
    required this.ssid,
    required this.passphrase,
    required this.ip,
    required this.interfaceName,
    this.bandLabel = 'Direct Wi-Fi',
  });

  final String ssid;
  final String passphrase;
  final String ip;
  final String interfaceName;
  final String bandLabel;

  /// Standard Wi-Fi QR code payload recognized natively by iPhone Camera.
  String get wifiQrPayload =>
      'WIFI:T:WPA;S:${_escapeWifiQrField(ssid)};P:${_escapeWifiQrField(passphrase)};;';

  static String _escapeWifiQrField(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll(';', r'\;')
        .replaceAll(',', r'\,')
        .replaceAll(':', r'\:')
        .replaceAll('"', r'\"');
  }
}

class WifiJoinOutcome {
  const WifiJoinOutcome({required this.ok, this.reason});

  final bool ok;

  /// Native failure reason: `permission`, `wifi_off`, `unsupported`,
  /// `unavailable`, `invalid`, `error`.
  final String? reason;
}

class PlatformBridge {
  PlatformBridge._();

  static const MethodChannel _channel = MethodChannel('com.nexdrop.nexdrop/platform');

  static Future<String> getDeviceModel() async {
    try {
      final result = await _channel.invokeMethod<String>('getDeviceModel');
      return (result != null && result.trim().isNotEmpty) ? result.trim() : 'Android Device';
    } catch (_) {
      return 'Android Device';
    }
  }

  static Future<int> getSdkInt() async {
    try {
      return await _channel.invokeMethod<int>('getSdkInt') ?? 33;
    } catch (_) {
      return 33;
    }
  }

  static Future<StorageInfoData> getStorageInfo() async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('getStorageInfo');
      if (map != null) {
        return StorageInfoData(
          availableBytes: (map['availableBytes'] as num?)?.toInt() ?? 0,
          totalBytes: (map['totalBytes'] as num?)?.toInt() ?? 0,
        );
      }
    } catch (_) {}
    return const StorageInfoData(availableBytes: 0, totalBytes: 0);
  }

  static Future<NativeNetworkInfo?> getWifiIpAddress() async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('getWifiIpAddress');
      if (map == null || map['ip'] == null) return null;
      return NativeNetworkInfo(
        ip: map['ip'] as String,
        interfaceName: (map['interfaceName'] as String?) ?? 'wlan0',
        isWifi: (map['isWifi'] as bool?) ?? true,
        isHotspot: (map['isHotspot'] as bool?) ?? false,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<DirectHotspotInfo> startLocalHotspot() async {
    final map = await _channel.invokeMapMethod<String, dynamic>('startLocalHotspot');
    if (map == null ||
        map['ssid'] == null ||
        map['passphrase'] == null ||
        map['ip'] == null) {
      throw PlatformException(
        code: 'HOTSPOT_FAILED',
        message: 'Could not start Direct Wi-Fi Hotspot.',
      );
    }
    return DirectHotspotInfo(
      ssid: map['ssid'] as String,
      passphrase: map['passphrase'] as String,
      ip: map['ip'] as String,
      interfaceName: (map['interfaceName'] as String?) ?? 'wlan0',
      bandLabel: (map['bandLabel'] as String?) ?? 'Direct Wi-Fi',
    );
  }

  static Future<void> stopLocalHotspot() async {
    try {
      await _channel.invokeMethod<void>('stopLocalHotspot');
    } catch (_) {}
  }

  /// Joins the receiver's Direct Hotspot from the QR payload. Returns an
  /// outcome describing success or the native failure reason.
  static Future<WifiJoinOutcome> joinReceiverWifi({
    required String ssid,
    required String passphrase,
  }) async {
    try {
      final result = await _channel.invokeMethod<Object?>('joinReceiverWifi', {
        'ssid': ssid,
        'passphrase': passphrase,
      });
      if (result is bool) {
        return WifiJoinOutcome(ok: result);
      }
      if (result is Map) {
        final ok = result['ok'] == true;
        final reason = result['reason'];
        return WifiJoinOutcome(
          ok: ok,
          reason: (reason is String && reason.isNotEmpty) ? reason : null,
        );
      }
      return const WifiJoinOutcome(ok: false, reason: 'error');
    } catch (_) {
      return const WifiJoinOutcome(ok: false, reason: 'error');
    }
  }

  /// Releases a network joined through [joinReceiverWifi].
  static Future<void> leaveReceiverWifi() async {
    try {
      await _channel.invokeMethod<void>('leaveReceiverWifi');
    } catch (_) {}
  }

  static Future<void> openHotspotSettings() async {
    try {
      await _channel.invokeMethod<void>('openHotspotSettings');
    } catch (_) {}
  }

  static Future<void> openWifiSettings() async {
    try {
      await _channel.invokeMethod<void>('openWifiSettings');
    } catch (_) {}
  }

  static Future<SavedFileResult> saveToMediaStore({
    required String tempPath,
    required String displayName,
    required String mimeType,
    required String kind,
    String? safTreeUri,
  }) async {
    final map = await _channel.invokeMapMethod<String, dynamic>('saveToMediaStore', {
      'tempPath': tempPath,
      'displayName': displayName,
      'mimeType': mimeType,
      'kind': kind,
      'safTreeUri': safTreeUri,
    });
    if (map == null || map['uri'] == null) {
      throw PlatformException(code: 'SAVE_FAILED', message: 'Empty save result');
    }
    return SavedFileResult(
      uri: map['uri'] as String,
      savedName: (map['savedName'] as String?) ?? displayName,
      displayPath: (map['displayPath'] as String?) ?? displayName,
    );
  }

  static Future<bool> openContentUri({
    String? uri,
    String? filePath,
    String mimeType = '*/*',
  }) async {
    try {
      final result = await _channel.invokeMethod<bool>('openContentUri', {
        'uri': uri,
        'filePath': filePath,
        'mimeType': mimeType,
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> pickSafFolder() async {
    try {
      return await _channel.invokeMethod<String>('pickSafFolder');
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearSafFolder(String? uri) async {
    try {
      await _channel.invokeMethod<void>('clearSafFolder', {'uri': uri});
    } catch (_) {}
  }

  static Future<void> startForegroundService({
    required String title,
    required String body,
  }) async {
    try {
      await _channel.invokeMethod<void>('startForegroundService', {
        'title': title,
        'body': body,
      });
    } catch (_) {}
  }

  static Future<void> stopForegroundService() async {
    try {
      await _channel.invokeMethod<void>('stopForegroundService');
    } catch (_) {}
  }

  static Future<String> checkLocalNetworkPermission() async {
    try {
      return await _channel.invokeMethod<String>('checkLocalNetworkPermission') ?? 'not_required';
    } catch (_) {
      return 'not_required';
    }
  }

  static Future<String> requestLocalNetworkPermission() async {
    try {
      return await _channel.invokeMethod<String>('requestLocalNetworkPermission') ?? 'not_required';
    } catch (_) {
      return 'not_required';
    }
  }

  static Future<bool> isIgnoringBatteryOptimizations() async {
    try {
      return await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations') ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> openBatteryOptimizationSettings() async {
    try {
      await _channel.invokeMethod<void>('openBatteryOptimizationSettings');
    } catch (_) {}
  }

  static Future<void> openAppSettings() async {
    try {
      await _channel.invokeMethod<void>('openAppSettings');
    } catch (_) {}
  }
}
