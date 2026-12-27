import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/config_management.dart';
import 'package:mclash/config_management_page.dart';
import 'package:mclash/group_proxy_chain.dart';
import 'package:mclash/subscription_config.dart';
import 'package:mclash/proxy_chain.dart' show setProxyChainSet;
import 'package:yaml/yaml.dart';

const profile = '''
mclash-default-groups-version: 2
proxies:
- {name: 共享节点, type: socks5, server: 127.0.0.1, port: 4001}
- {name: 中转节点, type: socks5, server: 127.0.0.1, port: 4002}
proxy-groups:
- {name: 工作出口, type: select, proxies: [共享节点]}
- {name: 普通出口, type: select, proxies: [共享节点]}
- {name: 中转组, type: select, proxies: [中转节点]}
rules: ['MATCH,工作出口']
''';

void main() {
  test('group-scoped nodes are generated without changing shared nodes', () {
    final saved = profile.replaceFirst(
        'name: 工作出口,', 'name: 工作出口, $groupChainUpstreamKey: 中转组,');
    final runtime = loadYaml(applyGroupProxyChains(saved)) as Map;
    final groups = {
      for (final group in runtime['proxy-groups'] as List)
        group['name']: group as Map,
    };
    final nodes = {
      for (final node in runtime['proxies'] as List) node['name']: node as Map,
    };
    final alias = (groups['工作出口']!['proxies'] as List).single;
    expect(nodes[alias]!['dialer-proxy'], '中转组');
    expect(nodes[alias]!['server'], '127.0.0.1');
    expect(nodes['共享节点']!['dialer-proxy'], isNull);
    expect(groups['普通出口']!['proxies'], ['共享节点']);
    expect(groups['GLOBAL']!['proxies'], isNot(contains(alias)));
    expect(groups['工作出口']!.containsKey(groupChainUpstreamKey), isFalse);
    expect(applyGroupProxyChains(profile), profile);
  });

  test('group chaining overrides a saved node chain only in that group', () {
    final configured = profile.replaceFirst(
      'proxy-groups:',
      '- {name: 旧前置, type: socks5, server: 127.0.0.1, port: 4003}\n'
          'proxy-groups:',
    );
    final chainedGroup = configured.replaceFirst(
        'name: 工作出口,', 'name: 工作出口, $groupChainUpstreamKey: 中转组,');
    final saved = setProxyChainSet(chainedGroup, '1', ['旧前置'],
        prepend: true, targets: ['共享节点']);
    final runtime = loadYaml(applyGroupProxyChains(saved)) as Map;
    final nodes = {
      for (final node in runtime['proxies'] as List) node['name']: node as Map,
    };
    final groups = {
      for (final group in runtime['proxy-groups'] as List)
        group['name']: group as Map,
    };
    final alias = (groups['工作出口']!['proxies'] as List).single;
    expect(nodes[alias]!['dialer-proxy'], '中转组');
    expect(groups['普通出口']!['proxies'], ['共享节点']);
    expect(nodes['共享节点']!['dialer-proxy'], '旧前置');
  });

  test('provider-backed group inherits the override only in its own provider',
      () {
    const content = '''
proxy-groups:
- name: 独立出口
  type: select
  use: [机场]
  mclash-chain-upstream: 中转
- {name: 其他出口, type: select, include-all-providers: true}
proxies:
- {name: 中转, type: socks5, server: 127.0.0.1, port: 4002}
proxy-providers:
  机场:
    type: http
    url: https://example.test/proxies
    path: proxies/original.yaml
    override: {udp: true}
''';
    final runtime = loadYaml(applyGroupProxyChains(content));
    final providers = runtime['proxy-providers'] as Map;
    final groups = runtime['proxy-groups'] as List;
    final alias = (groups.first['use'] as List).single;
    expect(providers['机场']['override'], {'udp': true});
    expect(providers[alias]['override'], {'udp': true, 'dialer-proxy': '中转'});
    expect(providers[alias]['path'], isNot('proxies/original.yaml'));
    expect(groups[1]['use'], ['机场']);
  });

  test('rejects a selected front group that reaches the chained group', () {
    final cyclic = profile
        .replaceFirst('name: 工作出口,', 'name: 工作出口, $groupChainUpstreamKey: 中转组,')
        .replaceFirst('proxies: [中转节点]', 'proxies: [工作出口]');
    expect(() => applyGroupProxyChains(cyclic), throwsFormatException);
  });

  test('renaming a front group updates saved references', () {
    final saved = profile.replaceFirst(
        'name: 工作出口,', 'name: 工作出口, $groupChainUpstreamKey: 中转组,');
    final group = configGroups(saved).singleWhere((g) => g['name'] == '中转组');
    final renamed = updateConfigGroup(
      saved,
      {...group, 'name': '新中转组'},
      oldName: '中转组',
    );
    expect(configGroups(renamed).first[groupChainUpstreamKey], '新中转组');
    expect(() => deleteConfigGroup(renamed, '新中转组'), throwsFormatException);
  });

  test('refresh keeps the chain and rejects a missing front node', () {
    final saved = profile.replaceFirst(
        'name: 工作出口,', 'name: 工作出口, $groupChainUpstreamKey: 中转节点,');
    const renewed = '''
proxies:
- {name: 共享节点, type: socks5, server: 127.0.0.1, port: 4011}
- {name: 中转节点, type: socks5, server: 127.0.0.1, port: 4012}
''';
    final rebuilt =
        buildSubscriptionConfig(profile, renewed, previousConfig: saved);
    expect(configGroups(rebuilt).first[groupChainUpstreamKey], '中转节点');
    final runtime = loadYaml(applyGroupProxyChains(rebuilt));
    final aliases = (runtime['proxies'] as List)
        .where((node) => node['dialer-proxy'] == '中转节点');
    expect(aliases.single['port'], 4011);
    final missingFront = renewed.split('\n').take(2).join('\n');
    expect(
        () => buildSubscriptionConfig(profile, missingFront,
            previousConfig: saved),
        throwsFormatException);
  });

  testWidgets('group editor defaults off and saves only a selected front proxy',
      (tester) async {
    String? saved;
    await tester.pumpWidget(MaterialApp(
      home: ConfigManagementPage(
        mode: ConfigManagementMode.groups,
        content: profile,
        onSave: (content) async => saved = content,
      ),
    ));
    await tester.tap(find.text('工作出口'));
    await tester.pumpAndSettle();
    expect(find.text('前置代理'), findsNothing);
    final chainField = find.byType(DropdownButtonFormField<bool>);
    await tester.tap(chainField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('on').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('前置代理'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    expect(find.text('请选择有效的前置代理'), findsOneWidget);
    final upstreamField = find.byKey(const ValueKey('group-chain-upstream'));
    await tester.ensureVisible(upstreamField);
    await tester.tap(upstreamField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('中转组').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(configGroups(saved!).first[groupChainUpstreamKey], '中转组');
    expect(configGroups(saved!).first['proxies'], ['共享节点']);

    await tester.tap(find.text('工作出口'));
    await tester.pumpAndSettle();
    await tester.tap(chainField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('off').hitTestable().last);
    await tester.pumpAndSettle();
    expect(find.text('前置代理'), findsNothing);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(
        configGroups(saved!).first.containsKey(groupChainUpstreamKey), isFalse);
  });
}
