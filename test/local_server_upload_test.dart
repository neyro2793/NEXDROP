import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nexdrop/file_storage/file_storage_service.dart';
import 'package:nexdrop/file_storage/storage_info.dart';
import 'package:nexdrop/history/history_provider.dart';
import 'package:nexdrop/local_server/local_http_server.dart';
import 'package:nexdrop/local_server/server_config.dart';
import 'package:nexdrop/local_server/web_assets.dart';
import 'package:nexdrop/security/rate_limiter.dart';
import 'package:nexdrop/security/session_manager.dart';
import 'package:nexdrop/shared/platform_bridge.dart';
import 'package:nexdrop/upload/transfer_models.dart';
import 'package:nexdrop/upload/upload_coordinator.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _TestDirectoryWriter implements StorageDestinationWriter {
  _TestDirectoryWriter(this.outputDir);
  final Directory outputDir;

  @override
  Future<SavedFileResult> saveFile({
    required String tempFilePath,
    required String displayName,
    required String mimeType,
    required String mediaKind,
    String? safTreeUri,
  }) async {
    if (!await outputDir.exists()) {
      await outputDir.create(recursive: true);
    }
    var candidate = displayName;
    final dot = displayName.lastIndexOf('.');
    final base = dot > 0 ? displayName.substring(0, dot) : displayName;
    final ext = dot > 0 ? displayName.substring(dot) : '';

    var counter = 1;
    while (await File(p.join(outputDir.path, candidate)).exists()) {
      candidate = '$base ($counter)$ext';
      counter++;
    }

    final dest = File(p.join(outputDir.path, candidate));
    await File(tempFilePath).copy(dest.path);
    return SavedFileResult(
      uri: dest.path,
      savedName: candidate,
      displayPath: dest.path,
    );
  }
}

class _FakeStorageMonitor extends StorageMonitor {
  _FakeStorageMonitor({this.hasSpace = true});
  bool hasSpace;

  @override
  Future<bool> hasEnoughSpaceFor(int incomingBytes, {Directory? fallbackDir}) async {
    return hasSpace;
  }
}

void main() {
  late Directory tempRoot;
  late Directory stagingDir;
  late Directory outputDir;
  late SessionManager sessionManager;
  late _FakeStorageMonitor storageMonitor;
  late HistoryProvider historyProvider;
  late UploadCoordinator coordinator;
  late LocalHttpServer server;
  late ReceiverSession session;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempRoot = await Directory.systemTemp.createTemp('nexdrop_int_');
    stagingDir = Directory(p.join(tempRoot.path, 'staging'));
    outputDir = Directory(p.join(tempRoot.path, 'saved'));

    sessionManager = SessionManager();
    storageMonitor = _FakeStorageMonitor(hasSpace: true);
    historyProvider = HistoryProvider();
    await historyProvider.load();

    final storageService = FileStorageService(
      writer: _TestDirectoryWriter(outputDir),
      customStagingDir: stagingDir,
    );

    coordinator = UploadCoordinator(
      storageService: storageService,
      storageMonitor: storageMonitor,
      historyProvider: historyProvider,
    );

    server = LocalHttpServer(
      sessionManager: sessionManager,
      uploadCoordinator: coordinator,
      rateLimiter: RateLimiter(maxGeneralRequestsPerWindow: 500),
    );

    final assets = WebAssetBundle(
      uploadHtml: '<html><body>NEXDROP</body></html>',
      stylesCss: 'body { color: #fff; }',
      uploadJs: 'console.log("ok");',
    );

    session = await server.start(
      config: LocalServerConfig(
        bindAddress: InternetAddress.loopbackIPv4,
        interfaceName: 'lo0',
        isHotspot: false,
        deviceName: 'Pixel Test',
        chunkSizeBytes: 1024,
      ),
      assets: assets,
    );
  });

  tearDown(() async {
    await server.stop();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  Uri apiUri(String path, [Map<String, String>? query]) => Uri(
        scheme: 'http',
        host: session.boundIp,
        port: session.port,
        path: path,
        queryParameters: query,
      );

  Map<String, String> authHeaders([Map<String, String>? extra]) => {
        'Authorization': 'Bearer ${session.token}',
        'X-Nexdrop-Token': session.token,
        ...?extra,
      };

  test('rejects invalid tokens and serves upload page for valid token', () async {
    final noTokenResp = await http.get(apiUri('/upload'));
    expect(noTokenResp.statusCode, HttpStatus.unauthorized);

    final badTokenResp = await http.get(apiUri('/upload', {'token': 'bad'}));
    expect(badTokenResp.statusCode, HttpStatus.unauthorized);

    final okResp = await http.get(Uri.parse(session.uploadUrl));
    expect(okResp.statusCode, HttpStatus.ok);
    expect(okResp.body, contains('NEXDROP'));

    final badApiResp = await http.get(apiUri('/api/status'));
    expect(badApiResp.statusCode, HttpStatus.unauthorized);

    final okApiResp = await http.get(apiUri('/api/status'), headers: authHeaders());
    expect(okApiResp.statusCode, HttpStatus.ok);
    final statusJson = jsonDecode(okApiResp.body) as Map<String, dynamic>;
    expect(statusJson['deviceName'], 'Pixel Test');
  });

  test('enforces receiver approval, streams multi-chunk file, verifies SHA-256, and handles duplicates', () async {
    final payload = Uint8List.fromList(List<int>.generate(2500, (i) => i % 251));
    final expectedHash = sha256.convert(payload).toString();

    // 1. Request transfer
    final reqResp = await http.post(
      apiUri('/api/transfer/request'),
      headers: authHeaders({'Content-Type': 'application/json'}),
      body: jsonEncode({
        'senderName': 'iPhone 16 Pro (Safari)',
        'files': [
          {
            'fileId': 'file-1',
            'name': 'vacation.jpg',
            'size': payload.length,
            'mimeType': 'image/jpeg',
          }
        ],
      }),
    );
    expect(reqResp.statusCode, HttpStatus.created);
    final transferId = (jsonDecode(reqResp.body) as Map)['transferId'] as String;

    // 2. Reject upload before approval
    final preApproveChunk = await http.post(
      apiUri('/api/upload/chunk'),
      headers: authHeaders({
        'X-Transfer-Id': transferId,
        'X-File-Id': 'file-1',
        'X-Chunk-Index': '0',
        'X-Total-Chunks': '3',
        'X-Offset': '0',
        'X-Total-Size': '${payload.length}',
      }),
      body: payload.sublist(0, 1024),
    );
    expect(preApproveChunk.statusCode, HttpStatus.forbidden);

    // 3. Approve transfer on Android
    coordinator.approveTransfer(transferId);

    // 4. Upload chunk 0 and chunk 1
    for (var idx = 0; idx < 2; idx++) {
      final start = idx * 1024;
      final end = start + 1024;
      final chunkResp = await http.post(
        apiUri('/api/upload/chunk'),
        headers: authHeaders({
          'X-Transfer-Id': transferId,
          'X-File-Id': 'file-1',
          'X-Chunk-Index': '$idx',
          'X-Total-Chunks': '3',
          'X-Offset': '$start',
          'X-Total-Size': '${payload.length}',
        }),
        body: payload.sublist(start, end),
      );
      expect(chunkResp.statusCode, HttpStatus.ok);
    }

    // 5. Verify resume offset query
    final resumeResp = await http.get(
      apiUri('/api/upload/status', {'transferId': transferId, 'fileId': 'file-1'}),
      headers: authHeaders(),
    );
    expect(resumeResp.statusCode, HttpStatus.ok);
    expect((jsonDecode(resumeResp.body) as Map)['receivedBytes'], 2048);

    // 6. Upload final chunk 2
    final finalResp = await http.post(
      apiUri('/api/upload/chunk'),
      headers: authHeaders({
        'X-Transfer-Id': transferId,
        'X-File-Id': 'file-1',
        'X-Chunk-Index': '2',
        'X-Total-Chunks': '3',
        'X-Offset': '2048',
        'X-Total-Size': '${payload.length}',
      }),
      body: payload.sublist(2048),
    );
    expect(finalResp.statusCode, HttpStatus.ok);
    var finalJson = jsonDecode(finalResp.body) as Map<String, dynamic>;
    if (finalJson['status'] == 'verifying') {
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final stResp = await http.get(
          apiUri('/api/upload/status', {'transferId': transferId, 'fileId': 'file-1'}),
          headers: authHeaders(),
        );
        expect(stResp.statusCode, HttpStatus.ok);
        finalJson = jsonDecode(stResp.body) as Map<String, dynamic>;
        if (finalJson['status'] == 'completed') break;
      }
    }
    expect(finalJson['status'], 'completed');
    expect(finalJson['sha256'], expectedHash);

    final savedFile = File(p.join(outputDir.path, 'vacation.jpg'));
    expect(await savedFile.exists(), isTrue);
    expect(await savedFile.readAsBytes(), equals(payload));
    expect(historyProvider.entries.length, 1);
    expect(historyProvider.entries.first.sha256, expectedHash);

    // 7. Upload duplicate filename without overwriting original
    final reqDup = await http.post(
      apiUri('/api/transfer/request'),
      headers: authHeaders({'Content-Type': 'application/json'}),
      body: jsonEncode({
        'senderName': 'iPhone 16 Pro (Safari)',
        'files': [
          {
            'fileId': 'file-2',
            'name': 'vacation.jpg',
            'size': 5,
            'mimeType': 'image/jpeg',
          }
        ],
      }),
    );
    final dupTransferId = (jsonDecode(reqDup.body) as Map)['transferId'] as String;
    coordinator.approveTransfer(dupTransferId);

    final dupResp = await http.post(
      apiUri('/api/upload/chunk'),
      headers: authHeaders({
        'X-Transfer-Id': dupTransferId,
        'X-File-Id': 'file-2',
        'X-Chunk-Index': '0',
        'X-Total-Chunks': '1',
        'X-Offset': '0',
        'X-Total-Size': '5',
      }),
      body: [1, 2, 3, 4, 5],
    );
    expect(dupResp.statusCode, HttpStatus.ok);
    var dupJson = jsonDecode(dupResp.body) as Map<String, dynamic>;
    if (dupJson['status'] == 'verifying') {
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final stResp = await http.get(
          apiUri('/api/upload/status', {'transferId': dupTransferId, 'fileId': 'file-2'}),
          headers: authHeaders(),
        );
        dupJson = jsonDecode(stResp.body) as Map<String, dynamic>;
        if (dupJson['status'] == 'completed') break;
      }
    }
    expect(dupJson['status'], 'completed');
    expect(dupJson['savedName'], 'vacation (1).jpg');
    expect(await savedFile.readAsBytes(), equals(payload));
    expect(await File(p.join(outputDir.path, 'vacation (1).jpg')).exists(), isTrue);
  });

  test('returns 507 when storage is full and cleans up cancelled temp files', () async {
    storageMonitor.hasSpace = false;
    final fullResp = await http.post(
      apiUri('/api/transfer/request'),
      headers: authHeaders({'Content-Type': 'application/json'}),
      body: jsonEncode({
        'senderName': 'iPhone',
        'files': [
          {'fileId': 'f1', 'name': 'movie.mp4', 'size': 4096, 'mimeType': 'video/mp4'}
        ],
      }),
    );
    expect(fullResp.statusCode, 507);

    storageMonitor.hasSpace = true;
    final reqResp = await http.post(
      apiUri('/api/transfer/request'),
      headers: authHeaders({'Content-Type': 'application/json'}),
      body: jsonEncode({
        'senderName': 'iPhone',
        'files': [
          {'fileId': 'f2', 'name': 'movie.mp4', 'size': 4096, 'mimeType': 'video/mp4'}
        ],
      }),
    );
    final tid = (jsonDecode(reqResp.body) as Map)['transferId'] as String;
    coordinator.approveTransfer(tid);

    await http.post(
      apiUri('/api/upload/chunk'),
      headers: authHeaders({
        'X-Transfer-Id': tid,
        'X-File-Id': 'f2',
        'X-Chunk-Index': '0',
        'X-Total-Chunks': '4',
        'X-Offset': '0',
        'X-Total-Size': '4096',
      }),
      body: List<int>.filled(1024, 7),
    );
    expect(stagingDir.listSync().whereType<File>().length, 1);

    final cancelResp = await http.post(
      apiUri('/api/transfer/$tid/cancel'),
      headers: authHeaders(),
    );
    expect(cancelResp.statusCode, HttpStatus.ok);
    expect(coordinator.getBatch(tid)?.approvalStatus, TransferApprovalStatus.cancelled);
    expect(stagingDir.listSync().whereType<File>().isEmpty, isTrue);
  });

  test('streams full un-sliced upload via /api/upload/stream fallback and verifies SHA-256', () async {
    final payload = Uint8List.fromList(List<int>.generate(6000, (i) => (i * 7) % 256));
    final expectedHash = sha256.convert(payload).toString();

    final reqResp = await http.post(
      apiUri('/api/transfer/request'),
      headers: authHeaders({'Content-Type': 'application/json'}),
      body: jsonEncode({
        'senderName': 'iPhone Safari',
        'files': [
          {'fileId': 'stream-1', 'name': 'clip.mov', 'size': payload.length, 'mimeType': 'video/quicktime'}
        ],
      }),
    );
    expect(reqResp.statusCode, HttpStatus.created);
    final tid = (jsonDecode(reqResp.body) as Map)['transferId'] as String;
    coordinator.approveTransfer(tid);

    final streamResp = await http.post(
      apiUri('/api/upload/stream'),
      headers: authHeaders({
        'X-Transfer-Id': tid,
        'X-File-Id': 'stream-1',
        'X-Total-Size': '${payload.length}',
      }),
      body: payload,
    );
    expect(streamResp.statusCode, HttpStatus.ok);
    var resJson = jsonDecode(streamResp.body) as Map<String, dynamic>;
    if (resJson['status'] == 'verifying') {
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final stResp = await http.get(
          apiUri('/api/upload/status', {'transferId': tid, 'fileId': 'stream-1'}),
          headers: authHeaders(),
        );
        resJson = jsonDecode(stResp.body) as Map<String, dynamic>;
        if (resJson['status'] == 'completed') break;
      }
    }
    expect(resJson['status'], 'completed');
    expect(resJson['sha256'], expectedHash);
    expect(await File(p.join(outputDir.path, 'clip.mov')).readAsBytes(), equals(payload));
  });

  test('streams binary frames over WebSocket /api/ws and verifies SHA-256', () async {
    final payload = Uint8List.fromList(List<int>.generate(1200000, (i) => (i * 13) % 256));
    final expectedHash = sha256.convert(payload).toString();

    final reqResp = await http.post(
      apiUri('/api/transfer/request'),
      headers: authHeaders({'Content-Type': 'application/json'}),
      body: jsonEncode({
        'senderName': 'iPhone Safari',
        'files': [
          {'fileId': 'ws-1', 'name': 'video_4k.mov', 'size': payload.length, 'mimeType': 'video/quicktime'}
        ],
      }),
    );
    expect(reqResp.statusCode, HttpStatus.created);
    final tid = (jsonDecode(reqResp.body) as Map)['transferId'] as String;
    coordinator.approveTransfer(tid);

    final wsUrl = 'ws://${session.boundIp}:${session.port}/api/ws?token=${Uri.encodeComponent(session.token)}&transferId=${Uri.encodeComponent(tid)}';
    final ws = await WebSocket.connect(wsUrl);

    final messages = <Map<String, dynamic>>[];
    final sub = ws.listen((raw) {
      if (raw is String) {
        messages.add(jsonDecode(raw) as Map<String, dynamic>);
      }
    });

    ws.add(jsonEncode({'type': 'start', 'fileId': 'ws-1'}));
    while (!messages.any((m) => m['type'] == 'ready')) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    const frameSize = 256 * 1024;
    for (var offset = 0; offset < payload.length; offset += frameSize) {
      final end = (offset + frameSize).clamp(0, payload.length);
      ws.add(payload.sublist(offset, end));
    }

    for (var i = 0; i < 300; i++) {
      if (messages.any((m) => m['type'] == 'completed' || m['type'] == 'error')) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    expect(messages, isNotEmpty);
    final completed = messages.firstWhere(
      (m) => m['type'] == 'completed',
      orElse: () => throw StateError('No completed message; got: $messages'),
    );
    expect(completed['sha256'], expectedHash);
    expect(completed['savedName'], 'video_4k.mov');
    expect(await File(p.join(outputDir.path, 'video_4k.mov')).readAsBytes(), equals(payload));

    await sub.cancel();
    await ws.close();
  });
}
