import 'dart:io';
import '../shared/constants.dart';
import '../shared/platform_bridge.dart';

class StorageMonitor {
  Future<StorageInfoData> getStorageInfo() {
    return PlatformBridge.getStorageInfo();
  }

  Future<bool> hasEnoughSpaceFor(int incomingBytes, {Directory? fallbackDir}) async {
    final info = await getStorageInfo();
    if (info.totalBytes > 0) {
      return info.availableBytes >= incomingBytes + AppConstants.minSafetyFreeStorageBytes;
    }
    // On non-Android test environments, stat returns 0/0; allow if disk directory is writable
    if (fallbackDir != null) {
      return fallbackDir.existsSync();
    }
    return true;
  }
}
