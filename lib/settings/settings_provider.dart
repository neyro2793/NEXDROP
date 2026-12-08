import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shared/constants.dart';
import '../shared/platform_bridge.dart';

class SettingsProvider extends ChangeNotifier {
  String _deviceName = 'Android Device';
  ThemeMode _themeMode = ThemeMode.dark;
  bool _keepScreenOn = true;
  int _maxFileSizeBytes = AppConstants.defaultMaxFileSizeBytes;
  int _sessionMinutes = AppConstants.defaultSessionDuration.inMinutes;
  String? _safTreeUri;
  bool _loaded = false;

  String get deviceName => _deviceName;
  ThemeMode get themeMode => _themeMode;
  bool get keepScreenOn => _keepScreenOn;
  int get maxFileSizeBytes => _maxFileSizeBytes;
  int get sessionMinutes => _sessionMinutes;
  Duration get sessionDuration => Duration(minutes: _sessionMinutes);
  String? get safTreeUri => _safTreeUri;
  bool get isLoaded => _loaded;

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final savedName = prefs.getString(AppConstants.prefDeviceName);
    if (savedName != null && savedName.trim().isNotEmpty) {
      _deviceName = savedName.trim();
    } else {
      _deviceName = await PlatformBridge.getDeviceModel();
    }

    final themeStr = prefs.getString(AppConstants.prefThemeMode) ?? 'dark';
    _themeMode = ThemeMode.values.firstWhere(
      (m) => m.name == themeStr,
      orElse: () => ThemeMode.dark,
    );

    _keepScreenOn = prefs.getBool(AppConstants.prefKeepScreenOn) ?? true;
    _maxFileSizeBytes =
        prefs.getInt(AppConstants.prefMaxFileSizeBytes) ??
        AppConstants.defaultMaxFileSizeBytes;
    _sessionMinutes =
        prefs.getInt(AppConstants.prefSessionMinutes) ??
        AppConstants.defaultSessionDuration.inMinutes;
    _safTreeUri = prefs.getString(AppConstants.prefSafTreeUri);

    _loaded = true;
    notifyListeners();
  }

  Future<void> setDeviceName(String name) async {
    final cleaned = name.trim();
    if (cleaned.isEmpty) return;
    _deviceName = cleaned;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefDeviceName, cleaned);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefThemeMode, mode.name);
  }

  Future<void> setKeepScreenOn(bool value) async {
    _keepScreenOn = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(AppConstants.prefKeepScreenOn, value);
  }

  Future<void> setMaxFileSizeBytes(int bytes) async {
    _maxFileSizeBytes = bytes;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(AppConstants.prefMaxFileSizeBytes, bytes);
  }

  Future<void> setSessionMinutes(int minutes) async {
    _sessionMinutes = minutes;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(AppConstants.prefSessionMinutes, minutes);
  }

  Future<bool> pickCustomDocumentsFolder() async {
    final uri = await PlatformBridge.pickSafFolder();
    if (uri == null || uri.isEmpty) return false;
    _safTreeUri = uri;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefSafTreeUri, uri);
    return true;
  }

  Future<void> resetDocumentsFolder() async {
    final old = _safTreeUri;
    _safTreeUri = null;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(AppConstants.prefSafTreeUri);
    if (old != null) {
      await PlatformBridge.clearSafFolder(old);
    }
  }
}
