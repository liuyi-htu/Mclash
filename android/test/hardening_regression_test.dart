import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/config_menu_settings.dart';
import 'package:mclash/shared/pulse_dashboard.dart';
import 'package:mclash/shared/remote_icon_cache.dart';
import 'package:mclash/shared/rule_provider_management.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('RemoteIconCache', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('mclash-icon-test-');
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

    test('downloads through local proxy, deduplicates, and reuses disk cache',
        () async {
      var proxyHits = 0;
      final fakePng = Uint8List.fromList(
        const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4],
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

      const url = 'http://icons.example.invalid/logo.png';
      final results = await Future.wait([
        RemoteIconCache.instance.load(url),
        RemoteIconCache.instance.load(url),
      ]);
      expect(results[0]?.bytes, fakePng);
      expect(results[1]?.bytes, fakePng);
      expect(proxyHits, 1);

      // Clear memory cache and stop proxy: disk cache must still serve it.
      RemoteIconCache.instance.clearMemoryForTest();
      RemoteIconCache.instance.configure(
        proxyResolver: () async => null,
        cacheDirectory: tempDir,
      );
      final diskHit = await RemoteIconCache.instance.load(url);
      expect(diskHit?.bytes, fakePng);
      expect(proxyHits, 1);
    });

    test('rejects HTML responses and oversized payloads', () async {
      final proxyServer =
          await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxyServer.close(force: true));
      proxyServer.listen((req) async {
        if (req.uri.toString().contains('html')) {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.html
            ..write('<html>error</html>');
        } else {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType('image', 'png')
            ..add(Uint8List(maxRemoteIconBytes + 64));
        }
        await req.response.close();
      });

      RemoteIconCache.instance.configure(
        proxyResolver: () async => proxyServer.port,
        cacheDirectory: tempDir,
      );

      expect(
        await RemoteIconCache.instance
            .load('http://icons.example.invalid/html.png'),
        isNull,
      );
      expect(
        await RemoteIconCache.instance
            .load('http://icons.example.invalid/huge.png'),
        isNull,
      );
    });
  });

  group('Runtime provider pruning and default proxy', () {
    test('prunes unreferenced rule-providers and injects default HTTP proxy',
        () {
      final providers = <String, Object?>{
        'used-default': {
          'type': 'http',
          'behavior': 'domain',
          'format': 'mrs',
          'url': 'https://v6.gh-proxy.org/https://example.com/a.mrs',
        },
        'used-custom': {
          'type': 'http',
          'behavior': 'domain',
          'format': 'mrs',
          'url': 'https://example.com/b.mrs',
          'proxy': 'DIRECT',
        },
        'orphan': {
          'type': 'http',
          'behavior': 'domain',
          'format': 'mrs',
          'url': 'https://example.com/orphan.mrs',
        },
      };

      final runtime = runtimeConfigRuleProviders(
        providers,
        requiredNames: const {'used-default', 'used-custom'},
        pruneUnreferenced: true,
        defaultHttpProxy: defaultHttpProviderProxyGroup,
      )!;

      expect(runtime.keys, unorderedEquals(['used-default', 'used-custom']));
      expect((runtime['used-default'] as Map)['proxy'],
          defaultHttpProviderProxyGroup);
      expect((runtime['used-custom'] as Map)['proxy'], 'DIRECT');
    });

    test('injects default HTTP proxy on proxy-providers when omitted', () {
      final providers = <String, Object?>{
        'airport-a': {
          'type': 'http',
          'url': 'https://example.com/sub.yaml',
        },
        'airport-b': {
          'type': 'http',
          'url': 'https://example.com/sub2.yaml',
          'proxy': '🚀 国内',
        },
        'local-file': {
          'type': 'file',
          'path': './providers/local.yaml',
        },
      };

      final runtime = runtimeConfigProxyProviders(
        providers,
        defaultHttpProxy: defaultHttpProviderProxyGroup,
      )!;

      expect((runtime['airport-a'] as Map)['proxy'],
          defaultHttpProviderProxyGroup);
      expect((runtime['airport-b'] as Map)['proxy'], '🚀 国内');
      expect((runtime['local-file'] as Map).containsKey('proxy'), isFalse);
    });
  });

  group('Home and panel visibility preferences', () {
    test('defaults hide core resources, web dashboard, and GLOBAL group',
        () async {
      final dir = await Directory.systemTemp.createTemp('mclash-vis-test-');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final homeFile = File('${dir.path}/home-visibility.json');
      final homePrefs =
          HomeVisibilityPreferences(fileProvider: () async => homeFile);
      expect(await homePrefs.load(), {HomeHiddenItem.coreResources});

      await homePrefs.save(const {});
      final homePrefsReloaded =
          HomeVisibilityPreferences(fileProvider: () async => homeFile);
      expect(await homePrefsReloaded.load(), isEmpty);

      final panelFile = File('${dir.path}/panel-visibility.json');
      final panelPrefs =
          PanelVisibilityPreferences(fileProvider: () async => panelFile);
      expect(
        await panelPrefs.load(),
        {PanelHiddenItem.webDashboard, PanelHiddenItem.globalGroup},
      );

      await panelPrefs.save({PanelHiddenItem.globalGroup});
      final panelPrefsReloaded =
          PanelVisibilityPreferences(fileProvider: () async => panelFile);
      expect(await panelPrefsReloaded.load(), {PanelHiddenItem.globalGroup});
    });

    testWidgets(
        'PulseDashboard switches between dual speed cards and speed+resource cards',
        (tester) async {
      Widget buildDashboard({required bool showCoreResources}) => MaterialApp(
            home: Scaffold(
              body: PulseDashboard(
                running: true,
                busy: false,
                status: '运行中',
                download: '1.8 MB/s',
                downloadTotal: '428.5 MB',
                upload: '214.0 KB/s',
                uploadTotal: '64.2 MB',
                showCoreResources: showCoreResources,
                coreMemory: '26.4 MB',
                coreCpu: '1.8%',
                coreCpuPercent: 1.8,
                mode: 'rule',
                changingMode: false,
                onToggle: () {},
                onMode: (_) {},
                onRefresh: () async {},
              ),
            ),
          );

      await tester.pumpWidget(buildDashboard(showCoreResources: false));
      expect(find.text('下载速度'), findsOneWidget);
      expect(find.text('上传速度'), findsOneWidget);
      expect(find.byKey(const ValueKey('compact-speed-card')), findsNothing);
      expect(find.byKey(const ValueKey('core-resource-card')), findsNothing);

      await tester.pumpWidget(buildDashboard(showCoreResources: true));
      expect(find.text('下载速度'), findsNothing);
      expect(find.byKey(const ValueKey('compact-speed-card')), findsOneWidget);
      expect(find.byKey(const ValueKey('core-resource-card')), findsOneWidget);
      expect(find.text('网速'), findsOneWidget);
      expect(find.text('资源占用'), findsOneWidget);
      expect(find.text('26.4 MB'), findsOneWidget);
      expect(find.text('1.8%'), findsOneWidget);
    });
  });
}
