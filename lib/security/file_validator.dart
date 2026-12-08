import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import '../shared/constants.dart';

class FileValidationResult {
  const FileValidationResult.valid({
    required this.sanitizedName,
    required this.mimeType,
    required this.mediaKind,
  })  : isValid = true,
        error = null;

  const FileValidationResult.invalid(this.error)
      : isValid = false,
        sanitizedName = '',
        mimeType = 'application/octet-stream',
        mediaKind = 'document';

  final bool isValid;
  final String sanitizedName;
  final String mimeType;
  final String mediaKind;
  final String? error;
}

class FileValidator {
  FileValidator._();

  static final RegExp _mimePattern = RegExp(
    r'^[a-zA-Z0-9][a-zA-Z0-9!#$&^_.+-]{0,63}/[a-zA-Z0-9][a-zA-Z0-9!#$&^_.+-]{0,63}$',
  );

  static String sanitizeFilename(String rawName) {
    var decoded = rawName;
    try {
      decoded = Uri.decodeComponent(rawName);
    } catch (_) {
      decoded = rawName;
    }

    // Normalize separators and extract basename to eliminate directory components
    final normalized = decoded.replaceAll('\\', '/');
    var name = p.posix.basename(normalized).trim();

    if (name.isEmpty || name == '.' || name == '..') {
      return 'file_${DateTime.now().millisecondsSinceEpoch}';
    }

    // Strip control chars, null bytes, and reserved filename characters
    name = name.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '');
    name = name.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
    name = name.replaceAll('..', '_');
    name = name.trim();

    while (name.startsWith('.')) {
      name = name.substring(1).trim();
    }

    if (name.isEmpty || RegExp(r'^[._]+$').hasMatch(name)) {
      return 'file_${DateTime.now().millisecondsSinceEpoch}';
    }

    if (name.length > AppConstants.maxFilenameLength) {
      final ext = p.extension(name);
      final base = p.basenameWithoutExtension(name);
      final maxBase = (AppConstants.maxFilenameLength - ext.length).clamp(16, AppConstants.maxFilenameLength);
      name = '${base.substring(0, base.length.clamp(0, maxBase))}$ext';
    }

    return name;
  }

  static bool isPathWithinDirectory(String baseDir, String candidatePath) {
    final canonicalBase = p.canonicalize(baseDir);
    final canonicalTarget = p.canonicalize(candidatePath);
    return p.isWithin(canonicalBase, canonicalTarget);
  }

  static FileValidationResult validateMetadata({
    required String rawName,
    required int sizeBytes,
    String? rawMimeType,
    required int maxFileSizeBytes,
  }) {
    if (rawName.trim().isEmpty) {
      return const FileValidationResult.invalid('Missing filename');
    }
    if (rawName.contains('\x00') || rawName.contains('../') || rawName.contains('..\\')) {
      return const FileValidationResult.invalid('Rejected unsafe filename');
    }
    if (sizeBytes <= 0) {
      return const FileValidationResult.invalid('Empty files are not allowed');
    }
    if (sizeBytes > maxFileSizeBytes) {
      return const FileValidationResult.invalid('File exceeds maximum allowed size');
    }

    final sanitized = sanitizeFilename(rawName);
    final cleanMime = _resolveMimeType(sanitized, rawMimeType);
    if (cleanMime == null) {
      return const FileValidationResult.invalid('Invalid MIME type');
    }

    final kind = classifyMediaKind(cleanMime, sanitized);
    return FileValidationResult.valid(
      sanitizedName: sanitized,
      mimeType: cleanMime,
      mediaKind: kind,
    );
  }

  static String? _resolveMimeType(String filename, String? rawMime) {
    if (rawMime != null && rawMime.trim().isNotEmpty) {
      final baseMime = rawMime.split(';').first.trim().toLowerCase();
      if (!_mimePattern.hasMatch(baseMime)) {
        return null;
      }
      if (baseMime != 'application/octet-stream') {
        return baseMime;
      }
    }
    return lookupMimeType(filename) ?? 'application/octet-stream';
  }

  static String classifyMediaKind(String mimeType, String filename) {
    final lowerMime = mimeType.toLowerCase();
    final ext = p.extension(filename).toLowerCase();

    if (lowerMime.startsWith('image/') ||
        const {'.jpg', '.jpeg', '.png', '.gif', '.webp', '.heic', '.heif', '.bmp', '.dng', '.raw'}.contains(ext)) {
      return 'image';
    }
    if (lowerMime.startsWith('video/') ||
        const {'.mp4', '.mov', '.m4v', '.avi', '.mkv', '.webm', '.3gp'}.contains(ext)) {
      return 'video';
    }
    return 'document';
  }
}
