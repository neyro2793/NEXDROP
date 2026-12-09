import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../download_server/outbox_server.dart';
import '../settings/settings_provider.dart';
import '../shared/constants.dart';
import '../shared/network_utils.dart';
import '../shared/platform_bridge.dart';
import 'send_models.dart';
import 'sender_client.dart';

enum SendMode { app, iphoneSafari }

enum SendStage {
  idle,
  connected,
  requesting,
  awaitingApproval,
  uploading,
  completed,
  error,
}

class _SpeedSample {
  _SpeedSample(this.timestamp, this.bytes);
  final DateTime timestamp;
  final int bytes;
}

class SendProvider extends ChangeNotifier {
  SendProvider({required SettingsProvider settingsProvider})
      : _settings = settingsProvider;

  final SettingsProvider _settings;

  SendMode _mode = SendMode.app;
  SendStage _stage = SendStage.idle;
  String? _errorMessage;
  String? _connectPhase;

  SenderClient? _client;
  ReceiverTarget? _target;
  ReceiverLimits? _limits;
  String? _transferId;
  bool _connected = false;
  bool _joinedReceiverWifi = false;
  int _connectEpoch = 0;
  String? _manualJoinSsid;
  String? _manualJoinPassphrase;

  final List<SendFileItem> _files = [];
  final Queue<_SpeedSample> _speedSamples = Queue<_SpeedSample>();
  double _speedBytesPerSec = 0;
  DateTime _lastUiNotify = DateTime.fromMillisecondsSinceEpoch(0);
  bool _cancelRequested = false;
  bool _uploadRunning = false;

  OutboxServer? _outboxServer;
  OutboxSession? _outboxSession;
  List<OutboxFile> _outboxFiles = const [];
  Timer? _outboxExpiryTimer;

  SendMode get mode => _mode;
  SendStage get stage => _stage;
  String? get errorMessage => _errorMessage;

  /// Human-readable progress while a QR connect (incl. Wi-Fi auto-join) runs.
  String? get connectPhase => _connectPhase;
  ReceiverTarget? get target => _target;
  ReceiverLimits? get limits => _limits;
  List<SendFileItem> get files => List.unmodifiable(_files);
  double get speedBytesPerSec => _speedBytesPerSec;
  bool get isOutboxActive => _outboxSession != null;
  OutboxSession? get outboxSession => _outboxSession;
  List<OutboxFile> get outboxFiles => List.unmodifiable(_outboxFiles);

  bool get isBusy =>
      _stage == SendStage.requesting ||
      _stage == SendStage.awaitingApproval ||
      _stage == SendStage.uploading ||
      _uploadRunning;

  bool get isConnected => _connected;

  /// Set when the automatic hotspot join failed: the screen offers a manual
  /// fallback using the credentials carried by the QR code.
  bool get hasManualJoinFallback =>
      !_connected && _manualJoinSsid != null && _manualJoinPassphrase != null;
  String? get manualJoinSsid => _manualJoinSsid;
  String? get manualJoinPassphrase => _manualJoinPassphrase;

  int get totalBytes => _files.fold(0, (sum, f) => sum + f.sizeBytes);
  int get sentBytes =>
      _files.fold(0, (sum, f) => sum + f.sentBytes.clamp(0, f.sizeBytes));
  double get overallProgress =>
      totalBytes > 0 ? (sentBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  Duration? get eta {
    final speed = _speedBytesPerSec;
    final remaining = totalBytes - sentBytes;
    if (speed <= 0 || remaining <= 0) return null;
    return Duration(seconds: (remaining / speed).ceil());
  }

  int get outboxTotalBytes =>
      _outboxFiles.fold(0, (sum, f) => sum + f.sizeBytes);
  int get outboxDownloadedBytes =>
      _outboxFiles.fold(0, (sum, f) => sum + f.downloadedBytes.clamp(0, f.sizeBytes));
  double get outboxProgress => outboxTotalBytes > 0
      ? (outboxDownloadedBytes / outboxTotalBytes).clamp(0.0, 1.0)
      : 0.0;
  bool get outboxAllDownloaded =>
      _outboxFiles.isNotEmpty && _outboxFiles.every((f) => f.isComplete);

  void setMode(SendMode next) {
    if (_mode == next || isBusy || isOutboxActive) return;
    _mode = next;
    _errorMessage = null;
    HapticFeedback.selectionClick();
    if (_stage == SendStage.error || _stage == SendStage.completed) {
      _stage = _connected ? SendStage.connected : SendStage.idle;
    }
    notifyListeners();
  }

  void clearError() {
    _errorMessage = null;
    if (_stage == SendStage.error) {
      _stage = _connected ? SendStage.connected : SendStage.idle;
    }
    notifyListeners();
  }

  Future<int> addPickedFiles() async {
    clearError();
    List<PlatformFile> picked;
    try {
      picked = await FilePicker.pickFiles(
        type: FileType.any,
        dialogTitle: 'Select files to send',
      );
    } catch (e) {
      _errorMessage = 'Could not open the file picker: $e';
      notifyListeners();
      return 0;
    }
    if (picked.isEmpty) return 0;

    final maxCount = _limits?.maxFileCount ?? AppConstants.defaultMaxFileCount;
    final maxSize = _limits?.maxFileSizeBytes ?? AppConstants.defaultMaxFileSizeBytes;
    var added = 0;
    final existingPaths = _files.map((f) => f.file.path).toSet();

    for (final pickedFile in picked) {
      if (_files.length >= maxCount) {
        _errorMessage = 'Maximum $maxCount files per transfer.';
        break;
      }
      final path = pickedFile.path;
      if (path == null || path.isEmpty) {
        _errorMessage = '"${pickedFile.name}" is stored in the cloud and could not be read. Download it first.';
        continue;
      }
      if (existingPaths.contains(path)) continue;

      SendFileItem? item;
      try {
        item = await SendFileItem.fromPath(path, name: pickedFile.name);
      } catch (_) {}
      if (item == null) {
        _errorMessage = '"${pickedFile.name}" is empty or unreadable.';
        continue;
      }
      if (item.sizeBytes > maxSize) {
        _errorMessage = '"${pickedFile.name}" exceeds the ${_formatBytes(maxSize)} receiver limit.';
        continue;
      }

      _files.add(item);
      existingPaths.add(path);
      added++;
    }

    if (added > 0 && _stage == SendStage.completed) {
      _stage = _connected ? SendStage.connected : SendStage.idle;
    }
    notifyListeners();
    return added;
  }

  void removeFile(String id) {
    if (isBusy) return;
    _files.removeWhere((f) => f.id == id);
    if (_files.isEmpty && _stage == SendStage.completed) {
      _stage = _connected ? SendStage.connected : SendStage.idle;
    }
    notifyListeners();
  }

  void clearFiles() {
    if (isBusy || isOutboxActive) return;
    _files.clear();
    _stage = _connected ? SendStage.connected : SendStage.idle;
    notifyListeners();
  }

  Future<bool> connect(String rawUrl) async {
    final parsed = parseReceiverUrl(rawUrl);
    if (parsed == null) {
      _stage = SendStage.error;
      _errorMessage = 'Invalid NEXDROP link. Scan the receiver QR code or paste a local link like http://192.168.1.5:8000/upload?token=…';
      notifyListeners();
      return false;
    }

    _client?.close();
    if (_joinedReceiverWifi) {
      await PlatformBridge.leaveReceiverWifi();
      _joinedReceiverWifi = false;
    }
    _connectEpoch++;
    _manualJoinSsid = null;
    _manualJoinPassphrase = null;
    _target = parsed;
    _client = SenderClient(target: parsed);
    _connected = false;
    _stage = SendStage.requesting;
    _connectPhase = 'Connecting to receiver…';
    _errorMessage = null;
    notifyListeners();

    try {
      final limits = await _client!.fetchStatus();
      _applyConnected(limits);
      return true;
    } on SenderException catch (e) {
      if (e.statusCode == 0 && parsed.hasWifiCredentials) {
        return _joinReceiverWifiAndRetry(parsed);
      }
      _connectPhase = null;
      _stage = SendStage.error;
      _errorMessage = e.message;
      HapticFeedback.heavyImpact();
      notifyListeners();
      return false;
    } catch (e) {
      _connectPhase = null;
      _stage = SendStage.error;
      _errorMessage = 'Could not connect: $e';
      HapticFeedback.heavyImpact();
      notifyListeners();
      return false;
    }
  }

  void _applyConnected(ReceiverLimits limits) {
    _limits = limits;
    _connected = true;
    _stage = SendStage.connected;
    _connectPhase = null;
    _errorMessage = null;
    _manualJoinSsid = null;
    _manualJoinPassphrase = null;
    HapticFeedback.mediumImpact();
    notifyListeners();
  }

  /// The QR carried hotspot credentials: join the receiver's Direct Hotspot,
  /// bind the app to it, then keep polling until the receiver answers.
  Future<bool> _joinReceiverWifiAndRetry(ReceiverTarget parsed) async {
    final ssid = parsed.wifiSsid!;
    final passphrase = parsed.wifiPassphrase!;
    final epoch = _connectEpoch;
    _connectPhase = 'Joining “$ssid”…';
    notifyListeners();

    final outcome = await PlatformBridge.joinReceiverWifi(
      ssid: ssid,
      passphrase: passphrase,
    );
    if (epoch != _connectEpoch) return false;
    if (!outcome.ok) {
      _manualJoinSsid = ssid;
      _manualJoinPassphrase = passphrase;
      _failJoin(ssid, outcome.reason);
      return false;
    }
    _joinedReceiverWifi = true;

    _connectPhase = 'Linked to “$ssid” — connecting to receiver…';
    notifyListeners();

    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(deadline)) {
      if (epoch != _connectEpoch) return false;
      try {
        final limits = await _client!
            .fetchStatus()
            .timeout(const Duration(seconds: 4));
        if (epoch != _connectEpoch) return false;
        _applyConnected(limits);
        return true;
      } on SenderException catch (e) {
        if (e.statusCode == 401 || e.statusCode == 403) {
          if (epoch != _connectEpoch) return false;
          _connectPhase = null;
          _stage = SendStage.error;
          _errorMessage = e.message;
          HapticFeedback.heavyImpact();
          notifyListeners();
          return false;
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    }

    if (epoch != _connectEpoch) return false;
    _manualJoinSsid = ssid;
    _manualJoinPassphrase = passphrase;
    _connectPhase = null;
    _stage = SendStage.error;
    _errorMessage = 'Joined “$ssid” but the receiver is not responding. Keep its Receive screen open, then rescan the QR.';
    HapticFeedback.heavyImpact();
    notifyListeners();
    return false;
  }

  void _failJoin(String ssid, String? reason) {
    _connectPhase = null;
    _stage = SendStage.error;
    _errorMessage = switch (reason) {
      'permission' =>
        'NEXDROP needs the “Nearby devices” permission to join “$ssid”. Allow it in App settings, then scan again — or join it manually below.',
      'wifi_off' =>
        'Turn Wi-Fi ON on this phone, then scan again — or join “$ssid” manually below.',
      'unsupported' =>
        'This Android version can’t auto-join Wi-Fi. Join “$ssid” manually below.',
      'unavailable' =>
        'Could not join “$ssid” automatically. Keep the receiver’s QR screen open, move the phones closer, then scan again — or join it manually below.',
      _ =>
        'Could not join “$ssid”. Tap Scan QR Code again and approve the Wi-Fi prompt — or join it manually below.',
    };
    HapticFeedback.heavyImpact();
    notifyListeners();
  }

  /// Fallback when the system auto-join fails: opens Wi-Fi settings so the
  /// user can enter the password from the QR, then polls until it connects.
  Future<bool> joinManually() async {
    final ssid = _manualJoinSsid;
    final client = _client;
    if (ssid == null || client == null) return false;
    final epoch = _connectEpoch;
    await PlatformBridge.openWifiSettings();
    if (epoch != _connectEpoch) return false;

    _stage = SendStage.requesting;
    _errorMessage = null;
    _connectPhase = 'Waiting for “$ssid” Wi-Fi…';
    notifyListeners();

    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while (DateTime.now().isBefore(deadline)) {
      if (epoch != _connectEpoch) return false;
      try {
        final limits = await client
            .fetchStatus()
            .timeout(const Duration(seconds: 4));
        if (epoch != _connectEpoch) return false;
        _applyConnected(limits);
        return true;
      } on SenderException catch (e) {
        if (e.statusCode != 0) {
          if (epoch != _connectEpoch) return false;
          _connectPhase = null;
          _stage = SendStage.error;
          _errorMessage = e.message;
          HapticFeedback.heavyImpact();
          notifyListeners();
          return false;
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(seconds: 2));
    }

    if (epoch != _connectEpoch) return false;
    _connectPhase = null;
    _stage = SendStage.error;
    _errorMessage = 'Still not connected to “$ssid”. Join it in Wi-Fi settings, keep the receiver’s QR screen open, then tap Retry.';
    HapticFeedback.heavyImpact();
    notifyListeners();
    return false;
  }

  Future<void> _leaveJoinedWifiIfNeeded() async {
    if (!_joinedReceiverWifi) return;
    _joinedReceiverWifi = false;
    await PlatformBridge.leaveReceiverWifi();
  }

  void disconnect() {
    if (isBusy || isOutboxActive) return;
    _connectEpoch++;
    _manualJoinSsid = null;
    _manualJoinPassphrase = null;
    unawaited(_leaveJoinedWifiIfNeeded());
    _client?.close();
    _client = null;
    _target = null;
    _limits = null;
    _transferId = null;
    _connected = false;
    _stage = SendStage.idle;
    _errorMessage = null;
    _connectPhase = null;
    notifyListeners();
  }

  Future<void> startUpload() async {
    if (_client == null || _files.isEmpty || _uploadRunning) return;

    _cancelRequested = false;
    _uploadRunning = true;
    _speedSamples.clear();
    _speedBytesPerSec = 0;
    _errorMessage = null;
    for (final item in _files) {
      item
        ..status = SendFileStatus.pending
        ..sentBytes = 0
        ..errorMessage = null;
    }
    _stage = SendStage.requesting;
    notifyListeners();

    await _enableWakelock();

    try {
      final transferId = await _client!.requestTransfer(
        senderName: '${_settings.deviceName} (NEXDROP app)',
        files: _files,
      );
      _transferId = transferId;
      if (_cancelRequested) {
        try {
          await _client!.cancelTransfer(transferId);
        } catch (_) {}
        return;
      }

      _stage = SendStage.awaitingApproval;
      notifyListeners();
      await _waitForApproval(transferId);
      if (_cancelRequested) return;

      _stage = SendStage.uploading;
      notifyListeners();

      var failedCount = 0;
      for (final item in _files) {
        if (_cancelRequested) break;
        try {
          await _uploadFile(transferId, item);
        } on SenderException catch (e) {
          if (_cancelRequested) break;
          item
            ..status = SendFileStatus.failed
            ..errorMessage = e.message;
          failedCount++;
          _errorMessage = e.message;
          _notifyThrottled();
          if (e.statusCode == 401 || e.statusCode == 403 || e.statusCode == 0) {
            break;
          }
        } catch (e) {
          if (_cancelRequested) break;
          item
            ..status = SendFileStatus.failed
            ..errorMessage = '$e';
          failedCount++;
          _errorMessage = 'Transfer failed: $e';
          _notifyThrottled();
        }
      }

      if (_cancelRequested) return;

      if (failedCount == 0) {
        _stage = SendStage.completed;
        _errorMessage = null;
        HapticFeedback.heavyImpact();
      } else {
        _stage = SendStage.error;
        _errorMessage ??= '$failedCount of ${_files.length} files failed. Tap Send to retry.';
        HapticFeedback.heavyImpact();
      }
      notifyListeners();
    } on SenderException catch (e) {
      if (!_cancelRequested) {
        _stage = SendStage.error;
        _errorMessage = e.message;
        HapticFeedback.heavyImpact();
        notifyListeners();
      }
    } catch (e) {
      if (!_cancelRequested) {
        _stage = SendStage.error;
        _errorMessage = 'Transfer failed: $e';
        HapticFeedback.heavyImpact();
        notifyListeners();
      }
    } finally {
      _uploadRunning = false;
      _speedBytesPerSec = 0;
      await _disableWakelock();
      notifyListeners();
    }
  }

  Future<void> _waitForApproval(String transferId) async {
    var consecutiveErrors = 0;
    while (!_cancelRequested) {
      try {
        final status = await _client!.checkTransferStatus(transferId);
        consecutiveErrors = 0;
        switch (status) {
          case 'approved':
            return;
          case 'declined':
            throw SenderException(403, 'The receiver declined this transfer.');
          case 'cancelled':
          case 'expired':
            throw SenderException(403, 'The receiver session expired or was cancelled.');
        }
      } on SenderException catch (e) {
        if (e.statusCode == 401 || e.statusCode == 403) rethrow;
        consecutiveErrors++;
        if (consecutiveErrors >= 6) rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
  }

  Future<void> _uploadFile(String transferId, SendFileItem item) async {
    item
      ..status = SendFileStatus.uploading
      ..errorMessage = null;
    _notifyThrottled();

    var offset = 0;
    try {
      final status = await _client!.getFileStatus(
        transferId: transferId,
        fileId: item.id,
      );
      final statusName = status['status'];
      if (statusName == 'completed') {
        item
          ..status = SendFileStatus.completed
          ..sentBytes = item.sizeBytes;
        _notifyThrottled();
        return;
      }
      if (statusName == 'failed') {
        throw SenderException(500, (status['error'] as String?) ?? 'Receiver failed to save this file.');
      }
      final received = (status['receivedBytes'] as num?)?.toInt() ?? 0;
      if (received > 0 && received < item.sizeBytes) {
        offset = received;
      }
    } catch (e) {
      if (e is SenderException && (e.statusCode == 401 || e.statusCode == 403)) rethrow;
      offset = 0;
    }

    final chunkSize = math.max(
      256 * 1024,
      math.min(_limits?.chunkSizeBytes ?? AppConstants.chunkSizeBytes, 8 * 1024 * 1024),
    );
    final totalChunks = math.max(1, (item.sizeBytes / chunkSize).ceil());

    final raf = await item.file.open();
    try {
      await raf.setPosition(offset);
      item.sentBytes = offset;
      var chunkIndex = offset ~/ chunkSize;

      while (offset < item.sizeBytes) {
        if (_cancelRequested) throw SenderException(499, 'Cancelled.');
        final readLength = math.min(chunkSize, item.sizeBytes - offset);
        final bytes = await raf.read(readLength);
        if (bytes.isEmpty) {
          throw SenderException(0, 'File ended unexpectedly while reading.');
        }

        var attempt = 0;
        Map<String, dynamic> result;
        while (true) {
          try {
            result = await _client!.uploadChunk(
              transferId: transferId,
              item: item,
              bytes: bytes,
              chunkIndex: chunkIndex,
              totalChunks: totalChunks,
              offset: offset,
            );
            break;
          } on SenderException catch (e) {
            attempt++;
            final retryable = e.statusCode == 0 || e.statusCode >= 500;
            if (!retryable || attempt >= 4 || _cancelRequested) rethrow;
            await Future<void>.delayed(Duration(milliseconds: 800 * attempt));
          }
        }

        offset += bytes.length;
        chunkIndex++;
        item.sentBytes = offset;
        _recordSpeed(bytes.length);
        _notifyThrottled();

        final resultStatus = result['status'];
        if (resultStatus == 'completed') {
          item
            ..status = SendFileStatus.completed
            ..sentBytes = item.sizeBytes;
          _notifyThrottled();
          return;
        }
        if (resultStatus == 'verifying') {
          item
            ..status = SendFileStatus.verifying
            ..sentBytes = item.sizeBytes;
          _notifyThrottled();
          await _waitForFinalization(transferId, item);
          return;
        }
      }

      await _waitForFinalization(transferId, item);
    } finally {
      try {
        await raf.close();
      } catch (_) {}
    }
  }

  Future<void> _waitForFinalization(String transferId, SendFileItem item) async {
    final deadline = DateTime.now().add(const Duration(minutes: 10));
    while (!_cancelRequested && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      try {
        final status = await _client!.getFileStatus(
          transferId: transferId,
          fileId: item.id,
        );
        switch (status['status']) {
          case 'completed':
            item
              ..status = SendFileStatus.completed
              ..sentBytes = item.sizeBytes;
            _notifyThrottled();
            return;
          case 'failed':
            throw SenderException(500, (status['error'] as String?) ?? 'Receiver failed to verify this file.');
        }
      } on SenderException catch (e) {
        if (e.statusCode == 401 || e.statusCode == 403) rethrow;
      }
    }
    if (_cancelRequested) return;
    throw SenderException(0, 'Timed out waiting for the receiver to verify this file.');
  }

  Future<void> cancel() async {
    _cancelRequested = true;
    if (isOutboxActive) {
      await stopOutbox();
      return;
    }

    final transferId = _transferId;
    final client = _client;
    if (transferId != null && client != null) {
      try {
        await client.cancelTransfer(transferId);
      } catch (_) {}
    }
    _transferId = null;
    for (final item in _files) {
      if (item.status == SendFileStatus.uploading ||
          item.status == SendFileStatus.verifying) {
        item.status = SendFileStatus.pending;
      }
    }
    _stage = _connected ? SendStage.connected : SendStage.idle;
    _errorMessage = null;
    _speedBytesPerSec = 0;
    notifyListeners();
  }

  Future<void> startOutbox() async {
    if (_files.isEmpty || isOutboxActive) return;
    _errorMessage = null;
    notifyListeners();

    final iface = await NetworkUtils.findLocalWifiOrHotspotInterface();
    if (iface == null) {
      _errorMessage = 'No active Wi-Fi or hotspot found. Connect both devices to the same Wi-Fi (or turn on the Android hotspot) and try again.';
      notifyListeners();
      return;
    }

    final outboxFiles = _files
        .map((f) => OutboxFile(
              id: f.id,
              file: f.file,
              name: f.name,
              mimeType: f.mimeType,
              sizeBytes: f.sizeBytes,
            ))
        .toList(growable: false);

    final server = OutboxServer();
    try {
      final session = await server.start(
        bindAddress: iface.address,
        deviceName: _settings.deviceName,
        files: outboxFiles,
        sessionDuration: _settings.sessionDuration,
        onProgress: (_) => _notifyThrottled(),
      );
      _outboxServer = server;
      _outboxSession = session;
      _outboxFiles = outboxFiles;
      _stage = SendStage.idle;
      _speedBytesPerSec = 0;

      _outboxExpiryTimer?.cancel();
      _outboxExpiryTimer = Timer(
        _settings.sessionDuration + const Duration(seconds: 1),
        () async {
          if (!isOutboxActive) return;
          await stopOutbox();
          _errorMessage = 'Download session expired. Tap Show QR Code to start a new one.';
          notifyListeners();
        },
      );

      await _enableWakelock();
      try {
        await PlatformBridge.startForegroundService(
          title: 'NEXDROP Sender Active',
          body: 'Download page ready for Safari on ${iface.address.address}',
        );
      } catch (_) {}
      notifyListeners();
    } catch (e) {
      await server.stop();
      _errorMessage = 'Could not start the download page: $e';
      notifyListeners();
    }
  }

  Future<void> stopOutbox() async {
    _outboxExpiryTimer?.cancel();
    _outboxExpiryTimer = null;
    final server = _outboxServer;
    _outboxServer = null;
    _outboxSession = null;
    _outboxFiles = const [];
    _speedSamples.clear();
    _speedBytesPerSec = 0;
    await server?.stop();
    await _disableWakelock();
    try {
      await PlatformBridge.stopForegroundService();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _enableWakelock() async {
    if (!_settings.keepScreenOn) return;
    try {
      await WakelockPlus.enable();
    } catch (_) {}
  }

  Future<void> _disableWakelock() async {
    try {
      await WakelockPlus.disable();
    } catch (_) {}
  }

  void _recordSpeed(int bytes) {
    final now = DateTime.now();
    _speedSamples.addLast(_SpeedSample(now, bytes));
    final cutoff = now.subtract(const Duration(seconds: 3));
    while (_speedSamples.isNotEmpty && _speedSamples.first.timestamp.isBefore(cutoff)) {
      _speedSamples.removeFirst();
    }
    if (_speedSamples.isEmpty) {
      _speedBytesPerSec = 0;
      return;
    }
    final total = _speedSamples.fold<int>(0, (sum, s) => sum + s.bytes);
    final elapsedMs = now.difference(_speedSamples.first.timestamp).inMilliseconds;
    final seconds = (elapsedMs / 1000.0).clamp(0.35, 3.0);
    _speedBytesPerSec = total / seconds;
  }

  void _notifyThrottled() {
    final now = DateTime.now();
    if (now.difference(_lastUiNotify).inMilliseconds >= 150) {
      _lastUiNotify = now;
      notifyListeners();
    }
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var index = 0;
    while (value >= 1024 && index < units.length - 1) {
      value /= 1024;
      index++;
    }
    final formatted = (value >= 10 || index == 0) ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
    return '$formatted ${units[index]}';
  }

  @override
  void dispose() {
    _outboxExpiryTimer?.cancel();
    _client?.close();
    unawaited(_leaveJoinedWifiIfNeeded());
    unawaited(_outboxServer?.stop());
    super.dispose();
  }
}
