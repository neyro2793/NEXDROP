import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../security/file_validator.dart';
import '../shared/platform_bridge.dart';

abstract class StorageDestinationWriter {
  Future<SavedFileResult> saveFile({
    required String tempFilePath,
    required String displayName,
    required String mimeType,
    required String mediaKind,
    String? safTreeUri,
  });
}

class AndroidMediaStoreWriter implements StorageDestinationWriter {
  @override
  Future<SavedFileResult> saveFile({
    required String tempFilePath,
    required String displayName,
    required String mimeType,
    required String mediaKind,
    String? safTreeUri,
  }) {
    return PlatformBridge.saveToMediaStore(
      tempPath: tempFilePath,
      displayName: displayName,
      mimeType: mimeType,
      kind: mediaKind,
      safTreeUri: safTreeUri,
    );
  }
}

class _DigestAccumulator implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

String _computeSha256Sync(String filePath) {
  final sink = _DigestAccumulator();
  final input = sha256.startChunkedConversion(sink);
  final raf = File(filePath).openSync(mode: FileMode.read);
  try {
    const bufferSize = 256 * 1024; // 256 KB zero-copy typed read buffer
    final buffer = Uint8List(bufferSize);
    while (true) {
      final bytesRead = raf.readIntoSync(buffer);
      if (bytesRead <= 0) break;
      input.add(bytesRead == bufferSize ? buffer : Uint8List.sublistView(buffer, 0, bytesRead));
    }
    input.close();
    return sink.value.toString();
  } finally {
    raf.closeSync();
  }
}

class FileStorageService {
  FileStorageService({
    StorageDestinationWriter? writer,
    this._customStagingDir,
  }) : _writer = writer ?? AndroidMediaStoreWriter();

  final StorageDestinationWriter _writer;
  final Directory? _customStagingDir;

  Future<Directory> getStagingDirectory() async {
    if (_customStagingDir != null) {
      if (!await _customStagingDir.exists()) {
        await _customStagingDir.create(recursive: true);
      }
      return _customStagingDir;
    }
    final tmp = await getTemporaryDirectory();
    final staging = Directory(p.join(tmp.path, 'nexdrop_staging'));
    if (!await staging.exists()) {
      await staging.create(recursive: true);
    }
    return staging;
  }

  Future<File> getPartFile({
    required String transferId,
    required String fileId,
  }) async {
    final staging = await getStagingDirectory();
    final safeTransferId = transferId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final safeFileId = fileId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final targetPath = p.join(staging.path, '${safeTransferId}_$safeFileId.part');
    if (!FileValidator.isPathWithinDirectory(staging.path, targetPath)) {
      throw StateError('Unsafe staging path rejected');
    }
    return File(targetPath);
  }

  /// Computes SHA-256 on a background isolate so UI and HTTP server never stall on large videos.
  Future<String> computeSha256(File file) {
    final filePath = file.path;
    return Isolate.run(() => _computeSha256Sync(filePath));
  }

  Future<SavedFileResult> finalizeFile({
    required File partFile,
    required String sanitizedName,
    required String mimeType,
    required String mediaKind,
    String? safTreeUri,
  }) async {
    final result = await _writer.saveFile(
      tempFilePath: partFile.path,
      displayName: sanitizedName,
      mimeType: mimeType,
      mediaKind: mediaKind,
      safTreeUri: safTreeUri,
    );
    await safeDelete(partFile);
    return result;
  }

  Future<void> safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Future<void> cleanupAllStagingFiles() async {
    try {
      final staging = await getStagingDirectory();
      if (await staging.exists()) {
        await for (final entity in staging.list()) {
          if (entity is File && entity.path.endsWith('.part')) {
            await safeDelete(entity);
          }
        }
      }
    } catch (_) {}
  }
}
