import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'app/app.dart';
import 'file_storage/file_storage_service.dart';
import 'file_storage/storage_info.dart';
import 'history/history_provider.dart';
import 'local_server/local_http_server.dart';
import 'receiver/receiver_provider.dart';
import 'security/rate_limiter.dart';
import 'security/session_manager.dart';
import 'send/send_provider.dart';
import 'settings/settings_provider.dart';
import 'upload/upload_coordinator.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final settingsProvider = SettingsProvider();
  final historyProvider = HistoryProvider();
  await Future.wait([
    settingsProvider.load(),
    historyProvider.load(),
  ]);

  final storageService = FileStorageService();
  final storageMonitor = StorageMonitor();
  final sessionManager = SessionManager();
  final rateLimiter = RateLimiter();

  final uploadCoordinator = UploadCoordinator(
    storageService: storageService,
    storageMonitor: storageMonitor,
    historyProvider: historyProvider,
    safTreeUriProvider: () => settingsProvider.safTreeUri,
  );

  final localHttpServer = LocalHttpServer(
    sessionManager: sessionManager,
    uploadCoordinator: uploadCoordinator,
    rateLimiter: rateLimiter,
  );

  final receiverProvider = ReceiverProvider(
    httpServer: localHttpServer,
    sessionManager: sessionManager,
    uploadCoordinator: uploadCoordinator,
    settingsProvider: settingsProvider,
  );

  final sendProvider = SendProvider(settingsProvider: settingsProvider);

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settingsProvider),
        ChangeNotifierProvider.value(value: historyProvider),
        ChangeNotifierProvider.value(value: uploadCoordinator),
        ChangeNotifierProvider.value(value: receiverProvider),
        ChangeNotifierProvider.value(value: sendProvider),
      ],
      child: const NexdropApp(),
    ),
  );
}
