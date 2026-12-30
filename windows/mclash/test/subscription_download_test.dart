import 'package:mclash/single_page_categories.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/node_link.dart';
import 'package:mclash/subscription_config.dart';
import 'package:mclash/windows_proxy_platform_service.dart';
import 'package:mclash/subscription_filter.dart';
import 'package:mclash/subscription_host.dart';
import 'package:mclash/proxy_chain.dart';
import 'package:yaml/yaml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('refresh preserves a rule saved during the download', () async {
    final parent = await Directory.systemTemp.createTemp('subscription-edit-');
    final dir = await parent.createTemp('data-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requestStarted = Completer<void>();
    final releaseResponse = Completer<void>();
    var pauseDownload = false;
    server.listen((request) async {
      if (pauseDownload) {
        requestStarted.complete();
        await releaseResponse.future;
      }
      request.response.write(
        'proxies: [{name: Remote, type: http, server: remote.example, port: 80}]',
      );
      await request.response.close();
    });
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    try {
      final url = 'http://127.0.0.1:${server.port}/sub';
      await service.addSubscription(name: '机场', url: url);
      final settings = File('${dir.path}\\settings.json');
      final id =
          (jsonDecode(await settings.readAsString())['profileUrls'] as Map)
              .keys
              .single as String;
      await service.refreshSubscription(id);
      pauseDownload = true;
      final refresh = expectLater(
        service.refreshSubscription(id),
        throwsA(isA<StateError>().having(
          (error) => error.message,
          'message',
          '配置已变化，请重新更新订阅',
        )),
      );
      await requestStarted.future.timeout(const Duration(seconds: 5));

      const rule = 'DOMAIN,review.example,DIRECT';
      final previous = await service.getConfigContent(id);
      final edited = previous.replaceFirst('rules:\n', 'rules:\n  - $rule\n');
      await service.saveConfigContent(id: id, content: edited);
      releaseResponse.complete();
      await refresh;
      expect(loadYaml(await service.getConfigContent(id))['rules'],
          contains(rule));

      pauseDownload = false;
      await service.refreshSubscription(id);
      expect(loadYaml(await service.getConfigContent(id))['rules'],
          contains(rule));
    } finally {
      if (!releaseResponse.isCompleted) releaseResponse.complete();
      await server.close(force: true);
      await parent.delete(recursive: true);
    }
  });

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
      expect(
          readManualNodeNames(await service.getConfigContent(id)), ['Local']);
      await service.editSubscriptionAirport(id,
          name: 'B', url: 'http://127.0.0.1:${server.port}/other');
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
      expect(counts, beforeEdits);
      final afterReorder = await profile.readAsString();
      expect(names(afterReorder), ['¹^日本', '²^香港']);
      expect(names(await runtime.readAsString()), ['¹^日本', '²^香港']);
      expect(
        singlePageNodeCategories(
          afterReorder,
          2,
          profileLinks: [second, first],
        ),
        [
          <String>[],
          ['¹^日本'],
          ['²^香港'],
        ],
      );
      final reorderedYaml = loadYaml(afterReorder) as YamlMap;
      final foreignMembers = (reorderedYaml['proxy-groups'] as List)
          .whereType<Map>()
          .firstWhere((group) => group['name'] == foreignGroup)['proxies'];
      expect(foreignMembers, ['¹^日本', '²^香港']);
      expect(
        (jsonDecode(await cache.readAsString()) as Map).keys.toList(),
        [second, first],
      );
      await service.editSubscriptionAirport(id,
          oldUrl: first, name: '第一机场更名', url: first);
      expect(counts, beforeEdits);
      expect(await profile.readAsString(), afterReorder);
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
      expect(
        (runtime['proxy-groups'] as List).whereType<Map>().where((group) =>
            (group['name'] as String).startsWith('mclash-single-page-')),
        isEmpty,
      );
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

  test(
      'deleting airport A then reordering C, B preserves exact node ownership, duplicate names, chains and cache offline',
      () async {
    final dir = await Directory.systemTemp.createTemp('airport-reorder-abc-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final counts = <String, int>{};
    server.listen((request) async {
      counts[request.uri.path] = (counts[request.uri.path] ?? 0) + 1;
      final body = switch (request.uri.path) {
        '/a' =>
          'proxies: [{name: 香港, type: http, server: a.example, port: 80}]',
        '/b' =>
          'proxies: [{name: 香港, type: http, server: b.example, port: 80}]',
        '/c' =>
          'proxies: [{name: 香港, type: http, server: c.example, port: 80}]',
        _ => '',
      };
      request.response.write(body);
      await request.response.close();
    });
    final a = 'http://127.0.0.1:${server.port}/a';
    final b = 'http://127.0.0.1:${server.port}/b';
    final c = 'http://127.0.0.1:${server.port}/c';
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    try {
      await service.addSubscription(name: 'A', url: a);
      final id =
          (jsonDecode(await File('${dir.path}\\settings.json').readAsString())
              as Map)['activeProfile'] as String;
      await service.editSubscriptionAirport(id, name: 'B', url: b);
      await service.editSubscriptionAirport(id, name: 'C', url: c);
      await service.refreshSubscription(id);
      expect(counts, {'/a': 1, '/b': 1, '/c': 1});

      // Add a manual node + custom rule + sub-rule + chain targeting C's node.
      final profileFile = File('${dir.path}\\profiles\\$id');
      final cacheFile = File('${dir.path}\\profiles\\$id.subscriptions.json');
      var content = await profileFile.readAsString();
      final yaml = loadYaml(content) as YamlMap;
      expect(
        [for (final node in yaml['proxies'] as List) node['name']],
        ['¹^香港', '²^香港', '³^香港'],
      );
      content = '# Mclash 手动节点: ["手动香港"]\n$content'
          .replaceFirst(
            'proxies:\n',
            'proxies:\n  - name: 手动香港\n    type: http\n    server: manual.example\n    port: 80\n    dialer-proxy: ³^香港\n',
          )
          .replaceFirst(
            'rules:\n',
            'sub-rules:\n  extra:\n    - DOMAIN,sub.example,³^香港\nrules:\n  - DOMAIN,custom.example,³^香港\n',
          );
      content = setProxyChain(content, '³^香港', '²^香港', prepend: true);
      await service.saveConfigContent(id: id, content: content);

      // Step 2: Delete A without refreshing.
      await service.editSubscriptionAirport(id, oldUrl: a);
      expect(counts, {'/a': 1, '/b': 1, '/c': 1});
      final afterDelete = await profileFile.readAsString();
      expect(
        singlePageNodeCategories(
          afterDelete,
          2,
          profileLinks: [b, c],
        ),
        [
          ['手动香港'],
          ['²^香港'],
          ['³^香港'],
        ],
      );

      // Step 3: Reorder remaining airports to [C, B] without refreshing.
      await service.editSubscriptionAirport(id, order: [c, b]);
      expect(counts, {'/a': 1, '/b': 1, '/c': 1});
      final afterReorder = await profileFile.readAsString();
      final reorderedYaml = loadYaml(afterReorder) as YamlMap;
      final reorderedProxies =
          (reorderedYaml['proxies'] as List).cast<Map<dynamic, dynamic>>();
      final byName = {
        for (final node in reorderedProxies) node['name'] as String: node,
      };
      // Manual node stays intact with updated dialer-proxy; C -> ¹^香港, B -> ²^香港, deleted A -> ³^香港.
      expect(byName['手动香港']?['server'], 'manual.example');
      expect(byName['手动香港']?['dialer-proxy'], '¹^香港');
      expect(byName['¹^香港']?['server'], 'c.example');
      expect(byName['¹^香港']?['dialer-proxy'], '²^香港');
      expect(byName['²^香港']?['server'], 'b.example');
      expect(byName['³^香港']?['server'], 'a.example');
      expect(
        (reorderedYaml['rules'] as List).contains('DOMAIN,custom.example,¹^香港'),
        isTrue,
      );
      expect(
        ((reorderedYaml['sub-rules'] as Map)['extra'] as List)
            .contains('DOMAIN,sub.example,¹^香港'),
        isTrue,
      );
      // UI categories for [C, B] must show manual + ONLY C's node under C and B's node under B (never deleted A!).
      expect(
        singlePageNodeCategories(
          afterReorder,
          2,
          profileLinks: [c, b],
        ),
        [
          ['手动香港'],
          ['¹^香港'],
          ['²^香港'],
        ],
      );
      expect(
        singlePageNodeDisplayName(
          '¹^香港',
          sourceCount: singlePageSourceCount(afterReorder, 2),
        ),
        '香港',
      );
      expect(
        (jsonDecode(await cacheFile.readAsString()) as Map).keys.toList(),
        [c, b, a],
      );

      // Step 4: Refresh only B -> keeps manual + C from cache, removes deleted A cleanly.
      await service.refreshSubscription(id, url: b);
      expect(counts, {'/a': 1, '/b': 2, '/c': 1});
      final afterRefreshB = await profileFile.readAsString();
      final refreshedYaml = loadYaml(afterRefreshB) as YamlMap;
      final refreshedProxies =
          (refreshedYaml['proxies'] as List).cast<Map<dynamic, dynamic>>();
      expect(
        [
          for (final node in refreshedProxies)
            '${node['name']}@${node['server']}'
        ],
        ['手动香港@manual.example', '¹^香港@c.example', '²^香港@b.example'],
      );
      expect(
        singlePageNodeCategories(
          afterRefreshB,
          2,
          profileLinks: [c, b],
        ),
        [
          ['手动香港'],
          ['¹^香港'],
          ['²^香港'],
        ],
      );
      expect(
        (jsonDecode(await cacheFile.readAsString()) as Map).keys.toList(),
        [c, b],
      );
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
      'partial refresh, adding an airport without refresh, and reordering partially cached airports keep exact node ownership',
      () async {
    final dir = await Directory.systemTemp.createTemp('airport-partial-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final counts = <String, int>{};
    server.listen((request) async {
      counts[request.uri.path] = (counts[request.uri.path] ?? 0) + 1;
      final body = switch (request.uri.path) {
        '/a' =>
          'proxies: [{name: NodeA, type: http, server: a.example, port: 80}]',
        '/b' =>
          'proxies: [{name: NodeB, type: http, server: b.example, port: 80}]',
        '/c' =>
          'proxies: [{name: NodeC, type: http, server: c.example, port: 80}]',
        _ => '',
      };
      request.response.write(body);
      await request.response.close();
    });
    final a = 'http://127.0.0.1:${server.port}/a';
    final b = 'http://127.0.0.1:${server.port}/b';
    final c = 'http://127.0.0.1:${server.port}/c';
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    try {
      // 1) Two airports A, B; refresh ONLY B -> B has NodeB, A is empty.
      await service.addSubscription(name: 'A', url: a);
      final id =
          (jsonDecode(await File('${dir.path}\\settings.json').readAsString())
              as Map)['activeProfile'] as String;
      await service.editSubscriptionAirport(id, name: 'B', url: b);
      await service.refreshSubscription(id, url: b);
      expect(counts, {'/b': 1});
      final profileFile = File('${dir.path}\\profiles\\$id');
      final afterOnlyB = await profileFile.readAsString();
      expect(
        singlePageNodeCategories(afterOnlyB, 2, profileLinks: [a, b]),
        [
          <String>[],
          <String>[],
          ['NodeB'],
        ],
      );

      // 2) Add C without refreshing -> B still has NodeB, A and C are empty.
      await service.editSubscriptionAirport(id, name: 'C', url: c);
      expect(counts, {'/b': 1});
      expect(
        singlePageNodeCategories(
          await profileFile.readAsString(),
          3,
          profileLinks: [a, b, c],
        ),
        [
          <String>[],
          <String>[],
          ['NodeB'],
          <String>[],
        ],
      );

      // 3) Refresh A (now A and B are cached, C is uncached) -> A has ¹^NodeA, B has ²^NodeB, C is empty.
      await service.refreshSubscription(id, url: a);
      expect(counts, {'/b': 1, '/a': 1});
      final afterAB = await profileFile.readAsString();
      expect(
        singlePageNodeCategories(afterAB, 3, profileLinks: [a, b, c]),
        [
          <String>[],
          ['¹^NodeA'],
          ['²^NodeB'],
          <String>[],
        ],
      );

      // 4) Reorder [A, B, C] -> [C, B, A] without downloading -> C empty, B -> ¹^NodeB, A -> ²^NodeA.
      await service.editSubscriptionAirport(id, order: [c, b, a]);
      expect(counts, {'/b': 1, '/a': 1});
      final afterReorder = await profileFile.readAsString();
      expect(
        singlePageNodeCategories(afterReorder, 3, profileLinks: [c, b, a]),
        [
          <String>[],
          <String>[],
          ['¹^NodeB'],
          ['²^NodeA'],
        ],
      );

      // 5) Reorder failure must keep existing profile, settings and cache untouched.
      final settingsFile = File('${dir.path}\\settings.json');
      final cacheFile = File('${dir.path}\\profiles\\$id.subscriptions.json');
      final settingsBeforeFailure = await settingsFile.readAsString();
      final cacheBeforeFailure = await cacheFile.readAsString();
      await profileFile.writeAsString('proxies: [invalid: [unterminated');
      await expectLater(
        service.editSubscriptionAirport(id, order: [a, b, c]),
        throwsA(anything),
      );
      expect(await settingsFile.readAsString(), settingsBeforeFailure);
      expect(await cacheFile.readAsString(), cacheBeforeFailure);
      expect(
          await profileFile.readAsString(), 'proxies: [invalid: [unterminated');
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
      'single refreshed airport retains its nodes after adding a second unrefreshed airport',
      () async {
    final dir = await Directory.systemTemp.createTemp('airport-add-second-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var downloads = 0;
    server.listen((request) async {
      downloads += 1;
      request.response.write(
        'proxies: [{name: HK-1, type: http, server: a.example, port: 80}]',
      );
      await request.response.close();
    });
    final a = 'http://127.0.0.1:${server.port}/a';
    final b = 'http://127.0.0.1:${server.port}/b';
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    try {
      await service.addSubscription(name: 'A', url: a);
      final id =
          (jsonDecode(await File('${dir.path}\\settings.json').readAsString())
              as Map)['activeProfile'] as String;
      await service.refreshSubscription(id, url: a);
      expect(downloads, 1);

      // Add second airport B without refreshing.
      await service.editSubscriptionAirport(id, name: 'B', url: b);
      expect(downloads, 1);
      final content = await File('${dir.path}\\profiles\\$id').readAsString();
      expect(readSubscriptionSourceLinks(content), [a]);
      expect(
        singlePageNodeCategories(content, 2, profileLinks: [a, b]),
        [
          <String>[],
          ['HK-1'],
          <String>[],
        ],
      );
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
      'manual node name collision resolves deterministically across reorder, reverse reorder, single refresh and full refresh',
      () async {
    final dir = await Directory.systemTemp.createTemp('airport-manual-clash-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final counts = <String, int>{};
    var alphaServer = 'a.example';
    server.listen((request) async {
      counts[request.uri.path] = (counts[request.uri.path] ?? 0) + 1;
      final body = switch (request.uri.path) {
        '/a' =>
          'proxies: [{name: Alpha, type: http, server: $alphaServer, port: 80}]',
        '/b' =>
          'proxies: [{name: Beta, type: http, server: b.example, port: 80}]',
        _ => '',
      };
      request.response.write(body);
      await request.response.close();
    });
    final a = 'http://127.0.0.1:${server.port}/a';
    final b = 'http://127.0.0.1:${server.port}/b';
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    try {
      await service.addSubscription(name: 'A', url: a);
      final id =
          (jsonDecode(await File('${dir.path}\\settings.json').readAsString())
              as Map)['activeProfile'] as String;
      await service.editSubscriptionAirport(id, name: 'B', url: b);
      await service.refreshSubscription(id);
      expect(counts, {'/a': 1, '/b': 1});

      final profileFile = File('${dir.path}\\profiles\\$id');
      final cacheFile = File('${dir.path}\\profiles\\$id.subscriptions.json');
      var content = await profileFile.readAsString();
      content = '# Mclash 手动节点: ["²^Alpha"]\n'
              '# Mclash 节点链路: {"²^Alpha":"¹^Alpha"}\n'
              '# Mclash 全局链路: {"front":["¹^Alpha"],"frontTargets":["²^Beta"]}\n'
              '# Mclash 链路设置: {"1":{"front":["¹^Alpha"],"frontTargets":["²^Beta"]}}\n'
              '# Mclash 链式节点 1: {"²^Beta":"¹^Alpha"}\n'
              '# Mclash 后置链路 2: {"¹^Alpha":"²^Beta"}\n'
              '$content'
          .replaceFirst(
            '\nproxies:\n',
            '\nproxies:\n  - name: ²^Alpha\n    type: vmess\n    server: manual.example\n    port: 443\n    dialer-proxy: ¹^Alpha\n',
          )
          .replaceFirst(
            '\nproxy-groups:\n',
            '\nproxy-groups:\n- name: CustomChain\n  type: select\n  mclash-chain-upstream: ¹^Alpha\n  proxies:\n    - ²^Alpha\n    - ¹^Alpha\n    - ²^Beta\n',
          )
          .replaceFirst(
            '\nrules:\n',
            '\nsub-rules:\n  extra:\n    - DOMAIN,sub.example,¹^Alpha\nrules:\n  - DOMAIN,main.example,¹^Alpha\n  - mclash-disabled: DOMAIN,off.example,¹^Alpha\n',
          );
      await service.saveConfigContent(id: id, content: content);

      // Reorder A,B -> B,A: manual ²^Alpha untouched, A's Alpha -> ²^Alpha (2)
      await service.editSubscriptionAirport(id, order: [b, a]);
      expect(counts, {'/a': 1, '/b': 1});
      final afterBA = await profileFile.readAsString();
      expect(readSubscriptionSourceLinks(afterBA), [b, a]);
      expect(readSubscriptionNodeRawNames(afterBA), {'²^Alpha (2)': 'Alpha'});
      final yamlBA = loadYaml(afterBA) as YamlMap;
      final proxiesBA =
          (yamlBA['proxies'] as List).cast<Map<dynamic, dynamic>>();
      expect(
        [for (final n in proxiesBA) '${n['name']}@${n['server']}'],
        ['²^Alpha@manual.example', '¹^Beta@b.example', '²^Alpha (2)@a.example'],
      );
      expect(proxiesBA[0]['dialer-proxy'], '²^Alpha (2)');
      final groupBA = (yamlBA['proxy-groups'] as List)
          .cast<Map<dynamic, dynamic>>()
          .firstWhere((g) => g['name'] == 'CustomChain');
      expect(groupBA['mclash-chain-upstream'], '²^Alpha (2)');
      expect(groupBA['proxies'], ['²^Alpha', '¹^Beta', '²^Alpha (2)']);
      expect(
          (yamlBA['rules'] as List).contains('DOMAIN,main.example,²^Alpha (2)'),
          isTrue);
      expect(
        (yamlBA['rules'] as List).any((r) =>
            r is Map &&
            r['mclash-disabled'] == 'DOMAIN,off.example,²^Alpha (2)'),
        isTrue,
      );
      expect(
        ((yamlBA['sub-rules'] as Map)['extra'] as List)
            .contains('DOMAIN,sub.example,²^Alpha (2)'),
        isTrue,
      );
      expect(
          afterBA.contains('# Mclash 节点链路: {"²^Alpha":"²^Alpha (2)"}'), isTrue);
      expect(
        afterBA.contains(
            '# Mclash 全局链路: {"front":["²^Alpha (2)"],"frontTargets":["¹^Beta"]}'),
        isTrue,
      );
      expect(
        afterBA.contains(
            '# Mclash 链路设置: {"1":{"front":["²^Alpha (2)"],"frontTargets":["¹^Beta"]}}'),
        isTrue,
      );
      expect(afterBA.contains('# Mclash 链式节点 1: {"¹^Beta":"²^Alpha (2)"}'),
          isTrue);
      expect(afterBA.contains('# Mclash 后置链路 2: {"²^Alpha (2)":"¹^Beta"}'),
          isTrue);
      expect(
        singlePageNodeCategories(afterBA, 2, profileLinks: [b, a]),
        [
          ['²^Alpha'],
          ['¹^Beta'],
          ['²^Alpha (2)'],
        ],
      );
      expect(
        (jsonDecode(await cacheFile.readAsString()) as Map).keys.toList(),
        [b, a],
      );

      // Reverse reorder B,A -> A,B restores original ¹^Alpha and clears raw-name metadata
      await service.editSubscriptionAirport(id, order: [a, b]);
      expect(counts, {'/a': 1, '/b': 1});
      final revertedAB = await profileFile.readAsString();
      expect(readSubscriptionNodeRawNames(revertedAB), isEmpty);
      expect(
        [
          for (final n in loadYaml(revertedAB)['proxies'] as List)
            '${n['name']}@${n['server']}'
        ],
        ['²^Alpha@manual.example', '¹^Alpha@a.example', '²^Beta@b.example'],
      );
      expect((loadYaml(revertedAB)['proxies'] as List)[0]['dialer-proxy'],
          '¹^Alpha');

      // Reorder back to B,A then single-refresh A and full-refresh all
      await service.editSubscriptionAirport(id, order: [b, a]);
      alphaServer = 'a-v2.example';
      await service.refreshSubscription(id, url: a);
      expect(counts, {'/a': 2, '/b': 1});
      final afterSingleRefresh = await profileFile.readAsString();
      expect(
        [
          for (final n in loadYaml(afterSingleRefresh)['proxies'] as List)
            '${n['name']}@${n['server']}'
        ],
        [
          '²^Alpha@manual.example',
          '¹^Beta@b.example',
          '²^Alpha (2)@a-v2.example',
        ],
      );
      expect(
        (loadYaml(afterSingleRefresh)['rules'] as List)
            .contains('DOMAIN,main.example,²^Alpha (2)'),
        isTrue,
      );

      alphaServer = 'a-v3.example';
      await service.refreshSubscription(id);
      expect(counts, {'/a': 3, '/b': 2});
      final afterFullRefresh = await profileFile.readAsString();
      expect(
        [
          for (final n in loadYaml(afterFullRefresh)['proxies'] as List)
            '${n['name']}@${n['server']}'
        ],
        [
          '²^Alpha@manual.example',
          '¹^Beta@b.example',
          '²^Alpha (2)@a-v3.example',
        ],
      );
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
      'multiple manual collisions and duplicate airport raw names swap and refresh cleanly',
      () async {
    final dir = await Directory.systemTemp.createTemp('airport-multi-clash-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = switch (request.uri.path) {
        '/a' =>
          'proxies: [{name: 香港, type: http, server: a.example, port: 80}, {name: 出口, type: http, server: a-exit.example, port: 80, dialer-proxy: 香港}]',
        '/b' =>
          'proxies: [{name: 香港, type: http, server: b.example, port: 80}]',
        _ => '',
      };
      request.response.write(body);
      await request.response.close();
    });
    final a = 'http://127.0.0.1:${server.port}/a';
    final b = 'http://127.0.0.1:${server.port}/b';
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    try {
      await service.addSubscription(name: 'A', url: a);
      final id =
          (jsonDecode(await File('${dir.path}\\settings.json').readAsString())
              as Map)['activeProfile'] as String;
      await service.editSubscriptionAirport(id, name: 'B', url: b);
      final profileFile = File('${dir.path}\\profiles\\$id');
      final base = await profileFile.readAsString();
      await profileFile.writeAsString(
        '# Mclash 手动节点: ["¹^香港","²^香港","²^香港 (2)"]\n$base'.replaceFirst(
          'proxies: []',
          'proxies:\n  - {name: ¹^香港, type: http, server: m1.example, port: 80}\n  - {name: ²^香港, type: http, server: m2.example, port: 80}\n  - {name: ²^香港 (2), type: http, server: m3.example, port: 80}',
        ),
      );
      await service.refreshSubscription(id);
      final built = loadYaml(await profileFile.readAsString()) as YamlMap;
      final proxies = (built['proxies'] as List).cast<Map<dynamic, dynamic>>();
      expect(
        [for (final n in proxies) '${n['name']}@${n['server']}'],
        [
          '¹^香港@m1.example',
          '²^香港@m2.example',
          '²^香港 (2)@m3.example',
          '¹^香港 (2)@a.example',
          '¹^出口@a-exit.example',
          '²^香港 (3)@b.example',
        ],
      );
      expect(proxies[4]['dialer-proxy'], '¹^香港 (2)');

      await service.editSubscriptionAirport(id, order: [b, a]);
      final swapped = loadYaml(await profileFile.readAsString()) as YamlMap;
      final swappedProxies =
          (swapped['proxies'] as List).cast<Map<dynamic, dynamic>>();
      expect(
        [for (final n in swappedProxies) '${n['name']}@${n['server']}'],
        [
          '¹^香港@m1.example',
          '²^香港@m2.example',
          '²^香港 (2)@m3.example',
          '¹^香港 (2)@b.example',
          '²^香港 (3)@a.example',
          '²^出口@a-exit.example',
        ],
      );
      expect(swappedProxies[5]['dialer-proxy'], '²^香港 (3)');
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
      'legacy single-airport without cache or source header retains nodes after adding B and reordering B, A; legacy numbered and ambiguous configs handled safely',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('airport-legacy-nocache-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var downloads = 0;
    server.listen((request) async {
      downloads++;
      request.response.write(
        'proxies: [{name: NewNode, type: http, server: new.example, port: 80}]',
      );
      await request.response.close();
    });
    final a = 'http://127.0.0.1:${server.port}/a';
    final b = 'http://127.0.0.1:${server.port}/b';
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    try {
      await service.addSubscription(name: 'A', url: a);
      final id =
          (jsonDecode(await File('${dir.path}\\settings.json').readAsString())
              as Map)['activeProfile'] as String;
      final profileFile = File('${dir.path}\\profiles\\$id');
      final cacheFile = File('${dir.path}\\profiles\\$id.subscriptions.json');
      // Simulate legacy single-airport profile: node Tokyo, NO source header, NO cache file.
      final legacyYaml = '''
mixed-port: 7890
mode: rule
proxies:
  - name: Tokyo
    type: http
    server: tokyo.example
    port: 80
proxy-groups:
  - name: 🚀 国内
    type: select
    proxies: [DIRECT, Tokyo]
  - name: 🌍 国外
    type: select
    proxies: [Tokyo]
rules:
  - DOMAIN,jp.example,Tokyo
  - MATCH,🌍 国外
''';
      await profileFile.writeAsString(legacyYaml);
      if (await cacheFile.exists()) await cacheFile.delete();

      // Step 2: Add airport B without refreshing -> stamps [a] automatically, zero downloads.
      await service.editSubscriptionAirport(id, name: 'B', url: b);
      expect(downloads, 0);
      expect(
          readSubscriptionSourceLinks(await profileFile.readAsString()), [a]);
      expect(await cacheFile.exists(), isFalse);

      // Step 3: Reorder [A, B] -> [B, A] -> zero downloads, Tokyo stays under A, B empty!
      await service.editSubscriptionAirport(id, order: [b, a]);
      expect(downloads, 0);
      final afterReorder = await profileFile.readAsString();
      expect(readSubscriptionSourceLinks(afterReorder), [a]);
      final yaml = loadYaml(afterReorder) as YamlMap;
      expect((yaml['proxies'] as List).single['name'], 'Tokyo');
      expect((yaml['proxies'] as List).single['server'], 'tokyo.example');
      expect(
        singlePageNodeCategories(afterReorder, 2, profileLinks: [b, a]),
        [
          <String>[],
          <String>[],
          ['Tokyo'],
        ],
      );

      // Partial refresh of ONLY B must refuse because A has existing nodes without cache!
      await expectLater(
        service.refreshSubscription(id, url: b),
        throwsStateError,
      );
      expect(downloads, 0);
      expect(await profileFile.readAsString(), afterReorder);

      // Test legacy numbered 1-/2- without metadata and without cache -> reorders cleanly!
      final legacyNumbered = '''
mixed-port: 7890
mode: rule
proxies:
  - name: 1-BetaOld
    type: http
    server: b-old.example
    port: 80
  - name: 2-TokyoOld
    type: http
    server: a-old.example
    port: 80
proxy-groups:
  - name: 🚀 国内
    type: select
    proxies: [DIRECT, 1-BetaOld, 2-TokyoOld]
  - name: 🌍 国外
    type: select
    proxies: [1-BetaOld, 2-TokyoOld]
rules:
  - DOMAIN,jp.example,2-TokyoOld
  - MATCH,🌍 国外
''';
      await profileFile.writeAsString(legacyNumbered);
      await service.editSubscriptionAirport(id, order: [a, b]);
      expect(downloads, 0);
      final reorderedNum = await profileFile.readAsString();
      expect(readSubscriptionSourceLinks(reorderedNum), [a, b]);
      final numYaml = loadYaml(reorderedNum) as YamlMap;
      expect(
        [
          for (final n in numYaml['proxies'] as List)
            '${n['name']}@${n['server']}'
        ],
        ['¹^TokyoOld@a-old.example', '²^BetaOld@b-old.example'],
      );
      expect(
        (numYaml['rules'] as List).contains('DOMAIN,jp.example,¹^TokyoOld'),
        isTrue,
      );

      // Test completely ambiguous multi-airport unprefixed config (no metadata, no cache, no info) -> rejected safely!
      await profileFile.writeAsString(legacyYaml);
      final settingsBefore =
          await File('${dir.path}\\settings.json').readAsString();
      await expectLater(
        service.editSubscriptionAirport(id, order: [b, a]),
        throwsStateError,
      );
      expect(await profileFile.readAsString(), legacyYaml);
      expect(await File('${dir.path}\\settings.json').readAsString(),
          settingsBefore);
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
      'corrupted subscription cache does not break getConfigs, blocks unsafe partial refresh/reorder without leaking secrets, and rebuilds cleanly on full refresh',
      () async {
    final dir = await Directory.systemTemp.createTemp('airport-bad-cache-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var downloads = 0;
    var failSecond = false;
    server.listen((request) async {
      downloads++;
      if (request.uri.path == '/b' && failSecond) {
        request.response.statusCode = 500;
        await request.response.close();
        return;
      }
      final body = switch (request.uri.path) {
        '/a' =>
          'proxies: [{name: NodeA, type: http, server: a.example, port: 80}]',
        '/b' =>
          'proxies: [{name: NodeB, type: http, server: b.example, port: 80}]',
        _ => '',
      };
      request.response.write(body);
      await request.response.close();
    });
    final a = 'http://127.0.0.1:${server.port}/a?token=super-secret-a';
    final b = 'http://127.0.0.1:${server.port}/b?token=super-secret-b';
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    try {
      await service.addSubscription(name: 'A', url: a);
      final id =
          (jsonDecode(await File('${dir.path}\\settings.json').readAsString())
              as Map)['activeProfile'] as String;
      await service.editSubscriptionAirport(id, name: 'B', url: b);
      await service.refreshSubscription(id);
      expect(downloads, 2);

      final profileFile = File('${dir.path}\\profiles\\$id');
      final cacheFile = File('${dir.path}\\profiles\\$id.subscriptions.json');
      final goodContent = await profileFile.readAsString();
      // On non-Windows hosts, Directory('${dir.path}\\profiles').list() reads
      // entries joined with Platform.pathSeparator; mirror the profile file so
      // getConfigs() exercises _listSubscriptionSources on Linux as well.
      final listedProfileFile =
          File('${dir.path}\\profiles${Platform.pathSeparator}$id');
      if (listedProfileFile.path != profileFile.path) {
        await listedProfileFile.writeAsString(goodContent);
      }

      // 1) All corrupted cache shapes must NOT crash getConfigs(), and must prefer embedded source links.
      final badPayloads = <Object>[
        '',
        '   \n',
        '{"truncated":',
        '[]',
        '123',
        'null',
        '{"$a": 123}',
        '{"": "proxies: []"}',
        Uint8List.fromList([0xFF, 0xFE, 0x00, 0x80]),
      ];
      for (final payload in badPayloads) {
        if (payload is Uint8List) {
          await cacheFile.writeAsBytes(payload);
        } else {
          await cacheFile.writeAsString(payload as String);
        }
        final configs = await service.getConfigs();
        expect(configs.length, 1);
        expect(configs.single.id, id);
        expect(configs.single.subscriptionSources, [a, b]);
      }

      // Also verify getConfigs() does not throw when embedded source metadata is missing and cache is corrupted.
      final noHeaderContent = goodContent
          .split('\n')
          .where((l) => !l.startsWith(subscriptionSourcesPrefix))
          .join('\n');
      await profileFile.writeAsString(noHeaderContent);
      if (listedProfileFile.path != profileFile.path) {
        await listedProfileFile.writeAsString(noHeaderContent);
      }
      await cacheFile.writeAsString('{"broken":');
      final degradedConfigs = await service.getConfigs();
      expect(degradedConfigs.length, 1);
      expect(degradedConfigs.single.subscriptionSources, isEmpty);
      expect(await cacheFile.readAsString(), '{"broken":');
      await profileFile.writeAsString(goodContent);
      if (listedProfileFile.path != profileFile.path) {
        await listedProfileFile.writeAsString(goodContent);
      }

      // 2) With corrupted cache, partial refresh MUST fail before downloading and NOT leak tokens or overwrite cache.
      await cacheFile.writeAsString('{"broken":');
      Object? partialError;
      try {
        await service.refreshSubscription(id, url: b);
      } catch (e) {
        partialError = e;
      }
      expect(partialError, isA<StateError>());
      expect(partialError.toString(), isNot(contains('super-secret')));
      expect(downloads, 2);
      expect(await cacheFile.readAsString(), '{"broken":');
      expect(await profileFile.readAsString(), goodContent);

      // 3) Reorder with corrupted cache + NO embedded source header MUST fail cleanly without overwriting cache/config.
      await profileFile.writeAsString(noHeaderContent);
      await expectLater(
        service.editSubscriptionAirport(id, order: [b, a]),
        throwsStateError,
      );
      expect(await profileFile.readAsString(), noHeaderContent);
      expect(await cacheFile.readAsString(), '{"broken":');

      // 4) Reorder with corrupted cache + valid embedded source header succeeds WITHOUT touching corrupted cache.
      await profileFile.writeAsString(goodContent);
      await service.editSubscriptionAirport(id, order: [b, a]);
      expect(readSubscriptionSourceLinks(await profileFile.readAsString()),
          [b, a]);
      expect(await cacheFile.readAsString(), '{"broken":');

      // 5) Download failure redacts secret query token.
      failSecond = true;
      Object? downloadError;
      try {
        await service.refreshSubscription(id);
      } catch (e) {
        downloadError = e;
      }
      expect(downloadError, isA<StateError>());
      expect(downloadError.toString(), isNot(contains('super-secret-b')));
      failSecond = false;

      // 6) Full refresh with non-UTF8 corrupted cache MUST NOT turn existing subscription nodes into manual nodes,
      //    and must safely rebuild a valid cache!
      await cacheFile.writeAsBytes([0xFF, 0xFE, 0x00, 0x80]);
      await service.refreshSubscription(id);
      final rebuiltContent = await profileFile.readAsString();
      expect(readManualNodeNames(rebuiltContent), isEmpty);
      expect(
        [
          for (final n in loadYaml(rebuiltContent)['proxies'] as List) n['name']
        ],
        ['¹^NodeB', '²^NodeA'],
      );
      final rebuiltCache =
          parseSubscriptionSourcesJsonStrict(await cacheFile.readAsString());
      expect(rebuiltCache.keys.toList(), [b, a]);

      await cacheFile.writeAsString('{}');
      await service.refreshSubscription(id);
      final refreshed = await profileFile.readAsString();
      expect(readManualNodeNames(refreshed), isEmpty);
      expect(savedProxyNodeNames(refreshed), ['¹^NodeB', '²^NodeA']);

      // A directory cannot be backed up as a file. Abort before any write.
      final backup = File('${profileFile.path}.bak');
      await backup.writeAsString('original backup');
      await cacheFile.delete();
      final blocked = await Directory(cacheFile.path).create();
      try {
        await expectLater(service.refreshSubscription(id),
            throwsA(isA<FileSystemException>()));
        expect(await backup.readAsString(), 'original backup');
        expect(await profileFile.readAsString(), refreshed);
      } finally {
        await blocked.delete();
      }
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

  test('deleted source must not transfer its rule to a different airport', () {
    const old = '''
proxies:
  - {name: ¹^HK, type: http, server: a.example, port: 80}
  - {name: ²^HK, type: http, server: b.example, port: 80}
  - {name: ³^Tokyo, type: http, server: c.example, port: 80}
proxy-groups: []
''';
    const fresh = '''
proxies:
  - {name: ¹^HK, type: http, server: b.example, port: 80}
  - {name: ²^Tokyo, type: http, server: c.example, port: 80}
''';

    String refresh(String rules) => buildSubscriptionConfig(old, fresh,
        previousConfig: old + rules,
        previousLinks: ['a', 'b', 'c'],
        links: ['b', 'c']);
    for (final rules in [
      "rules: ['DOMAIN,private.example,¹^HK', 'MATCH,DIRECT']",
      "sub-rules: {test: ['DOMAIN,private.example,¹^HK']}",
      "rules: [{mclash-disabled: 'DOMAIN,private.example,¹^HK'}]",
    ]) {
      expect(() => refresh(rules), throwsFormatException);
    }
    final updated = refresh("rules: ['DOMAIN,private.example,²^HK']");
    expect(loadYaml(updated)['rules'], ['DOMAIN,private.example,¹^HK']);
  });
}
