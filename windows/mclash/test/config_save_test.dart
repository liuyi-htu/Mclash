import 'package:mclash/subscription_host.dart';
import 'package:mclash/core_connection_settings.dart';
import 'package:mclash/config_management.dart';
import 'package:mclash/config_rule.dart';
import 'package:mclash/dns_management.dart';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/windows_proxy_platform_service.dart';
import 'package:mclash/models.dart';
import 'package:mclash/proxy_group_icon_config.dart';
import 'package:yaml/yaml.dart';

void main() {
  late Directory dir;
  late File profile;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('config-save-');
    profile = File('${dir.path}\\profiles\\test.yaml');
    await profile.parent.create(recursive: true);
    await profile.writeAsString('rules: [MATCH,DIRECT]\n');
  });
  tearDown(() async {
    // Windows separators are literal filename characters on Linux.
    for (final entry in dir.parent.listSync()) {
      if (entry.path.startsWith('${dir.path}\\')) {
        await entry.delete(recursive: true);
      }
    }
    await dir.delete(recursive: true);
  });
  test('invalid YAML never overwrites an inactive profile', () async {
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, args) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
    final before = await profile.readAsString();
    await expectLater(
        service.saveConfigContent(id: 'test.yaml', content: 'rules: ['),
        throwsA(isA<Exception>()));
    expect(await profile.readAsString(), before);
  });
  for (final runtimeStillBelongsToDeletedProfile in [false, true]) {
    test(
        'deleting a profile removes its icon and config artifacts '
        '(runtime still owned: $runtimeStillBelongsToDeletedProfile)',
        () async {
      final deleted = File('${dir.path}\\profiles\\old.yaml');
      final cache = File('${deleted.path}.subscriptions.json');
      final runtime = File('${dir.path}\\config.yaml');
      final keepBackup = File('${profile.path}.bak');
      const icon = 'data:image/svg+xml;base64,PHN2Zy8+';
      const deletedConfig = """
proxy-groups:
  - {name: Same, type: select, proxies: [DIRECT], icon: '$icon'}
rules: ['MATCH,Same']
""";
      const survivor = """
proxy-groups:
  - {name: Same, type: select, proxies: [DIRECT]}
rules: ['MATCH,Same']
""";
      final leftovers = [
        for (final file in [deleted, cache, runtime])
          for (final suffix in ['.bak', '.tmp']) File(file.path + suffix),
      ];
      for (final file in [deleted, cache, ...leftovers]) {
        await file.writeAsString(deletedConfig);
      }
      await profile.writeAsString(survivor);
      await keepBackup.writeAsString(survivor);
      await runtime.writeAsString(
          runtimeStillBelongsToDeletedProfile ? deletedConfig : survivor);
      final settings = File('${dir.path}\\settings.json');
      await settings.writeAsString('{"activeProfile":"test.yaml",'
          '"activeMihomoProfile":"${runtimeStillBelongsToDeletedProfile ? 'old.yaml' : 'test.yaml'}",'
          '"profileNames":{"test.yaml":"Keep","old.yaml":"Delete"}}');
      final service = WindowsProxyPlatformService(
          dataDir: dir.path,
          serviceProcessRunner: (_, args) async =>
              ProcessResult(1, 0, '{"state":"stopped"}', ''));

      await service.deleteConfig('old.yaml');

      for (final file in [deleted, cache, ...leftovers]) {
        expect(await file.exists(), isFalse, reason: file.path);
      }
      expect(await runtime.readAsString(), isNot(contains(icon)));
      expect(await runtime.readAsString(), contains('Same'));
      expect(await service.getRuntimeConfigContent(), isNot(contains(icon)));
      expect(await profile.readAsString(), survivor);
      expect(await keepBackup.readAsString(), survivor);
      final state = loadYaml(await settings.readAsString()) as Map;
      expect(state['activeMihomoProfile'], 'test.yaml');
      expect((state['profileNames'] as Map).containsKey('old.yaml'), isFalse);
    });
  }

  test('core rejection leaves original file intact', () async {
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, args) async => args.first == 'status-json'
            ? ProcessResult(1, 0, '{"state":"stopped"}', '')
            : ProcessResult(1, 1, '', 'invalid rule'));
    final before = await profile.readAsString();
    await expectLater(
        service.saveConfigContent(id: 'test.yaml', content: 'rules: [bad]\n'),
        throwsFormatException);
    expect(await profile.readAsString(), before);
  });
  test('successful validation replaces profile and preserves backup', () async {
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, args) async {
          if (args.first == 'status-json') {
            return ProcessResult(1, 0, '{"state":"stopped"}', '');
          }
          expect(args.first, '-t');
          expect(await File(args.last).exists(), isTrue);
          return ProcessResult(1, 0, 'configuration test successful', '');
        });
    final before = await profile.readAsString();
    await service.saveConfigContent(id: 'test.yaml', content: 'rules: []\n');
    expect(await profile.readAsString(), 'rules: []\n');
    expect(await File('${profile.path}.bak').readAsString(), before);
  });
  test(
      'DNS save synchronizes the active runtime file and preserves controlled IPv6',
      () async {
    await File('${dir.path}\\settings.json').writeAsString(
        '{"activeProfile":"test.yaml","profileNames":{"test.yaml":"Airport"}}');
    await profile
        .writeAsString('dns: {ipv6: true, nameserver: [1.1.1.1]}\nrules: []\n');
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, args) async => args.first == 'status-json'
          ? ProcessResult(1, 0, '{"state":"stopped"}', '')
          : ProcessResult(1, 0, 'configuration test successful', ''),
    );
    final runtimeBefore = await service.getRuntimeConfigContent();
    expect(loadYaml(configDnsText(runtimeBefore)).containsKey('ipv6'), false);
    await service.saveConfigContent(
        id: 'test.yaml',
        content: updateConfigDns(
            await profile.readAsString(), 'nameserver: [8.8.8.8]'));
    final persisted =
        loadYaml(await File('${dir.path}\\config.yaml').readAsString());
    final runtimeAfter = loadYaml(await service.getRuntimeConfigContent());
    expect(persisted['dns'], runtimeAfter['dns']);
    expect(persisted['dns']['nameserver'], ['8.8.8.8']);
    expect(persisted['dns']['ipv6'], false);
    expect(loadYaml(await profile.readAsString())['dns']['ipv6'], true);
  });
  test('saving a second icon and toggling it updates the next runtime',
      () async {
    const firstIcon = 'https://example.test/first.svg';
    final secondIcon = 'data:image/png;base64,${'AB+c/123' * 17000}';
    await File('${dir.path}\\settings.json')
        .writeAsString('{"activeProfile":"test.yaml"}');
    await profile.writeAsString('''
proxy-groups:
  - {name: First, type: select, proxies: [DIRECT], icon: $firstIcon}
  - name: Second
    type: select
    proxies: [DIRECT]
rules: ['MATCH,Second']
''');
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, args) async => args.first == 'status-json'
          ? ProcessResult(1, 0, '{"state":"stopped"}', '')
          : ProcessResult(1, 0, 'configuration test successful', ''),
    );
    for (final enabled in [true, false, true]) {
      final next = writeProxyGroupIcon(
          await profile.readAsString(), 'Second', secondIcon,
          position: GroupIconPosition.right, enabled: enabled);
      await service.saveConfigContent(id: 'test.yaml', content: next);
      final runtime = await service.getRuntimeConfigContent();
      final groups = configGroups(runtime);
      expect(groups.first['icon'], firstIcon);
      expect(groups.last['icon'], enabled ? secondIcon : null);
      expect(readProxyGroupIconSettings(runtime)['Second'], (
        source: secondIcon,
        position: GroupIconPosition.right,
        enabled: enabled
      ));
    }
  });

  test('runtime only exports enabled groups and keeps regional groups',
      () async {
    await File('${dir.path}\\settings.json').writeAsString(
      '{"activeProfile":"test.yaml","profileNames":{"test.yaml":"Airport"}}',
    );
    await profile.writeAsString("""
mclash-default-groups-version: 1
proxy-groups:
- {name: 🚀 国内, type: select, proxies: [DIRECT], mclash-disabled: true}
- {name: 🌍 国外, type: select, proxies: [DIRECT]}
- {name: AI 服务, type: select, proxies: [🌍 国外], mclash-disabled: true}
- {name: YouTube, type: select, proxies: [🌍 国外]}
- {name: Telegram, type: select, proxies: [🌍 国外], mclash-disabled: true}
rules: ['MATCH,🌍 国外']
""");
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, __) async =>
          ProcessResult(1, 0, '{"state":"stopped"}', ''),
    );
    final runtime = loadYaml(await service.getRuntimeConfigContent()) as Map;
    final groups = runtime['proxy-groups'] as List;
    expect(groups.map((group) => group['name']), ['🚀 国内', '🌍 国外', 'YouTube']);
    expect(
        groups.any((group) => group.containsKey('mclash-disabled')), isFalse);
    expect(runtime.containsKey('mclash-default-groups-version'), isFalse);
    expect(runtime['rules'], ['MATCH,🌍 国外']);
    expect(configGroups(await profile.readAsString()), hasLength(5));
  });

  test('saving rule switches preserves the running snapshot until next start',
      () async {
    await File('${dir.path}\\settings.json').writeAsString(
        '{"activeProfile":"test.yaml","profileNames":{"test.yaml":"Airport"}}');
    const source =
        'rules:\n  - GEOSITE,category-ads-all,REJECT\n  - MATCH,DIRECT\n';
    await profile.writeAsString(source);
    final runtime = File('${dir.path}\\config.yaml');
    await runtime.writeAsString(source);

    var running = true;
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, args) async {
        if (args.first == 'status-json') {
          final state = running ? 'running' : 'stopped';
          return ProcessResult(1, 0, '{"state":"$state"}', '');
        }
        expect(args.first, '-t');
        expect(loadYaml(await File(args.last).readAsString())['rules'],
            ['MATCH,DIRECT']);
        return ProcessResult(1, 0, '', '');
      },
    );
    final disabled = updateConfigRules(source, const [
      ConfigRule('GEOSITE,category-ads-all,REJECT', enabled: false),
      ConfigRule('MATCH,DIRECT'),
    ]);
    await service.saveConfigContent(id: 'test.yaml', content: disabled);
    expect(
        configRuleEntries(await profile.readAsString()).first.enabled, false);
    expect(await runtime.readAsString(), source);
    expect(await service.getRuntimeConfigContent(), source);

    running = false;
    final preview = await service.getRuntimeConfigContent();
    expect(loadYaml(preview)['rules'], ['MATCH,DIRECT']);
  });

  test('running service saves edits without altering actual runtime content',
      () async {
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, args) async =>
            ProcessResult(1, 0, '{"state":"running"}', ''));
    await File('${dir.path}\\config.yaml').writeAsString('mixed-port: 7890\n');
    expect(await service.getRuntimeConfigContent(), 'mixed-port: 7890\n');
    await service.saveConfigContent(id: 'test.yaml', content: 'rules: []');
    expect(await profile.readAsString(), 'rules: []');
    expect(await service.getRuntimeConfigContent(), 'mixed-port: 7890\n');
  });
  test(
      'stopped runtime view previews the active profile instead of a stale file',
      () async {
    await profile.writeAsString('mixed-port: 1234\nrules: []\n');
    await File('${dir.path}\\settings.json').writeAsString(
        '{"activeProfile":"test.yaml","profileNames":{"test.yaml":"Airport"}}');
    await File('${dir.path}\\config.yaml')
        .writeAsString('mixed-port: 5678\nrules: []\n');
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, args) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
    final content = await service.getRuntimeConfigContent();
    expect(content.split('\n').first, '# Mclash VMess HTTP/WS Host: ""');
    expect(loadYaml(content)['mixed-port'], 1234);
    expect(await File('${dir.path}\\config.yaml').readAsString(),
        contains('5678'));
  });
  for (final aliases in [false, true]) {
    test('saved core connection replaces redundant ports, aliases=$aliases',
        () async {
      final config = File('${dir.path}\\config.yaml');
      await config.writeAsString(
          'port: 8080\nsocks-port: 8080\n${aliases ? "custom: &dns {ipv6: true}\ndns: *dns\n" : ""}');
      final service = WindowsProxyPlatformService(
          dataDir: dir.path,
          serviceProcessRunner: (_, __) async =>
              ProcessResult(1, 0, '{"state":"stopped"}', ''));
      expect((await service.getCoreConnectionSettings()).mixedPort, 8080);
      await service.saveCoreConnectionSettings(const CoreConnectionSettings(
          controller: '[::]:9191', secret: "test:#' key", mixedPort: 8080));
      final runtime = loadYaml(await config.readAsString());
      expect(runtime['mixed-port'], 8080);
      expect(runtime['external-controller'], '[::]:9191');
      expect(runtime['secret'], "test:#' key");
      expect(runtime.containsKey('port'), false);
      expect(runtime.containsKey('socks-port'), false);
    });
  }

  test('saving removes optional path slash escapes in source and runtime',
      () async {
    await File('${dir.path}\\settings.json')
        .writeAsString('{"activeProfile":"test.yaml"}');
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, __) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
    const content =
        r'proxies: [{name: A, type: vmess, http-opts: {path: ["\/"]}}]';
    await service.saveConfigContent(id: 'test.yaml', content: content);
    final saved = await profile.readAsString();
    expect(saved, contains('path: ["/"]'));
    expect(loadYaml(saved), loadYaml(content));
    expect(await service.getRuntimeConfigContent(), isNot(contains(r'\/')));
  });
  test('saved Host is the first line in editable and running configurations',
      () async {
    await File('${dir.path}\\settings.json')
        .writeAsString('{"activeProfile":"test.yaml"}');
    var running = false;
    final service = WindowsProxyPlatformService(
      dataDir: dir.path,
      serviceProcessRunner: (_, args) async => ProcessResult(
          1, 0, running ? '{"state":"running"}' : '{"state":"stopped"}', ''),
    );
    final content = editSubscriptionHost(
        'proxies: [{name: A, type: vmess, network: ws}]\nrules: [MATCH,DIRECT]\n',
        'front.example');
    await service.saveConfigContent(
        id: 'test.yaml', content: '# Note\n$content');
    const expected = '# Mclash VMess HTTP/WS Host: "front.example"';
    expect((await profile.readAsLines()).first, expected);
    running = true;
    final runtime = await service.getRuntimeConfigContent();
    expect(
        runtime.split('\n').where((line) => line.startsWith('#')), [expected]);
    expect(loadYaml(runtime)['proxies'][0]['ws-opts']['headers']['Host'],
        'front.example');
  });

  test('runtime removes YAML comments without changing string values',
      () async {
    final config = File('${dir.path}\\config.yaml');
    await config.writeAsString(
        '# Remove me\ncustom:\n  secret: nested # remove inline comment\n'
        '  description: |-\n    # string content\nsecret: old\nexternal-ui-url: https://example.com/ui.zip\nexternal-ui-name: remote\n');
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, args) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
    await service.setNetworkMode(NetworkMode.proxy);
    final content = await config.readAsString();
    final yaml = loadYaml(content);
    expect(yaml['custom']['secret'], 'nested');
    expect(yaml['secret'], '');
    expect(yaml['external-controller'], '127.0.0.1:9090');
    expect(yaml['mixed-port'], 7890);
    expect(yaml['external-ui'], '${dir.path}\\dashboard');
    expect(yaml.containsKey('external-ui-url'), isFalse);
    expect(yaml.containsKey('external-ui-name'), isFalse);
    expect(yaml['custom']['description'], '# string content');
    expect(content.split('\n').where((line) => line.startsWith('#')),
        ['# Mclash VMess HTTP/WS Host: ""']);
    expect(content, isNot(contains('remove inline comment')));
  });

  test('runtime keeps an explicitly configured HTTP or mixed port', () async {
    final config = File('${dir.path}\\config.yaml');
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, __) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
    for (final key in ['port', 'mixed-port']) {
      await config.writeAsString('$key: 17900\n');
      await service.setNetworkMode(NetworkMode.proxy);
      final runtime = loadYaml(await config.readAsString());
      expect(runtime[key], 17900);
      expect(runtime['mixed-port'], key == 'mixed-port' ? 17900 : isNull);
      expect(
          (await service.getRunningCoreConnectionSettings()).mixedPort, 17900);
    }
  });

  test(
      'runtime injects default geox-url when missing and filters disabled rule-providers',
      () async {
    final config = File('${dir.path}\\config.yaml');
    final service = WindowsProxyPlatformService(
        dataDir: dir.path,
        serviceProcessRunner: (_, __) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
    await config.writeAsString('''
rule-providers:
  active:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/a.mrs
  disabled:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/b.mrs
    mclash-disabled: true
rules: ['RULE-SET,active,DIRECT', 'MATCH,DIRECT']
''');
    await service.setNetworkMode(NetworkMode.proxy);
    final runtime = loadYaml(await config.readAsString());
    expect((runtime['rule-providers'] as Map).keys, ['active']);
    expect(runtime['geox-url']['geoip'],
        'https://v6.gh-proxy.org/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.dat');
    expect(runtime['geox-url']['geosite'],
        'https://v6.gh-proxy.org/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat');
    expect(runtime['geox-url']['mmdb'],
        'https://v6.gh-proxy.org/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/country.mmdb');

    await config.writeAsString('''
geox-url:
  geoip: https://custom.example/geoip.dat
rules: [MATCH,DIRECT]
''');
    await service.setNetworkMode(NetworkMode.proxy);
    final customRuntime = loadYaml(await config.readAsString());
    expect(customRuntime['geox-url'],
        {'geoip': 'https://custom.example/geoip.dat'});
  });
}
