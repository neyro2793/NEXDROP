import 'dart:io';

import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../security/file_validator.dart';
import '../shared/constants.dart';

enum SendFileStatus { pending, uploading, verifying, completed, failed }

class SendFileItem {
  SendFileItem({
    required this.id,
    required this.file,
    required this.name,
    required this.sizeBytes,
    required this.mimeType,
    required this.mediaKind,
    this.sentBytes = 0,
    this.status = SendFileStatus.pending,
    this.errorMessage,
  });

  final String id;
  final File file;
  final String name;
  final int sizeBytes;
  final String mimeType;
  final String mediaKind;

  int sentBytes;
  SendFileStatus status;
  String? errorMessage;

  double get progress =>
      sizeBytes > 0 ? (sentBytes / sizeBytes).clamp(0.0, 1.0) : 0.0;

  static Future<SendFileItem?> fromPath(String path, {String? name}) async {
    final file = File(path);
    if (!await file.exists()) return null;
    final size = await file.length();
    if (size <= 0) return null;
    final fileName = name ?? p.basename(path);
    final mimeType = lookupMimeType(fileName) ?? 'application/octet-stream';
    return SendFileItem(
      id: const Uuid().v4(),
      file: file,
      name: fileName,
      sizeBytes: size,
      mimeType: mimeType,
      mediaKind: FileValidator.classifyMediaKind(mimeType, fileName),
    );
  }
}

class ReceiverLimits {
  const ReceiverLimits({
    this.deviceName = 'NEXDROP Device',
    this.maxFileSizeBytes = AppConstants.defaultMaxFileSizeBytes,
    this.maxFileCount = AppConstants.defaultMaxFileCount,
    this.chunkSizeBytes = AppConstants.chunkSizeBytes,
  });

  final String deviceName;
  final int maxFileSizeBytes;
  final int maxFileCount;
  final int chunkSizeBytes;

  factory ReceiverLimits.fromJson(Map<String, dynamic> json) {
    return ReceiverLimits(
      deviceName: (json['deviceName'] as String?)?.trim().isNotEmpty == true
          ? (json['deviceName'] as String).trim()
          : 'NEXDROP Device',
      maxFileSizeBytes: (json['maxFileSizeBytes'] as num?)?.toInt() ??
          AppConstants.defaultMaxFileSizeBytes,
      maxFileCount: (json['maxFileCount'] as num?)?.toInt() ??
          AppConstants.defaultMaxFileCount,
      chunkSizeBytes: (json['chunkSizeBytes'] as num?)?.toInt() ??
          AppConstants.chunkSizeBytes,
    );
  }
}
