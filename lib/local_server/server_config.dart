import 'dart:io';
import '../shared/constants.dart';

class LocalServerConfig {
  const LocalServerConfig({
    required this.bindAddress,
    required this.interfaceName,
    required this.isHotspot,
    required this.deviceName,
    this.port = 0,
    this.maxFileSizeBytes = AppConstants.defaultMaxFileSizeBytes,
    this.maxFileCount = AppConstants.defaultMaxFileCount,
    this.sessionDuration = AppConstants.defaultSessionDuration,
    this.chunkSizeBytes = AppConstants.chunkSizeBytes,
  });

  final InternetAddress bindAddress;
  final String interfaceName;
  final bool isHotspot;
  final String deviceName;
  final int port;
  final int maxFileSizeBytes;
  final int maxFileCount;
  final Duration sessionDuration;
  final int chunkSizeBytes;
}
