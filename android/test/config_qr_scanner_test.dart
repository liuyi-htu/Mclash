import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/config_qr_scanner.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
// These platform method types are not exported by mobile_scanner.
import 'package:mobile_scanner/src/mobile_scanner_view_attributes.dart';
import 'package:mobile_scanner/src/objects/start_options.dart';

class _Camera extends MobileScannerPlatform {
  final torch = StreamController<TorchState>.broadcast();
  int photoReads = 0;

  @override
  Stream<TorchState> get torchStateStream => torch.stream;
  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async =>
      const MobileScannerViewAttributes(
        currentTorchMode: TorchState.off,
        size: Size(240, 240),
      );
  @override
  Widget buildCameraView() => const SizedBox.expand();
  @override
  Future<void> updateScanWindow(Rect? window) async {}
  @override
  Future<void> toggleTorch() async => torch.add(TorchState.on);
  @override
  Future<BarcodeCapture?> analyzeImage(String path,
      {List<BarcodeFormat> formats = const []}) async {
    expect(formats, [BarcodeFormat.qrCode]);
    expect(File(path).existsSync(), isTrue);
    if (++photoReads == 1) return null;
    return const BarcodeCapture(barcodes: [
      Barcode(rawValue: 'https://airport.example/sub'),
    ]);
  }

  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async => torch.close();
}

void main() {
  testWidgets('scanner toolbar toggles flash and returns a code from an album',
      (tester) async {
    final temporary = Directory.systemTemp.createTempSync('mclash-qr-test-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final original = MobileScannerPlatform.instance;
    final camera = _Camera();
    MobileScannerPlatform.instance = camera;
    addTearDown(() => MobileScannerPlatform.instance = original);
    const channel = MethodChannel('mclash/native');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var photoCount = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickQrImage');
      final file = File('${temporary.path}/${++photoCount}.png')
        ..writeAsStringSync('image');
      return file.path;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    String? scanned;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => scanned = await scanConfigCode(context),
            child: const Text('打开'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byTooltip('闪光灯')).dx,
        lessThan(tester.getCenter(find.byTooltip('相册')).dx));
    await tester.tap(find.byTooltip('闪光灯'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.flash_on), findsOneWidget);

    final album = find.widgetWithIcon(IconButton, Icons.photo_library_outlined);
    await tester.runAsync(() async {
      await tester.tap(album);
      final elapsed = Stopwatch()..start();
      while (elapsed.elapsed < const Duration(seconds: 5)) {
        await tester.pump();
        if (photoCount == 1 &&
            tester.widget<IconButton>(album).onPressed != null) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      fail('Album button did not become available after the first image');
    });
    await tester.pumpAndSettle();
    expect(find.text('图片中未识别到二维码'), findsOneWidget);
    expect(find.text('扫描二维码'), findsOneWidget);
    expect(scanned, isNull);
    await tester.tap(album);
    await tester.pumpAndSettle();
    expect(scanned, 'https://airport.example/sub');
  });
}
