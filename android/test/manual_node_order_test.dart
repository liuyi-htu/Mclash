import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/node_link.dart';
import 'package:yaml/yaml.dart';

void main() {
  test(
      'manual order survives serialization and preserves airport and chain data',
      () {
    const content = '# Mclash 手动节点: ["A", "B"]\n'
        '# Mclash 链路代理组: {"Chain":["A","B"]}\n'
        'proxies: [{name: A, type: http, server: a, port: 80}, '
        '{name: Airport, type: http, server: sub, port: 80}, '
        '{name: B, type: http, server: b, port: 80, dialer-proxy: A}]\n'
        'proxy-groups: [{name: Select, type: select, proxies: [A, Airport, B]}, '
        '{name: Chain, type: select, proxies: [A, B]}]';
    final result = reorderManualNodes(content, ['B', 'A']);
    expect(savedManualNodeNames(result), ['B', 'A']);
    final parsed = loadYaml(result);
    expect([for (final node in parsed['proxies']) node['name']],
        ['B', 'Airport', 'A']);
    expect(parsed['proxies'][0]['dialer-proxy'], 'A');
    expect(parsed['proxy-groups'][0]['proxies'], ['B', 'Airport', 'A']);
    expect(parsed['proxy-groups'][1]['proxies'], ['A', 'B']);
    expect(
        () => reorderManualNodes(content, ['A', 'A']), throwsFormatException);
    expect(() => reorderManualNodes(content, ['Airport', 'A']),
        throwsFormatException);
  });
}
