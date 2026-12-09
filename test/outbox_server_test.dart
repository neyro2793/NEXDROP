import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nexdrop/download_server/outbox_server.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  late File sampleFile;
  late List<int> sampleBytes;
  late OutboxServer server;
  late OutboxSession session;
  late OutboxFile outboxFile;
  late List<int> progressCallbacks;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nexdrop_outbox_');
    sampleBytes = List<int>.generate(5000, (i) => i % 251);
    sampleFile = File(p.join(tempDir.path, 'photo.jpg'));
    await sampleFile.writeAsBytes(sampleBytes);

    outboxFile = OutboxFile(
      id: 'file-1',
      file: sampleFile,
      name: 'photo.jpg',
      mimeType: 'image/jpeg',
      sizeBytes: sampleBytes.length,
    );
    progressCallbacks = [];

    server = OutboxServer();
    session = await server.start(
      bindAddress: InternetAddress.loopbackIPv4,
      deviceName: 'Pixel Sender',
      files: [outboxFile],
      sessionDuration: const Duration(minutes: 5),
      onProgress: (file) => progressCallbacks.add(file.downloadedBytes),
    );
  });

  tearDown(() async {
    await server.stop();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Uri uri(String path, Map<String, String>? query) => Uri(
        scheme: 'http',
        host: session.boundIp,
        port: session.port,
        path: path,
        queryParameters: query,
      );

  test('serves the download page for a valid token only', () async {
    expect(session.downloadUrl, contains('token=${session.token}'));

    final unauthorized = await http.get(uri('/', {'token': 'wrong'}));
    expect(unauthorized.statusCode, HttpStatus.unauthorized);

    final missing = await http.get(uri('/', null));
    expect(missing.statusCode, HttpStatus.unauthorized);

    final ok = await http.get(uri('/', {'token': session.token}));
    expect(ok.statusCode, HttpStatus.ok);
    expect(ok.body, contains('photo.jpg'));
    expect(ok.body, contains('Download'));
    expect(ok.body, contains('Pixel Sender'));
  });

  test('streams the full file with attachment headers and progress callbacks', () async {
    final resp = await http.get(uri('/file', {'id': 'file-1', 'token': session.token}));
    expect(resp.statusCode, HttpStatus.ok);
    expect(resp.bodyBytes, equals(sampleBytes));
    expect(resp.headers['content-type'], 'image/jpeg');
    expect(resp.headers['content-disposition'], contains('attachment'));
    expect(resp.headers['content-disposition'], contains('photo.jpg'));
    expect(outboxFile.downloadedBytes, sampleBytes.length);
    expect(outboxFile.isComplete, isTrue);
    expect(progressCallbacks, isNotEmpty);
  });

  test('supports HTTP Range requests for resumable downloads', () async {
    final resp = await http.get(
      uri('/file', {'id': 'file-1', 'token': session.token}),
      headers: {'Range': 'bytes=100-199'},
    );
    expect(resp.statusCode, HttpStatus.partialContent);
    expect(resp.bodyBytes.length, 100);
    expect(resp.bodyBytes, equals(sampleBytes.sublist(100, 200)));
    expect(resp.headers['content-range'], 'bytes 100-199/5000');
  });

  test('rejects unknown file ids and expired sessions', () async {
    final missing = await http.get(uri('/file', {'id': 'nope', 'token': session.token}));
    expect(missing.statusCode, HttpStatus.notFound);

    await server.stop();
    final expiredServer = OutboxServer();
    final expiredSession = await expiredServer.start(
      bindAddress: InternetAddress.loopbackIPv4,
      deviceName: 'Pixel Sender',
      files: [
        OutboxFile(
          id: 'file-1',
          file: sampleFile,
          name: 'photo.jpg',
          mimeType: 'image/jpeg',
          sizeBytes: sampleBytes.length,
        ),
      ],
      sessionDuration: const Duration(milliseconds: 1),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    final expired = await http.get(Uri(
      scheme: 'http',
      host: expiredSession.boundIp,
      port: expiredSession.port,
      path: '/',
      queryParameters: {'token': expiredSession.token},
    ));
    expect(expired.statusCode, HttpStatus.gone);

    await expiredServer.stop();
  });
}
