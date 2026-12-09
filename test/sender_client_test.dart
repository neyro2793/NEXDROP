import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexdrop/file_storage/file_storage_service.dart';
import 'package:nexdrop/file_storage/storage_info.dart';
import 'package:nexdrop/history/history_provider.dart';
import 'package:nexdrop/local_server/local_http_server.dart';
import 'package:nexdrop/local_server/server_config.dart';
import 'package:nexdrop/local_server/web_assets.dart';
import 'package:nexdrop/security/rate_limiter.dart';
import 'package:nexdrop/security/session_manager.dart';
import 'package:nexdrop/send/send_models.dart';
import 'package:nexdrop/send/sender_client.dart';
import 'package:nexdrop/shared/platform_bridge.dart';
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
    final dest = File(p.join(outputDir.path, displayName));
    await File(tempFilePath).copy(dest.path);
    return SavedFileResult(uri: dest.path, savedName: displayName, displayPath: dest.path);
  }
}

class _FakeStorageMonitor extends StorageMonitor {
  @override
  Future<bool> hasEnoughSpaceFor(int incomingBytes, {Directory? fallbackDir}) async => true;
}

void main() {
  group('parseReceiverUrl', () {
    test('accepts private network QR links with tokens', () {
      final target = parseReceiverUrl('http://192.168.1.20:8080/upload?token=abc123');
      expect(target, isNotNull);
      expect(target!.baseUri.host, '192.168.1.20');
      expect(target.baseUri.port, 8080);
      expect(target.token, 'abc123');

      final noScheme = parseReceiverUrl('192.168.43.1:49321/upload?token=xyz');
      expect(noScheme, isNotNull);
      expect(noScheme!.token, 'xyz');
    });

    test('rejects public hosts, missing tokens, and non-http schemes', () {
      expect(parseReceiverUrl('http://8.8.8.8:8080/upload?token=abc'), isNull);
      expect(parseReceiverUrl('http://192.168.1.20:8080/upload'), isNull);
      expect(parseReceiverUrl('https://192.168.1.20:8080/upload?token=abc'), isNull);
      expect(parseReceiverUrl('not a url'), isNull);
    });

    test('extracts hotspot credentials from a unified NEXDROP QR', () {
      final target = parseReceiverUrl(
        'http://192.168.43.1:49321/upload?token=abc123&ssid=NEXDROP_K7Q2&pw=abcDEF234567',
      );
      expect(target, isNotNull);
      expect(target!.token, 'abc123');
      expect(target.wifiSsid, 'NEXDROP_K7Q2');
      expect(target.wifiPassphrase, 'abcDEF234567');
      expect(target.hasWifiCredentials, isTrue);
    });

    test('leaves Wi-Fi fields empty on a plain upload link', () {
      final target = parseReceiverUrl('http://192.168.1.20:8080/upload?token=abc123');
      expect(target, isNotNull);
      expect(target!.wifiSsid, isNull);
      expect(target.wifiPassphrase, isNull);
      expect(target.hasWifiCredentials, isFalse);
    });
  });

  group('SenderClient against the NEXDROP receiver', () {
    late Directory tempRoot;
    late Directory outputDir;
    late UploadCoordinator coordinator;
    late LocalHttpServer server;
    late ReceiverSession session;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempRoot = await Directory.systemTemp.createTemp('nexdrop_sender_');
      outputDir = Directory(p.join(tempRoot.path, 'saved'));
      final stagingDir = Directory(p.join(tempRoot.path, 'staging'));

      final coordinatorHistory = HistoryProvider();
      await coordinatorHistory.load();

      coordinator = UploadCoordinator(
        storageService: FileStorageService(
          writer: _TestDirectoryWriter(outputDir),
          customStagingDir: stagingDir,
        ),
        storageMonitor: _FakeStorageMonitor(),
        historyProvider: coordinatorHistory,
      );
      server = LocalHttpServer(
        sessionManager: SessionManager(),
        uploadCoordinator: coordinator,
        rateLimiter: RateLimiter(maxGeneralRequestsPerWindow: 500),
      );
      session = await server.start(
        config: LocalServerConfig(
          bindAddress: InternetAddress.loopbackIPv4,
          interfaceName: 'lo0',
          isHotspot: false,
          deviceName: 'Pixel Receiver',
          chunkSizeBytes: 1024,
        ),
        assets: WebAssetBundle(uploadHtml: '', stylesCss: '', uploadJs: ''),
      );
    });

    tearDown(() async {
      await server.stop();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('requests approval, uploads chunks with resume, and verifies SHA-256', () async {
      final payload = Uint8List.fromList(List<int>.generate(2500, (i) => i % 251));
      final sourceFile = File(p.join(tempRoot.path, 'report.pdf'));
      await sourceFile.writeAsBytes(payload);

      final item = SendFileItem(
        id: 'send-file-1',
        file: sourceFile,
        name: 'report.pdf',
        sizeBytes: payload.length,
        mimeType: 'application/pdf',
        mediaKind: 'document',
      );

      final target = parseReceiverUrl(session.uploadUrl);
      expect(target, isNotNull);
      final client = SenderClient(target: target!);

      final limits = await client.fetchStatus();
      expect(limits.deviceName, 'Pixel Receiver');
      expect(limits.chunkSizeBytes, 1024);

      final transferId = await client.requestTransfer(
        senderName: 'Android Test (NEXDROP app)',
        files: [item],
      );
      expect(await client.checkTransferStatus(transferId), 'pending');

      coordinator.approveTransfer(transferId);
      expect(await client.checkTransferStatus(transferId), 'approved');

      const chunkSize = 1024;
      var offset = 0;
      var response = <String, dynamic>{};
      while (offset < payload.length) {
        final end = (offset + chunkSize).clamp(0, payload.length);
        response = await client.uploadChunk(
          transferId: transferId,
          item: item,
          bytes: Uint8List.sublistView(payload, offset, end),
          chunkIndex: offset ~/ chunkSize,
          totalChunks: (payload.length / chunkSize).ceil(),
          offset: offset,
        );
        offset = end;
        if (response['status'] == 'completed') break;
      }

      var status = response;
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (status['status'] != 'completed' && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        status = await client.getFileStatus(transferId: transferId, fileId: item.id);
      }

      expect(status['status'], 'completed');
      expect(status['sha256'], sha256.convert(payload).toString());
      expect(
        await File(p.join(outputDir.path, 'report.pdf')).readAsBytes(),
        equals(payload),
      );

      client.close();
    });
  });
}
