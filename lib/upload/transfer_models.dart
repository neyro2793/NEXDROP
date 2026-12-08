enum TransferApprovalStatus {
  pending,
  approved,
  declined,
  cancelled,
  expired,
}

enum UploadFileStatus {
  pending,
  uploading,
  verifying,
  completed,
  failed,
  cancelled,
}

class IncomingFileItem {
  IncomingFileItem({
    required this.fileId,
    required this.originalName,
    required this.sanitizedName,
    required this.sizeBytes,
    required this.mimeType,
    required this.mediaKind,
    this.receivedBytes = 0,
    this.status = UploadFileStatus.pending,
    this.sha256,
    this.savedUri,
    this.displayPath,
    this.errorMessage,
  });

  final String fileId;
  final String originalName;
  final String sanitizedName;
  final int sizeBytes;
  final String mimeType;
  final String mediaKind;

  int receivedBytes;
  UploadFileStatus status;
  String? sha256;
  String? savedUri;
  String? savedName;
  String? displayPath;
  String? errorMessage;

  double get progress =>
      sizeBytes > 0 ? (receivedBytes / sizeBytes).clamp(0.0, 1.0) : 0.0;
}

class TransferBatch {
  TransferBatch({
    required this.transferId,
    required this.senderIp,
    required this.senderLabel,
    required this.createdAt,
    required this.files,
    this.approvalStatus = TransferApprovalStatus.pending,
  });

  final String transferId;
  final String senderIp;
  final String senderLabel;
  final DateTime createdAt;
  final List<IncomingFileItem> files;
  TransferApprovalStatus approvalStatus;

  int get totalBytes => files.fold(0, (sum, f) => sum + f.sizeBytes);

  int get receivedBytes =>
      files.fold(0, (sum, f) => sum + f.receivedBytes.clamp(0, f.sizeBytes));

  double get progress =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  int get completedCount =>
      files.where((f) => f.status == UploadFileStatus.completed).length;

  int get failedCount =>
      files.where((f) => f.status == UploadFileStatus.failed).length;

  bool get isAllCompleted =>
      files.isNotEmpty && files.every((f) => f.status == UploadFileStatus.completed);

  IncomingFileItem? get currentFile {
    for (final f in files) {
      if (f.status == UploadFileStatus.uploading || f.status == UploadFileStatus.verifying) {
        return f;
      }
    }
    return null;
  }

  IncomingFileItem? findFile(String fileId) {
    for (final f in files) {
      if (f.fileId == fileId) return f;
    }
    return null;
  }
}
