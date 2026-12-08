import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../security/rate_limiter.dart';
import '../security/session_manager.dart';
import '../shared/constants.dart';
import '../upload/upload_coordinator.dart';
import 'server_config.dart';
import 'web_assets.dart';

class LocalHttpServer {
  LocalHttpServer({
    required this._sessionManager,
    required this._uploadCoordinator,
    required this._rateLimiter,
  });

  final SessionManager _sessionManager;
  final UploadCoordinator _uploadCoordinator;
  final RateLimiter _rateLimiter;

  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;
  LocalServerConfig? _config;
  WebAssetBundle? _assets;

  bool get isRunning => _server != null;
  int? get boundPort => _server?.port;

  Future<ReceiverSession> start({
    required LocalServerConfig config,
    required WebAssetBundle assets,
  }) async {
    await stop();

    _config = config;
    _assets = assets;
    _rateLimiter.clear();

    // Bind strictly to the chosen local Wi-Fi/hotspot interface, never 0.0.0.0
    final server = await HttpServer.bind(config.bindAddress, config.port);
    server.idleTimeout = AppConstants.httpIdleTimeout;
    _server = server;

    final session = _sessionManager.createSession(
      boundIp: config.bindAddress.address,
      port: server.port,
      interfaceName: config.interfaceName,
      isHotspot: config.isHotspot,
      lifetime: config.sessionDuration,
    );

    _subscription = server.listen(
      _handleRequest,
      onError: (_) {},
      cancelOnError: false,
    );

    return session;
  }

  Future<void> stop() async {
    final sub = _subscription;
    _subscription = null;
    await sub?.cancel();

    final server = _server;
    _server = null;
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {}
    }

    _sessionManager.clearSession();
    _rateLimiter.clear();
    await _uploadCoordinator.resetSession();
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    _applySecurityHeaders(response);

    final clientIp = request.connectionInfo?.remoteAddress.address ?? 'unknown';
    if (!_rateLimiter.allowGeneralRequest(clientIp)) {
      await _sendJson(response, HttpStatus.tooManyRequests, {
        'error': 'Too many requests. Please slow down.',
      });
      return;
    }

    final path = request.uri.path;
    final method = request.method.toUpperCase();

    try {
      // Static assets for the served Safari webpage
      if (method == 'GET' && path == '/styles.css') {
        await _sendText(
          response,
          HttpStatus.ok,
          _assets?.stylesCss ?? '',
          'text/css; charset=utf-8',
        );
        return;
      }
      if (method == 'GET' && path == '/upload.js') {
        await _sendText(
          response,
          HttpStatus.ok,
          _assets?.uploadJs ?? '',
          'application/javascript; charset=utf-8',
        );
        return;
      }
      if (method == 'GET' && path == '/favicon.ico') {
        response.statusCode = HttpStatus.noContent;
        await response.close();
        return;
      }

      // Main Safari entry page (token in query parameter)
      if (method == 'GET' && (path == '/upload' || path == '/')) {
        final token = request.uri.queryParameters['token'];
        final validation = _sessionManager.validateToken(token);
        if (validation != TokenValidationResult.valid) {
          _rateLimiter.recordAuthFailure(clientIp);
          await _sendErrorPage(response, validation);
          return;
        }
        await _sendText(
          response,
          HttpStatus.ok,
          _assets?.uploadHtml ?? '',
          'text/html; charset=utf-8',
        );
        return;
      }

      // All /api/* endpoints require valid bearer/header token (or ?token= for WebSocket upgrade)
      if (path.startsWith('/api/')) {
        final token = _extractHeaderToken(request) ??
            (path == '/api/ws' ? request.uri.queryParameters['token'] : null);
        final validation = _sessionManager.validateToken(token);
        if (validation != TokenValidationResult.valid) {
          _rateLimiter.recordAuthFailure(clientIp);
          final code = validation == TokenValidationResult.expired
              ? HttpStatus.forbidden
              : HttpStatus.unauthorized;
          await _sendJson(response, code, {
            'error': validation == TokenValidationResult.expired
                ? 'Session expired. Please scan the QR code again.'
                : 'Invalid or missing session token.',
          });
          return;
        }

        if (method == 'GET' && path == '/api/ws') {
          await _handleWebSocketUpload(request);
          return;
        }

        if (method == 'GET' && path == '/api/status') {
          await _handleStatus(response);
          return;
        }

        if (method == 'POST' && path == '/api/transfer/request') {
          await _handleTransferRequest(request, response, clientIp);
          return;
        }

        final transferStatusMatch = RegExp(r'^/api/transfer/([^/]+)/status$')
            .firstMatch(path);
        if (method == 'GET' && transferStatusMatch != null) {
          final transferId = Uri.decodeComponent(transferStatusMatch.group(1)!);
          await _handleTransferStatus(response, transferId);
          return;
        }

        final transferCancelMatch = RegExp(r'^/api/transfer/([^/]+)/cancel$')
            .firstMatch(path);
        if (method == 'POST' && transferCancelMatch != null) {
          final transferId = Uri.decodeComponent(transferCancelMatch.group(1)!);
          await _uploadCoordinator.cancelTransfer(transferId);
          await _sendJson(response, HttpStatus.ok, {'status': 'cancelled'});
          return;
        }

        if (method == 'GET' && path == '/api/upload/status') {
          final transferId = request.uri.queryParameters['transferId'] ?? '';
          final fileId = request.uri.queryParameters['fileId'] ?? '';
          final statusPayload = await _uploadCoordinator.getFileUploadStatus(
            transferId: transferId,
            fileId: fileId,
          );
          await _sendJson(response, HttpStatus.ok, statusPayload);
          return;
        }

        if (method == 'POST' && path == '/api/upload/chunk') {
          await _handleUploadChunk(request, response);
          return;
        }

        if (method == 'POST' && path == '/api/upload/stream') {
          await _handleUploadFullStream(request, response);
          return;
        }
      }

      await _sendJson(response, HttpStatus.notFound, {
        'error': 'Endpoint not found',
      });
    } on UploadException catch (e) {
      await _sendJson(response, e.statusCode, {'error': e.message});
    } catch (_) {
      await _sendJson(response, HttpStatus.internalServerError, {
        'error': 'Internal receiver error.',
      });
    }
  }

  Future<void> _handleStatus(HttpResponse response) async {
    final session = _sessionManager.activeSession;
    final config = _config;
    if (session == null || config == null) {
      await _sendJson(response, HttpStatus.serviceUnavailable, {
        'error': 'Server not ready',
      });
      return;
    }

    await _sendJson(response, HttpStatus.ok, {
      'deviceName': config.deviceName,
      'sessionId': session.sessionId,
      'expiresAt': session.expiresAt.toIso8601String(),
      'maxFileSizeBytes': config.maxFileSizeBytes,
      'maxFileCount': config.maxFileCount,
      'chunkSizeBytes': config.chunkSizeBytes,
    });
  }

  Future<void> _handleTransferRequest(
    HttpRequest request,
    HttpResponse response,
    String clientIp,
  ) async {
    if (!_rateLimiter.allowTransferRequest(clientIp)) {
      await _sendJson(response, HttpStatus.tooManyRequests, {
        'error': 'Too many transfer requests. Please wait a moment.',
      });
      return;
    }

    final contentLength = request.contentLength;
    if (contentLength > AppConstants.maxJsonRequestBytes) {
      await _sendJson(response, HttpStatus.requestEntityTooLarge, {
        'error': 'Request payload too large.',
      });
      return;
    }

    final rawBody = await _readBoundedUtf8(
      request,
      AppConstants.maxJsonRequestBytes,
    );
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map<String, dynamic>) {
      throw UploadException(400, 'Invalid JSON transfer request.');
    }

    final config = _config!;
    final senderLabel = (decoded['senderName']?.toString() ?? 'iPhone (Safari)')
        .trim();
    final files = UploadCoordinator.parseAndValidateFileList(
      decoded['files'],
      maxFileCount: config.maxFileCount,
      maxFileSizeBytes: config.maxFileSizeBytes,
    );

    final batch = await _uploadCoordinator.createTransferRequest(
      senderIp: clientIp,
      senderLabel: senderLabel.isEmpty ? 'iPhone (Safari)' : senderLabel,
      files: files,
    );

    await _sendJson(response, HttpStatus.created, {
      'transferId': batch.transferId,
      'status': batch.approvalStatus.name,
    });
  }

  Future<void> _handleTransferStatus(
    HttpResponse response,
    String transferId,
  ) async {
    final batch = _uploadCoordinator.getBatch(transferId);
    if (batch == null) {
      await _sendJson(response, HttpStatus.notFound, {
        'error': 'Transfer not found',
      });
      return;
    }
    await _sendJson(response, HttpStatus.ok, {
      'transferId': batch.transferId,
      'status': batch.approvalStatus.name,
    });
  }

  Future<void> _handleUploadChunk(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final config = _config!;
    final contentLength = request.contentLength;
    if (contentLength > config.chunkSizeBytes + 4096) {
      throw UploadException(413, 'Chunk exceeds maximum allowed chunk size.');
    }

    final transferId = request.headers.value('x-transfer-id')?.trim() ?? '';
    final fileId = request.headers.value('x-file-id')?.trim() ?? '';
    final chunkIndex =
        int.tryParse(request.headers.value('x-chunk-index') ?? '') ?? -1;
    final totalChunks =
        int.tryParse(request.headers.value('x-total-chunks') ?? '') ?? -1;
    final offset = int.tryParse(request.headers.value('x-offset') ?? '') ?? -1;
    final totalSize =
        int.tryParse(request.headers.value('x-total-size') ?? '') ?? -1;

    if (transferId.isEmpty ||
        fileId.isEmpty ||
        chunkIndex < 0 ||
        totalChunks <= 0 ||
        offset < 0 ||
        totalSize <= 0) {
      throw UploadException(400, 'Missing or invalid chunk metadata headers.');
    }

    final result = await _uploadCoordinator.handleChunkStream(
      transferId: transferId,
      fileId: fileId,
      chunkIndex: chunkIndex,
      totalChunks: totalChunks,
      offset: offset,
      expectedTotalSize: totalSize,
      bodyStream: request,
      maxFileSizeBytes: config.maxFileSizeBytes,
    );

    await _sendJson(response, HttpStatus.ok, result);
  }

  Future<void> _handleWebSocketUpload(HttpRequest request) async {
    final transferId = request.uri.queryParameters['transferId']?.trim() ?? '';
    if (transferId.isEmpty || _uploadCoordinator.getBatch(transferId) == null) {
      await _sendJson(request.response, HttpStatus.badRequest, {
        'error': 'Invalid or missing transferId',
      });
      return;
    }

    final ws = await WebSocketTransformer.upgrade(request);
    ws.pingInterval = const Duration(seconds: 10);
    WsFileSession? currentSession;
    var lastAckedBytes = 0;

    Future<void> closeCurrentSession() async {
      final s = currentSession;
      currentSession = null;
      if (s != null && !s.alreadyCompleted && !s.alreadyVerifying) {
        await _uploadCoordinator.flushAndCloseWsSession(s);
      }
    }

    try {
      await for (final msg in ws) {
        if (msg is String) {
          final decoded = jsonDecode(msg) as Map<String, dynamic>;
          final type = decoded['type'] as String?;

          if (type == 'ping') {
            ws.add(jsonEncode({'type': 'pong'}));
            continue;
          }

          if (type == 'start') {
            await closeCurrentSession();
            final fileId = (decoded['fileId']?.toString() ?? '').trim();
            final session = await _uploadCoordinator.openWsFileSession(
              transferId: transferId,
              fileId: fileId,
            );

            if (session.alreadyCompleted) {
              ws.add(jsonEncode({
                'type': 'completed',
                'fileId': fileId,
                'sha256': session.item.sha256,
                'savedName': session.item.savedName ?? session.item.sanitizedName,
              }));
              continue;
            }
            if (session.alreadyVerifying) {
              ws.add(jsonEncode({'type': 'verifying', 'fileId': fileId}));
              continue;
            }
            if (session.writtenBytes >= session.item.sizeBytes) {
              await _uploadCoordinator.flushAndCloseWsSession(session);
              ws.add(jsonEncode({
                'type': 'verifying',
                'fileId': fileId,
                'receivedBytes': session.writtenBytes,
              }));
              final result = await _uploadCoordinator.finalizeWsFile(session);
              ws.add(jsonEncode(result));
              continue;
            }

            currentSession = session;
            lastAckedBytes = session.writtenBytes;
            ws.add(jsonEncode({
              'type': 'ready',
              'fileId': fileId,
              'offset': session.writtenBytes,
            }));
          }
        } else if (msg is List<int>) {
          final session = currentSession;
          if (session == null) {
            ws.add(jsonEncode({'type': 'error', 'error': 'No active file session'}));
            continue;
          }

          await _uploadCoordinator.appendWsBytes(session, msg);

          if (session.writtenBytes - lastAckedBytes >= 512 * 1024 &&
              session.writtenBytes < session.item.sizeBytes) {
            lastAckedBytes = session.writtenBytes;
            ws.add(jsonEncode({
              'type': 'ack',
              'fileId': session.item.fileId,
              'receivedBytes': session.writtenBytes,
            }));
          }

          if (session.writtenBytes == session.item.sizeBytes) {
            final finished = session;
            currentSession = null;
            await _uploadCoordinator.flushAndCloseWsSession(finished);
            ws.add(jsonEncode({
              'type': 'verifying',
              'fileId': finished.item.fileId,
              'receivedBytes': finished.writtenBytes,
            }));
            final result = await _uploadCoordinator.finalizeWsFile(finished);
            ws.add(jsonEncode(result));
          }
        }
      }
    } on UploadException catch (e) {
      try {
        ws.add(jsonEncode({
          'type': 'error',
          'fileId': currentSession?.item.fileId,
          'error': e.message,
        }));
      } catch (_) {}
    } catch (e) {
      try {
        ws.add(jsonEncode({
          'type': 'error',
          'fileId': currentSession?.item.fileId,
          'error': 'WebSocket stream error: $e',
        }));
      } catch (_) {}
    } finally {
      await closeCurrentSession();
      try {
        await ws.close();
      } catch (_) {}
    }
  }

  Future<void> _handleUploadFullStream(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final config = _config!;
    final transferId = request.headers.value('x-transfer-id')?.trim() ?? '';
    final fileId = request.headers.value('x-file-id')?.trim() ?? '';
    final totalSize = int.tryParse(request.headers.value('x-total-size') ?? '') ?? -1;

    if (transferId.isEmpty || fileId.isEmpty || totalSize <= 0) {
      throw UploadException(400, 'Missing or invalid stream metadata headers.');
    }
    if (totalSize > config.maxFileSizeBytes) {
      throw UploadException(413, 'File exceeds maximum allowed size.');
    }

    final result = await _uploadCoordinator.handleChunkStream(
      transferId: transferId,
      fileId: fileId,
      chunkIndex: 0,
      totalChunks: 1,
      offset: 0,
      expectedTotalSize: totalSize,
      bodyStream: request,
      maxFileSizeBytes: config.maxFileSizeBytes,
    );

    await _sendJson(response, HttpStatus.ok, result);
  }

  String? _extractHeaderToken(HttpRequest request) {
    final custom = request.headers.value('x-nexdrop-token')?.trim();
    if (custom != null && custom.isNotEmpty) return custom;

    final auth = request.headers.value(HttpHeaders.authorizationHeader)?.trim();
    if (auth != null && auth.toLowerCase().startsWith('bearer ')) {
      return auth.substring(7).trim();
    }
    return null;
  }

  Future<String> _readBoundedUtf8(HttpRequest request, int maxBytes) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request) {
      if (builder.length + chunk.length > maxBytes) {
        throw UploadException(413, 'Request body exceeds allowed size.');
      }
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes());
  }

  void _applySecurityHeaders(HttpResponse response) {
    response.headers.set('X-Content-Type-Options', 'nosniff');
    response.headers.set('X-Frame-Options', 'DENY');
    response.headers.set('Referrer-Policy', 'no-referrer');
    response.headers.set(
      'Cache-Control',
      'no-store, no-cache, must-revalidate',
    );
  }

  Future<void> _sendJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    final bytes = utf8.encode(jsonEncode(body));
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.headers.contentLength = bytes.length;
    response.add(bytes);
    await response.close();
  }

  Future<void> _sendText(
    HttpResponse response,
    int statusCode,
    String text,
    String contentType,
  ) async {
    final bytes = utf8.encode(text);
    response.statusCode = statusCode;
    response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    response.headers.contentLength = bytes.length;
    response.add(bytes);
    await response.close();
  }

  Future<void> _sendErrorPage(
    HttpResponse response,
    TokenValidationResult reason,
  ) async {
    final isExpired = reason == TokenValidationResult.expired;
    final title = isExpired ? 'Session Expired' : 'Invalid QR Link';
    final message = isExpired
        ? 'This NEXDROP receiving session has expired. Start a new session on Android and scan the QR code again.'
        : 'This link is missing a valid session token. Scan the QR code displayed on the Android device with your iPhone Camera.';

    final html =
        '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>NEXDROP — $title</title>
  <style>
    body { margin:0; font-family:-apple-system,sans-serif; background:#0A0A0F; color:#FAFAFC; display:grid; place-items:center; min-height:100vh; padding:24px; }
    .card { max-width:380px; background:#14141C; border:1px solid #272736; border-radius:20px; padding:28px 22px; text-align:center; }
    h1 { margin:0 0 10px; font-size:20px; }
    p { margin:0; color:#A1A1B5; font-size:14px; line-height:1.5; }
  </style>
</head>
<body>
  <div class="card">
    <h1>$title</h1>
    <p>$message</p>
  </div>
</body>
</html>''';

    await _sendText(
      response,
      isExpired ? HttpStatus.forbidden : HttpStatus.unauthorized,
      html,
      'text/html; charset=utf-8',
    );
  }
}
