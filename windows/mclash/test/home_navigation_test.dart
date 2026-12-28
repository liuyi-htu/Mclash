import 'package:mclash/app_appearance.dart';
import 'package:mclash/config_menu_settings.dart';
import 'package:mclash/core_connection_settings.dart';
import 'package:mclash/settings_sheet.dart';
import 'package:mclash/pulse_dashboard.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/home_page.dart';
import 'package:mclash/models.dart';
import 'package:mclash/proxy_platform_service.dart';
import 'package:mclash/proxy_panel_page.dart';

class _Service implements ProxyPlatformService {
  CoreConnectionSettings? savedConnection;
  @override
  Future<CoreConnectionSettings> getCoreConnectionSettings() async =>
      const CoreConnectionSettings(mixedPort: 7890);
  @override
  Future<void> saveCoreConnectionSettings(
      CoreConnectionSettings settings) async {
    savedConnection = settings;
  }

  bool running = false;
  bool failStatus = false;
  ProxyStatus? statusOverride;
  Completer<ProxyStatus>? statusGate;
  int statusCalls = 0;
  int panelLoads = 0;
  int versionChecks = 0;
  int updates = 0;
  int ipv6Changes = 0;
  int logChanges = 0;
  @override
  Future<List<DebugLogFile>> getDebugLogs() async => [];
  @override
  Future<void> setIpv6Enabled(bool enabled) async {
    ipv6Changes++;
  }

  @override
  Future<void> setDebugLoggingEnabled(bool enabled) async {
    logChanges++;
  }

  bool alreadyLatest = false;
  Completer<void>? updateGate;
  @override
  Future<CoreUpdateInfo> checkCoreUpdate(CoreType core) async {
    versionChecks++;
    return CoreUpdateInfo(
        currentVersion: alreadyLatest ? '2.0.0' : '1.0.0',
        latestVersion: '2.0.0',
        updateAvailable: !alreadyLatest);
  }

  @override
  Future<void> updateCore(CoreType core) async {
    updates++;
    if (updateGate != null) await updateGate!.future;
    alreadyLatest = true;
  }

  @override
  Future<String> getDelayResults() async => '{}';
  @override
  Future<void> setDelayResults(String json) async {}
  @override
  Future<List<String>> getProxyGroupOrder() async {
    panelLoads++;
    return [];
  }

  @override
  Future<String> getRuntimeConfigContent() async => 'proxy-groups: []';
  @override
  Future<bool> getUsageNoticeAccepted() async => true;
  @override
  Future<ConfigInfo> getConfigInfo() async => const ConfigInfo(exists: false);
  @override
  Future<List<ConfigProfile>> getConfigs() async => [];
  @override
  Future<bool> isRunning() async => running;
  @override
  Future<ProxyStatus> getProxyStatus() async {
    statusCalls++;
    if (failStatus) throw StateError('检测超时');
    if (statusGate != null) return statusGate!.future;
    return statusOverride ??
        (running ? ProxyStatus.running : ProxyStatus.stopped);
  }

  @override
  Future<bool> getDebugLoggingEnabled() async => false;
  String coreMemoryProfile = 'low';
  @override
  Future<String> getCoreMemoryProfile() async => coreMemoryProfile;
  @override
  Future<void> setCoreMemoryProfile(String profile) async {
    coreMemoryProfile = profile;
  }

  @override
  Future<bool> getServiceAutoStartEnabled() async => false;
  @override
  Future<bool> getIpv6Enabled() async => false;
  @override
  Future<bool> getBypassLanEnabled() async => true;
  NetworkMode networkMode = NetworkMode.proxy;
  CoreType coreType = CoreType.mihomo;
  @override
  Future<NetworkMode> getNetworkMode() async => networkMode;
  @override
  Future<void> setNetworkMode(NetworkMode mode) async {
    networkMode = mode;
  }

  @override
  Future<CoreType> getCoreType() async => coreType;
  @override
  Future<void> setCoreType(CoreType type) async {
    coreType = type;
  }

  @override
  Future<void> syncSystemProxy() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Finder _destination(String label) => find.descendant(
    of: find.byType(PulseBottomBar), matching: find.text(label));

void main() {
  InkWell settingsEntry(WidgetTester tester, String label) =>
      tester.widget<InkWell>(
        find
            .ancestor(of: find.text(label), matching: find.byType(InkWell))
            .first,
      );

  Future<void> showDeveloperEntry(WidgetTester tester) async {
    await tester.scrollUntilVisible(find.text('开发者选项'), 160,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();
  }

  testWidgets(
      'appearance settings switch between single page and existing navigation',
      (tester) async {
    tester.view.physicalSize = const Size(560, 920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final preferences =
        Directory.systemTemp.createTempSync('mclash-style-test-');
    addTearDown(() => preferences.deleteSync(recursive: true));
    final appearance = AppearanceController(
      fileProvider: () async => File('${preferences.path}/appearance.json'),
    )..preview(style: InterfaceStyle.singlePage);
    addTearDown(appearance.dispose);
    final service = _Service();
    await tester.pumpWidget(AppearanceScope(
      controller: appearance,
      child: ListenableBuilder(
        listenable: appearance,
        builder: (_, __) => MaterialApp(
          theme: appearance.themeFor(Brightness.light),
          home: HomePage(service: service),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(PulseBottomBar), findsNothing);
    expect(find.byType(DrawerButton), findsOneWidget);
    expect(find.byTooltip('添加配置'), findsOneWidget);
    expect(find.byKey(const ValueKey('single-page-more-menu')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('single-page-more-menu')));
    await tester.pumpAndSettle();
    expect(find.text('仅显示筛选节点'), findsOneWidget);
    expect(find.text('按测试延迟排序'), findsOneWidget);
    expect(find.text('测试当前组延迟'), findsOneWidget);
    expect(find.text('测试 TCP 延迟（TCPing）'), findsOneWidget);
    expect(find.text('打开本地面板'), findsOneWidget);
    Navigator.of(tester.element(find.text('打开本地面板'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();

    final style = find.byKey(const ValueKey('appearance-style-menu'));
    Future<void> chooseStyle(String name) async {
      await tester.ensureVisible(style);
      await tester.tap(style);
      await tester.pumpAndSettle();
      await tester
          .tap(find.widgetWithText(PopupMenuItem<InterfaceStyle>, name));
      await tester.pumpAndSettle();
    }

    await chooseStyle('Mclash Pro');
    expect(appearance.style, InterfaceStyle.mclash);
    expect(find.byType(PulseBottomBar), findsOneWidget);
    await tester.tap(_destination('设置'));
    await tester.pumpAndSettle();
    await chooseStyle('Mclash');
    expect(appearance.style, InterfaceStyle.singlePage);
    expect(find.byType(PulseBottomBar), findsNothing);
    expect(find.byType(DrawerButton), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('connection settings are inside developer settings while running',
      (tester) async {
    final service = _Service()..running = true;
    await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
        home: HomePage(service: service)));
    await tester.pumpAndSettle();
    await tester.tap(_destination('设置'));
    await tester.pumpAndSettle();
    expect(find.text('内核连接设置'), findsNothing);
    await showDeveloperEntry(tester);
    await tester.tap(find.text('开发者选项'));
    await tester.pumpAndSettle();
    final developerSheet = find.byType(SettingsSheetContent);
    final heading = tester.widget<Text>(
        find.descendant(of: developerSheet, matching: find.text('开发者选项')));
    final option = tester.widget<Text>(find.text('内核连接设置'));
    expect(heading.style?.fontWeight, FontWeight.w600);
    expect(option.style?.fontWeight, FontWeight.normal);
    await tester.tap(find.text('内核连接设置'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '0.0.0.0:9191');
    await tester.enterText(fields.at(1), 'developer-test');
    await tester.enterText(fields.at(2), '7892');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(service.savedConnection!.mixedPort, 7892);
    expect(service.savedConnection!.controller, '0.0.0.0:9191');
    expect(service.savedConnection!.secret, 'developer-test');
    expect(find.text('设置已保存，下次启动代理生效'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('settings and log writes work in stable stopped or running state',
      (tester) async {
    final service = _Service();
    await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
        home: HomePage(service: service)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(_destination('设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    for (final status in ProxyStatus.values) {
      service.statusOverride = status;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      final editable =
          status == ProxyStatus.stopped || status == ProxyStatus.running;
      expect(
          tester
                  .widget<SwitchListTile>(
                      find.widgetWithText(SwitchListTile, '绕过局域网'))
                  .onChanged !=
              null,
          editable);
      expect(
          tester
                  .widget<SwitchListTile>(
                      find.widgetWithText(SwitchListTile, 'IPv6'))
                  .onChanged !=
              null,
          editable);
      expect(
          tester
                  .widget<SwitchListTile>(
                      find.widgetWithText(SwitchListTile, '开机自启'))
                  .onChanged !=
              null,
          editable);
      expect(
          tester
                  .widget<SettingsDropdown<NetworkMode>>(
                      find.byType(SettingsDropdown<NetworkMode>))
                  .onSelected !=
              null,
          editable);
      expect(find.text('调试日志'), findsNothing);
      await showDeveloperEntry(tester);
      expect(settingsEntry(tester, '开发者选项').onTap, isNotNull);
      expect(settingsEntry(tester, '更新内核').onTap, isNotNull);
      expect(settingsEntry(tester, '关于 Mclash').onTap, isNotNull);
      await tester.tap(find.text('开发者选项'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final logEntry = find.widgetWithText(ListTile, '调试日志');
      await tester.tap(logEntry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
          tester
                  .widget<SwitchListTile>(find.descendant(
                      of: find.byType(SettingsSheetContent).last,
                      matching: find.byType(SwitchListTile)))
                  .onChanged !=
              null,
          editable);
      expect(
          tester
                  .widget<TextButton>(find.widgetWithText(TextButton, '清除'))
                  .onPressed !=
              null,
          editable);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(logEntry.hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.scrollUntilVisible(find.text('代理模式'), -160,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('running settings remain clickable and save for next start',
      (tester) async {
    final service = _Service()..running = true;
    await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
        home: HomePage(service: service)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(_destination('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('IPv6'));
    await tester.pumpAndSettle();
    expect(service.ipv6Changes, 1);
    expect(find.text('设置已保存，下次启动代理生效'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('open settings update live and recheck before saving',
      (tester) async {
    final service = _Service();
    await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
        home: HomePage(service: service)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(_destination('设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    service.statusOverride = ProxyStatus.starting;
    // The UI still shows stopped, but the save must probe the service again.
    await tester.tap(find.text('IPv6'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(service.ipv6Changes, 0);
    expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'IPv6'))
            .onChanged,
        isNull);
    service.statusOverride = ProxyStatus.stopped;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'IPv6'))
            .onChanged,
        isNotNull);
    await tester.tap(find.text('IPv6'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(service.ipv6Changes, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  Future<void> openUpdate(WidgetTester tester, _Service service) async {
    await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
        home: HomePage(service: service)));
    await tester.pumpAndSettle();
    await tester.tap(_destination('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新内核'));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'update is locked until completion and installed version refreshes',
      (tester) async {
    final service = _Service()
      ..running = true
      ..updateGate = Completer<void>();
    await openUpdate(tester, service);
    await tester.tap(find.widgetWithText(FilledButton, '更新内核'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(service.updates, 1);
    expect(find.text('关闭'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(SettingsSheetContent), findsOneWidget);
    expect(service.updates, 1);
    service.updateGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('2.0.0'), findsNWidgets(2));
    expect(find.text('mihomo 内核更新完成'), findsOneWidget);
    expect(service.versionChecks, 2);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新内核'));
    await tester.pumpAndSettle();
    expect(find.text('2.0.0'), findsNWidgets(2));
    await tester.tap(find.widgetWithText(FilledButton, '更新内核'));
    await tester.pumpAndSettle();
    expect(find.text('当前已是最新稳定版'), findsOneWidget);
    expect(service.updates, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets(
      'startup probe does not overlap and exposes failure then recovery',
      (tester) async {
    final gate = Completer<ProxyStatus>();
    final service = _Service()..statusGate = gate;
    await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
        home: HomePage(service: service)));
    await tester.pump();
    expect(find.text('检测中'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    expect(service.statusCalls, 1);
    service.statusGate = null;
    gate.complete(ProxyStatus.running);
    await tester.pumpAndSettle();
    expect(find.text('工作中'), findsOneWidget);
    service.failStatus = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('检测失败'), findsOneWidget);
    expect(find.textContaining('状态检测失败：'), findsOneWidget);
    final toggle = find.byKey(const ValueKey('service-toggle'));
    expect(tester.widget<Semantics>(toggle).properties.enabled, isFalse);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    service.failStatus = false;
    service.statusOverride = ProxyStatus.recovering;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('恢复中'), findsOneWidget);
    service.statusOverride = ProxyStatus.running;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('工作中'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('developer options group all visibility controls under 隐藏',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
      home: HomePage(
        service: _Service(),
        configMenuPreferences:
            ConfigMenuPreferences(fileProvider: () async => null),
        homeVisibilityPreferences:
            HomeVisibilityPreferences(fileProvider: () async => null),
        panelVisibilityPreferences:
            PanelVisibilityPreferences(fileProvider: () async => null),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(_destination('设置'));
    await tester.pumpAndSettle();
    await showDeveloperEntry(tester);
    await tester.tap(find.text('开发者选项'));
    await tester.pumpAndSettle();
    expect(find.text('代理组图标'), findsNothing);
    expect(find.text('内核连接设置'), findsOneWidget);
    expect(find.widgetWithText(ListTile, '隐藏'), findsOneWidget);
    for (final oldTitle in ['隐藏配置菜单项', '隐藏首页项', '隐藏面板项']) {
      expect(find.text(oldTitle), findsNothing);
    }
    await tester.tap(find.widgetWithText(ListTile, '隐藏'));
    await tester.pumpAndSettle();
    final hiddenSheet = find.byType(SettingsSheetContent).last;
    for (final entry in {
      '首页': '选择需要隐藏的首页项',
      '配置菜单项': '选择需要隐藏的配置菜单项',
      '面板': '选择需要隐藏的面板项',
    }.entries) {
      await tester.tap(find.descendant(
        of: hiddenSheet,
        matching: find.widgetWithText(ListTile, entry.key),
      ));
      await tester.pumpAndSettle();
      expect(find.text(entry.value), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsWidgets);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text(entry.value), findsNothing);
    }

    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, '隐藏'), findsOneWidget);
    expect(find.text('内核连接设置'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the proxy panel loads once per proxy run', (tester) async {
    final service = _Service();
    await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
        home: HomePage(service: service)));
    await tester.pumpAndSettle();
    expect(service.panelLoads, 0);
    expect(find.byType(ProxyPanelPage), findsNothing);

    Future<void> pollStatus() async {
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }

    service.running = true;
    await pollStatus();
    expect(find.byType(ProxyPanelPage), findsNothing);
    expect(service.panelLoads, 1);

    for (var i = 0; i < 2; i++) {
      await tester.tap(_destination('代理'));
      await tester.pumpAndSettle();
      expect(find.byType(ProxyPanelPage), findsOneWidget);
      expect(service.panelLoads, 1);
      await tester.tap(_destination('首页'));
      await tester.pumpAndSettle();
    }

    service.running = false;
    await pollStatus();
    expect(service.panelLoads, 1);
    service.running = true;
    await pollStatus();
    expect(service.panelLoads, 2);
    expect(service.panelLoads, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('open proxy panel follows stop and reconnect', (tester) async {
    final service = _Service();
    await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
        home: HomePage(service: service)));
    await tester.pumpAndSettle();
    await tester.tap(_destination('代理'));
    await tester.pumpAndSettle();
    expect(
        tester.widget<ProxyPanelPage>(find.byType(ProxyPanelPage)).proxyRunning,
        false);
    expect(tester.widget<Text>(find.text('请先启动代理')).style?.fontWeight,
        FontWeight.w600);
    service.running = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(
        tester.widget<ProxyPanelPage>(find.byType(ProxyPanelPage)).proxyRunning,
        true);
    service.running = false;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(
        tester.widget<ProxyPanelPage>(find.byType(ProxyPanelPage)).proxyRunning,
        false);
    expect(
        tester
            .widget<IconButton>(find.byWidgetPredicate(
                (widget) => widget is IconButton && widget.tooltip == '全部测速'))
            .onPressed,
        isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets(
      'core update buttons follow connection changes while dialog is open',
      (tester) async {
    final service = _Service();
    await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
        home: HomePage(service: service)));
    await tester.pumpAndSettle();
    await tester.tap(_destination('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新内核'));
    await tester.pumpAndSettle();
    void expectEnabled(bool enabled) {
      expect(
          tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
          enabled ? isNotNull : isNull);
      expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '更新内核'))
              .onPressed,
          enabled ? isNotNull : isNull);
    }

    expectEnabled(false);
    service.running = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expectEnabled(true);
    service.running = false;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expectEnabled(false);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
  for (final width in [320.0, 360.0, 900.0, 960.0]) {
    final height = width == 960 ? 600.0 : 800.0;
    for (final brightness in Brightness.values) {
      testWidgets('Windows navigation at $width in $brightness',
          (tester) async {
        tester.view.physicalSize = Size(width, height);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(useMaterial3: true, brightness: brightness),
          home: HomePage(service: _Service()),
        ));
        await tester.pumpAndSettle();
        final bottomBar = find.byType(PulseBottomBar);
        expect(bottomBar, findsOneWidget);
        expect(find.byType(NavigationRail), findsNothing);
        expect(find.byKey(const ValueKey('desktop-title-bar')), findsNothing);
        expect(find.byType(ProxyPanelPage), findsNothing);
        for (final label in PulseBottomBar.labels) {
          expect(_destination(label), findsOneWidget);
        }
        expect(tester.getBottomLeft(bottomBar).dy, closeTo(height, 1));
        expect(find.byType(PulseDashboard), findsOneWidget);
        expect(find.text('Mclash'), findsOneWidget);

        expect(find.byIcon(Icons.power_settings_new), findsOneWidget);
        expect(find.text('0 B/s'), findsNWidgets(2));
        expect(find.byTooltip('添加配置'), findsNothing);
        await tester.tap(_destination('配置'));
        await tester.pumpAndSettle();
        expect(find.byType(PulseDashboard), findsNothing);
        expect(find.text('配置与订阅'), findsOneWidget);
        final addConfig = find.byTooltip('添加配置');
        await tester.ensureVisible(addConfig);
        await tester.pumpAndSettle();
        await tester.tap(addConfig);
        await tester.pumpAndSettle();
        expect(find.text('添加本地配置'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('配置中心'), findsNothing);
        expect(find.byTooltip('添加配置'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(_destination('设置'));
        await tester.pumpAndSettle();
        expect(find.text('Mclash'), findsNothing);
        expect(find.text('常规设置'), findsNothing);
        expect(find.text('代理模式'), findsOneWidget);
        expect(find.text('系统代理'), findsOneWidget);
        expect(find.text('绕过局域网'), findsOneWidget);
        expect(find.text('IPv6'), findsOneWidget);
        expect(find.text('开机自启'), findsOneWidget);
        expect(find.text('更新内核'), findsOneWidget);
        expect(tester.getTopLeft(find.text('代理模式')).dy,
            lessThan(tester.getTopLeft(find.text('绕过局域网')).dy));
        expect(tester.getTopLeft(find.text('绕过局域网')).dy,
            lessThan(tester.getTopLeft(find.text('IPv6')).dy));
        expect(tester.getTopLeft(find.text('IPv6')).dy,
            lessThan(tester.getTopLeft(find.text('开机自启')).dy));
        expect(tester.getTopLeft(find.text('开机自启')).dy,
            lessThan(tester.getTopLeft(find.text('更新内核')).dy));
        await tester.tap(find.text('更新内核'));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(find.byType(SettingsSheetContent), findsOneWidget);
        expect(tester.getBottomRight(find.byType(BottomSheet)).dy,
            closeTo(height, 1));
        expect(find.text('检测版本'), findsOneWidget);
        for (final button in [
          find.widgetWithText(OutlinedButton, '检测版本'),
          find.widgetWithText(FilledButton, '更新内核'),
        ]) {
          final text = find.descendant(of: button, matching: find.byType(Text));
          final paragraph = tester.renderObject<RenderParagraph>(text);
          final label = tester.widget<Text>(text).data!;
          final lines = paragraph.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: label.length));
          expect(lines.map((box) => box.top).toSet(), hasLength(1));
        }
        expect(
            tester
                .widget<OutlinedButton>(find.byType(OutlinedButton))
                .onPressed,
            isNull);
        expect(
            tester
                .widget<FilledButton>(find.widgetWithText(FilledButton, '更新内核'))
                .onPressed,
            isNull);
        expect(tester.takeException(), isNull);
        expect(find.text('关闭'), findsNothing);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(_destination('代理'));
        await tester.pumpAndSettle();
        expect(find.byType(ProxyPanelPage), findsOneWidget);
        expect(find.text('代理面板'), findsOneWidget);
        expect(find.text('配置与订阅'), findsNothing);
        await tester.tap(_destination('首页'));
        await tester.pumpAndSettle();
        expect(find.byType(PulseDashboard), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      });
    }
  }
  testWidgets('the network tool opens connectivity and speed tabs',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildPulseTheme(Brightness.light),
      home: HomePage(service: _Service()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(_destination('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('网络测试'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('开始测试'), findsOneWidget);
    expect(find.text('IP 质量'), findsOneWidget);
    await tester.tap(find.text('网速'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('测速历史'));
    await tester.pumpAndSettle();
    expect(find.text('暂无测速记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
    await tester.pumpWidget(MaterialApp(home: HomePage(service: _Service())));
    await tester.pumpAndSettle();
    await tester.tap(_destination('设置'));
    await tester.pumpAndSettle();
    final about = find.text('关于 Mclash');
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

  testWidgets(
      'switching proxy mode while running reflects saved mode and can revert',
      (tester) async {
    final service = _Service()..running = true;
    await tester.pumpWidget(MaterialApp(
      theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
      home: HomePage(service: service),
    ));
    await tester.pumpAndSettle();
    await tester.tap(_destination('设置'));
    await tester.pumpAndSettle();

    expect(find.text('系统代理'), findsOneWidget);
    await tester.tap(find.text('代理模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TUN').last);
    await tester.pumpAndSettle();
    expect(service.networkMode, NetworkMode.tun);
    expect(find.text('TUN'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.text('代理模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('系统代理').last);
    await tester.pumpAndSettle();
    expect(service.networkMode, NetworkMode.proxy);
    expect(find.text('系统代理'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
