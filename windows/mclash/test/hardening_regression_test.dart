import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/config_management_page.dart';
import 'package:mclash/core_connection_settings.dart';
import 'package:mclash/remote_icon_cache.dart';
import 'package:mclash/rule_provider_management.dart';
import 'package:mclash/windows_proxy_platform_service.dart';
import 'package:yaml/yaml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('RemoteIconCache', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('mclash-win-icon-test-');
      RemoteIconCache.instance.clearMemoryForTest();
      RemoteIconCache.instance.configure(cacheDirectory: tempDir);
    });

    tearDown(() async {
      RemoteIconCache.instance.clearMemoryForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('never falls back to direct when proxy is stopped', () async {
      var directHits = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) {
        directHits++;
        req.response
          ..statusCode = 200
          ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
          ..close();
      });

      RemoteIconCache.instance.configure(
        proxyResolver: () async => null,
        cacheDirectory: tempDir,
      );

      final result = await RemoteIconCache.instance
          .load('http://127.0.0.1:${server.port}/icon.png');
      expect(result, isNull);
      expect(directHits, 0);
    });

    test('downloads via local proxy, deduplicates, and reuses disk cache',
        () async {
      var proxyHits = 0;
      final fakePng = Uint8List.fromList(
        const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 9, 8, 7],
      );
      final proxyServer =
          await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxyServer.close(force: true));
      proxyServer.listen((req) async {
        proxyHits++;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType('image', 'png')
          ..add(fakePng);
        await req.response.close();
      });

      RemoteIconCache.instance.configure(
        proxyResolver: () async => proxyServer.port,
        cacheDirectory: tempDir,
      );

      const url = 'http://icons.example.invalid/win-logo.png';
      final results = await Future.wait([
        RemoteIconCache.instance.load(url),
        RemoteIconCache.instance.load(url),
      ]);
      expect(results[0]?.bytes, fakePng);
      expect(results[1]?.bytes, fakePng);
      expect(proxyHits, 1);

      RemoteIconCache.instance.clearMemoryForTest();
      RemoteIconCache.instance.configure(
        proxyResolver: () async => null,
        cacheDirectory: tempDir,
      );
      final diskHit = await RemoteIconCache.instance.load(url);
      expect(diskHit?.bytes, fakePng);
      expect(proxyHits, 1);
    });
  });

  group('Adaptive CORS and provider defaults', () {
    test('loopback controller restricts CORS while 0.0.0.0 opens LAN dashboard',
        () {
      const loopback = CoreConnectionSettings(controller: '127.0.0.1:9090');
      final loopbackCors = loopback.corsConfig();
      expect(loopback.isLoopbackBind, isTrue);
      expect(loopbackCors['allow-private-network'], isFalse);
      expect(loopbackCors['allow-origins'], isNot(contains('*')));
      expect(loopbackCors['allow-origins'], contains('http://127.0.0.1:9090'));

      const lan = CoreConnectionSettings(controller: '0.0.0.0:9090');
      final lanCors = lan.corsConfig();
      expect(lan.isLoopbackBind, isFalse);
      expect(lanCors['allow-private-network'], isTrue);
      expect(lanCors['allow-origins'], ['*']);
    });

    test('prunes unreferenced rule-providers and defaults HTTP proxy', () {
      final ruleProviders = runtimeConfigRuleProviders(
        <String, Object?>{
          'used': {
            'type': 'http',
            'behavior': 'domain',
            'format': 'mrs',
            'url': 'https://v6.gh-proxy.org/https://example.com/a.mrs',
          },
          'unused': {
            'type': 'http',
            'behavior': 'domain',
            'format': 'mrs',
            'url': 'https://example.com/unused.mrs',
          },
        },
        requiredNames: const {'used'},
        pruneUnreferenced: true,
        defaultHttpProxy: defaultHttpProviderProxyGroup,
      )!;
      expect(ruleProviders.keys, ['used']);
      expect((ruleProviders['used'] as Map)['proxy'],
          defaultHttpProviderProxyGroup);

      final proxyProviders = runtimeConfigProxyProviders(
        <String, Object?>{
          'sub': {'type': 'http', 'url': 'https://example.com/sub.yaml'},
        },
        defaultHttpProxy: defaultHttpProviderProxyGroup,
      )!;
      expect((proxyProviders['sub'] as Map)['proxy'],
          defaultHttpProviderProxyGroup);
    });
  });

  group('Log tail reading and sensitive redaction', () {
    test('redacts tokens, passwords, URL credentials, and Authorization', () {
      const sample = '''
Authorization: Bearer super-secret-jwt
url=https://alice:hunter2@sub.example.com/path?token=tok123&pwd=pw456
secret: my-controller-secret
password: ""
{"token":"json-tok","password":"json-pw"}
''';
      final redacted = redactSensitiveLogText(sample);
      expect(redacted, isNot(contains('super-secret-jwt')));
      expect(redacted, isNot(contains('hunter2')));
      expect(redacted, isNot(contains('tok123')));
      expect(redacted, isNot(contains('pw456')));
      expect(redacted, isNot(contains('my-controller-secret')));
      expect(redacted, isNot(contains('json-tok')));
      expect(redacted, isNot(contains('json-pw')));
      expect(redacted, contains('<redacted>'));
    });

    test('readLogTail reads only trailing bytes and lines', () async {
      final dir = await Directory.systemTemp.createTemp('mclash-log-tail-');
      addTearDown(() => dir.delete(recursive: true));
      final log = File('${dir.path}${Platform.pathSeparator}service.log');
      final lines = [for (var i = 1; i <= 1000; i++) 'line-$i payload-$i'];
      await log.writeAsString(lines.join('\n'));

      final tail = await readLogTail(log, maxBytes: 4096, maxLines: 5);
      expect(tail, contains('line-1000'));
      expect(tail, isNot(contains('line-1 ')));
      expect(tail.split('\n').length, 5);
    });

    test('getDebugLogContent returns redacted tail', () async {
      final dir = await Directory.systemTemp.createTemp('mclash-win-log-');
      addTearDown(() => dir.delete(recursive: true));
      final logsDir = Directory('${dir.path}\\logs');
      await logsDir.create(recursive: true);
      final serviceLog = File('${logsDir.path}\\service.log');
      await serviceLog.writeAsString(
        'start https://sub.example.com/?token=secret999\nsecret: ctrlpass\n',
      );

      final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, __) async =>
            ProcessResult(0, 0, '{"state":"stopped","installed":false}', ''),
      );
      final content = await service.getDebugLogContent('service.log');
      expect(content, isNot(contains('secret999')));
      expect(content, isNot(contains('ctrlpass')));
      expect(content, contains('<redacted>'));
    });

    test('runtime preview injects adaptive CORS and default provider proxy',
        () async {
      final dir = await Directory.systemTemp.createTemp('mclash-win-runtime-');
      addTearDown(() => dir.delete(recursive: true));
      final profilesDir = Directory('${dir.path}\\profiles');
      await profilesDir.create(recursive: true);
      await File('${profilesDir.path}\\test.yaml').writeAsString('''
proxy-groups:
  - {name: 🌍 国外, type: select, proxies: [DIRECT]}
rule-providers:
  used-set:
    type: http
    behavior: domain
    format: mrs
    url: https://v6.gh-proxy.org/https://example.com/a.mrs
  orphan-set:
    type: http
    behavior: domain
    format: mrs
    url: https://example.com/orphan.mrs
rules:
  - RULE-SET,used-set,🌍 国外
  - MATCH,🌍 国外
''');
      await File('${dir.path}\\settings.json').writeAsString(
        '{"activeProfile":"test.yaml","profileNames":{"test.yaml":"test"}}',
      );

      final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, __) async =>
            ProcessResult(0, 0, '{"state":"stopped","installed":false}', ''),
      );
      final preview = await service.getRuntimeConfigContent();
      final doc = loadYaml(preview) as Map;
      final ruleProviders = doc['rule-providers'] as Map;
      expect(ruleProviders.keys, ['used-set']);
      expect((ruleProviders['used-set'] as Map)['proxy'], '🌍 国外');
      expect((doc['external-controller-cors'] as Map)['allow-private-network'],
          isFalse);
    });

    test('persists coreMemoryProfile with low default and valid tiers',
        () async {
      final dir = await Directory.systemTemp.createTemp('mclash-win-mem-');
      addTearDown(() => dir.delete(recursive: true));
      final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, __) async =>
            ProcessResult(0, 0, '{"state":"stopped","installed":false}', ''),
      );
      expect(await service.getCoreMemoryProfile(), 'low');
      await service.setCoreMemoryProfile('balanced');
      expect(await service.getCoreMemoryProfile(), 'balanced');
      await service.setCoreMemoryProfile('performance');
      expect(await service.getCoreMemoryProfile(), 'performance');
      await service.setCoreMemoryProfile('invalid-tier');
      expect(await service.getCoreMemoryProfile(), 'low');
    });

    testWidgets(
        'Windows rule-provider dialog defaults to accelerated source and 🌍 国外 exit',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var saved = '''
proxy-groups:
  - {name: 🌍 国外, type: select, proxies: [DIRECT]}
  - {name: 🚀 国内, type: select, proxies: [DIRECT]}
rules:
  - MATCH,🌍 国外
''';

      await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
          content: saved,
          mode: ConfigManagementMode.rules,
          onSave: (next) async => saved = next,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('新增规则'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('DOMAIN-SUFFIX').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('RULE-SET').last);
      await tester.tap(find.text('RULE-SET').last);
      await tester.pumpAndSettle();

      expect(find.text('加速下载'), findsOneWidget);
      expect(find.text('🌍 国外'), findsWidgets);

      await tester.enterText(
          find.widgetWithText(TextField, '规则集名称'), 'win-custom');
      await tester.enterText(find.widgetWithText(TextField, '下载链接'),
          'https://v6.gh-proxy.org/https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/openai.mrs');
      await tester.pumpAndSettle();

      await tester.tap(find.text('加速下载').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('官方直源').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final doc = loadYaml(saved) as Map;
      final provider = (doc['rule-providers'] as Map)['win-custom'] as Map;
      expect(
        provider['url'],
        'https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/openai.mrs',
      );
      expect(provider['proxy'], '🌍 国外');
    });
  });
}
