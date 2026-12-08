class AppConstants {
  AppConstants._();

  static const String appName = 'NEXDROP';
  static const String appVersion = '1.0.0';
  static const String appTagline = 'iPhone to Android over Local Wi-Fi';

  // Server & upload defaults
  static const int chunkSizeBytes = 2 * 1024 * 1024; // 2 MB for fast, reliable iOS Safari ArrayBuffer chunks
  static const int defaultMaxFileSizeBytes = 5 * 1024 * 1024 * 1024; // 5 GB
  static const int defaultMaxFileCount = 50;
  static const Duration defaultSessionDuration = Duration(minutes: 15);
  static const Duration httpIdleTimeout = Duration(minutes: 5);
  static const int maxJsonRequestBytes = 256 * 1024; // 256 KB
  static const int maxFilenameLength = 180;
  static const int minSafetyFreeStorageBytes = 50 * 1024 * 1024; // 50 MB buffer

  // Available user-selectable max file size limits (in bytes)
  static const List<int> maxFileSizeOptions = [
    500 * 1024 * 1024, // 500 MB
    2 * 1024 * 1024 * 1024, // 2 GB
    5 * 1024 * 1024 * 1024, // 5 GB
    10 * 1024 * 1024 * 1024, // 10 GB
  ];

  // Available session timeout durations (in minutes)
  static const List<int> sessionTimeoutMinutesOptions = [5, 15, 30, 60];

  // SharedPreferences keys
  static const String prefDeviceName = 'nexdrop_device_name';
  static const String prefThemeMode = 'nexdrop_theme_mode';
  static const String prefKeepScreenOn = 'nexdrop_keep_screen_on';
  static const String prefMaxFileSizeBytes = 'nexdrop_max_file_size';
  static const String prefSessionMinutes = 'nexdrop_session_minutes';
  static const String prefSafTreeUri = 'nexdrop_saf_tree_uri';
  static const String prefHistoryJson = 'nexdrop_transfer_history_v1';
}
