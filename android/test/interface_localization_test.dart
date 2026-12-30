import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/app_appearance.dart';
import 'package:mclash/shared/config_management_page.dart';
import 'package:mclash/shared/dns_management.dart';
import 'package:mclash/shared/pulse_dashboard.dart';
import 'package:mclash/shared/interface_strings.dart';
import 'package:mclash/core/models.dart';
import 'package:mclash/shared/top_notice.dart';

void main() {
  testWidgets('English localizes the Mclash mode control and restore actions',
      (tester) async {
    Widget app(Widget home) => MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (_, child) => InterfaceLanguageScope(child: child!),
          theme:
              buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
          home: home,
        );

    await tester.pumpWidget(app(
      const Scaffold(body: PulseModeControl(mode: 'rule')),
    ));
    await tester.pumpAndSettle();
    for (final title in ['Rule', 'Global', 'Direct']) {
      expect(find.text(title), findsOneWidget);
    }

    for (final (mode, title) in [
      (ConfigManagementMode.rules, 'Restore default rules'),
      (ConfigManagementMode.groups, 'Restore default groups'),
    ]) {
      await tester.pumpWidget(app(ConfigManagementPage(
        key: ValueKey(mode),
        content: 'rules: ["MATCH,DIRECT"]',
        mode: mode,
        onSave: (_) async {},
        loadDefaultConfig: () async => 'rules: ["MATCH,DIRECT"]',
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      final action = find.text(title);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('$title?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('English localizes the bottom bar in both interface styles',
      (tester) async {
    for (final style in InterfaceStyle.values) {
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (_, child) => InterfaceLanguageScope(child: child!),
        theme: buildPulseTheme(Brightness.light, style: style),
        home: Scaffold(
          bottomNavigationBar: PulseBottomBar(index: 0, onSelected: (_) {}),
        ),
      ));
      await tester.pumpAndSettle();
      for (final label in ['Home', 'Proxies', 'Profiles', 'Settings']) {
        expect(find.text(label), findsOneWidget);
      }
    }
  });

  testWidgets('English localizes built-in groups and generated profile names',
      (tester) async {
    const stored = ConfigProfile(
      id: 'subscriptions',
      name: defaultSubscriptionProfileName,
      type: 'subscription',
      active: true,
      exists: true,
      updatedAt: 0,
      url: 'https://example.test/first\nhttps://example.test/second',
      subscriptionNames: {'https://example.test/second': '机场 2'},
    );
    const custom = ConfigProfile(
      id: 'another',
      name: '我的机场',
      type: 'subscription',
      active: false,
      exists: true,
      updatedAt: 0,
    );

    Widget app(Widget home) => MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (_, child) => InterfaceLanguageScope(child: child!),
          home: home,
        );

    await tester.pumpWidget(app(Scaffold(
      body: Builder(builder: (context) {
        return Column(children: [
          Text(context.configProfileLabel(stored)),
          Text(context.configProfileLabel(custom)),
          Text(context.subscriptionProviderLabel(
              stored, 'https://example.test/first', 0)),
          Text(context.subscriptionProviderLabel(
              stored, 'https://example.test/second', 1)),
        ]);
      }),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Subscriptions'), findsOneWidget);
    expect(find.text('我的机场'), findsOneWidget);
    expect(find.text('Provider 1'), findsOneWidget);
    expect(find.text('机场 2'), findsOneWidget);

    await tester.pumpWidget(app(ConfigManagementPage(
      mode: ConfigManagementMode.groups,
      content: """
mclash-default-groups-version: 2
proxies: []
proxy-groups:
  - {name: '🚀 国内', type: select, proxies: [DIRECT]}
  - {name: '🌍 国外', type: select, proxies: [DIRECT]}
  - {name: '🧠 AI 服务', type: select, proxies: [DIRECT]}
  - {name: '我的代理组', type: select, proxies: [DIRECT]}
rules: ['MATCH,🌍 国外']
""",
      onSave: (_) async {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('🚀 China'), findsOneWidget);
    expect(find.text('🌍 International'), findsOneWidget);
    expect(find.text('🧠 AI services'), findsOneWidget);
    expect(find.text('我的代理组'), findsOneWidget);
  });

  testWidgets('English covers legacy dialogs, fields and nested error details',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (_, child) => InterfaceLanguageScope(child: child!),
      home: Scaffold(
        body: Builder(builder: (context) {
          return Column(children: [
            TextButton(
              onPressed: () => showDnsManagementDialog(
                context: context,
                content: 'dns: {enable: true}',
                onSave: (_) async {},
              ),
              child: const Text('Open DNS'),
            ),
            TextButton(
              onPressed: () => showErrorNotice(
                context,
                const FormatException('获取失败：FormatException: 无有效 IP 响应'),
              ),
              child: const Text('Show failure'),
            ),
            const Text('直连', key: ValueKey('user-supplied-name')),
          ]);
        }),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open DNS'));
    await tester.pumpAndSettle();
    expect(find.text('DNS management'), findsOneWidget);
    expect(find.text('DNS config (YAML)'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '- invalid');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The DNS configuration must be a YAML mapping'),
        findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Show failure'));
    await tester.pumpAndSettle();
    expect(
      find.text(
          'Could not retrieve data: The server did not return a valid IP address'),
      findsOneWidget,
    );
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Error details'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('user-supplied-name')))
            .data,
        '直连');
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });
}
