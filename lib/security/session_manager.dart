import 'package:uuid/uuid.dart';
import 'token_generator.dart';

class ReceiverSession {
  ReceiverSession({
    required this.sessionId,
    required this.token,
    required this.boundIp,
    required this.port,
    required this.interfaceName,
    required this.isHotspot,
    required this.createdAt,
    required this.expiresAt,
  });

  final String sessionId;
  final String token;
  final String boundIp;
  final int port;
  final String interfaceName;
  final bool isHotspot;
  final DateTime createdAt;
  final DateTime expiresAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);

  Duration get remaining {
    final diff = expiresAt.difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  Uri get uploadUri => Uri(
        scheme: 'http',
        host: boundIp,
        port: port,
        path: '/upload',
        queryParameters: {'token': token},
      );

  String get uploadUrl => uploadUri.toString();
}

class SessionManager {
  static const Uuid _uuid = Uuid();

  ReceiverSession? _activeSession;

  ReceiverSession? get activeSession => _activeSession;

  ReceiverSession createSession({
    required String boundIp,
    required int port,
    required String interfaceName,
    required bool isHotspot,
    required Duration lifetime,
  }) {
    final now = DateTime.now();
    final session = ReceiverSession(
      sessionId: _uuid.v4(),
      token: TokenGenerator.generateToken(),
      boundIp: boundIp,
      port: port,
      interfaceName: interfaceName,
      isHotspot: isHotspot,
      createdAt: now,
      expiresAt: now.add(lifetime),
    );
    _activeSession = session;
    return session;
  }

  void clearSession() {
    _activeSession = null;
  }

  TokenValidationResult validateToken(String? candidate) {
    final session = _activeSession;
    if (session == null) {
      return TokenValidationResult.noActiveSession;
    }
    if (session.isExpired) {
      return TokenValidationResult.expired;
    }
    if (candidate == null || candidate.isEmpty) {
      return TokenValidationResult.missing;
    }
    if (!TokenGenerator.constantTimeEquals(candidate, session.token)) {
      return TokenValidationResult.invalid;
    }
    return TokenValidationResult.valid;
  }
}

enum TokenValidationResult {
  valid,
  missing,
  invalid,
  expired,
  noActiveSession,
}
