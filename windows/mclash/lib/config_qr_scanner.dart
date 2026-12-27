import 'interface_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as image;
import 'package:zxing2/qrcode.dart';
import 'package:windows_qr_scanner/windows_qr_scanner.dart';

Future<String?> scanConfigCode(BuildContext context) =>
    Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _ConfigQrScanner()),
    );

class _ConfigQrScanner extends StatefulWidget {
  const _ConfigQrScanner();

  @override
  State<_ConfigQrScanner> createState() => _ConfigQrScannerState();
}

class _ConfigQrScannerState extends State<_ConfigQrScanner> {
  final _controller = WindowsQrScannerController();
  late Future<void> _initializing;
  bool _completed = false;
  bool _ready = false;
  bool _failed = false;
  bool _picking = false;

  bool _accept(String? value) {
    final code = value?.trim();
    if (!mounted ||
        _completed ||
        code == null ||
        code.isEmpty ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    _completed = true;
    Navigator.of(context).pop(code);
    return true;
  }

  void _imageNotice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _fromAlbum() async {
    setState(() => _picking = true);
    final initialization = _initializing;
    var resume = false;
    try {
      await initialization;
      if (!mounted || _completed) return;
      if (_ready && !_failed) {
        await _controller.stopScanning();
        resume = true;
      }
      const script = r'''Add-Type -AssemblyName System.Windows.Forms
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Filter = 'Images (*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.webp;*.tif;*.tiff)|*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.webp;*.tif;*.tiff'
try {
  if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
    [Console]::Out.Write($dialog.FileName)
  }
} finally { $dialog.Dispose() }
''';
      final result = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-STA', '-Command', script],
        stdoutEncoding: utf8,
      );
      if (result.exitCode != 0) throw StateError('无法打开图片选择器');
      final path = result.stdout as String;
      if (!mounted || path.isEmpty) return;
      final file = File(path);
      if (await file.length() > 20 * 1024 * 1024) {
        _imageNotice('图片过大（最多 20 MiB）');
        return;
      }
      final code = await compute(decodeConfigQrImage, await file.readAsBytes());
      if (!_accept(code)) _imageNotice('图片中未识别到二维码');
    } catch (_) {
      _imageNotice('无法读取图片或识别二维码');
    } finally {
      if (mounted) {
        setState(() => _picking = false);
        if (resume && !_completed) {
          _initializing = _start();
          await _initializing;
        }
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _initializing = _start();
  }

  Future<void> _start() async {
    try {
      await _controller.startScanning(
        onQrDetected: (code) {
          if (!_picking) _accept(code);
        },
        onError: (_) => _cameraFailed(),
      );
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      _cameraFailed();
    }
  }

  void _cameraFailed() {
    if (mounted) setState(() => _failed = true);
  }

  @override
  void dispose() {
    unawaited(_initializing.whenComplete(_controller.dispose));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const UiText('扫描二维码'),
          actions: [
            // The Windows camera backend does not implement flash control.
            IconButton(
              tooltip: context.tr('闪光灯不可用'),
              icon: Icon(Icons.flash_off),
              onPressed: null,
            ),
            IconButton(
              tooltip: context.tr('相册'),
              icon: const Icon(Icons.photo_library_outlined),
              onPressed: _picking ? null : _fromAlbum,
            ),
          ],
        ),
        body: _failed
            ? const Center(child: UiText('无法使用摄像头，请检查连接和系统权限'))
            : _ready
                ? WindowsQrScannerView(controller: _controller)
                : const Center(child: CircularProgressIndicator()),
      );
}

String? decodeConfigQrImage(Uint8List bytes) {
  var decoded = image.decodeImage(bytes);
  if (decoded == null) return null;
  final longest =
      decoded.width > decoded.height ? decoded.width : decoded.height;
  if (longest > 1600) {
    decoded = image.copyResize(
      decoded,
      width: decoded.width > decoded.height ? 1600 : null,
      height: decoded.width > decoded.height ? null : 1600,
    );
  }
  final pixels =
      decoded.convert(numChannels: 4).getBytes(order: image.ChannelOrder.abgr);
  final source = RGBLuminanceSource(
      decoded.width, decoded.height, pixels.buffer.asInt32List());
  final reader = QRCodeReader();
  for (final luminance in [source, source.invert()]) {
    try {
      return reader.decode(BinaryBitmap(HybridBinarizer(luminance))).text;
    } catch (_) {
      // Try the opposite polarity before treating the image as not containing a QR code.
    }
  }
  return null;
}
