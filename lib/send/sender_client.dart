import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'send_models.dart';

class SenderException implements Exception {
  SenderException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

class ReceiverTarget {
  const ReceiverTarget({
    required this.baseUri,
    required this.token,
    required this.scannedUrl,
    this.wifiSsid,
    this.wifiPassphrase,
  });

  final Uri baseUri;
  final String token;
  final String scannedUrl;

  /// Wi-Fi credentials embedded in the receiver QR for auto-join.
  final String? wifiSsid;
  final String? wifiPassphrase;

  bool get hasWifiCredentials =>
      wifiSsid != null &&
      wifiSsid!.isNotEmpty &&
      wifiPassphrase != null &&
      wifiPassphrase!.isNotEmpty;

  String get addressLabel => '${baseUri.host}:${baseUri.port}';
}

/// Parses a receiver QR link such as `http://192.168.1.5:54321/upload?token=...`.
/// Only private/link-local networks are accepted so a scanned link can never
/// point the sender at a public internet host.
ReceiverTarget? parseReceiverUrl(String raw) {
  var input = raw.trim();
  if (input.isEmpty) return null;

  if (!input.toLowerCase().startsWith('http://') &&
      !input.toLowerCase().startsWith('https://')) {
    input = 'http://$input';
  }

  final uri = Uri.tryParse(input);
  if (uri == null) return null;
  if (uri.scheme != 'http') return null;
  if (uri.host.isEmpty) return null;

  final token = uri.queryParameters['token']?.trim() ?? '';
  if (token.isEmpty) return null;

  if (!_isLocalHost(uri.host)) return null;

  final port = uri.hasPort ? uri.port : 80;
  final wifiSsid = uri.queryParameters['ssid']?.trim();
  final wifiPass = uri.queryParameters['pw']?.trim();
  return ReceiverTarget(
    baseUri: Uri(scheme: 'http', host: uri.host, port: port),
    token: token,
    scannedUrl: input,
    wifiSsid: (wifiSsid != null && wifiSsid.isNotEmpty) ? wifiSsid : null,
    wifiPassphrase: (wifiPass != null && wifiPass.isNotEmpty) ? wifiPass : null,
  );
}

bool _isLocalHost(String host) {
  if (host == 'localhost') return true;
  final parts = host.split('.');
  if (parts.length != 4) return false;
  final octets = <int>[];
  for (final part in parts) {
    final value = int.tryParse(part);
    if (value == null || value < 0 || value > 255) return false;
    octets.add(value);
  }
  final a = octets[0];
  final b = octets[1];
  if (a == 127) return true;
  if (a == 10) return true;
  if (a == 172 && b >= 16 && b <= 31) return true;
  if (a == 192 && b == 168) return true;
  if (a == 169 && b == 254) return true;
  return false;
}

class SenderClient {
  SenderClient({required this.target, HttpClient? httpClient})
      : _client = httpClient ?? (HttpClient()..connectionTimeout = const Duration(seconds: 8));

  final ReceiverTarget target;
  final HttpClient _client;

  static const Duration _requestTimeout = Duration(seconds: 45);

  Uri _apiUri(String path, [Map<String, String>? query]) {
    return Uri(
      scheme: 'http',
      host: target.baseUri.host,
      port: target.baseUri.port,
      path: path,
      queryParameters: query,
    );
  }

  Future<ReceiverLimits> fetchStatus() async {
    final json = await _sendJson('GET', _apiUri('/api/status'));
    return ReceiverLimits.fromJson(json);
  }

  Future<String> requestTransfer({
    required String senderName,
    required List<SendFileItem> files,
  }) async {
    final json = await _sendJson('POST', _apiUri('/api/transfer/request'), body: {
      'senderName': senderName,
      'files': files
          .map((f) => {
                'fileId': f.id,
                'name': f.name,
                'size': f.sizeBytes,
                'mimeType': f.mimeType,
              })
          .toList(growable: false),
    });

    final transferId = (json['transferId'] as String?)?.trim() ?? '';
    if (transferId.isEmpty) {
      throw SenderException(500, 'Receiver did not return a transfer ID.');
    }
    return transferId;
  }

  Future<String> checkTransferStatus(String transferId) async {
    final json = await _sendJson(
      'GET',
      _apiUri('/api/transfer/${Uri.encodeComponent(transferId)}/status'),
    );
    return (json['status'] as String?) ?? 'unknown';
  }

  Future<Map<String, dynamic>> getFileStatus({
    required String transferId,
    required String fileId,
  }) {
    return _sendJson('GET', _apiUri('/api/upload/status', {
      'transferId': transferId,
      'fileId': fileId,
    }));
  }

  Future<void> cancelTransfer(String transferId) async {
    await _sendJson(
      'POST',
      _apiUri('/api/transfer/${Uri.encodeComponent(transferId)}/cancel'),
    );
  }

  Future<Map<String, dynamic>> uploadChunk({
    required String transferId,
    required SendFileItem item,
    required Uint8List bytes,
    required int chunkIndex,
    required int totalChunks,
    required int offset,
  }) async {
    final request = await _client
        .postUrl(_apiUri('/api/upload/chunk'))
        .timeout(_requestTimeout);
    _applyAuth(request);
    request.headers.contentType = ContentType.binary;
    request.headers.set('X-Transfer-Id', transferId);
    request.headers.set('X-File-Id', item.id);
    request.headers.set('X-Chunk-Index', '$chunkIndex');
    request.headers.set('X-Total-Chunks', '$totalChunks');
    request.headers.set('X-Offset', '$offset');
    request.headers.set('X-Total-Size', '${item.sizeBytes}');
    request.headers.contentLength = bytes.length;
    request.add(bytes);

    final response = await request.close().timeout(_requestTimeout);
    final body = await utf8.decoder.bind(response).join().timeout(_requestTimeout);
    _throwIfError(response.statusCode, body);
    return _decodeJson(body);
  }

  Future<Map<String, dynamic>> _sendJson(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
  }) async {
    try {
      final request = method == 'GET'
          ? await _client.getUrl(uri).timeout(_requestTimeout)
          : await _client.postUrl(uri).timeout(_requestTimeout);
      _applyAuth(request);

      if (body != null) {
        final payload = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.headers.contentLength = payload.length;
        request.add(payload);
      } else if (method != 'GET') {
        request.headers.contentLength = 0;
      }

      final response = await request.close().timeout(_requestTimeout);
      final text = await utf8.decoder.bind(response).join().timeout(_requestTimeout);
      _throwIfError(response.statusCode, text);
      return _decodeJson(text);
    } on SenderException {
      rethrow;
    } on TimeoutException {
      throw SenderException(0, 'Receiver did not respond. Stay close to the Wi-Fi and try again.');
    } on SocketException {
      throw SenderException(0, 'Cannot reach the receiver. Make sure both devices are on the same Wi-Fi or hotspot.');
    }
  }

  Map<String, dynamic> _decodeJson(String text) {
    if (text.trim().isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(text);
    if (decoded is Map<String, dynamic>) return decoded;
    throw SenderException(500, 'Unexpected receiver response.');
  }

  void _throwIfError(int statusCode, String body) {
    if (statusCode >= 200 && statusCode < 300) return;

    if (statusCode == 401 || statusCode == 403) {
      throw SenderException(statusCode, 'Session expired or invalid. Scan the receiver QR code again.');
    }
    if (statusCode == 413) {
      throw SenderException(statusCode, 'File exceeds the receiver size limit.');
    }
    if (statusCode == 507) {
      throw SenderException(statusCode, 'Receiver storage is full.');
    }

    String message = 'Transfer failed (HTTP $statusCode).';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is String) {
        message = decoded['error'] as String;
      }
    } catch (_) {}
    throw SenderException(statusCode, message);
  }

  void _applyAuth(HttpClientRequest request) {
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${target.token}');
    request.headers.set('X-Nexdrop-Token', target.token);
  }

  void close() {
    _client.close(force: true);
  }
}
