import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/proxy_chain.dart';
import 'package:yaml/yaml.dart';

const source = '''
proxies:
  - {name: A, type: http, server: a.example, port: 80}
  - {name: B, type: http, server: b.example, port: 80}
  - {name: C, type: http, server: c.example, port: 80}
proxy-groups:
  - {name: Group, type: select, proxies: [A, B, C]}
rules: ['MATCH,Group']
''';

void main() {
  test('removing a legacy chain still restores the original nodes', () {
    final chained =
        setGlobalProxyChain(source, ['B'], prepend: true, targets: ['A', 'C']);
    final restored =
        setGlobalProxyChain(chained, [], prepend: true, targets: ['A', 'C']);
    expect(loadYaml(restored), loadYaml(source));
    expect(readProxyChainSets(restored), isEmpty);
  });
}
