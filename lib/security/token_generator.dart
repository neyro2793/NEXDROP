import 'dart:convert';
import 'dart:math';

class TokenGenerator {
  TokenGenerator._();

  static final Random _secureRandom = Random.secure();

  /// Generates a 256-bit cryptographically random URL-safe session token.
  static String generateToken({int byteLength = 32}) {
    final bytes = List<int>.generate(byteLength, (_) => _secureRandom.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  /// Constant-time comparison to avoid timing side-channels on token validation.
  static bool constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
