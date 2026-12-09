import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class QrShareHelper {
  QrShareHelper._();

  static Future<void> shareQrImage({
    required GlobalKey boundaryKey,
    required String uploadUrl,
    required String deviceName,
  }) async {
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) {
      await SharePlus.instance.share(
        ShareParams(
          text: 'Send files to $deviceName via NEXDROP:\n$uploadUrl',
          subject: 'NEXDROP Transfer Link',
        ),
      );
      return;
    }

    final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('Failed to encode QR image');
    }

    final bytes = byteData.buffer.asUint8List();
    final tempDir = await getTemporaryDirectory();
    final qrFile = File(p.join(tempDir.path, 'nexdrop_qr.png'));
    await qrFile.writeAsBytes(bytes, flush: true);

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(qrFile.path, mimeType: 'image/png')],
        text: 'Scan QR or open on iPhone Safari / any browser (same Wi-Fi):\n$uploadUrl',
        subject: 'NEXDROP — Send files to $deviceName',
      ),
    );
  }
}
