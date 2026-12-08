import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../history/history_screen.dart';
import '../home/home_screen.dart';
import '../receiver/receive_screen.dart';
import '../receiver/receiver_provider.dart';
import '../settings/settings_provider.dart';
import '../settings/settings_screen.dart';
import 'splash_screen.dart';
import 'theme.dart';

class NexdropApp extends StatefulWidget {
  const NexdropApp({
    super.key,
    this.showSplash = true,
  });

  final bool showSplash;

  @override
  State<NexdropApp> createState() => _NexdropAppState();
}

class _NexdropAppState extends State<NexdropApp> {
  late bool _showingSplash = widget.showSplash;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    return MaterialApp(
      title: 'NEXDROP',
      debugShowCheckedModeBanner: false,
      themeMode: settings.themeMode,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        child: _showingSplash
            ? SplashScreen(
                onFinished: () {
                  if (mounted) {
                    setState(() => _showingSplash = false);
                  }
                },
              )
            : const AppShell(),
      ),
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _selectedIndex = 0;

  void _navigateToTab(int index, {bool autoStartReceive = false}) {
    setState(() => _selectedIndex = index);
    if (autoStartReceive && index == 1) {
      final receiver = context.read<ReceiverProvider>();
      if (!receiver.isListening) {
        receiver.startReceiving();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isListening = context.select<ReceiverProvider, bool>((r) => r.isListening);

    final pages = [
      HomeScreen(
        onTapReceive: () => _navigateToTab(1, autoStartReceive: true),
        onTapHistory: () => _navigateToTab(2),
        onTapSettings: () => _navigateToTab(3),
      ),
      const ReceiveScreen(),
      const HistoryScreen(),
      const SettingsScreen(),
    ];

    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: pages,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (idx) => _navigateToTab(idx),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: isListening,
              backgroundColor: AppTheme.success,
              child: const Icon(Icons.qr_code_2_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: isListening,
              backgroundColor: AppTheme.success,
              child: const Icon(Icons.qr_code_2_rounded),
            ),
            label: 'Receive',
          ),
          const NavigationDestination(
            icon: Icon(Icons.history_outlined),
            selectedIcon: Icon(Icons.history_rounded),
            label: 'History',
          ),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
