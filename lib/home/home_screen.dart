import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app/theme.dart';
import '../file_storage/storage_info.dart';
import '../history/history_model.dart';
import '../history/history_provider.dart';
import '../receiver/receiver_provider.dart';
import '../send/send_provider.dart';
import '../settings/settings_provider.dart';
import '../shared/extensions.dart';
import '../shared/platform_bridge.dart';
import '../shared/widgets/nexdrop_card.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.onTapReceive,
    required this.onTapSend,
    required this.onTapHistory,
    required this.onTapSettings,
  });

  final VoidCallback onTapReceive;
  final VoidCallback onTapSend;
  final VoidCallback onTapHistory;
  final VoidCallback onTapSettings;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final StorageMonitor _storageMonitor = StorageMonitor();
  StorageInfoData _storageInfo = const StorageInfoData(
    availableBytes: 0,
    totalBytes: 0,
  );

  @override
  void initState() {
    super.initState();
    _refreshStorage();
  }

  Future<void> _refreshStorage() async {
    final info = await _storageMonitor.getStorageInfo();
    if (mounted) {
      setState(() => _storageInfo = info);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = context.watch<SettingsProvider>();
    final history = context.watch<HistoryProvider>();
    final receiver = context.watch<ReceiverProvider>();
    final send = context.watch<SendProvider>();
    final recentEntries = history.entries.take(3).toList();

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _refreshStorage,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          children: [
            // Brand Header
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.accent.withValues(alpha: 0.35),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.asset(
                      'assets/images/nexdrop_logo.png',
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'NEXDROP',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                      Text(
                        '${settings.deviceName} • by Neyro',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.textTheme.bodySmall?.color?.withValues(
                            alpha: 0.72,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton.filledTonal(
                  onPressed: widget.onTapSettings,
                  icon: const Icon(Icons.tune_rounded),
                  tooltip: 'Settings',
                ),
              ],
            ),
            const SizedBox(height: 24),

            // Hero Receive Card
            NexdropCard(
              onTap: widget.onTapReceive,
              borderColor: AppTheme.accent.withValues(alpha: 0.45),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppTheme.accent.withValues(alpha: 0.22),
                  theme.colorScheme.surface,
                ],
              ),
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: receiver.isListening
                              ? AppTheme.success.withValues(alpha: 0.16)
                              : AppTheme.accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: receiver.isListening
                                    ? AppTheme.success
                                    : AppTheme.accent,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              receiver.isListening
                                  ? 'SERVER ACTIVE'
                                  : 'RECEIVE MODE',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.7,
                                color: receiver.isListening
                                    ? AppTheme.success
                                    : AppTheme.accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      const Icon(
                        Icons.qr_code_2_rounded,
                        size: 28,
                        color: AppTheme.accent,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    receiver.isListening
                        ? 'Receiving Session Active'
                        : 'Receive from any device',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    receiver.isListening
                        ? 'Tap to view QR code and manage incoming uploads.'
                        : 'Show a local Wi-Fi QR code. iPhone sends via Camera + Safari (no app), or another Android sends from the NEXDROP app.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.textTheme.bodyMedium?.color?.withValues(
                        alpha: 0.75,
                      ),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: widget.onTapReceive,
                      icon: Icon(
                        receiver.isListening
                            ? Icons.visibility_rounded
                            : Icons.qr_code_rounded,
                      ),
                      label: Text(
                        receiver.isListening
                            ? 'View QR & Transfers'
                            : 'Receive Files',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Hero Send Card
            NexdropCard(
              onTap: widget.onTapSend,
              borderColor: AppTheme.success.withValues(alpha: 0.4),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppTheme.success.withValues(alpha: 0.16),
                  theme.colorScheme.surface,
                ],
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.success.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: send.isOutboxActive || send.isBusy
                                    ? AppTheme.warning
                                    : AppTheme.success,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              send.isOutboxActive
                                  ? 'SHARING ACTIVE'
                                  : send.isBusy
                                      ? 'SENDING'
                                      : 'SEND MODE',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.7,
                                color: send.isOutboxActive || send.isBusy
                                    ? AppTheme.warning
                                    : AppTheme.success,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      const Icon(
                        Icons.upload_rounded,
                        size: 26,
                        color: AppTheme.success,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Send files anywhere',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Android → Android with NEXDROP. Android → iPhone via Safari — no iOS app needed.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.textTheme.bodyMedium?.color?.withValues(
                        alpha: 0.75,
                      ),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.success,
                        foregroundColor: const Color(0xFF04231A),
                      ),
                      onPressed: widget.onTapSend,
                      icon: const Icon(Icons.send_rounded),
                      label: const Text('Send Files'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Storage Card
            NexdropCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.sd_storage_outlined,
                        size: 20,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Device Storage',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        _storageInfo.totalBytes > 0
                            ? '${_storageInfo.availableBytes.formatBytes()} free'
                            : 'Checking…',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppTheme.success,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: _storageInfo.usedFraction,
                      minHeight: 8,
                      backgroundColor: theme.dividerColor.withValues(
                        alpha: 0.5,
                      ),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        AppTheme.accent,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _storageInfo.totalBytes > 0
                            ? '${_storageInfo.usedBytes.formatBytes()} used of ${_storageInfo.totalBytes.formatBytes()}'
                            : 'Internal Storage',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.textTheme.bodySmall?.color?.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                      Text(
                        '${history.totalReceivedBytes.formatBytes()} received',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.textTheme.bodySmall?.color?.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),

            // Recent Transfers Section
            Row(
              children: [
                Text(
                  'Recent Transfers',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (history.entries.isNotEmpty)
                  TextButton(
                    onPressed: widget.onTapHistory,
                    child: const Text('See All'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (recentEntries.isEmpty)
              NexdropCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 24,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.inbox_outlined,
                      size: 32,
                      color: theme.textTheme.bodySmall?.color?.withValues(
                        alpha: 0.45,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        'No files received yet. Tap Receive Files to start your first transfer.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.textTheme.bodyMedium?.color?.withValues(
                            alpha: 0.65,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              ...recentEntries.map(
                (entry) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _RecentEntryTile(
                    entry: entry,
                    onTap: () async {
                      final opened = await history.openEntry(entry);
                      if (!opened && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'No compatible app found to open this file.',
                            ),
                          ),
                        );
                      }
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RecentEntryTile extends StatelessWidget {
  const _RecentEntryTile({required this.entry, required this.onTap});

  final TransferHistoryEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = switch (entry.mediaKind) {
      'image' => Icons.image_outlined,
      'video' => Icons.videocam_outlined,
      _ => Icons.description_outlined,
    };

    return NexdropCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppTheme.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: AppTheme.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${entry.sizeBytes.formatBytes()} • ${entry.timestamp.formatRelativeTime()}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.textTheme.bodySmall?.color?.withValues(
                      alpha: 0.68,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Icon(Icons.open_in_new_rounded, size: 18),
        ],
      ),
    );
  }
}
