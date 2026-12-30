import 'dart:math';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/config_management.dart';
import 'package:mclash/shared/yaml_paths.dart';
import 'package:mclash/core/models.dart';
import 'package:mclash/shared/proxy_group_icon.dart';
import 'package:mclash/shared/proxy_group_icon_config.dart';
import 'package:mclash/shared/proxy_group_icons_page.dart';

const existingUrl = 'https://example.test/existing.png';
const source = '''
proxy-groups:
  - {name: 国内, type: select, proxies: [DIRECT], icon: $existingUrl}
  - {name: 国外, type: select, proxies: [DIRECT], mclash-disabled: true}
''';
const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">'
    '<circle cx="8" cy="8" r="8"/></svg>';

ConfigProfile profile(String id, {required bool active}) => ConfigProfile(
    id: id,
    name: '配置 $id',
    type: 'local',
    active: active,
    exists: true,
    updatedAt: 0);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('uploaded SVG remains portable and preserves its filename', () async {
    final icon = await encodeGroupIcon(
        (name: '图标.svg', bytes: Uint8List.fromList(utf8.encode(svg))));
    final next = writeProxyGroupIcon(source, '国外', icon);
    final restored = readProxyGroupIcons(next);
    expect(restored['国内'], existingUrl);
    expect(restored['国外'], icon);
    expect(groupIconLabel(restored['国外']!), '图标.svg');
    expect(UriData.parse(icon).contentAsString(encoding: utf8), svg);
    expect(next, contains('mclash-disabled: true'));
  });

  test('a screenshot-sized PNG writes a YAML scalar without slash escapes',
      () async {
    const side = 224;
    final random = Random(12);
    final pixels = Uint8List(side * side * 4);
    for (var i = 0; i < pixels.length; i += 4) {
      pixels[i] = random.nextInt(256);
      pixels[i + 1] = random.nextInt(256);
      pixels[i + 2] = random.nextInt(256);
      pixels[i + 3] = 255;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
    final descriptor = ui.ImageDescriptor.raw(buffer,
        width: side, height: side, pixelFormat: ui.PixelFormat.rgba8888);
    final codec = await descriptor.instantiateCodec();
    final image = (await codec.getNextFrame()).image;
    late final Uint8List png;
    try {
      png = (await image.toByteData(format: ui.ImageByteFormat.png))!
          .buffer
          .asUint8List();
    } finally {
      image.dispose();
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
    }
    final icon = await encodeGroupIcon(
        (name: 'Screenshot_20261220-112300.png', bytes: png));
    expect(icon.length, greaterThan(100000));
    expect(icon.split(',').last, contains('/'));
    const block =
        'proxy-groups:\n  - name: 国外\n    type: select\n    proxies: [DIRECT]\n';
    for (final config in [source, block]) {
      final saved = writeProxyGroupIcon(config, '国外', icon);
      expect(saved, contains("icon: 'data:image/png;"));
      expect(saved, isNot(contains(r'\/')));
      expect(readProxyGroupIcons(saved)['国外'], icon);
    }
  });

  test('a second icon preserves unrelated YAML and supports toggling', () {
    const prefix = '# Mclash metadata\nextra: .nan\nshared: &shared [DIRECT]\n';
    const url = "https://example.test/it’s-'mine'.png";
    for (final config in [
      '$prefix$source',
      '$prefix'
          'proxy-groups:\n'
          '  - {name: 国内, type: select, proxies: *shared, icon: $existingUrl}\n'
          '  - name: 国外 # keep this comment\n'
          '    type: select\n'
          '    proxies: *shared',
    ]) {
      final saved = writeProxyGroupIcon(config, '国外', url,
          position: GroupIconPosition.right);
      expect(saved, startsWith(prefix));
      expect(saved, contains(config.split('  - ')[1]));
      expect(readProxyGroupIcons(saved)['国内'], existingUrl);
      final off = writeProxyGroupIcon(saved, '国外', url,
          position: GroupIconPosition.right, enabled: false);
      expect(
          off,
          isNot(
              contains(RegExp(r"(?:^|[ {,])icon: 'https://example.test/it"))));
      expect(readProxyGroupIconSettings(off)['国外'],
          (source: url, position: GroupIconPosition.right, enabled: false));
      final restored =
          writeProxyGroupIcon(off, '国外', url, position: GroupIconPosition.left);
      expect(readProxyGroupIconSettings(restored)['国外'],
          (source: url, position: GroupIconPosition.left, enabled: true));
      final deleted = writeProxyGroupIcon(off, '国外', null);
      expect(readProxyGroupIcons(deleted), {'国内': existingUrl, '国外': null});
      expect(deleted, isNot(contains('mclash-icon-position')));
      expect(deleted, isNot(contains('mclash-inactive-icon')));
    }
  });

  test(
      'replacing and removing existing YAML scalar forms preserves other fields',
      () {
    for (final config in [
      'icon-default: &icon $existingUrl\n'
          'proxy-groups: [{name: 国外, icon: *icon, proxies: [DIRECT]}]\n',
      'proxy-groups:\n  - {name: 国外, proxies: [DIRECT], icon: "$existingUrl"}\n',
      'proxy-groups:\n  - icon: $existingUrl\n    name: 国外\n    proxies: [DIRECT]\n',
      'proxy-groups:\n  - name: 国外\n    proxies: [DIRECT]\n    icon: |-\n      $existingUrl\n',
      'proxy-groups:\n  - name: 国外\n    icon: \n    proxies: [DIRECT]\n',
    ]) {
      final saved =
          writeProxyGroupIcon(config, '国外', 'https://example.test/new.png');
      expect(readProxyGroupIcons(saved)['国外'], 'https://example.test/new.png');
      final removed = writeProxyGroupIcon(config, '国外', null);
      expect(readProxyGroupIcons(removed)['国外'], isNull);
      expect(removed, contains('proxies: [DIRECT]'));
    }
  });

  test('group rename retains inactive icon and updates rule references', () {
    const original = '''
proxy-groups:
  - name: 旧组
    type: select
    proxies: [DIRECT]
rules:
  - RULE-SET,apps,旧组
  - MATCH,DIRECT
sub-rules: {child: ['MATCH,旧组']}
''';
    const icon = 'data:image/png;base64,abc/def';
    final saved = writeProxyGroupIcon(original, '旧组', icon,
        position: GroupIconPosition.right, enabled: false);
    final renamed = normalizeYamlPaths(updateConfigGroup(
        saved, {...configGroups(saved).single, 'name': '新组'},
        oldName: '旧组', includeDirect: true));
    expect(configRules(renamed).first, 'RULE-SET,apps,新组');
    expect(renamed, contains('MATCH,新组'));
    expect(renamed, isNot(contains(r'\/')));
    expect(readProxyGroupIconSettings(renamed), {
      '新组': (source: icon, position: GroupIconPosition.right, enabled: false),
    });
  });

  test('rebuilt groups retain their own icon only if still present', () {
    final before = writeProxyGroupIcon(source, '国外', existingUrl,
        position: GroupIconPosition.left, enabled: false);
    final updated = keepProxyGroupIcons(source, before, {'国外', '已删除的组'});
    expect(
        readProxyGroupIcons(updated), {'国内': existingUrl, '国外': existingUrl});
    expect(readProxyGroupIconSettings(updated)['国外'], (
      source: existingUrl,
      position: GroupIconPosition.left,
      enabled: false
    ));
    expect(readProxyGroupIcons(writeProxyGroupIcon(updated, '国外', null))['国外'],
        isNull);
  });

  testWidgets('unchanged inline icon retains the same decoded image on rebuild',
      (tester) async {
    const original =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGMQ0Qj4DwACbAGMRcLTfgAAAABJRU5ErkJggg==';
    const updated =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGM4oRHwHwAFPAJA8rL+IgAAAABJRU5ErkJggg==';
    Widget host(String source) {
      return MaterialApp(home: Scaffold(body: ProxyGroupIcon(source: source)));
    }

    await tester.pumpWidget(host(original));
    final image = tester.widget<Image>(find.byType(Image));
    await tester.pumpWidget(host(original));
    expect(tester.widget<Image>(find.byType(Image)).image, same(image.image));
    await tester.pumpWidget(host(updated));
    expect(tester.widget<Image>(find.byType(Image)).image, isNot(image.image));
  });

  testWidgets('wide raster and SVG sources fill square panel icon bounds',
      (tester) async {
    const raster =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAAFUlEQVR4nGOIEgn4H2Bj818jQOQ/AB52BRCh/ED2AAAAAElFTkSuQmCC';
    const wideSvg = 'data:image/svg+xml,'
        '<svg xmlns="http://www.w3.org/2000/svg" width="30" height="10">'
        '<rect width="30" height="10" fill="#fff"/></svg>';
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Row(children: [
          ProxyGroupIcon(source: raster, size: 24, fit: BoxFit.cover),
          ProxyGroupIcon(source: wideSvg, size: 40, fit: BoxFit.cover),
        ]),
      ),
    ));
    final image = tester.widget<Image>(find.byType(Image));
    final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
    expect(Size(image.width!, image.height!), const Size.square(24));
    expect(image.fit, BoxFit.cover);
    expect(Size(svg.width!, svg.height!), const Size.square(40));
    expect(svg.fit, BoxFit.cover);
  });

  testWidgets('adding and deleting a card only edits the active profile',
      (tester) async {
    final configs = {'A': 'extra: .nan\n$source', 'B': source};
    String? lastWritten;
    await tester.pumpWidget(MaterialApp(
      home: ProxyGroupIconsPage(
        loadProfiles: () async =>
            [profile('A', active: true), profile('B', active: false)],
        loadContent: (id) async => configs[id]!,
        saveContent: (id, content) async {
          lastWritten = id;
          configs[id] = content;
        },
        running: () => false,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('配置 A'), findsNothing);
    expect(find.text('国内'), findsOneWidget);
    await tester.tap(find.byTooltip('新增图标'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('国外').last);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(TextField), 'https://example.test/foreign.png');
    await tester.tap(find.text('右边显示'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('图标已保存'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    expect(lastWritten, 'A');
    expect(readProxyGroupIcons(configs['A']!)['国外'],
        'https://example.test/foreign.png');
    expect(configs['B'], source);
    final foreignCard = find.byKey(const ValueKey('group-icon-国外'));
    final toggle =
        find.descendant(of: foreignCard, matching: find.byType(Switch));
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(readProxyGroupIconSettings(configs['A']!)['国外'], (
      source: 'https://example.test/foreign.png',
      position: GroupIconPosition.right,
      enabled: false
    ));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('management-pill-1')));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isFalse);
    await tester.tap(find.text('国外'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<SegmentedButton<GroupIconPosition>>(
                find.byType(SegmentedButton<GroupIconPosition>))
            .selected,
        {GroupIconPosition.right});
    expect(find.widgetWithText(TextButton, '取消'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '保存'), findsOneWidget);
    final delete = find.widgetWithText(TextButton, '删除');
    expect(delete, findsOneWidget);
    final deleteButton = tester.widget<TextButton>(delete);
    expect(deleteButton.style?.foregroundColor?.resolve({}),
        Theme.of(tester.element(delete)).colorScheme.error);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(readProxyGroupIcons(configs['A']!), {'国内': existingUrl, '国外': null});
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });
  testWidgets('a specific inactive profile keeps its own icons',
      (tester) async {
    final configs = {'A': source, 'B': source.replaceAll('国内', '其他组')};
    String? written;
    await tester.pumpWidget(MaterialApp(
      home: ProxyGroupIconsPage(
        profileId: 'B',
        loadProfiles: () async =>
            [profile('A', active: true), profile('B', active: false)],
        loadContent: (id) async => configs[id]!,
        saveContent: (id, yaml) async {
          written = id;
          configs[id] = yaml;
        },
        running: () => true,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('配置 B'), findsNothing);
    expect(find.text('其他组'), findsOneWidget);
    expect(find.text('国内'), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(written, 'B');
    expect(configs['A'], source);
    expect(readProxyGroupIconSettings(configs['B']!)['其他组']?.enabled, isFalse);
    expect(find.text('图标已关闭'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });
}
