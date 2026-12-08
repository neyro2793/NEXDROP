import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../file_storage/file_storage_service.dart';
import '../file_storage/storage_info.dart';
import '../history/history_model.dart';
import '../history/history_provider.dart';
import '../security/file_validator.dart';
import 'transfer_models.dart';

class _SpeedSample {
  _SpeedSample(this.timestamp, this.bytes);
  final DateTime timestamp;
  final int bytes;
}

class UploadException implements Exception {
  UploadException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

class UploadCoordinator extends ChangeNotifier {
  UploadCoordinator({
    required this._storageService,
    required this._storageMonitor,
    this._historyProvider,
    this._safTreeUriProvider,
  });

  static const Uuid _uuid = Uuid();

  final FileStorageService _storageService;
  final StorageMonitor _storageMonitor;
  final HistoryProvider? _historyProvider;
  final String? Function()? _safTreeUriProvider;

  final Map<String, TransferBatch> _batches = {};
  final Queue<_SpeedSample> _speedSamples = Queue<_SpeedSample>();
  final Map<String, RandomAccessFile> _openFiles = {};
  final Map<String, Future<void>> _finalizingTasks = {};

  String? _pendingApprovalTransferId;
  String? _activeTransferId;
  double _currentSpeedBytesPerSec = 0;
  DateTime _lastUiNotify = DateTime.fromMillisecondsSinceEpoch(0);

  TransferBatch? get pendingApprovalBatch =>
      _pendingApprovalTransferId != null ? _batches[_pendingApprovalTransferId] : null;

  TransferBatch? get activeBatch =>
      _activeTransferId != null ? _batches[_activeTransferId] : null;

  double get speedBytesPerSec => _currentSpeedBytesPerSec;

  TransferBatch? getBatch(String transferId) => _batches[transferId];

  Future<TransferBatch> createTransferRequest({
    required String senderIp,
    required String senderLabel,
    required List<IncomingFileItem> files,
  }) async {
    final totalBytes = files.fold<int>(0, (sum, f) => sum + f.sizeBytes);
    final stagingDir = await _storageService.getStagingDirectory();
    final hasSpace = await _storageMonitor.hasEnoughSpaceFor(
      totalBytes,
      fallbackDir: stagingDir,
    );
    if (!hasSpace) {
      throw UploadException(507, 'Insufficient storage space on Android device.');
    }

    final transferId = _uuid.v4();
    final batch = TransferBatch(
      transferId: transferId,
      senderIp: senderIp,
      senderLabel: senderLabel,
      createdAt: DateTime.now(),
      files: files,
      approvalStatus: TransferApprovalStatus.pending,
    );

    _batches[transferId] = batch;
    _pendingApprovalTransferId = transferId;
    notifyListeners();
    return batch;
  }

  void approveTransfer(String transferId) {
    final batch = _batches[transferId];
    if (batch == null || batch.approvalStatus != TransferApprovalStatus.pending) return;

    batch.approvalStatus = TransferApprovalStatus.approved;
    if (_pendingApprovalTransferId == transferId) {
      _pendingApprovalTransferId = null;
    }
    _activeTransferId = transferId;
    _speedSamples.clear();
    _currentSpeedBytesPerSec = 0;
    notifyListeners();
  }

  Future<void> declineTransfer(String transferId) async {
    final batch = _batches[transferId];
    if (batch == null) return;
    batch.approvalStatus = TransferApprovalStatus.declined;
    if (_pendingApprovalTransferId == transferId) {
      _pendingApprovalTransferId = null;
    }
    await _cleanupBatchFiles(batch);
    notifyListeners();
  }

  Future<void> cancelTransfer(String transferId) async {
    final batch = _batches[transferId];
    if (batch == null) return;
    batch.approvalStatus = TransferApprovalStatus.cancelled;
    if (_pendingApprovalTransferId == transferId) {
      _pendingApprovalTransferId = null;
    }
    for (final file in batch.files) {
      if (file.status == UploadFileStatus.pending ||
          file.status == UploadFileStatus.uploading ||
          file.status == UploadFileStatus.verifying) {
        file.status = UploadFileStatus.cancelled;
      }
    }
    await _closeBatchFiles(transferId);
    await _cleanupBatchFiles(batch);
    _speedSamples.clear();
    _currentSpeedBytesPerSec = 0;
    notifyListeners();
  }

  Future<Map<String, dynamic>> getFileUploadStatus({
    required String transferId,
    required String fileId,
  }) async {
    final batch = _batches[transferId];
    if (batch == null) throw UploadException(404, 'Transfer not found');
    final item = batch.findFile(fileId);
    if (item == null) throw UploadException(404, 'File not found in transfer');

    if (item.status == UploadFileStatus.completed) {
      return {
        'status': 'completed',
        'receivedBytes': item.sizeBytes,
        'sha256': item.sha256,
        'savedName': item.savedName ?? item.sanitizedName,
        'displayPath': item.displayPath,
      };
    }

    if (item.status == UploadFileStatus.verifying) {
      return {
        'status': 'verifying',
        'receivedBytes': item.sizeBytes,
      };
    }

    if (item.status == UploadFileStatus.failed) {
      return {
        'status': 'failed',
        'receivedBytes': item.receivedBytes,
        'error': item.errorMessage ?? 'Verification or save failed',
      };
    }

    final partFile = await _storageService.getPartFile(
      transferId: transferId,
      fileId: fileId,
    );
    if (!await partFile.exists()) {
      return {
        'status': item.status.name,
        'receivedBytes': 0,
      };
    }

    final length = await partFile.length();
    if (length > item.sizeBytes) {
      await _storageService.safeDelete(partFile);
      item.receivedBytes = 0;
      return {
        'status': item.status.name,
        'receivedBytes': 0,
      };
    }
    item.receivedBytes = length;
    return {
      'status': item.status.name,
      'receivedBytes': length,
    };
  }

  Future<Map<String, dynamic>> handleChunkStream({
    required String transferId,
    required String fileId,
    required int chunkIndex,
    required int totalChunks,
    required int offset,
    required int expectedTotalSize,
    required Stream<List<int>> bodyStream,
    required int maxFileSizeBytes,
  }) async {
    final batch = _batches[transferId];
    if (batch == null) {
      throw UploadException(404, 'Transfer session not found.');
    }
    if (batch.approvalStatus == TransferApprovalStatus.pending) {
      throw UploadException(403, 'Transfer has not been approved by receiver yet.');
    }
    if (batch.approvalStatus != TransferApprovalStatus.approved) {
      throw UploadException(409, 'Transfer was ${batch.approvalStatus.name}.');
    }

    final item = batch.findFile(fileId);
    if (item == null) {
      throw UploadException(404, 'File metadata not registered in transfer.');
    }
    if (expectedTotalSize != item.sizeBytes || item.sizeBytes > maxFileSizeBytes) {
      throw UploadException(413, 'File size mismatch or exceeds configured limit.');
    }
    if (offset < 0 || offset >= item.sizeBytes) {
      throw UploadException(400, 'Invalid chunk byte offset.');
    }

    if (item.status == UploadFileStatus.completed) {
      return {
        'status': 'completed',
        'receivedBytes': item.sizeBytes,
        'sha256': item.sha256,
        'savedName': item.savedName ?? item.sanitizedName,
        'displayPath': item.displayPath,
      };
    }

    if (item.status == UploadFileStatus.verifying) {
      return {
        'status': 'verifying',
        'receivedBytes': item.sizeBytes,
      };
    }

    final partFile = await _storageService.getPartFile(
      transferId: transferId,
      fileId: fileId,
    );

    final existingLength = await partFile.exists() ? await partFile.length() : 0;
    if (offset > existingLength) {
      throw UploadException(
        409,
        'Out-of-order chunk offset ($offset > $existingLength).',
      );
    }

    // Check available space before starting a new file
    if (offset == 0) {
      final stagingDir = await _storageService.getStagingDirectory();
      final hasSpace = await _storageMonitor.hasEnoughSpaceFor(
        item.sizeBytes,
        fallbackDir: stagingDir,
      );
      if (!hasSpace) {
        item.status = UploadFileStatus.failed;
        item.errorMessage = 'Device storage is full';
        notifyListeners();
        throw UploadException(507, 'Android device storage is full.');
      }
    }

    item.status = UploadFileStatus.uploading;
    item.errorMessage = null;
    _activeTransferId = transferId;

    final fileKey = '$transferId:$fileId';
    final raf = await partFile.open(mode: FileMode.append);
    _openFiles[fileKey] = raf;

    const flushThresholdBytes = 512 * 1024; // 512 KB write buffer for high-speed flash I/O
    final writeBuffer = BytesBuilder(copy: false);
    var chunkBytesWritten = 0;

    try {
      if (offset < existingLength) {
        await raf.truncate(offset);
        item.receivedBytes = offset;
      }

      await for (final data in bodyStream) {
        if (batch.approvalStatus != TransferApprovalStatus.approved) {
          throw UploadException(499, 'Transfer cancelled.');
        }
        if (offset + chunkBytesWritten + data.length > item.sizeBytes) {
          throw UploadException(413, 'Received bytes exceed declared file size.');
        }
        writeBuffer.add(data);
        chunkBytesWritten += data.length;
        item.receivedBytes = offset + chunkBytesWritten;
        _recordSpeedSample(data.length);
        _throttledNotify();

        if (writeBuffer.length >= flushThresholdBytes) {
          await raf.writeFrom(writeBuffer.takeBytes());
        }
      }
      if (writeBuffer.length > 0) {
        await raf.writeFrom(writeBuffer.takeBytes());
      }
    } catch (e) {
      if (e is UploadException) rethrow;
      item.status = UploadFileStatus.failed;
      item.errorMessage = 'Interrupted during upload';
      notifyListeners();
      throw UploadException(500, 'Failed writing file chunk: $e');
    } finally {
      writeBuffer.clear();
      _openFiles.remove(fileKey);
      try {
        await raf.close();
      } catch (_) {}
    }

    final newLength = await partFile.length();
    item.receivedBytes = newLength;

    // Kick off non-blocking SHA-256 verification & MediaStore save when all bytes arrive
    if (newLength == item.sizeBytes) {
      item.status = UploadFileStatus.verifying;
      notifyListeners();

      final taskKey = '$transferId:$fileId';
      _finalizingTasks.putIfAbsent(
        taskKey,
        () => _finalizeFileAsync(batch: batch, item: item, partFile: partFile)
            .whenComplete(() {
          _finalizingTasks.remove(taskKey);
        }),
      );

      // Wait briefly (up to 1.5s) in case it's a small photo/document so fast files complete in 1 roundtrip!
      // Large videos return 'verifying' immediately and Safari polls /api/upload/status without ever timing out.
      try {
        await _finalizingTasks[taskKey]?.timeout(const Duration(milliseconds: 1500));
      } on TimeoutException {
        return {
          'status': 'verifying',
          'receivedBytes': newLength,
        };
      }

      if (item.status == UploadFileStatus.completed) {
        return {
          'status': 'completed',
          'receivedBytes': newLength,
          'sha256': item.sha256,
          'savedName': item.savedName ?? item.sanitizedName,
          'displayPath': item.displayPath,
        };
      }
      if (item.status == UploadFileStatus.failed) {
        throw UploadException(500, item.errorMessage ?? 'Failed saving verified file.');
      }
      return {
        'status': 'verifying',
        'receivedBytes': newLength,
      };
    }

    notifyListeners();
    return {
      'status': 'chunk_received',
      'chunkIndex': chunkIndex,
      'totalChunks': totalChunks,
      'receivedBytes': newLength,
    };
  }

  Future<WsFileSession> openWsFileSession({
    required String transferId,
    required String fileId,
  }) async {
    final batch = _batches[transferId];
    if (batch == null) {
      throw UploadException(404, 'Transfer session not found.');
    }
    if (batch.approvalStatus != TransferApprovalStatus.approved) {
      throw UploadException(403, 'Transfer is ${batch.approvalStatus.name}.');
    }
    final item = batch.findFile(fileId);
    if (item == null) {
      throw UploadException(404, 'File not found in transfer.');
    }

    if (item.status == UploadFileStatus.completed) {
      return WsFileSession.alreadyCompleted(batch: batch, item: item);
    }
    if (item.status == UploadFileStatus.verifying) {
      return WsFileSession.alreadyVerifying(batch: batch, item: item);
    }

    final partFile = await _storageService.getPartFile(
      transferId: transferId,
      fileId: fileId,
    );
    var existingLength = await partFile.exists() ? await partFile.length() : 0;
    if (existingLength > item.sizeBytes) {
      await _storageService.safeDelete(partFile);
      existingLength = 0;
    }

    if (existingLength == 0) {
      final stagingDir = await _storageService.getStagingDirectory();
      final hasSpace = await _storageMonitor.hasEnoughSpaceFor(
        item.sizeBytes,
        fallbackDir: stagingDir,
      );
      if (!hasSpace) {
        item.status = UploadFileStatus.failed;
        item.errorMessage = 'Device storage is full';
        notifyListeners();
        throw UploadException(507, 'Android device storage is full.');
      }
    }

    item.status = UploadFileStatus.uploading;
    item.errorMessage = null;
    item.receivedBytes = existingLength;
    _activeTransferId = transferId;
    notifyListeners();

    final raf = await partFile.open(mode: FileMode.append);
    final key = '$transferId:$fileId';
    _openFiles[key] = raf;

    return WsFileSession(
      batch: batch,
      item: item,
      partFile: partFile,
      raf: raf,
      fileKey: key,
      initialOffset: existingLength,
    );
  }

  Future<void> appendWsBytes(WsFileSession session, List<int> bytes) async {
    if (session.batch.approvalStatus != TransferApprovalStatus.approved) {
      throw UploadException(499, 'Transfer cancelled.');
    }
    if (session.writtenBytes + bytes.length > session.item.sizeBytes) {
      throw UploadException(413, 'Received bytes exceed declared file size.');
    }
    session.writeBuffer.add(bytes);
    session.writtenBytes += bytes.length;
    session.item.receivedBytes = session.writtenBytes;
    _recordSpeedSample(bytes.length);
    _throttledNotify();

    if (session.writeBuffer.length >= 512 * 1024) {
      await session.raf.writeFrom(session.writeBuffer.takeBytes());
    }
  }

  Future<void> flushAndCloseWsSession(WsFileSession session) async {
    try {
      if (session.writeBuffer.length > 0) {
        await session.raf.writeFrom(session.writeBuffer.takeBytes());
      }
    } finally {
      _openFiles.remove(session.fileKey);
      try {
        await session.raf.close();
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> finalizeWsFile(WsFileSession session) async {
    session.item.status = UploadFileStatus.verifying;
    notifyListeners();

    final taskKey = session.fileKey;
    final task = _finalizingTasks.putIfAbsent(
      taskKey,
      () => _finalizeFileAsync(
        batch: session.batch,
        item: session.item,
        partFile: session.partFile,
      ).whenComplete(() {
        _finalizingTasks.remove(taskKey);
      }),
    );
    await task;

    if (session.item.status == UploadFileStatus.completed) {
      return {
        'type': 'completed',
        'fileId': session.item.fileId,
        'sha256': session.item.sha256,
        'savedName': session.item.savedName ?? session.item.sanitizedName,
        'displayPath': session.item.displayPath,
      };
    }
    return {
      'type': 'error',
      'fileId': session.item.fileId,
      'error': session.item.errorMessage ?? 'Verification or save failed.',
    };
  }

  Future<void> _finalizeFileAsync({
    required TransferBatch batch,
    required IncomingFileItem item,
    required File partFile,
  }) async {
    try {
      final digestHex = await _storageService.computeSha256(partFile);
      if (batch.approvalStatus == TransferApprovalStatus.cancelled) {
        await _storageService.safeDelete(partFile);
        return;
      }

      final saved = await _storageService.finalizeFile(
        partFile: partFile,
        sanitizedName: item.sanitizedName,
        mimeType: item.mimeType,
        mediaKind: item.mediaKind,
        safTreeUri: _safTreeUriProvider?.call(),
      );

      item.sha256 = digestHex;
      item.savedUri = saved.uri;
      item.savedName = saved.savedName;
      item.displayPath = saved.displayPath;
      item.status = UploadFileStatus.completed;

      await _historyProvider?.addEntry(
        TransferHistoryEntry(
          id: _uuid.v4(),
          fileName: saved.savedName,
          sizeBytes: item.sizeBytes,
          mimeType: item.mimeType,
          mediaKind: item.mediaKind,
          sha256: digestHex,
          savedUri: saved.uri,
          displayPath: saved.displayPath,
          senderLabel: batch.senderLabel,
          status: HistoryStatus.completed,
          timestamp: DateTime.now(),
        ),
      );

      if (batch.isAllCompleted) {
        _currentSpeedBytesPerSec = 0;
      }
      notifyListeners();
    } catch (e) {
      item.status = UploadFileStatus.failed;
      item.errorMessage = 'Verification or save failed: $e';
      notifyListeners();
    }
  }

  void clearCompletedActiveBatch() {
    _activeTransferId = null;
    _pendingApprovalTransferId = null;
    _speedSamples.clear();
    _currentSpeedBytesPerSec = 0;
    notifyListeners();
  }

  Future<void> resetSession() async {
    _pendingApprovalTransferId = null;
    _activeTransferId = null;
    _speedSamples.clear();
    _currentSpeedBytesPerSec = 0;
    for (final key in _openFiles.keys.toList()) {
      try {
        await _openFiles[key]?.close();
      } catch (_) {}
    }
    _openFiles.clear();
    for (final batch in _batches.values) {
      if (batch.approvalStatus == TransferApprovalStatus.pending ||
          batch.approvalStatus == TransferApprovalStatus.approved) {
        if (!batch.isAllCompleted) {
          batch.approvalStatus = TransferApprovalStatus.expired;
        }
      }
    }
    await _storageService.cleanupAllStagingFiles();
    _batches.clear();
    notifyListeners();
  }

  void _recordSpeedSample(int bytes) {
    final now = DateTime.now();
    _speedSamples.addLast(_SpeedSample(now, bytes));
    final cutoff = now.subtract(const Duration(seconds: 3));
    while (_speedSamples.isNotEmpty && _speedSamples.first.timestamp.isBefore(cutoff)) {
      _speedSamples.removeFirst();
    }
    if (_speedSamples.isEmpty) {
      _currentSpeedBytesPerSec = 0;
      return;
    }
    final total = _speedSamples.fold<int>(0, (sum, s) => sum + s.bytes);
    final elapsedMs = now.difference(_speedSamples.first.timestamp).inMilliseconds;
    final seconds = (elapsedMs / 1000.0).clamp(0.35, 3.0);
    _currentSpeedBytesPerSec = total / seconds;
  }

  void _throttledNotify() {
    final now = DateTime.now();
    if (now.difference(_lastUiNotify).inMilliseconds >= 150) {
      _lastUiNotify = now;
      notifyListeners();
    }
  }

  Future<void> _closeBatchFiles(String transferId) async {
    final keys = _openFiles.keys.where((k) => k.startsWith('$transferId:')).toList();
    for (final key in keys) {
      final raf = _openFiles.remove(key);
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  Future<void> _cleanupBatchFiles(TransferBatch batch) async {
    for (final file in batch.files) {
      if (file.status != UploadFileStatus.completed) {
        final partFile = await _storageService.getPartFile(
          transferId: batch.transferId,
          fileId: file.fileId,
        );
        await _storageService.safeDelete(partFile);
      }
    }
  }

  static List<IncomingFileItem> parseAndValidateFileList(
    dynamic rawFiles, {
    required int maxFileCount,
    required int maxFileSizeBytes,
  }) {
    if (rawFiles is! List || rawFiles.isEmpty) {
      throw UploadException(400, 'At least one file must be selected.');
    }
    if (rawFiles.length > maxFileCount) {
      throw UploadException(413, 'Maximum $maxFileCount files allowed per transfer.');
    }

    final parsed = <IncomingFileItem>[];
    for (final entry in rawFiles) {
      if (entry is! Map) {
        throw UploadException(400, 'Invalid file metadata entry.');
      }
      final fileId = (entry['fileId']?.toString() ?? '').trim();
      final rawName = entry['name']?.toString() ?? '';
      final size = (entry['size'] as num?)?.toInt() ?? -1;
      final rawMime = entry['mimeType']?.toString();

      if (fileId.isEmpty || fileId.length > 80) {
        throw UploadException(400, 'Invalid fileId.');
      }

      final validation = FileValidator.validateMetadata(
        rawName: rawName,
        sizeBytes: size,
        rawMimeType: rawMime,
        maxFileSizeBytes: maxFileSizeBytes,
      );
      if (!validation.isValid) {
        throw UploadException(
          size > maxFileSizeBytes ? 413 : 400,
          validation.error ?? 'Invalid file metadata.',
        );
      }

      parsed.add(
        IncomingFileItem(
          fileId: fileId,
          originalName: rawName,
          sanitizedName: validation.sanitizedName,
          sizeBytes: size,
          mimeType: validation.mimeType,
          mediaKind: validation.mediaKind,
        ),
      );
    }

    return parsed;
  }
}

class WsFileSession {
  WsFileSession({
    required this.batch,
    required this.item,
    required this.partFile,
    required this.raf,
    required this.fileKey,
    required int initialOffset,
  })  : writtenBytes = initialOffset,
        alreadyCompleted = false,
        alreadyVerifying = false;

  WsFileSession.alreadyCompleted({
    required this.batch,
    required this.item,
  })  : partFile = File(''),
        raf = _DummyRandomAccessFile(),
        fileKey = '',
        writtenBytes = item.sizeBytes,
        alreadyCompleted = true,
        alreadyVerifying = false;

  WsFileSession.alreadyVerifying({
    required this.batch,
    required this.item,
  })  : partFile = File(''),
        raf = _DummyRandomAccessFile(),
        fileKey = '',
        writtenBytes = item.sizeBytes,
        alreadyCompleted = false,
        alreadyVerifying = true;

  final TransferBatch batch;
  final IncomingFileItem item;
  final File partFile;
  final RandomAccessFile raf;
  final String fileKey;
  final bool alreadyCompleted;
  final bool alreadyVerifying;
  final BytesBuilder writeBuffer = BytesBuilder(copy: false);
  int writtenBytes;
}

class _DummyRandomAccessFile implements RandomAccessFile {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
