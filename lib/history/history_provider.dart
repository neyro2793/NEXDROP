import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shared/constants.dart';
import '../shared/platform_bridge.dart';
import 'history_model.dart';

class HistoryProvider extends ChangeNotifier {
  final List<TransferHistoryEntry> _entries = [];
  bool _loaded = false;

  List<TransferHistoryEntry> get entries => List.unmodifiable(_entries);
  bool get isLoaded => _loaded;

  int get totalReceivedBytes => _entries
      .where((e) => e.status == HistoryStatus.completed)
      .fold(0, (sum, e) => sum + e.sizeBytes);

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(AppConstants.prefHistoryJson);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as List<dynamic>;
        _entries
          ..clear()
          ..addAll(
            decoded.whereType<Map<String, dynamic>>().map(TransferHistoryEntry.fromJson),
          );
      } catch (_) {}
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> addEntry(TransferHistoryEntry entry) async {
    _entries.insert(0, entry);
    if (_entries.length > 500) {
      _entries.removeRange(500, _entries.length);
    }
    notifyListeners();
    await _persist();
  }

  Future<void> deleteEntry(String id) async {
    _entries.removeWhere((e) => e.id == id);
    notifyListeners();
    await _persist();
  }

  Future<void> clearAll() async {
    _entries.clear();
    notifyListeners();
    await _persist();
  }

  Future<bool> openEntry(TransferHistoryEntry entry) {
    if (entry.savedUri.isEmpty) return Future.value(false);
    final isContent = entry.savedUri.startsWith('content://');
    return PlatformBridge.openContentUri(
      uri: isContent ? entry.savedUri : null,
      filePath: isContent ? null : entry.savedUri,
      mimeType: entry.mimeType,
    );
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_entries.map((e) => e.toJson()).toList());
      await prefs.setString(AppConstants.prefHistoryJson, encoded);
    } catch (_) {}
  }
}
