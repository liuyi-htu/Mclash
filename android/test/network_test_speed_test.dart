import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/pages/network_test_page.dart';

void main() {
  group('speed test transfer deadline', () {
    for (final manuallyStopped in [false, true]) {
      test(
        '${manuallyStopped ? 'stop' : 'deadline'} interrupts a stalled body',
        () async {
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final client = HttpClient()..findProxy = (_) => 'DIRECT';
          addTearDown(() async {
            client.close(force: true);
            await server.close(force: true);
          });
          server.listen((request) async {
            request.response
              ..bufferOutput = false
              ..contentLength = 100
              ..write('a');
            await request.response.flush();
          });

          final request = await client.get('127.0.0.1', server.port, '/');
          final response = await request.close();
          final firstChunk = Completer<void>();
          final streamResult = expectLater(
            response.map((chunk) {
              if (!firstChunk.isCompleted) firstChunk.complete();
              return chunk;
            }),
            emitsInOrder([
              isNotEmpty,
              emitsError(isA<HttpException>()),
              emitsDone,
            ]),
          );
          await firstChunk.future.timeout(const Duration(seconds: 2));

          var deadlineReached = false;
          final phase = SpeedTestPhase(
            client,
            const Duration(milliseconds: 100),
            () => deadlineReached = true,
          );
          addTearDown(phase.close);
          if (manuallyStopped) phase.close();
          await streamResult.timeout(const Duration(seconds: 2));
          expect(deadlineReached, !manuallyStopped);
        },
      );
    }
  });

  group('AppleSpeedConfig.parse', () {
    test('parses live Apple config schema and prefers https fields', () {
      const sample = '''
{ "version": 1,
  "test_endpoint": "krsel6-edge-fx-009.aaplimg.com",
  "urls": {
      "small_https_download_url": "https://mensura.cdn-apple.com/api/v1/gm/small",
      "large_https_download_url": "https://mensura.cdn-apple.com/api/v1/gm/large",
      "https_upload_url": "https://mensura.cdn-apple.com/api/v1/gm/slurp",
      "small_download_url": "http://legacy.example/small",
      "large_download_url": "http://legacy.example/large",
      "upload_url": "http://legacy.example/slurp"
   }
}''';
      final config = AppleSpeedConfig.parse(sample);
      expect(config.testEndpoint, 'krsel6-edge-fx-009.aaplimg.com');
      expect(
        config.downloadUrl,
        'https://mensura.cdn-apple.com/api/v1/gm/large',
      );
      expect(
        config.uploadUrl,
        'https://mensura.cdn-apple.com/api/v1/gm/slurp',
      );
    });

    test('falls back to upload_url when https_upload_url is absent', () {
      const sample = '''
{
  "test_endpoint": "edge.example",
  "urls": {
    "small_download_url": "https://edge.example/small",
    "large_download_url": "https://edge.example/large",
    "upload_url": "https://edge.example/slurp"
  }
}''';
      final config = AppleSpeedConfig.parse(sample);
      expect(config.testEndpoint, 'edge.example');
      expect(config.downloadUrl, 'https://edge.example/large');
      expect(config.uploadUrl, 'https://edge.example/slurp');
    });

    test('returns null uploadUrl when config omits upload endpoint', () {
      const sample = '{"urls": {"small_https_download_url": "https://a/b"}}';
      final config = AppleSpeedConfig.parse(sample);
      expect(config.uploadUrl, isNull);
    });

    test('rejects non-HTTPS endpoints', () {
      const sample =
          '{"urls": {"https_upload_url": "ftp://invalid/up", "upload_url": "http://invalid/up"}}';
      final config = AppleSpeedConfig.parse(sample);
      expect(config.uploadUrl, isNull);
    });

    test('throws FormatException on non-object JSON', () {
      expect(() => AppleSpeedConfig.parse('[]'), throwsFormatException);
    });
  });

  group('AdaptiveConcurrencyController', () {
    test('scales download concurrency 4..16 and stops at saturation', () {
      final controller = AdaptiveConcurrencyController(
        minConcurrency: 4,
        maxConcurrency: 16,
        initialConcurrency: 4,
        stepUp: 2,
        stepDown: 2,
      );
      expect(controller.current, 4);
      expect(controller.update(100), 6); // first probe
      expect(controller.update(140), 8); // +40% > 5%
      expect(controller.update(180), 10); // +28% > 5%
      expect(controller.update(183), 10); // +1.6% plateau -> stop scaling
      expect(controller.isSaturated, isTrue);
      expect(controller.update(140), 8); // >15% drop -> scale down
    });

    test('caps upload concurrency at 8 and floors at 4', () {
      final controller = AdaptiveConcurrencyController(
        minConcurrency: 4,
        maxConcurrency: 8,
        initialConcurrency: 4,
        stepUp: 1,
        stepDown: 1,
      );
      expect(controller.update(20), 5);
      expect(controller.update(40), 6);
      expect(controller.update(60), 7);
      expect(controller.update(80), 8);
      expect(controller.update(120), 8);
      expect(controller.isSaturated, isTrue);
    });
  });

  group('Adaptive size selectors', () {
    test('selects Cloudflare download size based on observed Mbps', () {
      expect(selectCloudflareDownloadBytes(10), 16 * 1024 * 1024);
      expect(selectCloudflareDownloadBytes(50), 32 * 1024 * 1024);
      expect(selectCloudflareDownloadBytes(150), 64 * 1024 * 1024);
      expect(selectCloudflareDownloadBytes(500), 100 * 1024 * 1024);
    });

    test('selects upload block size between 4 MiB and 8 MiB', () {
      expect(selectUploadBlockBytes(0), 4 * 1024 * 1024);
      expect(selectUploadBlockBytes(49.9), 4 * 1024 * 1024);
      expect(selectUploadBlockBytes(50), 8 * 1024 * 1024);
      expect(selectUploadBlockBytes(300), 8 * 1024 * 1024);
    });
  });

  group('parseConfirmedUploadBytes', () {
    test('prefers cf-meta-upload-bytes header', () {
      expect(
        parseConfirmedUploadBytes(
          fallbackBytes: 4096,
          cfUploadBytesHeader: '262144',
        ),
        262144,
      );
    });

    test('parses Apple slurp JSON Bytes field', () {
      expect(
        parseConfirmedUploadBytes(
          fallbackBytes: 4096,
          responseBody: '{"DurationMs":115,"Bytes":65536,"BPS":569878}',
        ),
        65536,
      );
    });

    test('falls back when no confirmed byte field is present', () {
      expect(
        parseConfirmedUploadBytes(fallbackBytes: 8192, responseBody: ''),
        8192,
      );
    });
  });

  group('generateRandomUploadBuffer', () {
    test('produces incompressible data of exact requested length', () {
      const length = 256 * 1024;
      final data = generateRandomUploadBuffer(length, seed: 12345);
      expect(data.length, length);
      final compressed = zlib.encode(data);
      expect(compressed.length, greaterThan((length * 0.98).round()));
    });
  });
}
