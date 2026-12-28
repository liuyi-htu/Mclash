import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/main.dart';
import 'package:mclash/core/models.dart';
import 'package:mclash/pages/config_page.dart';
import 'package:mclash/shared/app_appearance.dart';

void main() {
  const channel = MethodChannel('mclash/native');
  var running = false;
  var developerModeEnabled = false;
  Map? savedConnection;
  final nativeCalls = <String>[];
  var hideFromRecents = false;
  var rejectRecentsSave = false;
  var recentsSaves = 0;
  var androidSettings = <String, Object>{};
  var vpnSettings = <String, Object>{};
  var bootAutoStart = false;

  final dispatcher =
      TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher;
  setUp(() {
    dispatcher.localesTestValue = [const Locale('zh', 'CN')];
    running = false;
    developerModeEnabled = false;
    savedConnection = null;
    nativeCalls.clear();
    hideFromRecents = false;
    rejectRecentsSave = false;
    recentsSaves = 0;
    androidSettings = {'transport': 'vpn', 'bypassLan': true, 'ipv6': false};
    vpnSettings = {
      'mtu': 1480,
      'tcpBufferSize': 262144,
      'bypassLan': true,
      'ipv6Enabled': true
    };
    bootAutoStart = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      nativeCalls.add(call.method);
      if (call.method == 'saveCoreConnectionSettings') {
        savedConnection = call.arguments as Map;
        return null;
      }
      if (call.method == 'setHideFromRecents') {
        recentsSaves++;
        if (rejectRecentsSave) {
          throw PlatformException(code: 'save_failed', message: '保存最近任务失败');
        }
        hideFromRecents = (call.arguments as Map)['enabled'] as bool;
        return null;
      }
      if (call.method == 'saveAndroidProxySettings') {
        androidSettings.addAll(Map<String, Object>.from(call.arguments as Map));
        return androidSettings;
      }
      if (call.method == 'saveVpnTunnelSettings') {
        vpnSettings.addAll(Map<String, Object>.from(call.arguments as Map));
        return vpnSettings;
      }
      if (call.method == 'setBootAutoStartEnabled') {
        bootAutoStart = (call.arguments as Map)['enabled'] as bool;
        return null;
      }
      return switch (call.method) {
        'getAndroidProxySettings' => androidSettings,
        'getVpnTunnelSettings' => vpnSettings,
        'getBootAutoStartEnabled' => bootAutoStart,
        'getUsageNoticeAccepted' => true,
        'getDeveloperModeEnabled' => developerModeEnabled,
        'getConfigInfo' => <String, Object?>{},
        'isRunning' => running,
        'getHideFromRecents' => hideFromRecents,
        'getDebugLoggingEnabled' => false,
        'getTrafficStats' => <String, int>{'rxBytes': 0, 'txBytes': 0},
        _ => null,
      };
    });
  });

  tearDown(() {
    dispatcher.clearLocalesTestValue();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets(
      'hidden settings under developer options exposes home menu and panel',
      (tester) async {
    developerModeEnabled = true;
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    final developer = find.text('开发者选项');
    final about = find.text('关于 Mclash');
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -240));
    await tester.pumpAndSettle();
    final aboutCard = find.ancestor(of: about, matching: find.byType(Card));
    expect(find.descendant(of: aboutCard, matching: developer), findsOneWidget);
    expect(
        tester.getTopLeft(developer).dy, lessThan(tester.getTopLeft(about).dy));
    await tester.tap(find.text('开发者选项'));
    await tester.pumpAndSettle();
    expect(find.text('代理组图标'), findsNothing);
    expect(find.text('内核连接设置'), findsOneWidget);
    expect(find.text('内核内存策略'), findsOneWidget);
    await tester.tap(find.text('隐藏'));
    await tester.pumpAndSettle();
    expect(find.text('配置菜单项'), findsOneWidget);
    expect(find.text('面板'), findsOneWidget);
    await tester.tap(find.text('配置菜单项'));
    await tester.pumpAndSettle();
    expect(find.text('选择需要隐藏的配置菜单项'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('选择需要隐藏的配置菜单项'), findsNothing);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('设置'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'connection settings live under developer mode and defer runtime changes',
      (tester) async {
    running = true;
    developerModeEnabled = true;
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(find.text('内核连接设置'), findsNothing);
    await tester.tap(find.text('开发者选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('内核连接设置'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '0.0.0.0:9191');
    await tester.enterText(fields.at(1), 'developer-test');
    await tester.enterText(fields.at(2), '7892');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(savedConnection, {
      'controller': '0.0.0.0:9191',
      'secret': 'developer-test',
      'mixedPort': 7892
    });
    expect(find.text('设置已保存，下次启动代理生效'), findsOneWidget);
    expect(
        nativeCalls
            .where((value) => ['start', 'stop', 'restart'].contains(value)),
        isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('debug logs open from developer options and return there',
      (tester) async {
    developerModeEnabled = true;
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(find.text('调试日志'), findsNothing);
    await tester.tap(find.text('开发者选项'));
    await tester.pumpAndSettle();
    final logEntry = find.widgetWithText(ListTile, '调试日志');
    await tester.tap(logEntry);
    await tester.pumpAndSettle();
    expect(find.text('启用调试日志'), findsOneWidget);
    expect(find.text('Mclash.log'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(logEntry.hitTestable(), findsOneWidget);
    expect(find.text('启用调试日志'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shows current home actions', (tester) async {
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pump();

    expect(find.text('Mclash'), findsNothing);
    expect(find.text('代理'), findsOneWidget);
    expect(find.text('规则'), findsOneWidget);
  });

  testWidgets(
      'recents visibility can change while running and survives reopening',
      (tester) async {
    running = true;
    final toggle = find.byKey(const ValueKey('hide-from-recents'));
    bool enabled() => tester.widget<SwitchListTile>(toggle).value;
    Future<void> openSettings() async {
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(toggle, findsOneWidget);
    }

    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await openSettings();
    expect(enabled(), isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(enabled(), isTrue);
    expect(recentsSaves, 1);

    await tester.pumpWidget(const SizedBox());
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await openSettings();
    expect(enabled(), isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(enabled(), isFalse);
    expect(hideFromRecents, isFalse);
    expect(recentsSaves, 2);
    expect(running, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('failed recents save keeps previous value and allows retry',
      (tester) async {
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('hide-from-recents'));
    bool enabled() => tester.widget<SwitchListTile>(toggle).value;

    rejectRecentsSave = true;
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(enabled(), isFalse);
    expect(find.textContaining('保存最近任务失败'), findsOneWidget);
    rejectRecentsSave = false;
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(enabled(), isTrue);
    expect(recentsSaves, 2);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Android transport menu preserves settings across all six modes',
      (tester) async {
    tester.view.physicalSize = const Size(430, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    final mode = find.text('代理模式');
    final ipv6 = find.widgetWithText(SwitchListTile, 'IPv6');
    final lan = find.widgetWithText(SwitchListTile, '绕过局域网');
    final boot = find.widgetWithText(SwitchListTile, '开机自启');
    List<Rect> settingsCardBounds(List<String> labels) => [
          for (final label in labels)
            tester.getRect(find.ancestor(
                of: find.text(label), matching: find.byType(Card))),
        ];
    const vpnCardLabels = ['代理模式', 'VPN 参数', '界面风格', '关于 Mclash'];
    final vpnCardBounds = settingsCardBounds(vpnCardLabels);
    expect(vpnCardBounds[0], vpnCardBounds[1]);
    Rect entryBounds(String label) =>
        tester.getRect(find.widgetWithText(SettingsCard, label));
    final vpnEntryBounds = entryBounds('VPN 参数');
    final modeRow = find.byType(SettingsDropdown<AndroidProxyTransport>);
    final styleRow = find.byKey(const ValueKey('appearance-style-menu'));
    const rowHeight = PulseSettingsGroup.rowHeight;
    expect(vpnEntryBounds.height, rowHeight);
    for (final row in [modeRow, styleRow, lan, ipv6]) {
      expect(tester.getSize(row).height, rowHeight);
    }
    final vpnParameters = find.text('VPN 参数');
    final vpnCard =
        find.ancestor(of: vpnParameters, matching: find.byType(Card));
    expect(find.descendant(of: vpnCard, matching: modeRow), findsOneWidget);
    expect(find.descendant(of: vpnCard, matching: lan), findsOneWidget);
    expect(find.descendant(of: vpnCard, matching: ipv6), findsOneWidget);
    double? labelSize(String title) => tester
        .renderObject<RenderParagraph>(find.text(title))
        .text
        .style
        ?.fontSize;
    expect(labelSize('绕过局域网'), labelSize('VPN 参数'));
    expect(labelSize('IPv6'), labelSize('VPN 参数'));

    expect(tester.getTopLeft(lan).dy,
        greaterThan(tester.getBottomLeft(vpnParameters).dy));
    expect(tester.getTopLeft(ipv6).dy, greaterThan(tester.getTopLeft(lan).dy));
    expect(tester.widget<SwitchListTile>(ipv6).value, isTrue);
    expect(boot, findsNothing);
    await tester.tap(find.text('VPN 参数'));
    await tester.pumpAndSettle();
    expect(find.text('VPN MTU'), findsOneWidget);
    expect(find.descendant(of: find.byType(BottomSheet), matching: ipv6),
        findsNothing);
    expect(find.descendant(of: find.byType(BottomSheet), matching: lan),
        findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    for (final transport in AndroidProxyTransport.values.skip(1)) {
      await tester.tap(mode);
      await tester.pumpAndSettle();
      final options = [
        for (final value in AndroidProxyTransport.values)
          tester.getTopLeft(find.byKey(ValueKey(value))).dy,
      ];
      expect(options, orderedEquals([...options]..sort()));
      await tester.tap(find.byKey(ValueKey(transport)));
      await tester.pumpAndSettle();
      expect(androidSettings['transport'], transport.name);
      expect(boot, findsOneWidget);
      expect(tester.getSize(boot).height, rowHeight);
      expect(find.text('网络共享'), findsOneWidget);
      expect(entryBounds('网络共享'), vpnEntryBounds);
      expect(settingsCardBounds(['网络共享']).single, vpnCardBounds[1]);
      expect(find.text('更新内核'), findsOneWidget);
      expect(find.text('Mihomo'), findsNothing);
      expect(find.text('VPN 参数'), findsNothing);
    }
    expect(tester.widget<SwitchListTile>(boot).value, isFalse);
    expect(tester.widget<SwitchListTile>(boot).onChanged, isNull);
    expect(
        tester
            .widget<SettingsCard>(find.widgetWithText(SettingsCard, '网络共享'))
            .onTap,
        isNull);
    expect(
        tester
            .widget<SettingsCard>(find.widgetWithText(SettingsCard, '更新内核'))
            .onTap,
        isNull);
    await tester.tap(lan);
    await tester.pumpAndSettle();
    expect(bootAutoStart, isFalse);
    expect(androidSettings['bypassLan'], isFalse);
    expect(tester.widget<SwitchListTile>(ipv6).value, isFalse);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(AndroidProxyTransport.vpn)));
    await tester.pumpAndSettle();
    expect(boot, findsNothing);
    expect(find.text('网络共享'), findsNothing);
    expect(find.text('更新内核'), findsNothing);
    expect(find.text('VPN 参数'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(lan).value, isTrue);
    expect(tester.widget<SwitchListTile>(ipv6).value, isTrue);
    expect(vpnSettings['mtu'], 1480);
    expect(bootAutoStart, isFalse);

    await tester.tap(mode);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(AndroidProxyTransport.tproxy)));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(boot).value, isFalse);
    expect(find.text('Mihomo'), findsNothing);
    expect(nativeCalls.where(['start', 'stop', 'restart'].contains), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unauthorized Root never invokes start', (tester) async {
    androidSettings['transport'] = 'tproxy';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      nativeCalls.add(call.method);
      return switch (call.method) {
        'getUsageNoticeAccepted' => true,
        'getConfigInfo' => {'exists': true, 'runtimeMode': 'tproxy'},
        'getAndroidProxySettings' => androidSettings,
        'getProxyStatus' => 'stopped',
        'prepareVpn' => throw PlatformException(
            code: 'native_error', message: '请授予 Mclash Root 权限'),
        _ => null,
      };
    });
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('启动服务'));
    await tester.pumpAndSettle();
    expect(nativeCalls, contains('prepareVpn'));
    expect(nativeCalls, isNot(contains('start')));
    expect(find.textContaining('请授予 Mclash Root 权限'), findsOneWidget);
    expect(find.text('未启动'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shows embedded bottom navigation', (tester) async {
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pump();

    expect(find.text('首页'), findsOneWidget);
    expect(find.text('配置'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
  });

  testWidgets('returning home during VPN authorization keeps configs locked', (
    tester,
  ) async {
    final permission = Completer<bool>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getUsageNoticeAccepted' => true,
        'getDeveloperModeEnabled' => developerModeEnabled,
        'getConfigInfo' => <String, Object?>{
            'exists': true,
            'fileName': 'Test',
          },
        'getConfigs' => <Object>[],
        'getProxyStatus' => 'stopped',
        'getDebugLoggingEnabled' => false,
        'getTrafficStats' => <String, int>{'rxBytes': 0, 'txBytes': 0},
        'prepareVpn' => permission.future,
        _ => null,
      };
    });
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('启动服务'));
    await tester.pump();
    await tester.tap(find.text('配置'));
    await tester.pump();
    await tester.tap(find.text('首页'));
    await tester.pump();
    expect(find.text('正在启动'), findsOneWidget);
    await tester.tap(find.text('配置'));
    await tester.pump();
    expect(tester.widget<ConfigPage>(find.byType(ConfigPage)).proxyRunning,
        isTrue);
    permission.complete(false);
    await tester.pumpAndSettle();
    expect(tester.widget<ConfigPage>(find.byType(ConfigPage)).proxyRunning,
        isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('native startup locks configs when opening the app', (
    tester,
  ) async {
    var nativeStatus = 'starting';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getUsageNoticeAccepted' => true,
        'getDeveloperModeEnabled' => developerModeEnabled,
        'getConfigInfo' => <String, Object?>{'exists': true},
        'getConfigs' => <Object>[],
        'getProxyStatus' => nativeStatus,
        'getDebugLoggingEnabled' => false,
        'getTrafficStats' => <String, int>{'rxBytes': 0, 'txBytes': 0},
        _ => null,
      };
    });
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pump();
    await tester.pump();
    expect(find.text('正在启动'), findsOneWidget);
    await tester.tap(find.text('配置'));
    await tester.pump();
    expect(tester.widget<ConfigPage>(find.byType(ConfigPage)).proxyRunning,
        isTrue);
    nativeStatus = 'stopped';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(tester.widget<ConfigPage>(find.byType(ConfigPage)).proxyRunning,
        isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('home uses core rates and totals and clears them when stopped',
      (tester) async {
    var running = true;
    var received = 3 * 1024 * 1024;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getUsageNoticeAccepted' => true,
        'getDeveloperModeEnabled' => developerModeEnabled,
        'getConfigInfo' => <String, Object?>{},
        'getProxyStatus' => running ? 'running' : 'stopped',
        'getDebugLoggingEnabled' => false,
        'getTrafficStats' => <String, int>{
            'rxBytes': running ? received : 0,
            'txBytes': running ? 4 * 1024 : 0,
            'rxBytesPerSecond': running ? 1024 * 1024 : 0,
            'txBytesPerSecond': running ? 2 * 1024 : 0,
          },
        _ => null,
      };
    });
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    // Totals stay constant, so rates must come from the core sample.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('1.0 MB/s'), findsOneWidget);
    expect(find.text('2.0 KB/s'), findsOneWidget);
    expect(find.text('本次 3.0 MB'), findsOneWidget);
    expect(find.text('本次 4.0 KB'), findsOneWidget);
    final configs = find.byType(ConfigPage, skipOffstage: false);
    final before = tester.widget<ConfigPage>(configs);
    received = 5 * 1024 * 1024;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('本次 5.0 MB'), findsOneWidget);
    expect(tester.widget<ConfigPage>(configs), same(before));
    running = false;
    developerModeEnabled = false;
    savedConnection = null;
    nativeCalls.clear();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('0 B/s'), findsNWidgets(2));
    expect(find.text('本次 0 B'), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('about source link is readable and opens the repository',
      (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'Mclash',
      packageName: 'com.liuyihtu.mclash',
      version: '2.4.3',
      buildNumber: '25',
      buildSignature: '',
    );
    const url = 'https://github.com/liuyi-htu/Mclash';
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final launches = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      launches.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    final about = find.text('关于 Mclash');
    await tester.scrollUntilVisible(about, 120,
        scrollable: find.byType(Scrollable).last);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -160));
    await tester.pumpAndSettle();
    await tester.tap(about);
    await tester.pumpAndSettle();

    final link = find.text(url);
    expect(tester.widget<Text>(find.text('开源地址')).style?.fontSize, 15);
    final style = tester.widget<Text>(link).style;
    expect(style?.fontSize, 15);
    expect(style?.decoration, TextDecoration.underline);
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(launches.single.method, 'launch');
    expect(launches.single.arguments['url'], url);
    expect(launches.single.arguments['useWebView'], isFalse);
  });
}
