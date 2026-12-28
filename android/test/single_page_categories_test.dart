import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/single_page_categories.dart';

void main() {
  const urlA = 'https://a.example/sub';
  const urlB = 'https://b.example/sub';
  const urlC = 'https://c.example/sub';

  test('two airports with only the second refreshed classifies nodes under B',
      () {
    const content = '''
# Mclash 订阅来源: ["$urlB"]
proxies:
  - {name: 1-NodeB, type: http, server: b.example, port: 80}
''';
    expect(
      singlePageNodeCategories(content, 2, profileLinks: [urlA, urlB]),
      [
        <String>[],
        <String>[],
        ['1-NodeB'],
      ],
    );
    final sourceCount = singlePageSourceCount(content, 2);
    expect(sourceCount, 1);
    expect(
      singlePageNodeDisplayName('1-NodeB', sourceCount: sourceCount),
      '1-NodeB',
    );
  });

  test('single airport adding a second without refresh retains A nodes', () {
    const content = '''
# Mclash 订阅来源: ["$urlA"]
proxies:
  - {name: NodeA, type: http, server: a.example, port: 80}
''';
    expect(
      singlePageNodeCategories(content, 2, profileLinks: [urlA, urlB]),
      [
        <String>[],
        ['NodeA'],
        <String>[],
      ],
    );
  });

  test('three airports with only A and C cached map to their exact tabs', () {
    const content = '''
# Mclash 手动节点: ["Custom"]
# Mclash 订阅来源: ["$urlA","$urlC"]
proxies:
  - {name: Custom, type: http, server: m.example, port: 80}
  - {name: ¹^香港, type: http, server: a.example, port: 80}
  - {name: ²^香港, type: http, server: c.example, port: 80}
''';
    expect(
      singlePageNodeCategories(content, 3, profileLinks: [urlA, urlB, urlC]),
      [
        ['Custom'],
        ['¹^香港'],
        <String>[],
        ['²^香港'],
      ],
    );
  });

  test('deleted airport A nodes never bleed into remaining B and C tabs', () {
    const content = '''
# Mclash 订阅来源: ["$urlA","$urlB","$urlC"]
proxies:
  - {name: ¹^香港, type: http, server: a.example, port: 80}
  - {name: ²^香港, type: http, server: b.example, port: 80}
  - {name: ³^香港, type: http, server: c.example, port: 80}
''';
    expect(
      singlePageNodeCategories(content, 2, profileLinks: [urlB, urlC]),
      [
        <String>[],
        ['²^香港'],
        ['³^香港'],
      ],
    );
    final sourceCount = singlePageSourceCount(content, 2);
    expect(sourceCount, 3);
    expect(
      singlePageNodeDisplayName('³^香港', sourceCount: sourceCount),
      '香港',
    );
  });

  test(
      'legacy configs without source metadata support numeric and unprefixed nodes',
      () {
    const legacyMulti = '''
proxies:
  - {name: 1-OldA, type: http, server: a.example, port: 80}
  - {name: 2-OldB, type: http, server: b.example, port: 80}
''';
    expect(
      singlePageNodeCategories(legacyMulti, 2, profileLinks: [urlA, urlB]),
      [
        <String>[],
        ['1-OldA'],
        ['2-OldB'],
      ],
    );

    const legacySingleAfterAdd = '''
proxies:
  - {name: NodeA, type: http, server: a.example, port: 80}
''';
    expect(
      singlePageNodeCategories(
        legacySingleAfterAdd,
        2,
        profileLinks: [urlA, urlB],
      ),
      [
        <String>[],
        ['NodeA'],
        <String>[],
      ],
    );
    expect(
      singlePageNodeCategories(
        legacySingleAfterAdd,
        2,
        profileLinks: [urlA, urlB],
        sourceLinks: [urlB],
      ),
      [
        <String>[],
        <String>[],
        ['NodeA'],
      ],
    );
  });

  test('disambiguated nodes after manual collision stay in exact airport tabs',
      () {
    const content = '''
# Mclash 手动节点: ["²^Alpha"]
# Mclash 订阅来源: ["$urlB","$urlA"]
# Mclash 订阅节点原名: {"²^Alpha (2)":"Alpha"}
proxies:
  - {name: ²^Alpha, type: vmess, server: manual.example, port: 443}
  - {name: ¹^Beta, type: http, server: b.example, port: 80}
  - {name: ²^Alpha (2), type: http, server: a.example, port: 80}
''';
    expect(
      singlePageNodeCategories(content, 2, profileLinks: [urlB, urlA]),
      [
        ['²^Alpha'],
        ['¹^Beta'],
        ['²^Alpha (2)'],
      ],
    );
    final sourceCount = singlePageSourceCount(content, 2);
    expect(sourceCount, 2);
    expect(
        singlePageNodeDisplayName('¹^Beta', sourceCount: sourceCount), 'Beta');
    expect(
      singlePageNodeDisplayName('²^Alpha (2)', sourceCount: sourceCount),
      'Alpha (2)',
    );
  });
}
