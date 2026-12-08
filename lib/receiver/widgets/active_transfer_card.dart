import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../shared/extensions.dart';
import '../../shared/widgets/nexdrop_card.dart';
import '../../upload/transfer_models.dart';

class ActiveTransferCard extends StatelessWidget {
  const ActiveTransferCard({
    super.key,
    required this.batch,
    required this.speedBytesPerSec,
    required this.onCancel,
    required this.onDismissCompleted,
  });

  final TransferBatch batch;
  final double speedBytesPerSec;
  final VoidCallback onCancel;
  final VoidCallback onDismissCompleted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = batch.currentFile;
    final pct = (batch.progress * 100).round().clamp(0, 100);
    final isDone = batch.isAllCompleted;
    final isCancelled =
        batch.approvalStatus == TransferApprovalStatus.cancelled;

    final title = isDone
        ? 'Transfer Complete'
        : isCancelled
        ? 'Transfer Cancelled'
        : current?.status == UploadFileStatus.verifying
        ? 'Verifying SHA-256 & Saving…'
        : 'Receiving Files…';

    return NexdropCard(
      borderColor: isDone
          ? AppTheme.success.withValues(alpha: 0.5)
          : AppTheme.accent.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isDone
                    ? Icons.check_circle_rounded
                    : isCancelled
                    ? Icons.cancel_outlined
                    : Icons.downloading_rounded,
                color: isDone
                    ? AppTheme.success
                    : isCancelled
                    ? AppTheme.error
                    : AppTheme.accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (current != null)
                      Text(
                        current.sanitizedName,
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
              Text(
                '$pct%',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: isDone ? AppTheme.success : AppTheme.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: batch.progress,
              minHeight: 10,
              backgroundColor: theme.dividerColor.withValues(alpha: 0.5),
              valueColor: AlwaysStoppedAnimation<Color>(
                isDone ? AppTheme.success : AppTheme.accent,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  label: 'Transferred',
                  value:
                      '${batch.receivedBytes.formatBytes()} / ${batch.totalBytes.formatBytes()}',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _MetricTile(
                  label: 'Speed',
                  value: isDone ? 'Completed' : speedBytesPerSec.formatSpeed(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: batch.files.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, idx) {
                final f = batch.files[idx];
                return Row(
                  children: [
                    _fileStatusIcon(f.status),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        f.sanitizedName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      f.status == UploadFileStatus.uploading
                          ? '${(f.progress * 100).round()}%'
                          : f.sizeBytes.formatBytes(),
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: theme.textTheme.bodySmall?.color?.withValues(
                          alpha: 0.72,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          if (!isDone && !isCancelled)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onCancel,
                icon: const Icon(Icons.close_rounded, color: AppTheme.error),
                label: const Text(
                  'Cancel Transfer',
                  style: TextStyle(color: AppTheme.error),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                    color: AppTheme.error.withValues(alpha: 0.45),
                  ),
                ),
              ),
            )
          else
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: onDismissCompleted,
                child: const Text('Done'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _fileStatusIcon(UploadFileStatus status) {
    return switch (status) {
      UploadFileStatus.completed => const Icon(
        Icons.check_circle_rounded,
        size: 16,
        color: AppTheme.success,
      ),
      UploadFileStatus.failed => const Icon(
        Icons.error_outline_rounded,
        size: 16,
        color: AppTheme.error,
      ),
      UploadFileStatus.cancelled => const Icon(
        Icons.cancel_outlined,
        size: 16,
        color: AppTheme.error,
      ),
      UploadFileStatus.uploading ||
      UploadFileStatus.verifying => const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      UploadFileStatus.pending => const Icon(
        Icons.schedule_rounded,
        size: 16,
        color: Colors.grey,
      ),
    };
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: theme.textTheme.labelSmall?.copyWith(
              letterSpacing: 0.6,
              color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
