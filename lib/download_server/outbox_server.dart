import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../security/rate_limiter.dart';
import '../security/token_generator.dart';

class OutboxFile {
  OutboxFile({
    required this.id,
    required this.file,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
  });

  final String id;
  final File file;
  final String name;
  final String mimeType;
  final int sizeBytes;
  int downloadedBytes = 0;

  bool get isComplete => downloadedBytes >= sizeBytes;
}

class OutboxSession {
  const OutboxSession({
    required this.boundIp,
    required this.port,
    required this.token,
    required this.expiresAt,
    required this.downloadUrl,
  });

  final String boundIp;
  final int port;
  final String token;
  final DateTime expiresAt;
  final String downloadUrl;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

/// Serves an authenticated, read-only download page so an iPhone can save files
/// straight from Safari into the Files app without installing any app.
class OutboxServer {
  OutboxServer({RateLimiter? rateLimiter})
      : _rateLimiter = rateLimiter ?? RateLimiter();

  final RateLimiter _rateLimiter;

  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;
  String _token = '';
  String _deviceName = 'NEXDROP Device';
  DateTime _expiresAt = DateTime.now();
  List<OutboxFile> _files = const [];
  void Function(OutboxFile file)? _onProgress;

  bool get isRunning => _server != null;

  Future<OutboxSession> start({
    required InternetAddress bindAddress,
    required String deviceName,
    required List<OutboxFile> files,
    required Duration sessionDuration,
    void Function(OutboxFile file)? onProgress,
    int port = 0,
  }) async {
    await stop();
    if (files.isEmpty) {
      throw StateError('No files selected for download.');
    }

    _deviceName = deviceName.trim().isEmpty ? 'NEXDROP Device' : deviceName.trim();
    _files = List.unmodifiable(files);
    _onProgress = onProgress;
    _token = TokenGenerator.generateToken();
    _rateLimiter.clear();

    final server = await HttpServer.bind(bindAddress, port);
    server.idleTimeout = const Duration(minutes: 5);
    _server = server;
    _expiresAt = DateTime.now().add(sessionDuration);

    _subscription = server.listen(
      _handleRequest,
      onError: (_) {},
      cancelOnError: false,
    );

    return OutboxSession(
      boundIp: bindAddress.address,
      port: server.port,
      token: _token,
      expiresAt: _expiresAt,
      downloadUrl: 'http://${bindAddress.address}:${server.port}/?token=$_token',
    );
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
    _rateLimiter.clear();
    _files = const [];
    _onProgress = null;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    _applySecurityHeaders(response);

    final clientIp = request.connectionInfo?.remoteAddress.address ?? 'unknown';
    if (!_rateLimiter.allowGeneralRequest(clientIp)) {
      await _sendText(response, HttpStatus.tooManyRequests, 'Too many requests.', 'text/plain; charset=utf-8');
      return;
    }

    try {
      if (request.method != 'GET') {
        await _sendText(response, HttpStatus.methodNotAllowed, 'Method not allowed.', 'text/plain; charset=utf-8');
        return;
      }

      final token = request.uri.queryParameters['token']?.trim() ?? '';
      if (!TokenGenerator.constantTimeEquals(token, _token)) {
        _rateLimiter.recordAuthFailure(clientIp);
        await _sendText(response, HttpStatus.unauthorized, 'Invalid or missing session token. Scan the QR code again.', 'text/plain; charset=utf-8');
        return;
      }
      if (DateTime.now().isAfter(_expiresAt)) {
        await _sendText(response, HttpStatus.gone, 'This download link has expired. Start a new Send session on the Android device.', 'text/plain; charset=utf-8');
        return;
      }

      final path = request.uri.path;
      if (path == '/' || path == '/outbox') {
        await _sendHtml(response, HttpStatus.ok, _buildPage(token));
        return;
      }
      if (path == '/favicon.ico') {
        response.statusCode = HttpStatus.noContent;
        await response.close();
        return;
      }
      if (path == '/file') {
        await _handleFileDownload(request, response);
        return;
      }
      await _sendText(response, HttpStatus.notFound, 'Not found.', 'text/plain; charset=utf-8');
    } catch (_) {
      try {
        await _sendText(response, HttpStatus.internalServerError, 'Download failed.', 'text/plain; charset=utf-8');
      } catch (_) {}
    }
  }

  Future<void> _handleFileDownload(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final id = request.uri.queryParameters['id']?.trim() ?? '';
    OutboxFile? item;
    for (final file in _files) {
      if (file.id == id) {
        item = file;
        break;
      }
    }
    if (item == null) {
      await _sendText(response, HttpStatus.notFound, 'File not found.', 'text/plain; charset=utf-8');
      return;
    }
    if (!await item.file.exists()) {
      await _sendText(response, HttpStatus.gone, 'File is no longer available.', 'text/plain; charset=utf-8');
      return;
    }

    final totalSize = await item.file.length();
    var start = 0;
    var end = totalSize;
    var isPartial = false;

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader)?.trim();
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final range = _parseRange(rangeHeader.substring(6), totalSize);
      if (range == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$totalSize');
        await response.close();
        return;
      }
      start = range.$1;
      end = range.$2;
      isPartial = true;
    }

    final length = end - start;
    response.statusCode = isPartial ? HttpStatus.partialContent : HttpStatus.ok;
    response.headers.set(HttpHeaders.contentTypeHeader, item.mimeType);
    response.headers.set(HttpHeaders.contentLengthHeader, '$length');
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.set(
      'Content-Disposition',
      _contentDisposition(item.name),
    );
    if (isPartial) {
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-${end - 1}/$totalSize',
      );
    }

    if (request.method == 'HEAD' || length == 0) {
      await response.close();
      return;
    }

    var served = 0;
    final stream = item.file.openRead(start, end);
    try {
      await for (final chunk in stream) {
        response.add(chunk);
        served += chunk.length;
        final progressed = math.min(item.sizeBytes, start + served);
        if (progressed > item.downloadedBytes) {
          item.downloadedBytes = progressed;
          _onProgress?.call(item);
        }
      }
      await response.flush();
      await response.close();
    } catch (_) {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  /// Returns inclusive [start, endExclusive) or null when the range is invalid.
  (int, int)? _parseRange(String value, int totalSize) {
    final parts = value.split('-');
    if (parts.length != 2) return null;
    final startPart = parts[0].trim();
    final endPart = parts[1].trim();

    int start;
    int end;
    if (startPart.isEmpty) {
      final suffixLength = int.tryParse(endPart);
      if (suffixLength == null || suffixLength <= 0) return null;
      start = math.max(0, totalSize - suffixLength);
      end = totalSize;
    } else {
      start = int.tryParse(startPart) ?? -1;
      if (start < 0 || start >= totalSize) return null;
      if (endPart.isEmpty) {
        end = totalSize;
      } else {
        final parsedEnd = int.tryParse(endPart);
        if (parsedEnd == null || parsedEnd < start) return null;
        end = math.min(totalSize, parsedEnd + 1);
      }
    }
    return (start, end);
  }

  String _buildPage(String token) {
    final buffer = StringBuffer();
    final summary = _files.length == 1
        ? '1 file • ${_formatBytes(_files.first.sizeBytes)}'
        : '${_files.length} files • ${_formatBytes(_files.fold<int>(0, (sum, f) => sum + f.sizeBytes))}';

    buffer.writeln('''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover">
<meta name="theme-color" content="#0A0A0F">
<title>NEXDROP — Download Files</title>
<style>
  :root { color-scheme: dark; }
  * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
  body { margin:0; font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif; background:#0A0A0F; color:#FAFAFC; min-height:100vh; padding:24px 18px 40px; }
  .wrap { max-width:460px; margin:0 auto; }
  .brand { display:flex; align-items:center; gap:12px; margin-bottom:22px; }
  .logo { width:44px; height:44px; border-radius:13px; background:linear-gradient(135deg,#5B54F1,#4338CA); display:grid; place-items:center; font-weight:800; font-size:13px; letter-spacing:1px; }
  h1 { font-size:22px; margin:0 0 4px; }
  .sub { color:#A1A1B5; font-size:13px; margin:0; }
  .card { background:#14141C; border:1px solid #272736; border-radius:20px; padding:18px; margin-top:18px; }
  .meta { display:flex; justify-content:space-between; align-items:center; margin-bottom:14px; }
  .chip { font-size:11px; font-weight:700; letter-spacing:.6px; color:#10B981; background:rgba(16,185,129,.14); padding:5px 10px; border-radius:999px; }
  .count { color:#A1A1B5; font-size:12px; }
  .file { display:flex; align-items:center; gap:12px; padding:12px; border-radius:14px; background:#1C1C28; margin-bottom:10px; }
  .file:last-child { margin-bottom:0; }
  .icon { width:40px; height:40px; border-radius:11px; background:rgba(91,84,241,.16); display:grid; place-items:center; font-size:19px; flex-shrink:0; }
  .fmeta { flex:1; min-width:0; }
  .fname { font-size:14px; font-weight:600; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
  .fsize { font-size:12px; color:#A1A1B5; margin-top:2px; }
  .dl { flex-shrink:0; background:#5B54F1; color:#fff; text-decoration:none; font-size:13px; font-weight:700; padding:10px 14px; border-radius:11px; }
  .dl:active { background:#4338CA; }
  .bulk { display:block; text-align:center; margin-top:16px; background:#10B981; color:#04231A; text-decoration:none; font-weight:800; font-size:15px; padding:15px; border-radius:14px; border:none; width:100%; font-family:inherit; }
  .bulk:active { opacity:.88; }
  .note { margin-top:16px; color:#8E8EA0; font-size:12px; line-height:1.55; }
  .note b { color:#A1A1B5; }
  .footer { margin-top:18px; text-align:center; color:#63637A; font-size:11px; }
</style>
</head>
<body>
<div class="wrap">
  <div class="brand">
    <div class="logo">ND</div>
    <div>
      <h1>NEXDROP</h1>
      <p class="sub">Sending from ${_escapeHtml(_deviceName)}</p>
    </div>
  </div>

  <div class="card">
    <div class="meta">
      <span class="chip">READY TO DOWNLOAD</span>
      <span class="count">$summary</span>
    </div>''');

    for (final file in _files) {
      final href = '/file?id=${Uri.encodeComponent(file.id)}&token=${Uri.encodeComponent(token)}';
      buffer.writeln('''
    <div class="file">
      <div class="icon">${_fileIcon(file)}</div>
      <div class="fmeta">
        <div class="fname">${_escapeHtml(file.name)}</div>
        <div class="fsize">${_formatBytes(file.sizeBytes)} • ${_escapeHtml(file.mimeType)}</div>
      </div>
      <a class="dl" href="$href" download="${_escapeHtml(file.name)}">Download</a>
    </div>''');
    }

    buffer.writeln('''
  </div>

  <button class="bulk" id="downloadAll" type="button">Download All Files</button>

  <p class="note">
    Files are saved to your iPhone's <b>Files app → Downloads</b>. Open the Files app and tap a
    photo or video, then choose <b>Save to Photos</b> if you want it in your camera roll.
    Downloads use your local Wi-Fi, so no internet data is consumed.
  </p>
  <p class="footer">Transferred directly over local Wi-Fi • by Neyro</p>
</div>

<script>
  document.getElementById('downloadAll').addEventListener('click', function () {
    var links = Array.prototype.slice.call(document.querySelectorAll('a.dl'));
    links.forEach(function (link, index) {
      setTimeout(function () {
        var a = document.createElement('a');
        a.href = link.getAttribute('href');
        a.download = link.getAttribute('download');
        document.body.appendChild(a);
        a.click();
        document.body.removeChild(a);
      }, index * 700);
    });
  });
</script>
</body>
</html>''');

    return buffer.toString();
  }

  String _fileIcon(OutboxFile file) {
    final mime = file.mimeType.toLowerCase();
    if (mime.startsWith('image/')) return '&#128248;';
    if (mime.startsWith('video/')) return '&#127916;';
    if (mime.startsWith('audio/')) return '&#127925;';
    if (mime == 'application/pdf') return '&#128213;';
    return '&#128196;';
  }

  String _contentDisposition(String name) {
    final asciiFallback = name.replaceAll(RegExp(r'[^\x20-\x7E]'), '_').replaceAll('"', "'");
    final encoded = Uri.encodeComponent(name);
    return 'attachment; filename="$asciiFallback"; filename*=UTF-8\'\'$encoded';
  }

  void _applySecurityHeaders(HttpResponse response) {
    response.headers.set('X-Content-Type-Options', 'nosniff');
    response.headers.set('X-Frame-Options', 'DENY');
    response.headers.set('Referrer-Policy', 'no-referrer');
    response.headers.set('Cache-Control', 'no-store, no-cache, must-revalidate');
  }

  Future<void> _sendHtml(HttpResponse response, int status, String html) async {
    await _sendText(response, status, html, 'text/html; charset=utf-8');
  }

  Future<void> _sendText(
    HttpResponse response,
    int status,
    String body,
    String contentType,
  ) async {
    final bytes = utf8.encode(body);
    response.statusCode = status;
    response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    response.headers.contentLength = bytes.length;
    response.add(bytes);
    await response.close();
  }

  static String _escapeHtml(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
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
}
