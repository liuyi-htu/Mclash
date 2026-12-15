import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/config_management.dart';
import 'package:mclash/group_ip_filter.dart';
import 'package:mclash/manual_node_edit.dart';
import 'package:mclash/subscription_filter.dart';
import 'package:mclash/subscription_config.dart';

void main() {
  test('IP options match literal addresses and Port matches any selected port',
      () {
    expect(groupIpFilterLabels.values.toList(),
        ['off', 'v4', 'v6', 'port', 'xxx.*']);
    expect(readGroupFilterPorts('port80'), {80});
    expect(parseGroupFilterPorts('1, 443，65535, 443'), {1, 443, 65535});
    for (final invalid in ['', '0', '65536', '80,', '80.0', '80,ABC']) {
      expect(parseGroupFilterPorts(invalid), isNull, reason: invalid);
    }
    expect(
        matchesGroupIpFilter('example.org', 'port:80,443', port: 80), isTrue);
    expect(matchesGroupIpFilter('::1', 'port:80,443', port: '443'), isTrue);
    expect(
        matchesGroupIpFilter('192.0.2.1', 'port:80,443', port: 8080), isFalse);
    expect(matchesGroupIpFilter('192.0.2.1', 'port:80,443'), isFalse);
    expect(matchesGroupIpFilter('example.org', ''), isTrue);
    expect(matchesGroupIpFilter('example.org', 'ipv4'), isFalse);
    expect(matchesGroupIpFilter('8.8.8.8', 'ipv4'), isTrue);
    expect(matchesGroupIpFilter('192.168.1.10', 'xxx.*'), isTrue);
    expect(matchesGroupIpFilter('100.64.0.1', 'xxx.*'), isTrue);
    expect(matchesGroupIpFilter('99.168.1.10', 'xxx.*'), isFalse);
    expect(matchesGroupIpFilter('256.168.1.10', 'xxx.*'), isFalse);
    expect(matchesGroupIpFilter('010.0.0.1', 'xxx.*'), isFalse);
    expect(matchesGroupIpFilter('::ffff:192.168.1.10', 'xxx.*'), isFalse);
    expect(matchesGroupIpFilter('::ffff:192.168.1.10', 'ipv6'), isTrue);
    expect(matchesGroupIpFilter('[fe80::1%eth0]', 'ipv6'), isTrue);
    expect(matchesGroupIpFilter('2001:::2', 'ipv6'), isFalse);
  });

  test('group IP filter intersects regex and persists across config changes',
      () {
    const source = '''
proxies:
  - {name: keep-v6, type: http, server: '::1'}
  - {name: keep-v4, type: http, server: 10.0.0.1}
  - {name: keep-domain, type: http, server: example.org}
  - {name: skip-v6, type: http, server: '::2'}
proxy-groups:
  - {name: Example, type: select, proxies: [keep-v4]}
rules: ['MATCH,DIRECT']
''';
    final profile = updateConfigGroup(
        source, {'name': 'Example', 'type': 'select'},
        oldName: 'Example',
        ipFilter: 'ipv6',
        filter: '^keep',
        includeReject: true);
    expect(configGroups(profile).single['proxies'], ['REJECT', 'keep-v6']);

    final refreshed = buildSubscriptionConfig(
        profile,
        '''
proxies:
  - {name: keep-new, type: http, server: '::1', port: 80}
  - {name: keep-domain, type: http, server: example.org, port: 80}
''',
        previousConfig: profile);
    expect(configGroups(refreshed).single['proxies'], ['REJECT', 'keep-new']);
    expect(readGroupIpFilters(refreshed), {'Example': 'ipv6'});

    final renamed = updateConfigGroup(
        profile, {'name': 'Renamed', 'type': 'select'},
        oldName: 'Example');
    expect(readGroupIpFilters(renamed), {'Renamed': 'ipv6'});
    final cleared = updateConfigGroup(
        renamed, {'name': 'Renamed', 'type': 'select'},
        oldName: 'Renamed', ipFilter: '');
    expect(cleared, isNot(contains(groupIpFilterPrefix)));
    expect(configGroups(cleared).single['proxies'],
        ['REJECT', 'keep-v6', 'keep-v4', 'keep-domain']);
    expect(readGroupIpFilters(deleteConfigGroup(renamed, 'Renamed')), isEmpty);
  });

  test(
      'Selected ports intersect the node name regex and preserves built-in policies',
      () {
    const source = '''
proxies:
  - {name: keep-domain, type: http, server: example.org, port: 80}
  - {name: keep-v6, type: http, server: '::1', port: '443'}
  - {name: keep-v4, type: http, server: 192.0.2.1, port: 8080}
  - {name: skip-domain, type: http, server: example.org, port: 80}
proxy-groups:
  - {name: Example, type: select, proxies: [DIRECT]}
''';
    final filtered = updateConfigGroup(
        source, {'name': 'Example', 'type': 'select'},
        oldName: 'Example',
        ipFilter: 'port:80,443',
        filter: '^keep',
        includeDirect: true);
    expect(configGroups(filtered).single['proxies'],
        ['DIRECT', 'keep-domain', 'keep-v6']);
    expect(readGroupIpFilters(filtered), {'Example': 'port:80,443'});

    final refreshed =
        buildSubscriptionConfig(filtered, source, previousConfig: filtered);
    expect(configGroups(refreshed).single['proxies'],
        ['DIRECT', 'keep-domain', 'keep-v6']);
    expect(readGroupIpFilters(refreshed), {'Example': 'port:80,443'});
  });

  test('editing a manual node address recalculates IP-filtered membership', () {
    const source = '''
proxies: []
proxy-groups:
  - {name: Example, type: select, proxies: [DIRECT]}
''';
    final withManual = saveManualNode(source, {
      'name': 'Manual',
      'type': 'http',
      'server': '192.0.2.1',
      'port': 80,
    });
    final filtered = updateConfigGroup(
        withManual, {'name': 'Example', 'type': 'select'},
        oldName: 'Example', ipFilter: 'xxx.*', includeDirect: true);
    expect(configGroups(filtered).single['proxies'], ['DIRECT', 'Manual']);
    final manual = readManualNode(filtered, 'Manual');
    final updated = saveManualNode(
        filtered, {...manual, 'server': 'example.org'},
        original: manual);
    expect(configGroups(updated).single['proxies'], ['DIRECT']);
    expect(readGroupIpFilters(updated), {'Example': 'xxx.*'});
  });
}
