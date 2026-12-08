import 'dart:math' as math;

extension ByteFormatExtension on num {
  String formatBytes() {
    final value = toDouble();
    if (value <= 0 || !value.isFinite) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    final index = math.min(
      (math.log(value) / math.log(1024)).floor(),
      units.length - 1,
    );
    final scaled = value / math.pow(1024, index);
    final formatted = (scaled >= 10 || index == 0)
        ? scaled.toStringAsFixed(0)
        : scaled.toStringAsFixed(1);
    return '$formatted ${units[index]}';
  }

  String formatSpeed() {
    if (this <= 0 || !isFinite) return '—';
    return '${formatBytes()}/s';
  }
}

extension DateTimeFormatExtension on DateTime {
  String formatTimestamp() {
    final l = toLocal();
    final y = l.year.toString().padLeft(4, '0');
    final m = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    final hh = l.hour.toString().padLeft(2, '0');
    final mm = l.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  String formatRelativeTime() {
    final now = DateTime.now();
    final diff = now.difference(this);
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays == 1) return 'Yesterday';
    return formatTimestamp();
  }
}

extension DurationFormatExtension on Duration {
  String formatCountdown() {
    if (isNegative) return '00:00';
    final minutes = inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = inSeconds.remainder(60).toString().padLeft(2, '0');
    if (inHours > 0) {
      return '${inHours.toString().padLeft(2, '0')}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }
}
