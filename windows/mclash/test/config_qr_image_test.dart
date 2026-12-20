import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:mclash/config_qr_scanner.dart';
import 'package:zxing2/qrcode.dart';

void main() {
  test('decodes a QR image using the clipboard and camera link format', () {
    const link = 'https://airport.example/sub?token=test';
    final matrix = Encoder.encode(link, ErrorCorrectionLevel.m).matrix!;
    const block = 8;
    final bitmap = image.Image(
        width: (matrix.width + 8) * block, height: (matrix.height + 8) * block);
    image.fill(bitmap, color: image.ColorRgb8(255, 255, 255));
    for (var y = 0; y < matrix.height; y++) {
      for (var x = 0; x < matrix.width; x++) {
        if (matrix.get(x, y) == 1) {
          image.fillRect(bitmap,
              x1: (x + 4) * block,
              y1: (y + 4) * block,
              x2: (x + 5) * block - 1,
              y2: (y + 5) * block - 1,
              color: image.ColorRgb8(0, 0, 0));
        }
      }
    }
    expect(decodeConfigQrImage(image.encodePng(bitmap)), link);
    image.fill(bitmap, color: image.ColorRgb8(255, 255, 255));
    expect(decodeConfigQrImage(image.encodePng(bitmap)), isNull);
  });
}
