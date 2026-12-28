import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/app_appearance.dart';
import 'package:mclash/shared/add_node_page.dart';
import 'package:mclash/shared/manual_node_edit.dart';
import 'package:mclash/shared/manual_node_dialog.dart';
import 'package:mclash/shared/node_link.dart';
import 'package:mclash/shared/subscription_host.dart';
import 'package:yaml/yaml.dart';

const config = '''
# Mclash HTTP/WS Host: "unified.example"
proxies: []
proxy-groups:
  - {name: Select, type: select, proxies: [DIRECT]}
''';

const ws = {
  'name': 'Manual',
  'type': 'vmess',
  'network': 'ws',
  'server': 'origin.example',
  'port': 443,
  'uuid': '12345678-1234-1234-1234-123456789012',
  'udp': true,
  'ws-opts': {'path': '/socket'},
};

void main() {
  test('manual HTTP/WS takes unified Host and retains unrelated fields', () {
    final saved = saveManualNode(config, ws);
    final original = readManualNode(saved, 'Manual');
    expect(transportHost(original), 'unified.example');
    final updated = saveManualNode(
      saved,
      {
        ...original,
        'port': 8443,
        'ws-opts': {
          'path': '/other',
          'headers': {'host': 'bypass.example', 'X-Example': 'keep'},
        },
      },
      original: original,
    );
    final edited = readManualNode(updated, 'Manual');
    expect(edited['port'], 8443);
    expect(edited['ws-opts']['path'], '/other');
    expect(edited['ws-opts']['headers'],
        {'Host': 'unified.example', 'X-Example': 'keep'});
    final cleared = editSubscriptionHost(updated, '');
    expect(readManualNode(cleared, 'Manual')['ws-opts']['headers'],
        {'X-Example': 'keep'});
    expect(() => saveManualNode(cleared, original, original: original),
        throwsFormatException);
  });

  test('renaming keeps references in groups, chain metadata and rules', () {
    const source = '''
# Mclash 手动节点: ["Manual"]
# Mclash 节点链路: {"Exit":"Manual"}
# Mclash 链式节点 1: {"Exit":"Manual"}
proxies:
  - {name: Manual, type: http, server: example.org, port: 80}
  - {name: Exit, type: http, server: exit.example, port: 80, dialer-proxy: Manual}
proxy-groups:
  - {name: Select, type: select, proxies: [Manual, Exit]}
rules:
  - IP-CIDR,192.0.2.0/24,Manual,no-resolve
  - DOMAIN,Manual,Exit
sub-rules:
  custom:
    - MATCH,Manual
''';
    final original = readManualNode(source, 'Manual');
    final updated = saveManualNode(source, {...original, 'name': 'New'},
        original: original);
    expect(savedManualNodeNames(updated), ['New']);
    final yaml = loadYaml(updated);
    expect(yaml['proxies'][1]['dialer-proxy'], 'New');
    expect(yaml['proxy-groups'][0]['proxies'], ['New', 'Exit']);
    expect(yaml['rules'], [
      'IP-CIDR,192.0.2.0/24,New,no-resolve',
      'DOMAIN,Manual,Exit',
    ]);
    expect(yaml['sub-rules']['custom'], ['MATCH,New']);
    expect(updated, contains('# Mclash 节点链路: {"Exit":"New"}'));
    expect(updated, contains('# Mclash 链式节点 1: {"Exit":"New"}'));
    expect(
        () => saveManualNode(source, {...original, 'name': 'Exit'},
            original: original),
        throwsFormatException);
  });

  test('links round-trip with all representable parameters', () {
    final saved = saveManualNode(config, ws);
    final node = readManualNode(saved, 'Manual');
    expect(transportHost(parseNodeLink(manualNodeShareLink(node)!)),
        'unified.example');
    expect(manualNodeShareLink({...node, 'dialer-proxy': 'Upstream'}), isNull);
    const links = [
      'https://user:p%40%3Ass@example.org:8443#%E5%8A%9E%E5%85%AC',
      'socks5://user:pass@example.org:1080#Socks',
      'vless://12345678-1234-1234-1234-123456789012@example.org:443'
          '?type=ws&security=tls&host=host.example&path=%2Fws&ed=2048#VLESS',
      'trojan://p%40ss@example.org:443?type=grpc&serviceName=service#Trojan',
      'ss://aes-128-gcm:pass@example.org:8388?plugin=obfs%3Bmode%3Dhttp%3Bhost%3Dexample.org#SS',
      'hysteria2://pass@example.org:443?obfs=salamander&obfs-password=secret&up=10#HY2',
      'tuic://12345678-1234-1234-1234-123456789012:pass@example.org:443'
          '?congestion-controller=bbr&udp-relay-mode=native#TUIC',
      'anytls://pass@example.org:443?sni=example.org&fp=chrome#AnyTLS',
    ];
    for (final link in links) {
      final expected = parseNodeLink(link);
      final output = manualNodeShareLink(expected);
      expect(output, isNotNull, reason: expected['type'] as String);
      expect(parseNodeLink(output!), expected);
    }
  });

  testWidgets('manual entry submits a new node with typed fields',
      (tester) async {
    Map<String, dynamic>? submitted;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAddNodeDialog(
              context,
              onSave: (_) async {},
              onManual: () => showDialog<void>(
                context: context,
                builder: (_) => ManualNodeDialog(
                  original: null,
                  host: '',
                  onSave: (node) async {
                    submitted = node;
                  },
                ),
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动'));
    await tester.pumpAndSettle();
    for (final entry in {
      '名称': 'New Node',
      '服务器': 'origin.example',
      '端口': '443',
      'UUID': '12345678-1234-1234-1234-123456789012',
    }.entries) {
      final field = find.widgetWithText(TextFormField, entry.key);
      await tester.ensureVisible(field);
      await tester.enterText(field, entry.value);
    }
    final more = find.text('高级参数');
    await tester.drag(
        find.byType(SingleChildScrollView).last, const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    final json = find.widgetWithText(TextFormField, '其他 Mihomo 参数');
    await tester.drag(
        find.byType(SingleChildScrollView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.enterText(json, '{"client-id": "example"}');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(submitted, {
      'name': 'New Node',
      'server': 'origin.example',
      'port': 443,
      'uuid': '12345678-1234-1234-1234-123456789012',
      'type': 'vmess',
      'udp': true,
      'client-id': 'example',
    });
  });

  testWidgets('WireGuard follows v2rayN field order before Mihomo settings',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ManualNodeDialog(
          original: const {
            'name': 'WireGuard',
            'type': 'wireguard',
            'server': 'origin.example',
            'port': 51820,
          },
          host: '',
          onSave: (node) async {},
        ),
      ),
    ));
    final topLabels = tester
        .widgetList<InputDecorator>(find.byType(InputDecorator))
        .map((field) => field.decoration.labelText)
        .toList();
    expect(topLabels, [
      '协议',
      '名称',
      '服务器',
      '端口',
      '私钥',
      '公钥',
      '预共享密钥',
      'reserved',
      'ip',
      'ipv6',
      'mtu',
      'dns',
    ]);
    expect(find.text('高级参数'), findsOneWidget);
    await tester.ensureVisible(find.text('高级参数'));
    await tester.tap(find.text('高级参数'));
    await tester.pumpAndSettle();
    final allLabels = tester
        .widgetList<InputDecorator>(find.byType(InputDecorator))
        .map((field) => field.decoration.labelText)
        .toList();
    expect(
        allLabels,
        containsAll([
          'allowed-ips',
          'workers',
          'peers',
          'amnezia-wg-option.jc',
        ]));
  });

  testWidgets('VMess KCP header and security controls precede Mihomo options',
      (tester) async {
    final base =
        buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash);
    await tester.pumpWidget(MaterialApp(
      theme: base.copyWith(
        textTheme: base.textTheme.copyWith(
          titleMedium:
              base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          titleLarge:
              base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
          bodyLarge:
              base.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
          bodyMedium:
              base.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          labelLarge:
              base.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      home: Scaffold(
        body: ManualNodeDialog(
          original: const {
            'name': 'KCP',
            'type': 'vmess',
            'network': 'kcp',
            'server': 'origin.example',
            'port': 443,
          },
          host: '',
          onSave: (node) async {},
        ),
      ),
    ));
    for (final label in [
      '编辑节点',
      '高级参数',
      '取消',
      '保存',
    ]) {
      expect(
          DefaultTextStyle.of(tester.element(find.text(label)))
              .style
              .fontWeight,
          FontWeight.normal);
    }
    expect(
        tester
            .widgetList<EditableText>(find.byType(EditableText))
            .map((field) => field.style.fontWeight),
        everyElement(FontWeight.normal));
    final topLabels = tester
        .widgetList<InputDecorator>(find.byType(InputDecorator))
        .map((field) => field.decoration.labelText)
        .toList();
    expect(topLabels, [
      '协议',
      '名称',
      '服务器',
      '端口',
      'UUID',
      'alterId',
      '加密方式',
      '传输方式',
      'mkcp-opts.header',
      'mkcp-opts.mtu',
      'mkcp-opts.seed',
      '传输安全',
    ]);
    expect(topLabels, isNot(contains('ws-opts.path')));
    final transport = find.widgetWithText(InputDecorator, '传输方式');
    final header = find.widgetWithText(InputDecorator, 'mkcp-opts.header');
    expect(
        tester.getTopLeft(header).dy - tester.getBottomLeft(transport).dy, 8);

    await tester.ensureVisible(find.text('高级参数'));
    await tester.tap(find.text('高级参数'));
    await tester.pumpAndSettle();
    final allLabels = tester
        .widgetList<InputDecorator>(find.byType(InputDecorator))
        .map((field) => field.decoration.labelText)
        .toList();
    expect(allLabels, containsAll(['多路复用（Mux）', 'mkcp-opts.tti']));

    final dropdowns = tester.widgetList<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(dropdowns, isNotEmpty);
    expect(dropdowns.map((dropdown) => dropdown.style?.fontWeight),
        everyElement(FontWeight.normal));
    await tester.ensureVisible(transport);
    await tester.tap(transport);
    await tester.pumpAndSettle();
    final option = tester.element(find.text('httpupgrade'));
    expect(DefaultTextStyle.of(option).style.fontWeight, FontWeight.normal);
  });

  testWidgets('add dialog opens manual form and locks VMess WS Host',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              TextButton(
                onPressed: () => showAddNodeDialog(
                  context,
                  onSave: (_) async {},
                  onManual: () => showDialog<void>(
                    context: context,
                    builder: (_) => ManualNodeDialog(
                      original: null,
                      host: 'unified.example',
                      onSave: (_) async {},
                    ),
                  ),
                ),
                child: const Text('打开'),
              ),
              TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => ManualNodeDialog(
                    original: ws,
                    host: 'unified.example',
                    onSave: (_) async {},
                  ),
                ),
                child: const Text('编辑'),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动'));
    await tester.pumpAndSettle();
    expect(find.text('手动添加节点'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(find.text('跟随统一 Host'), findsNothing);
    expect(find.text('用逗号分隔'), findsNothing);
    final host = find.widgetWithText(TextFormField, 'unified.example');
    expect(host, findsOneWidget);
    final editable =
        find.descendant(of: host, matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(editable).readOnly, isTrue);
    expect(find.text('ws-opts.path'), findsOneWidget);
    expect(find.text('grpc-opts.grpc-service-name'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
