import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app/theme.dart';
import '../qr/qr_display_widget.dart';
import '../shared/extensions.dart';
import '../shared/widgets/nexdrop_card.dart';
import 'qr_scan_screen.dart';
import 'send_models.dart';
import 'send_provider.dart';

class SendScreen extends StatefulWidget {
  const SendScreen({super.key});

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  final TextEditingController _manualUrlController = TextEditingController();
  final GlobalKey _qrBoundaryKey = GlobalKey();
  bool _showManualEntry = false;

  @override
  void dispose() {
    _manualUrlController.dispose();
    super.dispose();
  }

  Future<void> _scanQr(SendProvider send) async {
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScanScreen()),
    );
    if (raw == null || !mounted) return;
    _manualUrlController.text = raw;
    final connected = await send.connect(raw);
    if (connected && mounted && send.files.isEmpty) {
      await _addFiles(send);
    }
  }

  Future<void> _connectManual(SendProvider send) async {
    final raw = _manualUrlController.text.trim();
    if (raw.isEmpty) return;
    await send.connect(raw);
  }

  Future<void> _addFiles(SendProvider send) async {
    final added = await send.addPickedFiles();
    if (added == 0 && send.errorMessage == null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No files selected.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final send = context.watch<SendProvider>();
    final isSafariMode = send.mode == SendMode.iphoneSafari;
    final busy = send.isBusy || send.isOutboxActive;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppTheme.success, Color(0xFF0D9488)],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.success.withValues(alpha: 0.3),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(Icons.upload_rounded, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Send Files',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                    Text(
                      'Android → iPhone & Android, direct over Wi-Fi',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          SegmentedButton<SendMode>(
            segments: const [
              ButtonSegment(
                value: SendMode.app,
                icon: Icon(Icons.phone_android_rounded, size: 18),
                label: Text('NEXDROP App'),
              ),
              ButtonSegment(
                value: SendMode.iphoneSafari,
                icon: Icon(Icons.phone_iphone_rounded, size: 18),
                label: Text('iPhone Safari'),
              ),
            ],
            selected: {send.mode},
            showSelectedIcon: false,
            onSelectionChanged: busy
                ? null
                : (selection) => send.setMode(selection.first),
          ),
          const SizedBox(height: 8),
          Text(
            isSafariMode
                ? 'No app needed on iPhone — Safari downloads the files straight to the Files app.'
                : 'Send to another phone running NEXDROP (Android now, iPhone when the iOS app is built).',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.68),
              height: 1.45,
            ),
          ),
          const SizedBox(height: 18),

          _FilesCard(send: send, onAdd: () => _addFiles(send)),
          const SizedBox(height: 16),

          if (send.errorMessage != null) ...[
            _ErrorBanner(
              message: send.errorMessage!,
              onDismiss: send.clearError,
            ),
            const SizedBox(height: 16),
          ],

          if (!isSafariMode)
            _AppConnectCard(
              send: send,
              manualController: _manualUrlController,
              showManualEntry: _showManualEntry,
              onToggleManual: () => setState(() => _showManualEntry = !_showManualEntry),
              onScanQr: () => _scanQr(send),
              onConnectManual: () => _connectManual(send),
              onChooseFiles: () => _addFiles(send),
            )
          else
            _SafariOutboxCard(send: send, qrKey: _qrBoundaryKey),

          if (!isSafariMode && send.isConnected && send.files.isNotEmpty) ...[
            const SizedBox(height: 16),
            _UploadCard(send: send),
          ],
        ],
      ),
    );
  }
}

class _FilesCard extends StatelessWidget {
  const _FilesCard({required this.send, required this.onAdd});

  final SendProvider send;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locked = send.isBusy || send.isOutboxActive;

    return NexdropCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.attach_file_rounded, size: 20, color: AppTheme.success),
              const SizedBox(width: 8),
              Text(
                'Files to send',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              if (send.files.isNotEmpty)
                Text(
                  '${send.files.length} • ${send.totalBytes.formatBytes()}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppTheme.success,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (send.files.isEmpty)
            InkWell(
              onTap: locked ? null : onAdd,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 26),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: theme.dividerColor,
                    style: BorderStyle.solid,
                  ),
                  color: theme.colorScheme.surface.withValues(alpha: 0.4),
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 34,
                      color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.55),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Add photos, 4K videos, or documents',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ...send.files.map((item) => _SendFileTile(item: item, locked: locked, send: send)),
          const SizedBox(height: 12),
          Row(
            children: [
              if (send.files.isNotEmpty)
                TextButton.icon(
                  onPressed: locked ? null : send.clearFiles,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Clear'),
                ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: locked ? null : onAdd,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(send.files.isEmpty ? 'Add Files' : 'Add More'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SendFileTile extends StatelessWidget {
  const _SendFileTile({required this.item, required this.locked, required this.send});

  final SendFileItem item;
  final bool locked;
  final SendProvider send;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = switch (item.mediaKind) {
      'image' => Icons.image_outlined,
      'video' => Icons.videocam_outlined,
      _ => Icons.description_outlined,
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppTheme.success.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 20, color: AppTheme.success),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  item.status == SendFileStatus.failed
                      ? (item.errorMessage ?? 'Failed')
                      : '${item.sizeBytes.formatBytes()}${item.status == SendFileStatus.completed ? ' • Saved on receiver' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: item.status == SendFileStatus.failed
                        ? AppTheme.error
                        : theme.textTheme.bodySmall?.color?.withValues(alpha: 0.66),
                  ),
                ),
              ],
            ),
          ),
          if (item.status == SendFileStatus.uploading ||
              item.status == SendFileStatus.verifying)
            SizedBox(
              width: 46,
              child: Column(
                children: [
                  Text(
                    '${(item.progress * 100).round()}%',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppTheme.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: item.status == SendFileStatus.verifying ? null : item.progress,
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ],
              ),
            )
          else if (item.status == SendFileStatus.completed)
            const Icon(Icons.check_circle_rounded, color: AppTheme.success, size: 22)
          else
            IconButton(
              onPressed: locked ? null : () => send.removeFile(item.id),
              icon: const Icon(Icons.close_rounded, size: 18),
              visualDensity: VisualDensity.compact,
            ),
        ],
      ),
    );
  }
}

class _AppConnectCard extends StatelessWidget {
  const _AppConnectCard({
    required this.send,
    required this.manualController,
    required this.showManualEntry,
    required this.onToggleManual,
    required this.onScanQr,
    required this.onConnectManual,
    required this.onChooseFiles,
  });

  final SendProvider send;
  final TextEditingController manualController;
  final bool showManualEntry;
  final VoidCallback onToggleManual;
  final VoidCallback onScanQr;
  final VoidCallback onConnectManual;
  final VoidCallback onChooseFiles;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final target = send.target;
    final connecting = send.stage == SendStage.requesting;
    if (target != null && send.isConnected) {
      final maxSize = send.limits?.maxFileSizeBytes;
      return NexdropCard(
        borderColor: AppTheme.success.withValues(alpha: 0.45),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.4, end: 1),
                  duration: const Duration(milliseconds: 450),
                  curve: Curves.elasticOut,
                  builder: (context, value, child) =>
                      Transform.scale(scale: value, child: child),
                  child: Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: AppTheme.success.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.success.withValues(alpha: 0.3),
                          blurRadius: 18,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: const Icon(Icons.check_rounded, color: AppTheme.success, size: 26),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        send.limits?.deviceName ?? 'Connected',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Token verified • Direct Wi-Fi • ${target.addressLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppTheme.success.withValues(alpha: 0.9),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: send.isBusy ? null : send.disconnect,
                  child: const Text('Change'),
                ),
              ],
            ),
            if (maxSize != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    Icons.shield_outlined,
                    size: 14,
                    color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.6),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Local-only session • Up to ${maxSize.formatBytes()} per file',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.62),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            if (send.files.isEmpty)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: send.isBusy ? null : onChooseFiles,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Choose Files to Send'),
                ),
              )
            else
              Row(
                children: [
                  const Icon(Icons.check_circle_rounded, size: 16, color: AppTheme.success),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Ready — tap Send below to transfer.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.72),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      );
    }

    return NexdropCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sensors_rounded, size: 20, color: AppTheme.accent),
              const SizedBox(width: 8),
              Text(
                'Connect to receiver',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Ask the receiving phone to open Receive, then scan its QR code.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: connecting ? null : onScanQr,
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: Text(connecting ? 'Connecting…' : 'Scan QR Code'),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: onToggleManual,
                child: Text(showManualEntry ? 'Hide' : 'Paste Link'),
              ),
            ],
          ),
          if (send.connectPhase != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    send.connectPhase!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppTheme.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (send.hasManualJoinFallback) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: theme.colorScheme.surface.withValues(alpha: 0.55),
                border: Border.all(color: theme.dividerColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Join manually instead',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Wi-Fi: ${send.manualJoinSsid}   •   Password: ${send.manualJoinPassphrase}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.textTheme.bodySmall?.color
                          ?.withValues(alpha: 0.82),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Pick that Wi-Fi in Android settings, then come back — NEXDROP connects by itself.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.textTheme.bodySmall?.color
                          ?.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: () async {
                          final pass = send.manualJoinPassphrase;
                          if (pass == null) return;
                          await Clipboard.setData(ClipboardData(text: pass));
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Password copied.')),
                            );
                          }
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('Copy password'),
                      ),
                      TextButton.icon(
                        onPressed: connecting ? null : () => send.joinManually(),
                        icon: const Icon(Icons.wifi_rounded, size: 16),
                        label: const Text('Open Wi-Fi'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          if (showManualEntry) ...[
            const SizedBox(height: 12),
            TextField(
              controller: manualController,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                hintText: 'http://192.168.1.5:8000/upload?token=…',
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                suffixIcon: IconButton(
                  onPressed: connecting ? null : onConnectManual,
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
              ),
              onSubmitted: (_) => onConnectManual(),
            ),
          ],
        ],
      ),
    );
  }
}

class _UploadCard extends StatelessWidget {
  const _UploadCard({required this.send});

  final SendProvider send;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stage = send.stage;

    if (stage == SendStage.completed) {
      return NexdropCard(
        borderColor: AppTheme.success.withValues(alpha: 0.5),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppTheme.success.withValues(alpha: 0.18), theme.colorScheme.surface],
        ),
        child: Column(
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.3, end: 1),
              duration: const Duration(milliseconds: 650),
              curve: Curves.elasticOut,
              builder: (context, value, child) =>
                  Transform.scale(scale: value, child: child),
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTheme.success.withValues(alpha: 0.14),
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.success.withValues(alpha: 0.35),
                      blurRadius: 26,
                      spreadRadius: 4,
                    ),
                  ],
                ),
                child: const Icon(Icons.check_rounded, color: AppTheme.success, size: 38),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Transfer Complete',
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              '${send.files.length} file${send.files.length == 1 ? '' : 's'} saved on ${send.limits?.deviceName ?? 'the receiver'}.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: send.clearFiles,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Send More'),
              ),
            ),
          ],
        ),
      );
    }

    final isUploading = stage == SendStage.uploading;
    final isAwaiting = stage == SendStage.awaitingApproval;
    final isRequesting = stage == SendStage.requesting;

    return NexdropCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.send_rounded, size: 20, color: AppTheme.accent),
              const SizedBox(width: 8),
              Text(
                isAwaiting
                    ? 'Waiting for approval'
                    : isUploading
                        ? 'Sending files'
                        : 'Ready to send',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              if (isUploading)
                Text(
                  send.eta == null
                      ? send.speedBytesPerSec.formatSpeed()
                      : '${send.speedBytesPerSec.formatSpeed()} • ETA ${send.eta!.formatCountdown()}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppTheme.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (isRequesting || isAwaiting) ...[
            Text(
              isRequesting
                  ? 'Requesting a transfer session…'
                  : 'Accept the transfer on ${send.limits?.deviceName ?? 'the receiver'} to start sending.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.72),
                height: 1.45,
              ),
            ),
            const SizedBox(height: 14),
            const LinearProgressIndicator(minHeight: 6, borderRadius: BorderRadius.all(Radius.circular(999))),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: send.cancel,
                child: const Text('Cancel'),
              ),
            ),
          ] else ...[
            if (isUploading) ...[
              Row(
                children: [
                  Text(
                    '${(send.overallProgress * 100).round()}%',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: AppTheme.accent,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${send.sentBytes.formatBytes()} / ${send.totalBytes.formatBytes()}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: send.overallProgress,
                minHeight: 8,
                borderRadius: BorderRadius.circular(999),
              ),
              const SizedBox(height: 12),
            ],
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: send.isBusy ? null : send.startUpload,
                icon: Icon(
                  stage == SendStage.error ? Icons.refresh_rounded : Icons.send_rounded,
                ),
                label: Text(
                  stage == SendStage.error
                      ? 'Retry Send'
                      : 'Send ${send.files.length} File${send.files.length == 1 ? '' : 's'} (${send.totalBytes.formatBytes()})',
                ),
              ),
            ),
            if (isUploading) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: send.cancel,
                  child: const Text('Cancel Transfer'),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _SafariOutboxCard extends StatelessWidget {
  const _SafariOutboxCard({required this.send, required this.qrKey});

  final SendProvider send;
  final GlobalKey qrKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = send.outboxSession;

    if (session == null) {
      return NexdropCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.qr_code_2_rounded, size: 22, color: AppTheme.accent),
                const SizedBox(width: 8),
                Text(
                  'iPhone download page',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Start sharing, then scan the QR code with the iPhone Camera. Safari opens a download page — no iOS app needed. Files land in the iPhone Files app.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.72),
                height: 1.5,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: send.files.isEmpty ? null : send.startOutbox,
                icon: const Icon(Icons.qr_code_rounded),
                label: Text(
                  send.files.isEmpty ? 'Add files first' : 'Show QR Code for iPhone',
                ),
              ),
            ),
          ],
        ),
      );
    }

    final allDone = send.outboxAllDownloaded;
    return Column(
      children: [
        NexdropCard(
          borderColor: allDone
              ? AppTheme.success.withValues(alpha: 0.5)
              : AppTheme.accent.withValues(alpha: 0.45),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: allDone ? AppTheme.success : AppTheme.accent,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    allDone ? 'ALL FILES DOWNLOADED' : 'DOWNLOAD PAGE ACTIVE',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                      color: allDone ? AppTheme.success : AppTheme.accent,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${send.outboxDownloadedBytes.formatBytes()} / ${send.outboxTotalBytes.formatBytes()}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              QrDisplayWidget(
                data: session.downloadUrl,
                boundaryKey: qrKey,
                caption: 'SCAN WITH IPHONE CAMERA',
                size: 208,
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: theme.dividerColor),
                ),
                child: SelectableText(
                  session.downloadUrl,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.8),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: send.outboxProgress,
                minHeight: 8,
                borderRadius: BorderRadius.circular(999),
                valueColor: AlwaysStoppedAnimation<Color>(
                  allDone ? AppTheme.success : AppTheme.accent,
                ),
              ),
              const SizedBox(height: 16),
              ...send.outboxFiles.map((file) {
                final pct = file.sizeBytes > 0
                    ? (file.downloadedBytes / file.sizeBytes).clamp(0.0, 1.0)
                    : 0.0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Icon(
                        file.isComplete ? Icons.check_circle_rounded : Icons.download_rounded,
                        size: 18,
                        color: file.isComplete ? AppTheme.success : AppTheme.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        file.isComplete
                            ? 'Downloaded'
                            : '${(pct * 100).round()}%',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: file.isComplete
                              ? AppTheme.success
                              : theme.textTheme.bodySmall?.color?.withValues(alpha: 0.7),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                );
              }),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: send.stopOutbox,
                  child: const Text('Stop Sharing'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        NexdropCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.6),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Keep this screen open while the iPhone downloads. Files are saved to the iPhone Files app → Downloads; open a photo or video there and choose “Save to Photos” to add it to the camera roll.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.66),
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.error.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.error.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded, color: AppTheme.error, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.textTheme.bodySmall?.color,
                height: 1.45,
              ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, size: 16),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
