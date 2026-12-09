import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../app/theme.dart';
import 'sender_client.dart';

class QrScanScreen extends StatefulWidget {
  const QrScanScreen({super.key});

  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen>
    with SingleTickerProviderStateMixin {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat(reverse: true);

  bool _handled = false;
  bool _torchOn = false;
  bool _detected = false;

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null || raw.trim().isEmpty) continue;
      if (parseReceiverUrl(raw) == null) continue;
      _handled = true;
      HapticFeedback.mediumImpact();
      if (mounted) setState(() => _detected = true);
      await Future<void>.delayed(const Duration(milliseconds: 320));
      if (!mounted) return;
      Navigator.of(context).pop(raw);
      return;
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
      if (mounted) setState(() => _torchOn = !_torchOn);
    } catch (_) {}
  }

  @override
  void dispose() {
    _sweep.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Scan Receiver QR'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            onPressed: _toggleTorch,
            icon: Icon(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
            tooltip: 'Torch',
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.no_photography_outlined, size: 52, color: Colors.white70),
                      const SizedBox(height: 16),
                      Text(
                        'Camera unavailable',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Allow camera access for NEXDROP, or go back and paste the receiver link manually.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(color: Colors.white60, height: 1.5),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          IgnorePointer(
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: 250,
                height: 250,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: _detected ? AppTheme.success : AppTheme.accent,
                    width: 3,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: (_detected ? AppTheme.success : AppTheme.accent)
                          .withValues(alpha: _detected ? 0.55 : 0.35),
                      blurRadius: _detected ? 44 : 30,
                      spreadRadius: _detected ? 10 : 4,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(25),
                  child: _detected
                      ? Container(
                          color: AppTheme.success.withValues(alpha: 0.16),
                          child: const Center(
                            child: Icon(Icons.check_circle_rounded, size: 88, color: AppTheme.success),
                          ),
                        )
                      : AnimatedBuilder(
                          animation: _sweep,
                          builder: (context, _) {
                            return Stack(
                              children: [
                                Positioned(
                                  left: 14,
                                  right: 14,
                                  top: 14 + (_sweep.value * 200),
                                  child: Container(
                                    height: 2.5,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(999),
                                      gradient: LinearGradient(
                                        colors: [
                                          AppTheme.accent.withValues(alpha: 0),
                                          AppTheme.accent,
                                          AppTheme.accent.withValues(alpha: 0),
                                        ],
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppTheme.accent.withValues(alpha: 0.6),
                                          blurRadius: 12,
                                          spreadRadius: 2,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 46,
            child: Column(
              children: [
                Icon(
                  _detected ? Icons.check_circle_outline_rounded : Icons.qr_code_scanner_rounded,
                  color: _detected ? AppTheme.success : Colors.white70,
                  size: 26,
                ),
                const SizedBox(height: 10),
                Text(
                  _detected
                      ? 'QR detected — connecting…'
                      : 'Point at the QR code on the receiving device',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: _detected ? AppTheme.success : Colors.white70,
                    fontWeight: _detected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
