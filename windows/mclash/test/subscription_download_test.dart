import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/windows_proxy_platform_service.dart';
import 'package:mclash/subscription_filter.dart';
import 'package:mclash/subscription_host.dart';
import 'package:mclash/proxy_chain.dart';
import 'package:yaml/yaml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('first scanned node and airport are saved to the same configuration',
      () async {
    final dir = await Directory.systemTemp.createTemp('scan-airport-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.write(
          'proxies: [{name: Remote, type: http, server: remote.example, port: 80}]');
      await request.response.close();
    });
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, __) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
    const local = '''
proxies: [{name: Local, type: http, server: local.example, port: 80}]
proxy-groups: [{name: Choose, type: select, proxies: [Local]}]
rules: ['MATCH,Choose']
''';
    try {
      final settings = File('${dir.path}\\settings.json');
      await service.createConfigContent(local);
      final initial = jsonDecode(await settings.readAsString()) as Map;
      final id = initial['activeProfile'] as String;
      expect(initial['profileTypes'], {id: 'local'});
      final url = 'http://127.0.0.1:${server.port}/sub';
      await service.editSubscriptionAirport(id, name: '扫码机场', url: url);
      final updated = jsonDecode(await settings.readAsString()) as Map;
      expect(updated['activeProfile'], id);
      expect(updated['profileTypes'], {id: 'subscription'});
      expect(updated['profileUrls'], {id: url});
      expect(updated['profileSubscriptionNames'][id], {url: '扫码机场'});
      final pending = loadYaml(await service.getConfigContent(id)) as YamlMap;
      expect(
          (pending['proxies'] as List).map((node) => node['name']), ['Local']);
      await service.refreshSubscription(id, url: url);
      final content = loadYaml(await service.getConfigContent(id)) as YamlMap;
      expect((content['proxies'] as List).map((node) => node['name']),
          ['Local', 'Remote']);
      expect(content['rules'], ['MATCH,Choose']);
    } finally {
      await server.close(force: true);
      for (final entry in dir.parent.listSync()) {
        if (entry.path.startsWith('${dir.path}\\')) {
          await entry.delete(recursive: true);
        }
      }
      await dir.delete(recursive: true);
    }
  });

  test(
      'one airport config rejects duplicates and allows re-adding after deletion',
      () async {
    final dir = await Directory.systemTemp.createTemp('single-subscription-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    var failDownload = true;
    Completer<void>? requestStarted;
    Completer<void>? releaseResponse;
    server.listen((request) async {
      requests++;
      if (requestStarted case final started? when !started.isCompleted) {
        started.complete();
        await releaseResponse!.future;
      }
      if (failDownload) {
        request.response.statusCode = 503;
      } else {
        request.response.write(
            'proxies: [{name: HK, type: http, server: example.org, port: 80}]');
      }
      await request.response.close();
    });
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, __) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
    final url = 'http://127.0.0.1:${server.port}/subscription';
    try {
      final pending = service.addSubscription(name: '机场配置', url: url);
      await expectLater(
          service.addSubscription(name: '并发', url: url), throwsStateError);
      await pending;
      final settings = File('${dir.path}\\settings.json');
      final created = await settings.readAsString();
      final id =
          (jsonDecode(created)['profileUrls'] as Map).keys.single as String;
      expect(requests, 0);
      await expectLater(service.refreshSubscription(id, url: url),
          throwsA(isA<HttpException>()));
      expect(requests, 1);
      expect(await settings.readAsString(), created);
      failDownload = false;
      await service.refreshSubscription(id, url: url);
      final before = await settings.readAsString();
      final downloaded = requests;
      await expectLater(
          service.addSubscription(name: '第二份', url: url), throwsStateError);
      expect(requests, downloaded);
      expect(await settings.readAsString(), before);
      // Additional airports still belong to this one configuration.
      final other = '$url?second';
      await service.editSubscriptionAirport(id, name: '第二机场', url: other);
      expect(
          (jsonDecode(await settings.readAsString())['profileUrls'] as Map)
              .values
              .single,
          '$url\n$other');
      await service.editSubscriptionAirport(id, oldUrl: other);
      expect(
          jsonDecode(await settings.readAsString())['profileUrls'], {id: url});
      requestStarted = Completer<void>();
      releaseResponse = Completer<void>();
      final refresh =
          expectLater(service.refreshSubscription(id), throwsStateError);
      await requestStarted.future.timeout(const Duration(seconds: 5));
      expect(jsonDecode(await settings.readAsString())['activeProfile'], id);
      expect(await service.deleteConfig(id), isEmpty);
      releaseResponse.complete();
      await refresh;
      expect(await File('${dir.path}\\profiles\\$id').exists(), isFalse);
      expect(await File('${dir.path}\\config.yaml').exists(), isFalse);
      await service.addSubscription(name: '重新添加', url: url);
      expect(
          (jsonDecode(await settings.readAsString())['profileTypes'] as Map)
              .values
              .where((type) => type == 'subscription'),
          hasLength(1));
    } finally {
      if (releaseResponse?.isCompleted == false) releaseResponse!.complete();
      await server.close(force: true);
      for (final entry in dir.parent.listSync()) {
        if (entry.path.startsWith('${dir.path}\\')) {
          await entry.delete(recursive: true);
        }
      }
      await dir.delete(recursive: true);
    }
  });

  test(
      'multiple airports prefix nodes; single refresh retains other caches and failed refresh is atomic',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('multiple-subscriptions-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final counts = <String, int>{};
    var secondName = '香港';
    var failSecond = false;
    var firstUsage = 'upload=0;download=10;total=1000;expire=0';
    var secondUsage = 'upload=0;download=20;total=2000;expire=0';
    var firstWebsite = 'https://first-airport.example/';
    var secondWebsite = 'https://second-airport.example/';
    server.listen((request) async {
      final path = request.uri.path;
      counts[path] = (counts[path] ?? 0) + 1;
      if (path == '/b' && failSecond) {
        request.response.statusCode = 503;
      } else {
        request.response.headers.set(
            'Subscription-Userinfo', path == '/a' ? firstUsage : secondUsage);
        if (path != '/c') {
          request.response.headers.set('Profile-Web-Page-Url',
              path == '/a' ? firstWebsite : secondWebsite);
        }
        final name = path == '/a' ? '香港' : secondName;
        request.response.write(
            'proxies: [{name: $name, type: http, server: example.org, port: 80, dialer-proxy: Airport, udp: true}]\nproxy-groups: [{name: Airport, type: select, proxies: [DIRECT]}]\ndns: {enable: false}\nrules: ["MATCH,Airport"]');
      }
      await request.response.close();
    });
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, __) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
    final first = 'http://127.0.0.1:${server.port}/a';
    final second = 'http://127.0.0.1:${server.port}/b';
    try {
      await service.addSubscription(
          name: '合并',
          url: '$first\n$second',
          subscriptionNames: {first: '第一机场', second: '第二机场'});
      final settings = File('${dir.path}\\settings.json');
      final state = jsonDecode(await settings.readAsString());
      final id = (state['profileUrls'] as Map).keys.single as String;
      expect(state['profileUrls'][id], '$first\n$second');
      expect(state['profileSubscriptionNames'][id],
          {first: '第一机场', second: '第二机场'});
      expect(counts, isEmpty);
      await service.refreshSubscription(id, url: second);
      expect(counts, {'/b': 1});
      await service.refreshSubscription(id, url: first);
      expect(counts, {'/a': 1, '/b': 1});
      final initialized = jsonDecode(await settings.readAsString());
      expect(initialized['profileSubscriptionInfos'][id],
          {first: firstUsage, second: secondUsage});
      expect(initialized['profileSubscriptionWebsites'][id],
          {first: firstWebsite, second: secondWebsite});
      expect(state['activeProfile'], id);
      expect(state['activeMihomoProfile'], id);
      final profile = File('${dir.path}\\profiles\\$id');
      final cache = File('${profile.path}.subscriptions.json');
      List<String> names(String content) =>
          (loadYaml(content)['proxies'] as List)
              .map((node) => node['name'] as String)
              .toList();
      expect(names(await profile.readAsString()), ['¹^香港', '²^香港']);
      final cached = jsonDecode(await cache.readAsString()) as Map;
      for (final content in cached.values) {
        final source = loadYaml(content as String) as Map;
        expect(source.keys, ['proxies']);
        expect(source['proxies'][0]['dialer-proxy'], isNull);
        expect(source['proxies'][0]['udp'], isTrue);
      }
      expect(
          loadYaml(await profile.readAsString())['proxies'][0]['dialer-proxy'],
          isNull);
      // Only the selected source is fetched; the other stays on its cached data.
      secondName = '日本';
      final savedFirstUsage = firstUsage;
      firstUsage =
          'total=9000;expire=0'; // An unselected airport must not be downloaded.
      secondUsage = 'upload=0;download=30;total=2000;expire=0';
      final cachedFirstWebsite = firstWebsite;
      firstWebsite = 'https://first-airport.example/new';
      secondWebsite = 'https://second-airport.example/new';
      await service.refreshSubscription(id, url: second);
      expect(counts, {'/a': 1, '/b': 2});
      expect(
          jsonDecode(
              await settings.readAsString())['profileSubscriptionWebsites'][id],
          {first: cachedFirstWebsite, second: secondWebsite});
      expect(
          jsonDecode(await settings.readAsString())['profileSubscriptionInfos']
              [id],
          {first: savedFirstUsage, second: secondUsage});
      expect(
          jsonDecode(await settings.readAsString())['profileSubscriptionNames']
              [id],
          {first: '第一机场', second: '第二机场'});
      expect(names(await profile.readAsString()), ['¹^香港', '²^日本']);
      final runtime = File('${dir.path}\\config.yaml');
      expect(names(await runtime.readAsString()), ['¹^香港', '²^日本']);
      final before = await profile.readAsString();
      final beforeCache = await cache.readAsString();
      final beforeSettings = await settings.readAsString();
      final beforeRuntime = await runtime.readAsString();
      failSecond = true;
      await expectLater(
          service.refreshSubscription(id, url: second), throwsStateError);
      expect(counts, {'/a': 1, '/b': 3});
      expect(await profile.readAsString(), before);
      expect(await cache.readAsString(), beforeCache);
      expect(await settings.readAsString(), beforeSettings);
      expect(await runtime.readAsString(), beforeRuntime);
      failSecond = false;
      final beforeEdits = Map<String, int>.from(counts);
      await service.editSubscriptionAirport(id, order: [second, first]);
      await service.editSubscriptionAirport(id,
          oldUrl: first, name: '第一机场更名', url: first);
      expect(counts, beforeEdits);
      expect(await profile.readAsString(), before);
      var edited = jsonDecode(await settings.readAsString());
      expect(edited['profileUrls'][id], '$second\n$first');
      expect(edited['profileSubscriptionNames'][id],
          {first: '第一机场更名', second: '第二机场'});
      expect(edited['profileSubscriptionInfos'][id],
          {first: savedFirstUsage, second: secondUsage});

      await service.refreshSubscription(id, url: second);
      expect(counts, {'/a': 1, '/b': 4});
      expect(names(await profile.readAsString()), ['¹^日本', '²^香港']);

      final third = 'http://127.0.0.1:${server.port}/c';
      await service.editSubscriptionAirport(id,
          oldUrl: first, name: '第三机场', url: third);
      expect(counts, {'/a': 1, '/b': 4});
      edited = jsonDecode(await settings.readAsString());
      expect(edited['profileSubscriptionNames'][id],
          {third: '第三机场', second: '第二机场'});
      expect(edited['profileSubscriptionInfos'][id], {second: secondUsage});
      expect(
          edited['profileSubscriptionWebsites'][id], {second: secondWebsite});
      await service.refreshSubscription(id, url: third);
      expect(counts, {'/a': 1, '/b': 4, '/c': 1});
      final withThird = await profile.readAsString();

      await service.editSubscriptionAirport(id, oldUrl: third);
      expect(counts, {'/a': 1, '/b': 4, '/c': 1});
      expect(await profile.readAsString(), withThird);
      await service.refreshSubscription(id, url: second);
      expect(names(await profile.readAsString()), ['日本']);
      await service.editSubscriptionAirport(id, name: '重新添加', url: first);
      expect(counts, {'/a': 1, '/b': 5, '/c': 1});
      await service.refreshSubscription(id, url: first);
      expect(counts, {'/a': 2, '/b': 5, '/c': 1});
      expect(names(await profile.readAsString()), ['¹^日本', '²^香港']);
      expect(
          jsonDecode(await settings.readAsString())['profileSubscriptionNames']
              [id],
          {second: '第二机场', first: '重新添加'});
    } finally {
      await server.close(force: true);
      for (final entry in dir.parent.listSync()) {
        if (entry.path.startsWith('${dir.path}\\')) {
          await entry.delete(recursive: true);
        }
      }
      await dir.delete(recursive: true);
    }
  });

  test('slow streaming subscription succeeds while chunks keep arriving',
      () async {
    final dir = await Directory.systemTemp.createTemp('slow-subscription-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final chunks = [
      'proxies: [',
      '{name: KR slow, type: http, server: example.org, port: 80}',
      ']'
    ];
    server.listen((request) async {
      request.response.bufferOutput = false;
      for (final chunk in chunks) {
        request.response.write(chunk);
        await request.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 450));
      }
      await request.response.close();
    });
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        subscriptionIdleTimeout: const Duration(seconds: 1),
        serviceProcessRunner: (_, __) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
    try {
      await service.addSubscription(
          name: 'Slow', url: 'http://127.0.0.1:${server.port}/slow');
      final state =
          jsonDecode(await File('${dir.path}\\settings.json').readAsString());
      final id = (state['profileUrls'] as Map).keys.single as String;
      final elapsed = Stopwatch()..start();
      await service.refreshSubscription(id);
      expect(elapsed.elapsed, greaterThan(const Duration(seconds: 1)));
      expect(loadYaml(await service.getConfigContent(id))['proxies'][0]['name'],
          'KR slow');
    } finally {
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });

  test(
      'fresh installation is empty; manually added subscriptions support Host and chains',
      () async {
    final dir = await Directory.systemTemp.createTemp('default-subscription-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    server.listen((request) async {
      requests++;
      request.response.write(
          'proxies: [{name: KR default, type: vmess, network: http, server: example.org}, {name: KR ws, type: vmess, network: ws, server: example.org}]');
      await request.response.close();
    });
    final url = 'http://127.0.0.1:${server.port}/subscription';
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    try {
      expect((await service.getConfigInfo()).exists, isFalse);
      expect(await service.getConfigs(), isEmpty);
      expect((await service.getConfigInfo()).exists, isFalse);
      expect(await service.getConfigs(), isEmpty);
      expect(requests, 0);
      expect(await File('${dir.path}\\config.yaml').exists(), isFalse);
      expect(
          await File('${dir.path}\\profiles\\default.yaml').exists(), isFalse);
      await service.addSubscription(name: 'Manual', url: url);
      final state =
          jsonDecode(await File('${dir.path}\\settings.json').readAsString());
      final id = (state['profileUrls'] as Map).keys.single as String;
      expect(state['profileNames'][id], 'Manual');
      expect(state['profileTypes'][id], 'subscription');
      expect(state['profileUrls'][id], url);
      expect(state['activeProfile'], id);
      expect(state['activeMihomoProfile'], id);
      expect(requests, 0);
      await service.refreshSubscription(id, url: url);
      final runtime =
          loadYaml(await File('${dir.path}\\config.yaml').readAsString());
      expect(runtime['proxies'][0]['name'], 'KR default');
      expect(runtime['proxy-providers'], isNull);
      expect(runtime['proxy-groups'][1]['filter'], isNull);
      expect(runtime['proxy-groups'][1]['proxies'], ['KR default', 'KR ws']);
      final profile = File('${dir.path}\\profiles\\$id');
      await service.saveConfigContent(
        id: id,
        content:
            editSubscriptionHost(await profile.readAsString(), 'new.example'),
      );
      expect(requests, 1); // Saving Host must not download the subscription.
      final saved = loadYaml(await profile.readAsString());
      final applied =
          loadYaml(await File('${dir.path}\\config.yaml').readAsString());
      final preview = loadYaml(await service.getRuntimeConfigContent());
      for (final config in [saved, applied, preview]) {
        expect(config['proxies'][0]['http-opts']['headers']['Host'],
            ['new.example']);
        expect(
            config['proxies'][1]['ws-opts']['headers']['Host'], 'new.example');
      }
      await service.saveConfigContent(
        id: id,
        content: setProxyChain(
            await profile.readAsString(), 'KR default', 'KR ws',
            prepend: true),
      );
      final chainedFile =
          loadYaml(await File('${dir.path}\\config.yaml').readAsString());
      final chainedPreview = loadYaml(await service.getRuntimeConfigContent());
      expect(chainedFile['proxies'][0]['dialer-proxy'], 'KR ws');
      expect(chainedPreview['proxies'][0]['dialer-proxy'], 'KR ws');
      expect(chainedFile['proxy-groups'], applied['proxy-groups']);
      await service.getConfigs();
      expect(requests, 1);
    } finally {
      await server.close(force: true);
      for (final entry in dir.parent.listSync()) {
        if (entry.path.startsWith('${dir.path}\\')) {
          await entry.delete(recursive: true);
        }
      }
      await dir.delete(recursive: true);
    }
  });
  test(
      'download, refresh and edit embed nodes; failed refresh keeps saved config',
      () async {
    final dir = await Directory.systemTemp.createTemp('subscription-download-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var response = 'proxies: [{name: HK first, type: ss, server: example.org}]';
    String? userInfo = 'upload=10;download=100;total=1000;expire=2000000000';
    server.listen((request) async {
      if (userInfo != null) {
        request.response.headers.set('Subscription-Userinfo', userInfo);
      }
      request.response.write(response);
      await request.response.close();
    });
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    try {
      final url = 'http://127.0.0.1:${server.port}/subscription';
      await service.addSubscription(name: 'airport', url: url);
      final settings =
          jsonDecode(await File('${dir.path}\\settings.json').readAsString());
      final id = (settings['profileUrls'] as Map).keys.single as String;
      expect(settings['profileSubscriptionInfo']?[id], isNull);
      await service.refreshSubscription(id, url: url);
      expect(
          jsonDecode(await File('${dir.path}\\settings.json').readAsString())[
              'profileSubscriptionInfo'][id],
          userInfo);
      final file = File('${dir.path}\\profiles\\$id');
      var config = loadYaml(await file.readAsString());
      expect(config['proxy-providers'], isNull);
      expect(config['proxies'][0]['name'], 'HK first');
      expect(config['rules'].last, 'MATCH,🌍 国外');
      // Save through the same route as the menu; the active runtime must follow.
      await service.saveConfigContent(
          id: id,
          content: editSubscriptionFilter(
              await file.readAsString(), domesticGroup, '广州'));
      final runtime =
          loadYaml(await File('${dir.path}\\config.yaml').readAsString());
      expect(runtime['proxy-groups'][0]['filter'], isNull);
      expect(readSubscriptionFilter(await file.readAsString(), domesticGroup),
          '广州');
      response =
          'proxies: [{name: 广州 refreshed, type: ss, server: example.org}]';
      userInfo = 'upload=10;download=200;total=1000;expire=2000000000';
      await service.refreshSubscription(id);
      final refreshedSettings =
          jsonDecode(await File('${dir.path}\\settings.json').readAsString());
      expect(refreshedSettings['profileSubscriptionInfo'][id], userInfo);
      config = loadYaml(await file.readAsString());
      expect(config['proxy-groups'][0]['proxies'], ['DIRECT', '广州 refreshed']);
      expect(config['proxy-groups'][0]['filter'], isNull);
      response = 'proxies: [{name: 韩国 edited, type: ss, server: example.org}]';
      userInfo = null;
      await service.editSubscriptionAirport(id,
          oldUrl: url, name: 'edited', url: url);
      final editedSettings =
          jsonDecode(await File('${dir.path}\\settings.json').readAsString());
      expect(editedSettings['profileSubscriptionInfo'][id], isNotNull);
      expect(loadYaml(await file.readAsString())['proxies'][0]['name'],
          '广州 refreshed');
      await service.refreshSubscription(id, url: url);
      expect(loadYaml(await file.readAsString())['proxies'][0]['name'],
          '韩国 edited');
      final before = await file.readAsString();
      response = 'proxies: []';
      userInfo = 'total=123';
      await expectLater(service.refreshSubscription(id), throwsFormatException);
      expect(await file.readAsString(), before);
      final failedSettings =
          jsonDecode(await File('${dir.path}\\settings.json').readAsString());
      expect(failedSettings['profileSubscriptionInfo'][id], isNull);
    } finally {
      await server.close(force: true);
      for (final entry in dir.parent.listSync()) {
        if (entry.path.startsWith('${dir.path}\\')) {
          await entry.delete(recursive: true);
        }
      }
      await dir.delete(recursive: true);
    }
  });
}
