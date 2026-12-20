import 'package:mclash/shared/settings_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/main.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  const channel = MethodChannel('mclash/native');
  var running = false;
  String? proxyStatus;
  var rejectLegacyStatus = false;
  var developerModeEnabled = false;
  Map? savedConnection;
  final nativeCalls = <String>[];
  var registrationReads = 0;
  var registrationExports = 0;
  bool? savedBypassLan;
  bool? savedIpv6;
  String? savedRootProxyMode;
  String? savedTunStack;
  var bootAutoStartEnabled = false;

  setUp(() {
    running = false;
    proxyStatus = null;
    rejectLegacyStatus = false;
    developerModeEnabled = false;
    nativeCalls.clear();
    savedConnection = null;
    registrationReads = 0;
    registrationExports = 0;
    savedBypassLan = null;
    savedIpv6 = null;
    savedRootProxyMode = null;
    savedTunStack = null;
    bootAutoStartEnabled = false;
    PackageInfo.setMockInitialValues(
      appName: 'Mclash Root',
      packageName: 'com.liuyihtu.mclash.root',
      version: '2.3.0',
      buildNumber: '2',
      buildSignature: '',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      nativeCalls.add(call.method);
      if (call.method == 'saveCoreConnectionSettings') {
        savedConnection = call.arguments as Map;
        return null;
      }
      if (call.method == 'isRunning' && rejectLegacyStatus) {
        throw StateError('Status snapshots must not wait for restoration');
      }
      if (call.method == 'saveRootSettings') {
        final args = call.arguments as Map;
        if (args.containsKey('bypassLan')) {
          savedBypassLan = args['bypassLan'] as bool;
        }
        if (args.containsKey('proxyMode')) {
          savedRootProxyMode = args['proxyMode'] as String;
        }
        if (args.containsKey('tunStack')) {
          savedTunStack = args['tunStack'] as String;
        }
        if (args.containsKey('ipv6')) savedIpv6 = args['ipv6'] as bool;
        return {
          'bypassLan': savedBypassLan ?? true,
          'proxyMode': savedRootProxyMode ?? 'tproxy',
          'tunStack': savedTunStack ?? 'mixed',
          'ipv6': savedIpv6 ?? false
        };
      }
      if (call.method == 'getDeviceRegistration') {
        registrationReads++;
        return <String, Object>{
          'json': '{"format":"mclash-device-registration"}',
          'installationId': 'root-installation-test',
          'fingerprint': 'root-fingerprint-test',
          'createdAtEpochSeconds': 1,
        };
      }
      if (call.method == 'setBootAutoStartEnabled') {
        bootAutoStartEnabled = call.arguments['enabled'] as bool;
        return null;
      }
      if (call.method == 'exportDeviceRegistration') {
        registrationExports++;
        return 'content://test/root-device.json';
      }
      if (call.method == 'enableDeveloperMode') {
        developerModeEnabled = true;
        return null;
      }
      if (call.method == 'disableDeveloperMode') {
        developerModeEnabled = false;
        return null;
      }
      return switch (call.method) {
        'getUsageNoticeAccepted' => true,
        'getDeveloperModeEnabled' => developerModeEnabled,
        'getConfigInfo' => <String, Object?>{
            'runtimeMode': running ? 'tproxy' : null
          },
        'getRootSettings' => <String, Object?>{
            'bypassLan': savedBypassLan ?? true,
            'proxyMode': savedRootProxyMode ?? 'tproxy',
            'tunStack': savedTunStack ?? 'mixed',
            'ipv6': savedIpv6 ?? false
          },
        'isRunning' => running,
        'getProxyStatus' => proxyStatus,
        'getDebugLoggingEnabled' => false,
        'getBootAutoStartEnabled' => bootAutoStartEnabled,
        'getTrafficStats' => <String, int>{'rxBytes': 0, 'txBytes': 0},
        _ => null,
      };
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('boot auto-start saves from settings while the proxy is running',
      (tester) async {
    running = true;
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    final entry = find.text('开机自启');
    final toggle = find.widgetWithText(SwitchListTile, '开机后启动代理');
    expect(toggle, findsNothing);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(bootAutoStartEnabled, isTrue);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(bootAutoStartEnabled, isFalse);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(nativeCalls.where(['start', 'stop', 'restart'].contains), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('opening hidden menu settings closes developer options',
      (tester) async {
    developerModeEnabled = true;
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开发者选项'));
    await tester.pumpAndSettle();
    expect(find.text('代理组图标'), findsNothing);
    expect(find.text('内核连接设置'), findsOneWidget);
    await tester.tap(find.text('隐藏配置菜单项'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '隐藏配置菜单项'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('隐藏配置菜单项'), findsNothing);
    expect(find.text('设置'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'connection settings live under developer mode and defer runtime changes',
      (tester) async {
    running = true;
    developerModeEnabled = true;
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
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

  testWidgets('shows current home actions', (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pump();

    expect(find.text('Mclash'), findsNothing);
    expect(find.text('Root'), findsNothing);
    expect(find.text('代理'), findsOneWidget);
    expect(find.text('规则'), findsOneWidget);
  });

  testWidgets('Root settings no longer expose recents hiding', (tester) async {
    for (final active in [false, true]) {
      running = active;
      await tester.pumpWidget(const MclashApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.text('主题'), findsOneWidget);
      expect(find.text('关于 Mclash Root'), findsOneWidget);
      expect(find.text('隐藏多任务卡片'), findsNothing);
      expect(find.byKey(const ValueKey('hide-from-recents')), findsNothing);
      expect(nativeCalls, isNot(contains('getHideFromRecents')));
      expect(nativeCalls, isNot(contains('setHideFromRecents')));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  });

  testWidgets('detects restoration state without showing a loading dialog',
      (tester) async {
    proxyStatus = 'starting';
    rejectLegacyStatus = true;
    await tester.pumpWidget(const MclashApp());
    await tester.pump();
    await tester.pump();
    expect(find.text('检测状态'), findsOneWidget);
    expect(find.text('正在启动'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('检测状态'), findsOneWidget);
    proxyStatus = 'stopped';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('服务已停止'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shows embedded bottom navigation', (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pump();

    expect(find.text('首页'), findsOneWidget);
    expect(find.text('配置'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
  });

  testWidgets(
      'hidden developer mode unlocks after five taps and can be disabled',
      (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pump();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('开发者选项'), findsNothing);
    await tester.drag(find.byType(ListView).last, const Offset(0, -160));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于 Mclash Root'));
    await tester.pumpAndSettle();
    final title = find.descendant(
        of: find.byType(SettingsSheetContent),
        matching: find.text('Mclash Root'));
    for (var i = 0; i < 4; i++) {
      await tester.tap(title);
      await tester.pump();
    }
    expect(developerModeEnabled, isFalse);
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(developerModeEnabled, isTrue);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开发者选项'));
    await tester.pumpAndSettle();
    expect(find.text('设备登记'), findsOneWidget);
    await tester.tap(find.text('关闭开发者选项'));
    await tester.pumpAndSettle();
    expect(developerModeEnabled, isFalse);
    expect(find.text('开发者选项'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('refreshes service status when returning to the foreground',
      (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pump();
    expect(find.text('服务已停止'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    running = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(find.text('服务运行中'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    running = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(find.text('服务已停止'), findsOneWidget);
  });

  testWidgets('developer menu opens device registration and exports JSON',
      (tester) async {
    developerModeEnabled = true;
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开发者选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设备登记'));
    await tester.pumpAndSettle();
    expect(registrationReads, 1);
    expect(find.text('设备身份已就绪'), findsOneWidget);
    expect(find.text('root-installation-test'), findsOneWidget);
    expect(find.text('root-fingerprint-test'), findsOneWidget);
    await tester.tap(find.text('导出设备登记 JSON'));
    await tester.pumpAndSettle();
    expect(registrationExports, 1);
    expect(find.text('已保存：content://test/root-device.json'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('running proxy enables saved settings and keeps logs readable',
      (tester) async {
    running = true;
    developerModeEnabled = true;
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    for (final title in ['代理模式', '分应用代理', '开发者选项']) {
      final tile =
          find.ancestor(of: find.text(title), matching: find.byType(InkWell));
      expect(tester.widget<InkWell>(tile).onTap, isNotNull);
    }
    final sharing =
        find.ancestor(of: find.text('网络共享'), matching: find.byType(InkWell));
    expect(tester.widget<InkWell>(sharing).onTap, isNotNull);
    expect(tester.getTopLeft(find.text('网络共享')).dy,
        greaterThan(tester.getTopLeft(find.text('代理模式')).dy));
    await tester.tap(find.text('调试日志'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
        isNotNull);
    expect(
        tester
            .widget<TextButton>(find.ancestor(
              of: find.text('清除'),
              matching:
                  find.byWidgetPredicate((widget) => widget is TextButton),
            ))
            .onPressed,
        isNotNull);
    expect(find.text('Mclash.log'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    running = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    final apps =
        find.ancestor(of: find.text('分应用代理'), matching: find.byType(InkWell));
    expect(tester.widget<InkWell>(apps).onTap, isNotNull);
  });
  testWidgets(
      'running Root mode changes are saved without restart or relabeling runtime',
      (tester) async {
    running = true;
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('代理模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TUN'));
    await tester.pumpAndSettle();
    expect(savedRootProxyMode, 'tun');
    expect(find.text('设置已保存，下次启动代理生效'), findsOneWidget);
    await tester.tap(find.widgetWithText(SwitchListTile, 'IPv6'));
    await tester.pumpAndSettle();
    expect(savedIpv6, true);
    expect(
        nativeCalls
            .where((call) => ['start', 'stop', 'restart'].contains(call)),
        isEmpty);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(find.textContaining('TProxy ·'), findsOneWidget);
    expect(find.textContaining('TUN ·'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Root settings switch TUN and TProxy and retain parameter controls',
      (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pump();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    final sharing =
        find.ancestor(of: find.text('网络共享'), matching: find.byType(InkWell));
    expect(tester.widget<InkWell>(sharing).onTap, isNull);
    await tester.tap(find.text('代理模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TUN'));
    await tester.pumpAndSettle();
    expect(savedRootProxyMode, 'tun');
    expect(find.text('TUN 协议栈'), findsOneWidget);
    for (final stack in ['system', 'gvisor', 'mips', 'mixed']) {
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(stack).last);
      await tester.pumpAndSettle();
      expect(savedTunStack, stack);
    }
    await tester.tap(find.text('TProxy'));
    await tester.pumpAndSettle();
    expect(savedRootProxyMode, 'tproxy');
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(find.text('清理残留规则'), findsNothing);
    expect(find.text('绕过局域网'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    expect(find.text('VPN MTU'), findsNothing);
    expect(find.text('启用 IPv6'), findsNothing);
    expect(find.text('保存'), findsNothing);
    await tester.tap(find.widgetWithText(SwitchListTile, '绕过局域网'));
    await tester.pumpAndSettle();
    expect(savedBypassLan, false);
    expect(
        tester
            .widget<SwitchListTile>(
                find.widgetWithText(SwitchListTile, '绕过局域网'))
            .value,
        false);
    expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'IPv6'))
            .value,
        false);
    await tester.tap(find.widgetWithText(SwitchListTile, 'IPv6'));
    await tester.pumpAndSettle();
    expect(savedIpv6, true);
    expect(savedBypassLan, false);
    expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'IPv6'))
            .value,
        true);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
  testWidgets('about source link is readable and opens the repository',
      (tester) async {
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
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    final about = find.text('关于 Mclash Root');
    await tester.scrollUntilVisible(about, 120,
        scrollable: find.byType(Scrollable).last);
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
