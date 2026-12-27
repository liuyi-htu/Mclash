import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/models.dart';
import 'package:mclash/windows_proxy_platform_service.dart';
import 'package:yaml/yaml.dart';

void main() {
  late Directory temporaryDirectory;
  late WindowsProxyPlatformService service;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'mclash-network-mode-',
    );
    service = WindowsProxyPlatformService(
        dataDir: temporaryDirectory.path,
        serviceProcessRunner: (_, args) async =>
            ProcessResult(1, 0, '{"state":"stopped"}', ''));
  });

  tearDown(() => temporaryDirectory.delete(recursive: true));

  test('generates TUN by default and preserves an explicit system proxy choice',
      () async {
    final config = File('${temporaryDirectory.path}\\config.yaml');
    await config.writeAsString('''
mixed-port: 7890
dns:
  enable: true
  ipv6: true
rules:
  - MATCH,DIRECT
''');

    expect(await service.getNetworkMode(), NetworkMode.tun);
    expect(await service.getIpv6Enabled(), isFalse);
    expect(await service.getBypassLanEnabled(), isTrue);

    await service.setBypassLanEnabled(true);
    expect(await service.getNetworkMode(), NetworkMode.tun);
    var yaml = loadYaml(await config.readAsString()) as YamlMap;
    expect(yaml['tun']['enable'], isTrue);
    expect(yaml['tun']['stack'], 'mixed');
    expect(yaml['tun']['auto-route'], isTrue);
    expect(yaml['tun']['auto-detect-interface'], isTrue);
    expect(yaml['tun']['route-exclude-address'], <String>[
      '10.0.0.0/8',
      '172.16.0.0/12',
      '192.168.0.0/16',
      '169.254.0.0/16',
      'fc00::/7',
      'fe80::/10',
    ]);
    expect(yaml['ipv6'], isFalse);
    expect(yaml['dns']['ipv6'], isFalse);

    await service.setIpv6Enabled(true);
    await service.setBypassLanEnabled(false);
    await service.setNetworkMode(NetworkMode.proxy);
    expect(await service.getNetworkMode(), NetworkMode.proxy);
    expect(await service.getIpv6Enabled(), isTrue);
    expect(await service.getBypassLanEnabled(), isFalse);
    yaml = loadYaml(await config.readAsString()) as YamlMap;
    expect(yaml['tun']['enable'], isFalse);
    expect(yaml['tun']['route-exclude-address'], isEmpty);
    expect(yaml['ipv6'], isTrue);
    expect(yaml['dns']['ipv6'], isTrue);
    final reopened =
        WindowsProxyPlatformService(dataDir: temporaryDirectory.path);
    expect(await reopened.getNetworkMode(), NetworkMode.proxy);
  });

  test(
    'uses the clean active profile and preserves custom tun settings',
    () async {
      final profiles = Directory('${temporaryDirectory.path}\\profiles');
      await profiles.create(recursive: true);
      final profile = File('${profiles.path}\\work.yaml');
      const source = '''
mixed-port: 7890
tun:
  enable: false
  stack: system
  strict-route: true
rules:
  - MATCH,DIRECT
''';
      await profile.writeAsString(source);
      await File('${temporaryDirectory.path}\\state.json').writeAsString(
        jsonEncode(<String, dynamic>{'activeProfile': 'work.yaml'}),
      );

      await service.setNetworkMode(NetworkMode.tun);

      expect(await profile.readAsString(), source);
      final runtime = loadYaml(
        await File(
          '${temporaryDirectory.path}\\config.yaml',
        ).readAsString(),
      ) as YamlMap;
      expect(runtime['tun']['enable'], isTrue);
      expect(runtime['tun']['stack'], 'system');
      expect(runtime['tun']['strict-route'], isTrue);
      expect(runtime['tun']['auto-route'], isTrue);
    },
  );

  test('supports YAML anchors and aliases in mihomo profiles', () async {
    final profiles = Directory('${temporaryDirectory.path}\\profiles');
    await profiles.create(recursive: true);
    final profile = File('${profiles.path}\\anchored.yaml');
    const source = '''
# Mclash 全局链路: {"front":["wap"]}
# Mclash 节点链路: {"JP":"wap"}
# Mclash 国内正则: "北京"
# Mclash 代理组正则: {"测速":"^JP"}
proxy-groups: [{name: 测速, type: select, proxies: [DIRECT]}]
mixed-port: 7890
dns:
  enable: true
  ipv6: true
  nameserver: &cn_doh
    - https://doh.pub/dns-query
    - https://dns.alidns.com/dns-query
  nameserver-policy:
    geosite:cn: *cn_doh
tun:
  enable: false
rules:
  - MATCH,DIRECT
''';
    await profile.writeAsString(source);
    await File('${temporaryDirectory.path}\\state.json').writeAsString(
      jsonEncode(<String, dynamic>{'activeProfile': 'anchored.yaml'}),
    );

    await service.setNetworkMode(NetworkMode.tun);

    expect(await profile.readAsString(), source);
    final runtimeContent = await File(
      '${temporaryDirectory.path}\\config.yaml',
    ).readAsString();
    expect(runtimeContent.split('\n').where((line) => line.startsWith('#')),
        ['# Mclash VMess HTTP/WS Host: ""']);
    final runtime = loadYaml(runtimeContent) as YamlMap;
    expect(runtime['dns']['nameserver-policy']['geosite:cn'], <String>[
      'https://doh.pub/dns-query',
      'https://dns.alidns.com/dns-query',
    ]);
    expect(runtime['dns']['ipv6'], isFalse);
    expect(runtime['tun']['enable'], isTrue);
  });

  test('lists only YAML profiles and rejects JSON selection', () async {
    final profiles = Directory('${temporaryDirectory.path}\\profiles');
    await profiles.create(recursive: true);
    await File(
      '${profiles.path}\\clash.yaml',
    ).writeAsString('mixed-port: 7890\nrules:\n  - MATCH,DIRECT\n');
    await File(
      '${profiles.path}\\unsupported.json',
    ).writeAsString('{"inbounds":[],"outbounds":[{"type":"direct"}]}');
    await File('${temporaryDirectory.path}\\state.json').writeAsString(
      jsonEncode(<String, dynamic>{
        'profileNames': <String, String>{
          'clash.yaml': 'mihomo 配置',
          'unsupported.json': 'JSON 配置',
        },
      }),
    );

    expect((await service.getConfigs()).map((item) => item.id), <String>[
      'clash.yaml',
    ]);

    expect(await File('${profiles.path}\\unsupported.json').exists(), isTrue);
    await expectLater(
        service.selectConfig('unsupported.json'), throwsArgumentError);
  });
}
