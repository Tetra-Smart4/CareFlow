import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'web_qr_file_scanner.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final MobileScannerController cameraController = MobileScannerController(
    autoStart: false,
    facing: CameraFacing.back,
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _isProcessing = false;
  bool _cameraStarted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;
      try {
        await cameraController.start();
        if (mounted) setState(() => _cameraStarted = true);
      } catch (_) {}
    });
  }

  void _onDetect(BarcodeCapture capture) {
    if (_isProcessing) return;
    for (final barcode in capture.barcodes) {
      final code = barcode.rawValue?.trim();
      if (code != null && code.isNotEmpty) {
        _isProcessing = true;
        Navigator.pop(context, code);
        return;
      }
    }
  }

  Future<void> _scanWithNativeCamera() async {
    if (_isProcessing) return;
    final code = await scanQrViaNativeCameraFile();
    if (!mounted) return;
    if (code != null && code.isNotEmpty && !_isProcessing) {
      _isProcessing = true;
      Navigator.pop(context, code);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No QR code detected in photo. Try again or enter code manually.'),
        ),
      );
    }
  }

  Future<void> _showManualCodeDialog() async {
    final controller = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enter Patient QR / Token'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Paste QR code, appointment ID, or token',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (val) => Navigator.pop(ctx, val.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Check In'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted) return;
    if (entered != null && entered.isNotEmpty && !_isProcessing) {
      _isProcessing = true;
      Navigator.pop(context, entered);
    }
  }

  @override
  void dispose() {
    cameraController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Scan Patient QR'),
        actions: [
          if (_cameraStarted)
            IconButton(
              tooltip: 'Switch Camera',
              icon: const Icon(Icons.cameraswitch_rounded),
              onPressed: () => cameraController.switchCamera().catchError((_) {}),
            ),
          IconButton(
            tooltip: 'Enter Code Manually',
            icon: const Icon(Icons.keyboard_rounded),
            onPressed: _showManualCodeDialog,
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: cameraController,
            onDetect: _onDetect,
            errorBuilder: (context, error, child) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.qr_code_scanner_rounded,
                        color: Colors.white70,
                        size: 52,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Live stream blocked by browser',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Use Camera Photo Scan or enter the patient QR token below.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                      const SizedBox(height: 20),
                      if (kIsWeb) ...[
                        ElevatedButton.icon(
                          onPressed: _scanWithNativeCamera,
                          icon: const Icon(Icons.camera_alt_rounded, size: 20),
                          label: const Text('Capture QR with Camera'),
                        ),
                        const SizedBox(height: 10),
                      ],
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => cameraController.start().catchError((_) {}),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white54),
                            ),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Retry Live Stream'),
                          ),
                          ElevatedButton.icon(
                            onPressed: _showManualCodeDialog,
                            icon: const Icon(Icons.keyboard_rounded, size: 18),
                            label: const Text('Enter Code Manually'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          Positioned(
            bottom: 32,
            left: 16,
            right: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'Point camera at patient QR code',
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    if (kIsWeb)
                      ElevatedButton.icon(
                        onPressed: _scanWithNativeCamera,
                        icon: const Icon(Icons.camera_alt_rounded, size: 18),
                        label: const Text('Camera Photo Scan'),
                      ),
                    TextButton.icon(
                      onPressed: _showManualCodeDialog,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: Colors.white12,
                      ),
                      icon: const Icon(Icons.keyboard_rounded, size: 18),
                      label: const Text('Enter QR / Token Manually'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
