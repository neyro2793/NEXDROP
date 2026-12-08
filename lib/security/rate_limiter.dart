class RateLimiter {
  RateLimiter({
    this.generalWindow = const Duration(seconds: 10),
    this.maxGeneralRequestsPerWindow = 200,
    this.authFailureWindow = const Duration(minutes: 1),
    this.maxAuthFailuresPerWindow = 20,
    this.transferRequestWindow = const Duration(minutes: 1),
    this.maxTransferRequestsPerWindow = 15,
  });

  final Duration generalWindow;
  final int maxGeneralRequestsPerWindow;
  final Duration authFailureWindow;
  final int maxAuthFailuresPerWindow;
  final Duration transferRequestWindow;
  final int maxTransferRequestsPerWindow;

  final Map<String, List<DateTime>> _generalHits = {};
  final Map<String, List<DateTime>> _authFailures = {};
  final Map<String, List<DateTime>> _transferRequests = {};

  bool allowGeneralRequest(String clientIp) {
    if (isIpBlockedForAuthFailures(clientIp)) return false;
    return _recordAndCheck(_generalHits, clientIp, generalWindow, maxGeneralRequestsPerWindow);
  }

  bool allowTransferRequest(String clientIp) {
    if (isIpBlockedForAuthFailures(clientIp)) return false;
    return _recordAndCheck(_transferRequests, clientIp, transferRequestWindow, maxTransferRequestsPerWindow);
  }

  void recordAuthFailure(String clientIp) {
    final now = DateTime.now();
    final list = _authFailures.putIfAbsent(clientIp, () => []);
    _prune(list, now, authFailureWindow);
    list.add(now);
  }

  bool isIpBlockedForAuthFailures(String clientIp) {
    final list = _authFailures[clientIp];
    if (list == null) return false;
    _prune(list, DateTime.now(), authFailureWindow);
    return list.length >= maxAuthFailuresPerWindow;
  }

  void clear() {
    _generalHits.clear();
    _authFailures.clear();
    _transferRequests.clear();
  }

  bool _recordAndCheck(
    Map<String, List<DateTime>> bucket,
    String key,
    Duration window,
    int limit,
  ) {
    final now = DateTime.now();
    final list = bucket.putIfAbsent(key, () => []);
    _prune(list, now, window);
    if (list.length >= limit) {
      return false;
    }
    list.add(now);
    return true;
  }

  void _prune(List<DateTime> list, DateTime now, Duration window) {
    final cutoff = now.subtract(window);
    list.removeWhere((t) => t.isBefore(cutoff));
  }
}
