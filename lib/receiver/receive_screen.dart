import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app/theme.dart';
import '../qr/qr_display_widget.dart';
import '../qr/qr_share_helper.dart';
import '../security/session_manager.dart';
import '../settings/settings_provider.dart';
import '../shared/extensions.dart';
import '../shared/platform_bridge.dart';
import '../shared/widgets/nexdrop_card.dart';
import '../upload/upload_coordinator.dart';
import 'receiver_provider.dart';
import 'widgets/active_transfer_card.dart';
import 'widgets/incoming_transfer_card.dart';

class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key});

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  final GlobalKey _qrBoundaryKey = GlobalKey();
  final GlobalKey _iphoneQrBoundaryKey = GlobalKey();
  bool _sharingQr = false;
  bool _showIphoneSteps = false;
  int _hotspotStep = 1; // 1 = Join Wi-Fi QR, 2 = Open Safari Upload QR

  /// One QR for the whole flow: upload link plus the hotspot credentials, so
  /// the NEXDROP app can scan it, join the Wi-Fi, and connect automatically.
  String _connectQrData(ReceiverSession session, DirectHotspotInfo? hotspot) {
    if (hotspot == null) return session.uploadUrl;
    final uri = Uri.parse(session.uploadUrl);
    final params = Map<String, String>.from(uri.queryParameters)
      ..['ssid'] = hotspot.ssid
      ..['pw'] = hotspot.passphrase;
    return uri.replace(queryParameters: params).toString();
  }

  Future<void> _copyText(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('$label copied to clipboard')));
  }

  Future<void> _shareQr(String url, String deviceName, GlobalKey boundaryKey) async {
    if (_sharingQr) return;
    setState(() => _sharingQr = true);
    try {
      await QrShareHelper.shareQrImage(
        boundaryKey: boundaryKey,
        uploadUrl: url,
        deviceName: deviceName,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not share QR: $e')));
      }
    } finally {
      if (mounted) setState(() => _sharingQr = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final receiver = context.watch<ReceiverProvider>();
    final coordinator = context.watch<UploadCoordinator>();
    final settings = context.watch<SettingsProvider>();
    final session = receiver.session;
    final hotspot = receiver.hotspotInfo;

    final pendingBatch = coordinator.pendingApprovalBatch;
    final activeBatch = coordinator.activeBatch;

    // Automatically switch to Step 2 QR (or transfer view) once an iPhone connects/requests
    final effectiveStep = (pendingBatch != null || activeBatch != null)
        ? 2
        : _hotspotStep;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        children: [
          Row(
            children: [
              Text(
                'Receive Files',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              if (receiver.isListening && session != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.success.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.timer_outlined,
                        size: 14,
                        color: AppTheme.success,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        session.remaining.formatCountdown(),
                        style: const TextStyle(
                          color: AppTheme.success,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),

          // Pending Incoming Transfer Approval
          if (pendingBatch != null) ...[
            IncomingTransferCard(
              batch: pendingBatch,
              onAccept: () =>
                  coordinator.approveTransfer(pendingBatch.transferId),
              onDecline: () =>
                  coordinator.declineTransfer(pendingBatch.transferId),
            ),
            const SizedBox(height: 16),
          ],

          // Active / Completed Transfer Progress
          if (activeBatch != null) ...[
            ActiveTransferCard(
              batch: activeBatch,
              speedBytesPerSec: coordinator.speedBytesPerSec,
              onCancel: () =>
                  coordinator.cancelTransfer(activeBatch.transferId),
              onDismissCompleted: coordinator.clearCompletedActiveBatch,
            ),
            const SizedBox(height: 16),
          ],

          // Error State
          if (receiver.state == ReceiverState.error &&
              receiver.errorMessage != null) ...[
            NexdropCard(
              borderColor: AppTheme.error.withValues(alpha: 0.5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.wifi_off_rounded, color: AppTheme.error),
                      const SizedBox(width: 10),
                      Text(
                        'Receiver Unavailable',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: AppTheme.error,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    receiver.errorMessage!,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      if (receiver.localNetworkDenied ||
                          receiver.hotspotPermissionDenied) ...[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: PlatformBridge.openAppSettings,
                            child: const Text('App Settings'),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ] else if (receiver.mode ==
                          ReceiveConnectionMode.directHotspot) ...[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              receiver.setMode(ReceiveConnectionMode.sameWifi);
                              receiver.startReceiving();
                            },
                            child: const Text('Use Same Wi-Fi'),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: FilledButton(
                          onPressed: receiver.startReceiving,
                          child: const Text('Retry'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Idle / Starting State
          if (!receiver.isListening)
            NexdropCard(
              padding: const EdgeInsets.all(22),
              child: Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ReceiveConnectionMode>(
                      segments: const [
                        ButtonSegment(
                          value: ReceiveConnectionMode.directHotspot,
                          icon: Icon(Icons.bolt_rounded, size: 18),
                          label: Text('Direct Hotspot'),
                        ),
                        ButtonSegment(
                          value: ReceiveConnectionMode.sameWifi,
                          icon: Icon(Icons.wifi_rounded, size: 18),
                          label: Text('Same Wi-Fi'),
                        ),
                      ],
                      selected: {receiver.mode},
                      onSelectionChanged:
                          receiver.state == ReceiverState.starting
                          ? null
                          : (sel) => receiver.setMode(sel.first),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: AppTheme.accent.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: receiver.state == ReceiverState.starting
                        ? const Padding(
                            padding: EdgeInsets.all(18),
                            child: CircularProgressIndicator(strokeWidth: 3),
                          )
                        : Icon(
                            receiver.mode == ReceiveConnectionMode.directHotspot
                                ? Icons.wifi_tethering_rounded
                                : Icons.wifi_rounded,
                            size: 34,
                            color: AppTheme.accent,
                          ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    receiver.state == ReceiverState.starting
                        ? (receiver.mode == ReceiveConnectionMode.directHotspot
                              ? 'Creating Direct Wi-Fi Hotspot…'
                              : 'Starting Local Server…')
                        : (receiver.mode == ReceiveConnectionMode.directHotspot
                              ? 'Direct Hotspot (NEXDROP Link)'
                              : 'Shared Wi-Fi / Portable Hotspot'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    receiver.mode == ReceiveConnectionMode.directHotspot
                        ? 'Creates a fast direct local Wi-Fi link between Android and iPhone — no internet, no SIM data, and no slow router hop.'
                        : 'Use this if both phones are already on the same Wi-Fi network or you turned on Android Portable Hotspot manually.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.textTheme.bodyMedium?.color?.withValues(
                        alpha: 0.72,
                      ),
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: receiver.state == ReceiverState.starting
                          ? null
                          : () {
                              setState(() => _hotspotStep = 1);
                              receiver.startReceiving();
                            },
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(
                        receiver.mode == ReceiveConnectionMode.directHotspot
                            ? 'Start Direct Hotspot'
                            : 'Start Receiving',
                      ),
                    ),
                  ),
                  if (receiver.mode == ReceiveConnectionMode.sameWifi) ...[
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: PlatformBridge.openHotspotSettings,
                      icon: const Icon(
                        Icons.settings_input_antenna_rounded,
                        size: 18,
                      ),
                      label: const Text('Open Android Hotspot Settings'),
                    ),
                  ],
                ],
              ),
            ),

          // Listening / QR State
          if (receiver.isListening && session != null) ...[
            NexdropCard(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: const BoxDecoration(
                          color: AppTheme.success,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        pendingBatch == null && activeBatch == null
                            ? (hotspot != null
                                ? '${hotspot.bandLabel} Active — No Internet Needed'
                                : 'Waiting for a device to connect…')
                            : 'Session Connected',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: AppTheme.success,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  if (hotspot != null) ...[
                    const SizedBox(height: 18),
                    QrDisplayWidget(
                      data: _connectQrData(session, hotspot),
                      boundaryKey: _qrBoundaryKey,
                      caption: 'SCAN WITH THE NEXDROP APP — CONNECTS AUTOMATICALLY',
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.phone_android_rounded,
                          size: 14,
                          color: theme.textTheme.bodySmall?.color
                              ?.withValues(alpha: 0.6),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Other Android: NEXDROP → Send → Scan QR. It joins “${hotspot.ssid}” and connects by itself.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.textTheme.bodySmall?.color
                                  ?.withValues(alpha: 0.66),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    TextButton.icon(
                      onPressed: () => setState(
                        () => _showIphoneSteps = !_showIphoneSteps,
                      ),
                      icon: Icon(
                        _showIphoneSteps
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 18,
                      ),
                      label: Text(
                        _showIphoneSteps
                            ? 'Hide iPhone / no-app steps'
                            : 'Using iPhone or no app? Show Wi-Fi QR + link',
                      ),
                    ),
                    if (_showIphoneSteps) ...[
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(
                              value: 1,
                              label: Text('1. Join Wi-Fi QR'),
                            ),
                            ButtonSegment(
                              value: 2,
                              label: Text('2. Safari Upload QR'),
                            ),
                          ],
                          selected: {effectiveStep},
                          onSelectionChanged: (sel) =>
                              setState(() => _hotspotStep = sel.first),
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (effectiveStep == 1) ...[
                        QrDisplayWidget(
                          data: hotspot.wifiQrPayload,
                          boundaryKey: _iphoneQrBoundaryKey,
                          caption:
                              'STEP 1: SCAN WITH IPHONE CAMERA TO JOIN WI-FI',
                        ),
                        const SizedBox(height: 14),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: theme.scaffoldBackgroundColor,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.wifi_tethering_rounded,
                                    size: 16,
                                    color: AppTheme.accent,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Wi-Fi: ${hotspot.ssid}',
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.copy_rounded,
                                      size: 17,
                                    ),
                                    tooltip: 'Copy Wi-Fi Name',
                                    onPressed: () => _copyText(
                                      hotspot.ssid,
                                      'Wi-Fi name',
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  const Icon(
                                    Icons.lock_outline_rounded,
                                    size: 16,
                                    color: AppTheme.accent,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Password: ${hotspot.passphrase}',
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.copy_rounded,
                                      size: 17,
                                    ),
                                    tooltip: 'Copy Password',
                                    onPressed: () => _copyText(
                                      hotspot.passphrase,
                                      'Password',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: () =>
                                setState(() => _hotspotStep = 2),
                            icon: const Icon(Icons.arrow_forward_rounded),
                            label: const Text(
                              'Device Joined Wi-Fi → Show Upload QR',
                            ),
                          ),
                        ),
                      ] else ...[
                        QrDisplayWidget(
                          data: session.uploadUrl,
                          boundaryKey: _iphoneQrBoundaryKey,
                          caption:
                              'STEP 2: SCAN WITH IPHONE CAMERA TO OPEN SAFARI',
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => _copyText(
                                  session.uploadUrl,
                                  'Local upload URL',
                                ),
                                icon: const Icon(
                                  Icons.copy_rounded,
                                  size: 18,
                                ),
                                label: const Text('Copy URL'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _sharingQr
                                    ? null
                                    : () => _shareQr(
                                        session.uploadUrl,
                                        settings.deviceName,
                                        _iphoneQrBoundaryKey,
                                      ),
                                icon: const Icon(
                                  Icons.share_rounded,
                                  size: 18,
                                ),
                                label: const Text('Share QR'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ] else ...[
                    QrDisplayWidget(
                      data: session.uploadUrl,
                      boundaryKey: _qrBoundaryKey,
                      caption: 'SCAN WITH IPHONE CAMERA',
                    ),
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: theme.scaffoldBackgroundColor,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                session.isHotspot
                                    ? Icons.wifi_tethering_rounded
                                    : Icons.wifi_rounded,
                                size: 16,
                                color: AppTheme.accent,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '${session.boundIp}:${session.port} (${session.interfaceName})',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            session.uploadUrl,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.textTheme.bodySmall?.color
                                  ?.withValues(alpha: 0.65),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _copyText(
                              session.uploadUrl,
                              'Local upload URL',
                            ),
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            label: const Text('Copy URL'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _sharingQr
                                ? null
                                : () => _shareQr(
                                    session.uploadUrl,
                                    settings.deviceName,
                                    _qrBoundaryKey,
                                  ),
                            icon: const Icon(Icons.share_rounded, size: 18),
                            label: const Text('Share QR'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.phone_android_rounded,
                          size: 14,
                          color: theme.textTheme.bodySmall?.color
                              ?.withValues(alpha: 0.6),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'On Android: NEXDROP → Send → Scan QR Code',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.textTheme.bodySmall?.color
                                  ?.withValues(alpha: 0.62),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: receiver.stopReceiving,
                      icon: const Icon(
                        Icons.stop_circle_outlined,
                        color: AppTheme.error,
                      ),
                      label: const Text(
                        'Stop Receiving',
                        style: TextStyle(
                          color: AppTheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                          color: AppTheme.error.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (receiver.notificationDenied) ...[
              const SizedBox(height: 12),
              NexdropCard(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const Icon(
                      Icons.notifications_off_outlined,
                      color: AppTheme.warning,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Notification permission is off. Background transfer status will not appear in the notification shade.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (!receiver.isIgnoringBatteryOpt) ...[
              const SizedBox(height: 12),
              NexdropCard(
                padding: const EdgeInsets.all(14),
                onTap: PlatformBridge.openBatteryOptimizationSettings,
                child: Row(
                  children: [
                    const Icon(
                      Icons.battery_saver_rounded,
                      color: AppTheme.warning,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Battery optimization is enabled. Tap to keep large video transfers uninterrupted in background.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
