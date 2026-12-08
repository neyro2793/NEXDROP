enum HistoryStatus {
  completed,
  failed,
  declined,
  cancelled,
}

class TransferHistoryEntry {
  const TransferHistoryEntry({
    required this.id,
    required this.fileName,
    required this.sizeBytes,
    required this.mimeType,
    required this.mediaKind,
    required this.sha256,
    required this.savedUri,
    required this.displayPath,
    required this.senderLabel,
    required this.status,
    required this.timestamp,
  });

  final String id;
  final String fileName;
  final int sizeBytes;
  final String mimeType;
  final String mediaKind;
  final String sha256;
  final String savedUri;
  final String displayPath;
  final String senderLabel;
  final HistoryStatus status;
  final DateTime timestamp;

  Map<String, dynamic> toJson() => {
        'id': id,
        'fileName': fileName,
        'sizeBytes': sizeBytes,
        'mimeType': mimeType,
        'mediaKind': mediaKind,
        'sha256': sha256,
        'savedUri': savedUri,
        'displayPath': displayPath,
        'senderLabel': senderLabel,
        'status': status.name,
        'timestamp': timestamp.toIso8601String(),
      };

  factory TransferHistoryEntry.fromJson(Map<String, dynamic> json) {
    final statusStr = json['status'] as String? ?? 'completed';
    final parsedStatus = HistoryStatus.values.firstWhere(
      (s) => s.name == statusStr,
      orElse: () => HistoryStatus.completed,
    );
    return TransferHistoryEntry(
      id: json['id'] as String? ?? '',
      fileName: json['fileName'] as String? ?? 'file',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      mimeType: json['mimeType'] as String? ?? 'application/octet-stream',
      mediaKind: json['mediaKind'] as String? ?? 'document',
      sha256: json['sha256'] as String? ?? '',
      savedUri: json['savedUri'] as String? ?? '',
      displayPath: json['displayPath'] as String? ?? '',
      senderLabel: json['senderLabel'] as String? ?? 'iPhone',
      status: parsedStatus,
      timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ?? DateTime.now(),
    );
  }
}
