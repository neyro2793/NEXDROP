import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexdrop/app/app.dart';
import 'package:nexdrop/file_storage/file_storage_service.dart';
import 'package:nexdrop/file_storage/storage_info.dart';
import 'package:nexdrop/history/history_provider.dart';
import 'package:nexdrop/local_server/local_http_server.dart';
import 'package:nexdrop/receiver/receiver_provider.dart';
import 'package:nexdrop/security/rate_limiter.dart';
import 'package:nexdrop/security/session_manager.dart';
import 'package:nexdrop/send/send_provider.dart';
import 'package:nexdrop/settings/settings_provider.dart';
import 'package:nexdrop/upload/upload_coordinator.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('NEXDROP renders splash with Neyro credit, navigation tabs, and Home screen', (tester) async {
    SharedPreferences.setMockInitialValues({'nexdrop_device_name': 'Pixel 9 Test'});

    final settings = SettingsProvider();
    final history = HistoryProvider();
    await settings.load();
    await history.load();

    final sessionManager = SessionManager();
    final coordinator = UploadCoordinator(
      storageService: FileStorageService(),
      storageMonitor: StorageMonitor(),
      historyProvider: history,
    );
    final server = LocalHttpServer(
      sessionManager: sessionManager,
      uploadCoordinator: coordinator,
      rateLimiter: RateLimiter(),
    );
    final receiver = ReceiverProvider(
      httpServer: server,
      sessionManager: sessionManager,
      uploadCoordinator: coordinator,
      settingsProvider: settings,
    );
    final send = SendProvider(settingsProvider: settings);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: history),
          ChangeNotifierProvider.value(value: coordinator),
          ChangeNotifierProvider.value(value: receiver),
          ChangeNotifierProvider.value(value: send),
        ],
        child: const NexdropApp(),
      ),
    );
    await tester.pump();

    expect(find.text('NEXDROP'), findsOneWidget);
    expect(find.text('Created by Neyro'), findsOneWidget);

    // Advance past splash timer and animation
    await tester.pump(const Duration(milliseconds: 1700));
    await tester.pumpAndSettle();

    expect(find.text('Receive Files'), findsOneWidget);
    expect(find.text('Pixel 9 Test • by Neyro'), findsOneWidget);

    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(find.text('Send Files'), findsWidgets);
    expect(find.text('NEXDROP App'), findsOneWidget);
    expect(find.text('iPhone Safari'), findsOneWidget);

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Transfer History'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('DEVICE & APPEARANCE'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Local HTTP Transfer Notice'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Local HTTP Transfer Notice'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Created & Engineered by Neyro'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Created & Engineered by Neyro'), findsOneWidget);

    await tester.tap(find.text('Receive'));
    await tester.pumpAndSettle();
    expect(find.text('Start Direct Hotspot'), findsOneWidget);
    expect(find.text('Direct Hotspot'), findsOneWidget);
    expect(find.text('Same Wi-Fi'), findsOneWidget);
  });
}
