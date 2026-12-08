import 'package:flutter/services.dart';

class WebAssetBundle {
  WebAssetBundle({
    required this.uploadHtml,
    required this.stylesCss,
    required this.uploadJs,
  });

  final String uploadHtml;
  final String stylesCss;
  final String uploadJs;

  static Future<WebAssetBundle> loadFromFlutterAssets() async {
    final results = await Future.wait([
      rootBundle.loadString('assets/web/upload.html'),
      rootBundle.loadString('assets/web/styles.css'),
      rootBundle.loadString('assets/web/upload.js'),
    ]);
    return WebAssetBundle(
      uploadHtml: results[0],
      stylesCss: results[1],
      uploadJs: results[2],
    );
  }
}
