import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app/theme.dart';
import '../file_storage/storage_info.dart';
import '../history/history_provider.dart';
import '../shared/constants.dart';
import '../shared/extensions.dart';
import '../shared/platform_bridge.dart';
import '../shared/widgets/nexdrop_card.dart';
import 'settings_provider.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final StorageMonitor _storageMonitor = StorageMonitor();
  StorageInfoData _storageInfo = const StorageInfoData(
    availableBytes: 0,
    totalBytes: 0,
  );

  @override
  void initState() {
    super.initState();
    _loadStorage();
  }

  Future<void> _loadStorage() async {
    final info = await _storageMonitor.getStorageInfo();
    if (mounted) setState(() => _storageInfo = info);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = context.watch<SettingsProvider>();
    final history = context.watch<HistoryProvider>();

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        children: [
          Text(
            'Settings',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),

          // Device & Appearance
          const _SectionHeader('Device & Appearance'),
          NexdropCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.smartphone_rounded),
                  title: const Text('Device Name'),
                  subtitle: Text(settings.deviceName),
                  trailing: const Icon(Icons.edit_outlined, size: 18),
                  onTap: () => _editDeviceName(context, settings),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Theme',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<ThemeMode>(
                          segments: const [
                            ButtonSegment(
                              value: ThemeMode.dark,
                              label: Text('Dark'),
                            ),
                            ButtonSegment(
                              value: ThemeMode.light,
                              label: Text('Light'),
                            ),
                            ButtonSegment(
                              value: ThemeMode.system,
                              label: Text('System'),
                            ),
                          ],
                          selected: {settings.themeMode},
                          onSelectionChanged: (sel) =>
                              settings.setThemeMode(sel.first),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Storage & Download Location
          const _SectionHeader('Storage & Download Location'),
          NexdropCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                const ListTile(
                  leading: Icon(Icons.photo_library_outlined),
                  title: Text('Photos & Videos (MediaStore)'),
                  subtitle: Text('Pictures/NEXDROP & Movies/NEXDROP'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.folder_open_outlined),
                  title: const Text('Documents Destination'),
                  subtitle: Text(
                    settings.safTreeUri != null
                        ? 'Custom SAF folder selected'
                        : 'Downloads/NEXDROP (Default)',
                  ),
                  trailing: settings.safTreeUri != null
                      ? TextButton(
                          onPressed: settings.resetDocumentsFolder,
                          child: const Text('Reset'),
                        )
                      : const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    final ok = await settings.pickCustomDocumentsFolder();
                    if (ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Custom Documents folder updated'),
                        ),
                      );
                    }
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.sd_storage_outlined),
                  title: const Text('Available Storage'),
                  subtitle: Text(
                    _storageInfo.totalBytes > 0
                        ? '${_storageInfo.availableBytes.formatBytes()} free of ${_storageInfo.totalBytes.formatBytes()}'
                        : 'Internal storage',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    onPressed: _loadStorage,
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded),
                  title: const Text('Clear Transfer History'),
                  subtitle: Text(
                    '${history.entries.length} recorded transfers',
                  ),
                  onTap: history.entries.isEmpty
                      ? null
                      : () async {
                          await history.clearAll();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Transfer history cleared'),
                              ),
                            );
                          }
                        },
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Security & Transfer Controls
          const _SectionHeader('Security & Reliability'),
          NexdropCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.light_mode_outlined),
                  title: const Text('Keep Screen Awake'),
                  subtitle: const Text(
                    'Prevent sleep while waiting or receiving',
                  ),
                  value: settings.keepScreenOn,
                  onChanged: settings.setKeepScreenOn,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.data_usage_outlined),
                  title: const Text('Max File Size'),
                  subtitle: Text(settings.maxFileSizeBytes.formatBytes()),
                  trailing: DropdownButton<int>(
                    value:
                        AppConstants.maxFileSizeOptions.contains(
                          settings.maxFileSizeBytes,
                        )
                        ? settings.maxFileSizeBytes
                        : AppConstants.defaultMaxFileSizeBytes,
                    underline: const SizedBox.shrink(),
                    items: AppConstants.maxFileSizeOptions
                        .map(
                          (bytes) => DropdownMenuItem(
                            value: bytes,
                            child: Text(bytes.formatBytes()),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) settings.setMaxFileSizeBytes(v);
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.timer_outlined),
                  title: const Text('Session Timeout'),
                  subtitle: Text('${settings.sessionMinutes} minutes'),
                  trailing: DropdownButton<int>(
                    value:
                        AppConstants.sessionTimeoutMinutesOptions.contains(
                          settings.sessionMinutes,
                        )
                        ? settings.sessionMinutes
                        : 15,
                    underline: const SizedBox.shrink(),
                    items: AppConstants.sessionTimeoutMinutesOptions
                        .map(
                          (m) =>
                              DropdownMenuItem(value: m, child: Text('$m min')),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) settings.setSessionMinutes(v);
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.battery_saver_rounded),
                  title: const Text('Battery Optimization Settings'),
                  subtitle: const Text(
                    'Allow unrestricted background transfers',
                  ),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: PlatformBridge.openBatteryOptimizationSettings,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Privacy & Security Disclosure
          const _SectionHeader('Privacy & Security Information'),
          NexdropCard(
            borderColor: AppTheme.warning.withValues(alpha: 0.4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      color: AppTheme.accent,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Local HTTP Transfer Notice',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '• Transfers happen directly between your Android and iPhone over your local Wi-Fi or hotspot. No cloud servers, accounts, or analytics are used.\n'
                  '• Every session generates a temporary 256-bit random token and requires manual approval on the receiving device before files are accepted.\n'
                  '• Important Limitation: Local HTTP transfers are NOT end-to-end encrypted in transit. Use NEXDROP only on trusted private Wi-Fi networks or your personal hotspot.',
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // About
          const _SectionHeader('About NEXDROP'),
          NexdropCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.asset(
                        'assets/images/nexdrop_logo.png',
                        width: 46,
                        height: 46,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'NEXDROP v${AppConstants.appVersion}',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Created & Engineered by Neyro',
                            style: TextStyle(
                              color: AppTheme.accent,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'Two-way Android ⇄ iPhone local Wi-Fi transfer app: receive via QR & Direct Hotspot, send app-to-app, or send to iPhone Safari with zero iOS install. Ad-free, offline-capable, SHA-256 verified.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editDeviceName(
    BuildContext context,
    SettingsProvider settings,
  ) async {
    final controller = TextEditingController(text: settings.deviceName);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Receiver Device Name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 36,
          decoration: const InputDecoration(
            hintText: 'e.g. Pixel 9 Pro',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved != null && saved.trim().isNotEmpty) {
      await settings.setDeviceName(saved);
    }
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          letterSpacing: 1.0,
          fontWeight: FontWeight.w700,
          color: Theme.of(context).textTheme.bodySmall?.color
              ?.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}
