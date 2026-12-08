import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexdrop/security/file_validator.dart';
import 'package:nexdrop/security/rate_limiter.dart';
import 'package:nexdrop/security/session_manager.dart';
import 'package:nexdrop/security/token_generator.dart';
import 'package:nexdrop/shared/platform_bridge.dart';
import 'package:path/path.dart' as p;

void main() {
  group('TokenGenerator', () {
    test('generates unique 256-bit URL-safe tokens', () {
      final t1 = TokenGenerator.generateToken();
      final t2 = TokenGenerator.generateToken();
      expect(t1.length, greaterThanOrEqualTo(42));
      expect(t1, isNot(equals(t2)));
      expect(RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(t1), isTrue);
    });

    test('constantTimeEquals validates accurately', () {
      expect(TokenGenerator.constantTimeEquals('abc123', 'abc123'), isTrue);
      expect(TokenGenerator.constantTimeEquals('abc123', 'abc124'), isFalse);
      expect(TokenGenerator.constantTimeEquals('abc123', 'abc'), isFalse);
    });
  });

  group('SessionManager', () {
    test('creates dynamic URL and validates active/expired tokens', () {
      final manager = SessionManager();
      final session = manager.createSession(
        boundIp: '192.168.1.45',
        port: 49210,
        interfaceName: 'wlan0',
        isHotspot: false,
        lifetime: const Duration(minutes: 15),
      );

      expect(session.uploadUrl, 'http://192.168.1.45:49210/upload?token=${session.token}');
      expect(manager.validateToken(session.token), TokenValidationResult.valid);
      expect(manager.validateToken('wrong_token'), TokenValidationResult.invalid);
      expect(manager.validateToken(''), TokenValidationResult.missing);

      manager.createSession(
        boundIp: '192.168.1.45',
        port: 49211,
        interfaceName: 'wlan0',
        isHotspot: false,
        lifetime: const Duration(milliseconds: -10),
      );
      expect(
        manager.validateToken(manager.activeSession!.token),
        TokenValidationResult.expired,
      );
    });
  });

  group('FileValidator', () {
    test('sanitizes unsafe filenames and detects path traversal', () {
      expect(FileValidator.sanitizeFilename('../../etc/passwd'), 'passwd');
      expect(FileValidator.sanitizeFilename(r'..\..\secret\doc.pdf'), 'doc.pdf');
      expect(FileValidator.sanitizeFilename('..'), startsWith('file_'));
      expect(FileValidator.sanitizeFilename('my:photo*?.jpg'), 'my_photo__.jpg');

      final res = FileValidator.validateMetadata(
        rawName: '../evil.pdf',
        sizeBytes: 1024,
        rawMimeType: 'application/pdf',
        maxFileSizeBytes: 10 * 1024 * 1024,
      );
      expect(res.isValid, isFalse);
    });

    test('validates path containment', () {
      final base = p.join(Directory.systemTemp.path, 'nexdrop_test_base');
      expect(FileValidator.isPathWithinDirectory(base, p.join(base, 'a.part')), isTrue);
      expect(FileValidator.isPathWithinDirectory(base, p.join(base, '..', 'escape.part')), isFalse);
    });

    test('classifies images, videos, and documents correctly', () {
      expect(FileValidator.classifyMediaKind('image/heic', 'IMG_001.HEIC'), 'image');
      expect(FileValidator.classifyMediaKind('video/quicktime', 'CLIP.MOV'), 'video');
      expect(FileValidator.classifyMediaKind('application/pdf', 'report.pdf'), 'document');
    });
  });

  group('RateLimiter', () {
    test('throttles excessive requests and blocks repeated auth failures', () {
      final limiter = RateLimiter(
        maxGeneralRequestsPerWindow: 3,
        maxAuthFailuresPerWindow: 2,
      );

      expect(limiter.allowGeneralRequest('192.168.1.9'), isTrue);
      expect(limiter.allowGeneralRequest('192.168.1.9'), isTrue);
      expect(limiter.allowGeneralRequest('192.168.1.9'), isTrue);
      expect(limiter.allowGeneralRequest('192.168.1.9'), isFalse);

      limiter.recordAuthFailure('192.168.1.10');
      expect(limiter.isIpBlockedForAuthFailures('192.168.1.10'), isFalse);
      limiter.recordAuthFailure('192.168.1.10');
      expect(limiter.isIpBlockedForAuthFailures('192.168.1.10'), isTrue);
      expect(limiter.allowGeneralRequest('192.168.1.10'), isFalse);
    });
  });

  group('DirectHotspotInfo', () {
    test('formats and escapes Wi-Fi QR payload for iPhone Camera', () {
      const info = DirectHotspotInfo(
        ssid: 'NEXDROP;Test:1',
        passphrase: r'pass,word\123',
        ip: '192.168.43.1',
        interfaceName: 'ap0',
      );
      expect(
        info.wifiQrPayload,
        r'WIFI:T:WPA;S:NEXDROP\;Test\:1;P:pass\,word\\123;;',
      );
    });
  });
}
