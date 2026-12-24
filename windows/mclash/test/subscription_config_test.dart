import 'package:mclash/config_management.dart';
import 'package:mclash/config_rule.dart';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/subscription_config.dart';
import 'package:mclash/subscription_filter.dart';
import 'package:mclash/subscription_host.dart';
import 'subscription_host_test.dart' show hostSource;
import 'package:yaml/yaml.dart';

void main() {
  test('attaching an airport keeps local nodes, providers and rules on refresh',
      () {
    const local = """
proxies: [{name: Local, type: http, server: local.example, port: 80}]
proxy-providers: {Own: {type: file, path: ./own.yaml}}
proxy-groups: [{name: Select, type: select, use: [Own], proxies: [Local]}]
rules: ['MATCH,Select']
""";
    const source =
        'proxies: [{name: Remote, type: http, server: remote.example, port: 80}]';
    final saved = buildSubscriptionConfig(local, source,
        previousConfig: local, retainExistingNodes: true);
    final refreshed = buildSubscriptionConfig(
        local, source.replaceFirst('Remote', 'New'),
        previousConfig: saved);
    final original = loadYaml(local) as YamlMap;
    for (final (content, airportNode) in [
      (saved, 'Remote'),
      (refreshed, 'New')
    ]) {
      final config = loadYaml(content) as YamlMap;
      expect(config['proxy-providers'], original['proxy-providers']);
      expect(config['proxy-groups'], original['proxy-groups']);
      expect(config['rules'], original['rules']);
      expect((config['proxies'] as List).map((node) => node['name']),
          ['Local', airportNode]);
    }
  });

  test('extracts original nodes before local overrides', () {
    const source = """
proxies:
  - {name: Entry, type: http, server: entry.example, port: 80, dialer-proxy: Airport, udp: true, custom: {value: [1, false]}}
  - {name: Exit, type: vmess, server: exit.example, network: ws, dialer-proxy: Entry, ws-opts: {headers: {Host: original.example}}}
proxy-groups: [{name: Airport, type: select, proxies: [Entry]}, {name: Entry, type: select, proxies: [DIRECT]}]
dns: {enable: false}
rules: ['MATCH,Airport']
rule-providers: {remote: {type: http}}
""";
    final original = loadYaml(source)['proxies'] as List;
    final expected = [
      Map.of(original[0] as Map)..remove('dialer-proxy'),
      original[1],
    ];
    final raw = mergeSubscriptionSources([source]);
    expect(loadYaml(raw), {'proxies': expected});
    expect(mergeSubscriptionSources([raw]), raw);
    final merged =
        loadYaml(mergeSubscriptionSources([source, source]))['proxies'];
    expect(merged[0]['dialer-proxy'], isNull);
    expect(merged[1]['dialer-proxy'], '¹^Entry');
    expect(merged[3]['dialer-proxy'], '²^Entry');
    final template =
        File('../../assets/default-config.yaml').readAsStringSync();
    final result = loadYaml(buildSubscriptionConfig(
        '# Mclash HTTP/WS Host: "override.example"\n$template', source));
    expect(result['proxies'][0], expected[0]);
    expect(result['proxies'][1]['dialer-proxy'], 'Entry');
    expect(
        result['proxies'][1]['ws-opts']['headers']['Host'], 'override.example');
    expect(result['dns'], loadYaml(template)['dns']);
    expect(result['rules'], loadYaml(template)['rules']);
  });

  test('merge preserves nested options and remaps duplicate node dialers', () {
    final merged = mergeSubscriptionSources([
      'proxies: [{name: Same, type: http}, {name: "Same (订阅 2)", type: http}]',
      'proxies: [{name: Same, type: vmess, ws-opts: {headers: {Host: example.org}}}, {name: Child, type: http, dialer-proxy: Same}]',
    ]);
    final nodes = loadYaml(merged)['proxies'];
    expect(nodes.map((node) => node['name']).toList(),
        ['¹^Same', '¹^Same (订阅 2)', '²^Same', '²^Child']);
    expect(nodes.last['dialer-proxy'], '²^Same');
    expect(nodes[2]['ws-opts']['headers']['Host'], 'example.org');
  });
  test('airport prefix migration and reorder keep existing references', () {
    const linkA = 'https://example.org/a';
    const linkB = 'https://example.org/b';
    const previous = r'''
# Mclash 代理组正则: {"First":"^¹\\^"}
# Mclash 手动节点: ["1-Manual"]
# Mclash 节点链路: {"1-Same":"2-Same"}
proxies:
  - {name: 1-Manual, type: http, dialer-proxy: 1-Same}
  - {name: 1-Same, type: http, server: a.example}
  - {name: 2-Same, type: http, server: b.example}
proxy-groups: [{name: Select, type: select, proxies: [1-Same, 2-Same, 1-Manual]}, {name: First, type: select, proxies: []}]
rules: ['DOMAIN,test.example,1-Same']
sub-rules: {custom: ['MATCH,2-Same']}
''';
    const a = 'proxies: [{name: Same, type: http, server: a.example}]';
    const b = 'proxies: [{name: Same, type: http, server: b.example}]';
    final template =
        File('../../assets/default-config.yaml').readAsStringSync();
    final reordered = buildSubscriptionConfig(
        template, mergeSubscriptionSources([b, a]),
        previousConfig: previous,
        previousLinks: [linkA, linkB],
        links: [linkB, linkA]);
    final restored = buildSubscriptionConfig(
        template, mergeSubscriptionSources([a, b]),
        previousConfig: reordered,
        previousLinks: [linkB, linkA],
        links: [linkA, linkB]);
    for (final (yaml, left, right) in [
      (reordered, '²^Same', '¹^Same'),
      (restored, '¹^Same', '²^Same')
    ]) {
      final config = loadYaml(yaml);
      final nodes = {for (final node in config['proxies']) node['name']: node};
      final groups = {
        for (final group in config['proxy-groups']) group['name']: group
      };
      expect(groups['First']['proxies'], ['¹^Same']);
      expect(groups['Select']['proxies'], [left, right, '1-Manual']);
      expect(config['rules'], ['DOMAIN,test.example,$left']);
      expect(config['sub-rules']['custom'], ['MATCH,$right']);
      expect(nodes['1-Manual']['dialer-proxy'], left);
      expect(nodes[left]['dialer-proxy'], right);
      expect(nodes[left]['server'], 'a.example');
    }
    final ten = loadYaml(mergeSubscriptionSources(List.filled(10, a)));
    expect(ten['proxies'].last['name'], '¹⁰^Same');
  });

  test('merge rejects empty or malformed sources', () {
    for (final invalid in [
      'proxies: []',
      'proxies: [{name: A}]',
      'proxies: [{name: A, type: http}, {name: A, type: http}]'
    ]) {
      expect(
          () => mergeSubscriptionSources(
              ['proxies: [{name: Good, type: http}]', invalid]),
          throwsFormatException);
    }
  });

  final template = File('../../assets/default-config.yaml').readAsStringSync();
  const subscription = '''
proxies:
  - {name: 上海专线, type: ss, server: sh.example, port: 443, cipher: aes-128-gcm, password: "secret:#"}
  - {name: hk Premium, type: vmess, server: hk.example, port: 443, uuid: test, ws-opts: {headers: {Host: example.org}}}
  - {name: 美国, type: ss, server: us.example, port: 443, cipher: aes-128-gcm, password: secret}
rules: [MATCH,REJECT]
dns: {enable: false}
''';
  test(
      'refresh retains custom rules, manual groups, arbitrary filters and options',
      () {
    const previous = """
# Mclash 代理组正则: {"测速":"^JP"}
proxies: [{name: Old, type: http}, {name: Keep, type: http}]
proxy-groups:
  - {name: 手选, type: select, proxies: [Old, Keep]}
  - {name: 空组, type: select, proxies: [Old]}
  - {name: 测速, type: url-test, proxies: [Old], url: 'https://example.org', interval: 60, tolerance: 30}
  - {name: 总组, type: select, proxies: [手选, 测速]}
rules: ['DOMAIN-SUFFIX,example.org,总组', 'MATCH,DIRECT']
""";
    final text = buildSubscriptionConfig(template,
        'proxies: [{name: Keep, type: http}, {name: JP New, type: http}, {name: US New, type: http}]',
        previousConfig: previous);
    final config = loadYaml(text);
    expect(config['rules'], loadYaml(previous)['rules']);
    final groups = config['proxy-groups'];
    expect(groups.map((group) => group['name']).toList(),
        ['手选', '空组', '测速', '总组']);
    expect(groups[0]['proxies'], ['Keep']);
    expect(groups[1]['proxies'], ['DIRECT']);
    expect(groups[2]['proxies'], ['JP New']);
    expect(groups[2]['interval'], 60);
    expect(groups[2]['tolerance'], 30);
    expect(groups[3]['proxies'], ['手选', '测速']);
    expect(readSubscriptionFilters(text), {'测速': '^JP'});
  });
  test('subscription refresh retains DIRECT and off choices', () {
    const previous = """
# Mclash 代理组正则: {"Enabled":"JP","Disabled":"JP"}
# Mclash 代理组 DIRECT: {"Enabled":true,"Disabled":false}
proxies: [{name: JP, type: http}]
proxy-groups:
  - {name: Enabled, type: select, proxies: [DIRECT, JP]}
  - {name: Disabled, type: select, proxies: [JP]}
rules: ['MATCH,Enabled']
""";
    final result = buildSubscriptionConfig(
        template, 'proxies: [{name: JP2, type: http}]',
        previousConfig: previous);
    final groups = loadYaml(result)['proxy-groups'];
    expect(groups[0]['proxies'], ['DIRECT', 'JP2']);
    expect(groups[1]['proxies'], ['JP2']);
    expect(
        readGroupDirectOptions(result), {'Enabled': true, 'Disabled': false});
    expect(
        () => buildSubscriptionConfig(
            template, 'proxies: [{name: US, type: http}]',
            previousConfig: previous),
        throwsFormatException);
  });
  test('manual regional groups do not resume regex matching on refresh', () {
    const previous =
        '# Mclash 代理组正则: {}\nproxies: [{name: Keep, type: http}]\nproxy-groups: [{name: 🚀 国内, type: select, proxies: [Keep]}]\nrules: ["MATCH,🚀 国内"]';
    final config = loadYaml(buildSubscriptionConfig(template,
        'proxies: [{name: Keep, type: http}, {name: New, type: http}]',
        previousConfig: previous));
    expect(config['proxy-groups'][0]['proxies'], ['Keep']);
  });
  test('refresh retains optional rule order and enabled state', () {
    final initial = buildSubscriptionConfig(template, subscription);
    final rules = configRuleEntries(initial);
    const ads = 'RULE-SET,geosite-ads,REJECT';
    expect(rules.first.text, ads);
    expect(rules.first.enabled, isFalse);
    final github = rules
        .firstWhere((rule) => rule.text == 'RULE-SET,geosite-github,🌍 国外');
    rules.remove(github);
    rules[0] = const ConfigRule(ads);
    rules.insert(1, github);
    rules.insert(2, const ConfigRule('DOMAIN,custom.example,DIRECT'));
    final edited = updateConfigRules(initial, rules);
    final refreshed =
        buildSubscriptionConfig(template, subscription, previousConfig: edited);
    expect(loadYaml(refreshed)['rules'], loadYaml(edited)['rules']);
  });

  test('refresh keeps a disabled rule when its target disappears', () {
    const source = '''
proxies: [{name: Old, type: http, server: example.org, port: 80}]
proxy-groups: [{name: Custom, type: select, proxies: [Old]}]
rules:
  - DOMAIN,custom.example,DIRECT
  - mclash-disabled: DOMAIN,disabled.example,Old
  - MATCH,DIRECT
''';
    final refreshed =
        buildSubscriptionConfig(template, subscription, previousConfig: source);
    expect(loadYaml(refreshed)['rules'], loadYaml(source)['rules']);
  });

  test('refresh rejects a missing node still referenced by a rule', () {
    const previous =
        "# Mclash 代理组正则: {}\nproxies: [{name: Old, type: http}]\nproxy-groups: [{name: Custom, type: select, proxies: [Old]}]\nrules: ['IP-CIDR,1.1.1.0/24,Old,no-resolve,src']";
    expect(
        () => buildSubscriptionConfig(
            template, 'proxies: [{name: New, type: http}]',
            previousConfig: previous),
        throwsA(isA<FormatException>()
            .having((error) => error.message, 'message', contains('仍被规则引用'))));
  });
  test('refresh applies unified Host and retains other manual fields', () {
    const previous =
        '# Mclash 手动节点: ["Manual"]\n# Mclash HTTP/WS Host: "preset.example"\n# Mclash 节点链路: {"Manual":"KR New"}\nproxies: [{name: Manual, type: vmess, server: manual.example, port: 443, uuid: test, network: ws, dialer-proxy: KR, ws-opts: {headers: {Host: custom.example}}, udp: true}, {name: KR, type: http, server: old.example, port: 80}]\nproxy-groups: [{name: 🚀 国内, type: select, proxies: [DIRECT]}, {name: 🌍 国外, type: select, proxies: [KR]}]';
    const incoming =
        'proxies: [{name: Manual, type: http, server: overwritten.example, port: 80}, {name: KR, type: http, server: updated.example, port: 80}, {name: KR New, type: http, server: new.example, port: 80}]';
    final config = loadYaml(
        buildSubscriptionConfig(template, incoming, previousConfig: previous));
    final manual =
        config['proxies'].firstWhere((node) => node['name'] == 'Manual');
    expect(
        manual,
        loadYaml(previous.replaceFirst('custom.example', 'preset.example'))[
            'proxies'][0]);
    expect(
        config['proxies'].firstWhere((node) => node['name'] == 'KR')['server'],
        'updated.example');
  });
  test('embeds full nodes and keeps default routing and regional groups', () {
    final original = loadYaml(template);
    final result = buildSubscriptionConfig(template, subscription);
    final config = loadYaml(result);
    expect(config['proxy-providers'], isNull);
    expect(config['proxies'], loadYaml(subscription)['proxies']);
    expect(config['rules'], original['rules']);
    expect(config['dns'], original['dns']);
    expect(config['proxy-groups'][0]['proxies'],
        ['DIRECT', '上海专线', 'hk Premium', '美国']);
    expect(config['proxy-groups'][1]['proxies'], ['上海专线', 'hk Premium', '美国']);
    expect(readSubscriptionFilter(result, domesticGroup), isEmpty);
    expect(readSubscriptionFilter(result, foreignGroup), isEmpty);
    final groups = config['proxy-groups'] as List;
    for (final group in groups.take(2)) {
      expect(group['use'], isNull);
      expect(group['include-all-proxies'], isNull);
      expect(group['filter'], isNull);
    }
    expect(groups.skip(2).map((group) => group['name']),
        ['🧠 AI 服务', '✈️ Telegram', '🎬 YouTube']);
    expect(groups.skip(2).every((group) => group['mclash-disabled'] == true),
        isTrue);
    expect(result, isNot(contains('token=')));
    final collision = loadYaml(buildSubscriptionConfig(template,
        'proxies: [{name: 🎬 YouTube, type: http, server: example.org, port: 80}]'));
    expect(collision['proxies'].single['name'], '🎬 YouTube');
    expect(collision['proxy-groups'].map((group) => group['name']),
        isNot(contains('🎬 YouTube')));
  });
  test('unmatched regions retain usable DIRECT fallback', () {
    final config = loadYaml(editSubscriptionFilter(
        buildSubscriptionConfig(
            template, 'proxies: [{name: 美国, type: ss, server: us.example}]'),
        foreignGroup,
        'KR'));
    expect(config['proxy-groups'][1]['proxies'], ['DIRECT']);
  });
  test('refresh retains customized and blank filters from the subscription',
      () {
    final previous = editSubscriptionFilter(
        editSubscriptionFilter(buildSubscriptionConfig(template, subscription),
            domesticGroup, '广州'),
        foreignGroup,
        '');
    final config = loadYaml(buildSubscriptionConfig(template, subscription,
        previousConfig: previous));
    expect(
        readSubscriptionFilter(
            buildSubscriptionConfig(template, subscription,
                previousConfig: previous),
            domesticGroup),
        '广州');
    expect(config['proxy-groups'][1]['proxies'].length, 3);
    expect(config['proxy-groups'][0]['filter'], isNull);
  });
  test('refresh retains Host override and applies it only to VMess HTTP/WS',
      () {
    final previous = editSubscriptionHost(
        buildSubscriptionConfig(template, hostSource), 'new.example');
    final refreshed =
        buildSubscriptionConfig(template, hostSource, previousConfig: previous);
    final nodes = loadYaml(refreshed)['proxies'];
    expect(nodes[0]['http-opts']['headers']['Host'], ['new.example']);
    expect(nodes[1]['ws-opts']['headers']['Host'], 'new.example');
    expect(nodes[2]['ws-opts']['headers']['Host'], 'new.example');
    expect(nodes[3], loadYaml(hostSource)['proxies'][3]);
    expect(nodes[4], loadYaml(hostSource)['proxies'][4]);
    expect(readSubscriptionHost(refreshed), 'new.example');
  });
  test('rejects empty, provider-only, malformed and conflicting nodes', () {
    for (final source in [
      'proxies: []',
      'proxy-providers: {airport: {type: http}}',
      'proxies: [bad]',
      'proxies: [{name: DIRECT, type: ss}]',
      'proxies: [{name: duplicate, type: ss}, {name: duplicate, type: ss}]',
      'proxies: [',
    ]) {
      expect(() => buildSubscriptionConfig(template, source),
          throwsA(isA<Exception>()));
    }
  });
}
