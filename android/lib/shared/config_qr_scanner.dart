import 'interface_strings.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

Future<String?> scanConfigCode(BuildContext context) =>
    Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _ConfigQrScanner()),
    );

class _ConfigQrScanner extends StatefulWidget {
  const _ConfigQrScanner();

  @override
  State<_ConfigQrScanner> createState() => _ConfigQrScannerState();
}

class _ConfigQrScannerState extends State<_ConfigQrScanner>
    with WidgetsBindingObserver {
  final _controller = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool _completed = false;
  bool _picking = false;

  bool _accept(BarcodeCapture? capture) {
    if (!mounted || _completed || ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    for (final barcode in capture?.barcodes ?? const <Barcode>[]) {
      final code = barcode.rawValue?.trim();
      if (code != null && code.isNotEmpty) {
        _completed = true;
        Navigator.of(context).pop(code);
        return true;
      }
    }
    return false;
  }

  void _imageNotice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _fromAlbum() async {
    setState(() => _picking = true);
    File? image;
    try {
      const channel = MethodChannel('mclash/native');
      final path = await channel.invokeMethod<String>('pickQrImage');
      if (path == null) return;
      image = File(path);
      if (!mounted) return;
      final result =
          await _controller.analyzeImage(path, formats: [BarcodeFormat.qrCode]);
      if (!_accept(result)) _imageNotice('图片中未识别到二维码');
    } catch (_) {
      _imageNotice('无法读取图片或识别二维码');
    } finally {
      if (image != null) {
        try {
          await image.delete();
        } on FileSystemException {
          // Android may already have cleared the temporary copy.
        }
      }
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_completed || !_controller.value.hasCameraPermission) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(_controller.start());
    } else if (state == AppLifecycleState.inactive) {
      unawaited(_controller.stop());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const UiText('扫描二维码'),
          actions: [
            ValueListenableBuilder<MobileScannerState>(
              valueListenable: _controller,
              builder: (context, state, _) => IconButton(
                tooltip: context.tr('闪光灯'),
                icon: Icon(state.torchState == TorchState.on
                    ? Icons.flash_on
                    : Icons.flash_off),
                onPressed: state.isRunning &&
                        (state.torchState == TorchState.on ||
                            state.torchState == TorchState.off) &&
                        !_picking
                    ? _controller.toggleTorch
                    : null,
              ),
            ),
            IconButton(
              tooltip: context.tr('相册'),
              icon: const Icon(Icons.photo_library_outlined),
              onPressed: _picking ? null : _fromAlbum,
            ),
          ],
        ),
        body: MobileScanner(
          controller: _controller,
          onDetect: (capture) {
            if (!_picking) _accept(capture);
          },
          errorBuilder: (_, error, __) => Center(
            child: UiText(
                error.errorCode == MobileScannerErrorCode.permissionDenied
                    ? '请在系统设置中允许使用摄像头后重试'
                    : '无法打开摄像头'),
          ),
        ),
      );
}
